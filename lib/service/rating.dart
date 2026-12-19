import 'package:dionysos/data/activity/rating.dart';
import 'package:dionysos/data/entry/entry.dart';
import 'package:dionysos/data/entry/entry_saved.dart';
import 'package:dionysos/data/rating.dart';
import 'package:dionysos/service/database.dart';
import 'package:dionysos/utils/service.dart';
import 'package:uuid/uuid.dart';

class RatingService {
  static const mergeWindow = Duration(minutes: 2);

  RatingActivity? _last;

  static Future<void> ensureInitialized() async {
    register(RatingService());
  }

  Future<void> setRating(
    EntrySaved entry,
    double? rating,
    RatingSource source, {
    Map<EntrySaved, double> adjusted = const {},
    String? origin,
  }) async {
    final to = rating == null ? null : roundRating(rating);
    for (final MapEntry(key: other, value: value) in adjusted.entries) {
      if (identical(other, entry)) continue;
      other.userRating = value;
      await other.save(notifyExtensions: true);
    }
    final from = entry.userRating;
    if (from == to) return;
    entry.userRating = to;
    await entry.save(notifyExtensions: true, origin: origin);
    await _log(entry, from, to, source);
  }

  Future<void> _log(
    EntrySaved entry,
    double? from,
    double? to,
    RatingSource source,
  ) async {
    final db = locate<Database>();
    final now = DateTime.now();
    final last = _last;
    if (last != null &&
        last.entry.key == entry.key &&
        now.difference(last.time) < mergeWindow) {
      if (last.from == to) {
        _last = null;
        await db.removeActivity(last);
        return;
      }
      final merged = last.copyWith(
        to: to,
        clearTo: to == null,
        episode: entry.latestEpisode,
        totalEpisodes: entry.totalEpisodes,
        source: source,
        time: now,
      );
      _last = merged;
      await db.addActivity(merged);
      return;
    }
    final activity = RatingActivity(
      entry: entry,
      extensionid: entry.boundExtensionId,
      from: from,
      to: to,
      episode: entry.latestEpisode,
      totalEpisodes: entry.totalEpisodes,
      source: source,
      time: now,
      id: const Uuid().v4(),
    );
    _last = activity;
    await db.addActivity(activity);
  }
}
