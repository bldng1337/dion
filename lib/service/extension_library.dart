import 'package:dionysos/data/activity/rating.dart';
import 'package:dionysos/data/category.dart';
import 'package:dionysos/data/entry/entry_saved.dart';
import 'package:dionysos/data/rating.dart';
import 'package:dionysos/service/database.dart';
import 'package:dionysos/service/extension.dart';
import 'package:dionysos/service/rating.dart';
import 'package:dionysos/utils/autoadd.dart';
import 'package:dionysos/utils/log.dart';
import 'package:dionysos/utils/service.dart';

/// Serves the runtime's `library` module: what extensions may read and change
/// of the library, and the rating, note and status changes they are told
/// about. An extension only reaches entries it is bound to or attached to as
/// entry extension; the runtime has checked its permissions before.
class ExtensionLibraryService {
  static Future<void> ensureInitialized() async {
    register(ExtensionLibraryService());
  }

  Future<List<LibraryEntry>> entries(String extensionId) async {
    final entries = await locate<Database>().getEntriesForExtension(
      extensionId,
    );
    return [for (final entry in entries) _toLibraryEntry(entry, extensionId)];
  }

  LibraryEntry _toLibraryEntry(EntrySaved entry, String extensionId) {
    final attached = entry.entryExtensions
        .where((ext) => ext.extensionId == extensionId)
        .firstOrNull;
    final rating = entry.userRating;
    return LibraryEntry(
      entry: entry.entry,
      settings: attached?.extensionSettings ?? entry.extensionSettings,
      bound: entry.boundExtensionId == extensionId,
      rating: rating == null ? null : rating / maxUserRating,
      note: entry.note,
      status: trackStatusOf(entry.categories),
      progress: entry.latestEpisode,
    );
  }

  Future<EntrySaved?> _resolve(String extensionId, EntryId id) async {
    final entry = await locate<Database>().getSavedForExtension(
      id,
      extensionId,
    );
    if (entry == null) return null;
    final reachable =
        entry.boundExtensionId == extensionId ||
        entry.entryExtensions.any((ext) => ext.extensionId == extensionId);
    return reachable ? entry : null;
  }

  /// False when the entry is out of reach or the library's rating changed
  /// after [changedAt].
  Future<bool> setRating(
    String extensionId,
    EntryId id,
    double? rating,
    DateTime? changedAt,
  ) async {
    final entry = await _resolve(extensionId, id);
    if (entry == null) return false;
    final db = locate<Database>();
    if (changedAt != null) {
      final last = await db.entryFieldChangedAt(entry, 'userRating');
      if (last != null && !changedAt.isAfter(last)) return false;
    }
    await locate<RatingService>().setRating(
      entry,
      rating == null ? null : rating * maxUserRating,
      RatingSource.extension,
      origin: extensionId,
    );
    if (changedAt != null) {
      await db.backdateEntryField(entry, 'userRating', changedAt);
    }
    return true;
  }

  /// Moves the entry out of the categories of other statuses and into the
  /// first one of [status]. False when the entry is out of reach, no
  /// category has [status], or the entry's status categories changed after
  /// [changedAt].
  Future<bool> setStatus(
    String extensionId,
    EntryId id,
    TrackStatus? status,
    DateTime? changedAt,
  ) async {
    final entry = await _resolve(extensionId, id);
    if (entry == null) return false;
    final db = locate<Database>();
    final categories = await db.getCategories();
    final statusCategories = categories
        .where((category) => category.trackStatus != null)
        .toList();
    final target = status == null
        ? null
        : categoryForTrackStatus(categories, status);
    if (status != null && target == null) return false;
    if (trackStatusOf(entry.categories) == status) return true;
    if (changedAt != null) {
      for (final category in statusCategories) {
        final last = await db.entryFieldChangedAt(
          entry,
          'categories',
          element: category.id,
        );
        if (last != null && !changedAt.isAfter(last)) return false;
      }
    }
    final before = {for (final category in entry.categories) category.id};
    entry.categories = [
      for (final category in entry.categories)
        if (category.trackStatus == null) category,
      ?target,
    ];
    final after = {for (final category in entry.categories) category.id};
    await entry.save(notifyExtensions: true, origin: extensionId);
    if (changedAt != null) {
      await db.backdateEntryField(
        entry,
        'categories',
        changedAt,
        elements: before.union(after).difference(before.intersection(after)),
      );
    }
    return true;
  }

