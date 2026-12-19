import 'package:dionysos/data/entry/entry_detailed.dart';
import 'package:dionysos/data/entry/entry_saved.dart';
import 'package:dionysos/data/settings/appsettings.dart';
import 'package:dionysos/data/settings/settings.dart';
import 'package:dionysos/service/database.dart';
import 'package:dionysos/service/notification.dart';
import 'package:dionysos/service/periodic_service.dart';
import 'package:dionysos/utils/log.dart';
import 'package:dionysos/utils/service.dart';
import 'package:rdion_runtime/rdion_runtime.dart' as rust;

const _refreshDelay = Duration(seconds: 2);

const _pageSize = 50;

/// Entries whose next release (predicted or user-set) lies further ahead than
/// this are considered not due yet and skipped by the auto-refresh job.
const _dueMargin = Duration(hours: 6);

/// Below Android's ten minute limit for background work, so a run ends on
/// its own terms and still sends its notifications.
const _timeBudget = Duration(minutes: 8);

class AutoRefreshJob extends SettingsPeriodicJob {
  @override
  String get taskName => 'autoRefreshEntries';

  @override
  String get displayName => 'Auto-refresh entries';

  @override
  Setting<bool, dynamic> get enabledSetting =>
      settings.library.autoRefresh.enabled;

  @override
  Setting<int, dynamic> get intervalSetting =>
      settings.library.autoRefresh.interval;

  @override
  Future<void> run(PeriodicJobContext ctx) async {
    await performRefresh(ctx);
  }

  static bool shouldRefresh(EntrySaved entry, {DateTime? now}) {
    now ??= DateTime.now();
    // Caught up measures against released episodes: a pre-announced episode
    // in the list must not make the entry look unfinished forever.
    final caughtUp =
        entry.latestEpisode >= entry.releasedEpisodes ||
        entry.latestEpisode == entry.totalEpisodes;
    final releasing =
        entry.status == rust.ReleaseStatus.releasing ||
        entry.status == rust.ReleaseStatus.unknown;
    if (!caughtUp || !releasing) return false;
    final next = entry.nextRelease;
    if (next == null || !next.isAfter(now.add(_dueMargin))) return true;
    final horizon = now.add(entry.releaseInterval ?? const Duration(days: 365));
    return next.isAfter(horizon);
  }

  static Future<List<RefreshResult>> performRefresh(
    PeriodicJobContext ctx,
  ) async {
    final db = locate<Database>();
    const maxPages = 400; // So we dont loop forever 400*50 = 20k these are more entries than anyone sane would have in their library

    final updated = <RefreshResult>[];

    final candidates = <EntrySaved>[];
    for (var page = 0; page < maxPages; page++) {
      final pageEntries = await db.getEntries(page, _pageSize).toList();
      if (pageEntries.isEmpty) break;
      ctx.update('Checking library (page ${page + 1})');
      candidates.addAll(pageEntries.where(shouldRefresh));
    }
    // Least recently refreshed first: a run cut short (the OS limits
    // background work) then leaves the next run with the entries it missed
    // instead of starting over with the same ones.
    candidates.sort(
      (a, b) => (a.lastRefreshed ?? DateTime(0)).compareTo(
        b.lastRefreshed ?? DateTime(0),
      ),
    );
    logger.i('Found ${candidates.length} entries to check for updates');

    final deadline = DateTime.now().add(_timeBudget);
    for (final (index, entry) in candidates.indexed) {
      if (DateTime.now().isAfter(deadline)) {
        logger.i(
          'Auto refresh stopped after its time budget, '
          '${candidates.length - index} entries left for the next run',
        );
        break;
      }
      ctx.update(
        'Refreshing "${entry.title}" (${index + 1}/${candidates.length})',
        progress: index / candidates.length,
      );
      try {
        // Compare released (confirmed) episodes: a newly announced
        // episode must not count as an update, only an observed release.
        final previousCount = entry.releasedEpisodes;
        await entry.refresh();
        final newCount = entry.releasedEpisodes;

        if (newCount > previousCount) {
          logger.i(
            '"${entry.title}" updated: $previousCount → $newCount episodes',
          );
          updated.add(
            RefreshResult(entry: entry, previousCount: previousCount),
          );
        }
      } catch (e, stack) {
        logger.e(
          'Failed to refresh "${entry.title}"',
          error: e,
          stackTrace: stack,
        );
      }
      await Future.delayed(_refreshDelay);
    }
    final notify = settings.library.autoRefresh.notify.value;
    if (notify && updated.isNotEmpty) {
      await _sendNotifications(updated);
    }

    return updated;
  }

  static Future<void> _sendNotifications(List<RefreshResult> updated) async {
    try {
      final notifService = locate<NotificationService>();

      if (updated.length == 1) {
        final r = updated.first;
        await notifService.showNewEpisodes(
          title: r.entry.title,
          previousCount: r.previousCount,
          newCount: r.entry.releasedEpisodes,
          id: r.entry.title.hashCode,
        );
      } else {
        await notifService.showSummary(
          totalEntries: updated.length,
          titles: updated.map((e) => e.entry.title).toList(),
        );
      }
    } catch (e, stack) {
      logger.e('Failed to send notifications', error: e, stackTrace: stack);
    }
  }
}

class RefreshResult {
  final EntrySaved entry;
  final int previousCount;

  const RefreshResult({required this.entry, required this.previousCount});
}