  Future<List<ImportResult>> import(
    String extensionId,
    List<EntryImport> imports,
  ) async {
    final categories = await locate<Database>().getCategories();
    return [
      for (final item in imports)
        await _importOne(extensionId, item, categories),
    ];
  }

  Future<ImportResult> _importOne(
    String extensionId,
    EntryImport item,
    List<Category> categories,
  ) async {
    final id = item.entry.id;
    try {
      if (id.uid.isEmpty) {
        return ImportResult.failed(id: id, error: 'Entry has no id');
      }
      final db = locate<Database>();
      if (await db.getSavedById(id, extensionId) != null) {
        return ImportResult.exists(id: id);
      }
      final episodes = item.entry.episodes;
      final progress = (item.progress ?? 0).clamp(0, episodes.length);
      final status = item.status;
      final category = status == null
          ? null
          : categoryForTrackStatus(categories, status);
      final rating = item.rating;
      final saved = EntrySaved(
        entry: item.entry,
        original: item.entry,
        categories: [?category],
        boundExtensionId: extensionId,
        episode: episodes.isEmpty ? 0 : progress.clamp(0, episodes.length - 1),
        savedSettings: EntrySavedSettings.defaultSettings(),
        extensionSettings: item.settings,
        entryExtensions: [
          EntryExtension(
            extensionId: extensionId,
            extensionSettings: item.entrySettings,
          ),
        ],
        userRating: rating == null
            ? null
            : roundRating(rating.clamp(0, 1) * maxUserRating),
        lastRefreshed: DateTime.now(),
        episodedata: {
          for (final episode in episodes.take(progress))
            episode.id.uid: EpisodeData(bookmark: false, finished: true),
        },
      );
      saved.updateReleasePrediction();
      final self = locate<ExtensionService>().tryGetExtension(extensionId);
      if (self != null) {
        await self.refreshEntryExtension(saved, self);
      }
      await attachAutoAddExtensions(saved);
      await db.addEntry(saved, notifyExtensions: true, origin: extensionId);
      return ImportResult.added(id: id);
    } catch (e, stack) {
      logger.e(
        'Failed to import ${id.uid} from $extensionId',
        error: e,
        stackTrace: stack,
      );
      return ImportResult.failed(id: id, error: e.toString());
    }
  }

  /// Removes an entry bound to the extension. False when there is none.
  Future<bool> remove(String extensionId, EntryId id) async {
    final entry = await locate<Database>().getSavedById(id, extensionId);
    if (entry == null) return false;
    await entry.delete();
    return true;
  }

  /// Tells the entry extensions of [entry] about [activities], except
  /// [origin], the extension that caused them.
  Future<void> notify(
    EntrySaved entry,
    List<EntryActivity> activities, {
    String? origin,
  }) async {
    for (final attached in entry.entryExtensions) {
      if (attached.extensionId == origin) continue;
      final extension = attached.extension;
      final processor = extension
          ?.getExtensionTypeOrNull<ExtensionType_EntryProcessor>();
      if (extension == null ||
          !extension.isenabled ||
          processor == null ||
          !processor.triggerOnEntryActivity) {
        continue;
      }
      for (final activity in activities) {
        try {
          await extension.onEntryActivity(
            activity,
            entry,
            attached.extensionSettings,
          );
        } catch (e, stack) {
          logger.w(
            'Extension ${extension.id} failed to handle $activity on '
            '${entry.id.uid}',
            error: e,
            stackTrace: stack,
          );
        }
      }
    }
  }
}
