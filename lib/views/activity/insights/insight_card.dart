import 'package:dionysos/data/activity/episode.dart';
import 'package:dionysos/data/entry/entry.dart';
import 'package:dionysos/data/settings/appsettings.dart';
import 'package:dionysos/service/database.dart';
import 'package:dionysos/utils/media_type.dart';
import 'package:dionysos/utils/service.dart';
import 'package:flutter/material.dart';

/// How far back per-session cards look. Daily aggregates (streaks, weekday
/// habits) use their own longer window via [InsightContext.dailyTotals].
const insightActivityWindow = Duration(days: 180);

/// Shared, preloaded data every insight card computes from. Loaded once per
/// section build so N cards cost a constant number of queries instead of 2N.
class InsightContext {
  /// Local "now" at load time; cards must read it instead of calling
  /// `DateTime.now()` so a rebuild never changes the numbers mid-frame.
  final DateTime now;

  /// Sessions with measured time in the last [insightActivityWindow],
  /// ordered by time ascending.
  final List<EpisodeActivity> activities;

  /// UTC-midnight day keys to total measured time, last 365 days.
  final Map<DateTime, Duration> dailyTotals;

  /// Resolved entry per activity entry uid: saved library row when present,
  /// activity payload snapshot otherwise.
  final Map<String, Entry> entriesByKey;

  final List<double> ratings;

  final double ratingTierGap;

  const InsightContext({
    required this.now,
    required this.activities,
    required this.dailyTotals,
    required this.entriesByKey,
    this.ratings = const [],
    this.ratingTierGap = 0.35,
  });

  static Future<InsightContext> load() async {
    final db = locate<Database>();
    final now = DateTime.now();
    final (rawActivities, dailyTotals, ratings) = await (
      db.getActivitiesBetween(
        now.subtract(insightActivityWindow),
        now.add(const Duration(days: 1)),
      ),
      db.getDailyActivityDurations(),
      db.getUserRatings(),
    ).wait;
    final activities = rawActivities.whereType<EpisodeActivity>().toList()
      ..removeWhere((a) => a.duration <= Duration.zero)
      ..sort((a, b) => a.time.compareTo(b.time));
    final entries = await db.resolveActivityEntries(activities);
    return InsightContext(
      now: now,
      activities: activities,
      dailyTotals: dailyTotals,
      entriesByKey: entries,
      ratings: ratings,
      ratingTierGap: settings.library.rating.tierGap.value,
    );
  }

  /// Day key of [now].
  DateTime get today => dayKeyOf(now);

  /// The saved library row for [activity]'s entry when there is one,
  /// otherwise the snapshot stored with the activity.
  Entry entryFor(EpisodeActivity activity) =>
      entriesByKey[activity.entry.key] ?? activity.entry;

  /// Activities at or after [start].
  Iterable<EpisodeActivity> activitiesSince(DateTime start) =>
      activities.where((a) => !a.time.isBefore(start));

  /// Key of the local calendar day [time] falls on, matching how
  /// [dailyTotals] and the heatmap group days. Stored as UTC midnight of that
  /// date so keys stay a whole day apart across daylight saving changes.
  static DateTime dayKeyOf(DateTime time) {
    final local = time.toLocal();
    return DateTime.utc(local.year, local.month, local.day);
  }

  /// Monday on or before [time]'s day.
  static DateTime weekStartOf(DateTime time) {
    final day = dayKeyOf(time);
    return day.subtract(Duration(days: day.weekday - DateTime.monday));
  }

  /// Whether [activity] falls on a day key in [start, end).
  static bool _onDays(EpisodeActivity activity, DateTime start, DateTime end) {
    final day = dayKeyOf(activity.time);
    return !day.isBefore(start) && day.isBefore(end);
  }

  /// Measured time on the day keys in [start, end).
  Duration totalIn(DateTime start, DateTime end) {
    var total = Duration.zero;
    for (final activity in activities) {
      if (_onDays(activity, start, end)) total += activity.duration;
    }
    return total;
  }

  /// Measured time per media verb ("Listened", "Read", ...) in [start, end).
  /// Comics and books share the "Read" verb, so a two-segment bar covers the
  /// common cases.
  Map<String, Duration> verbsIn(DateTime start, DateTime end) {
    final byVerb = <String, Duration>{};
    for (final activity in activities) {
      if (_onDays(activity, start, end)) {
        final verb = activity.entry.mediaType.activityVerb;
        byVerb[verb] = (byVerb[verb] ?? Duration.zero) + activity.duration;
      }
    }
    return byVerb;
  }
}

/// One insight card type. [compute] turns the shared [InsightContext] into
/// the card's statistic, returning null when there is not enough data to say
/// anything interesting; [build] renders it. Adding a card type is one class
/// plus one line in `registry.dart` (and a sample in
/// `test/insight_card_layout_test.dart`).
///
/// [build] gets a bounded box whose size depends on the window and the text
/// scale (roughly 150-600 wide, 100-250 tall), so it must not assume fixed
/// dimensions: compose the helpers in `insight_widgets.dart`
/// (`InsightBody`, `InsightCoverLayout`, `InsightAside`, ...), which scale
/// content down instead of overflowing.
abstract class InsightCard<T> {
  const InsightCard();

  String get id;

  /// Small uppercase header shown on the card chrome.
  String get label;

  IconData get icon;

  /// Relative chance of being drawn in the daily selection.
  double get weight => 1;

  /// Returns null when the statistic is not applicable (not enough data,
  /// nothing notable to say).
  Future<T?> compute(InsightContext context);

  Widget build(BuildContext context, T data);
}

/// A card that survived the applicability check, paired with its typed
/// statistic so [InsightCard.build] can be invoked without casts at the
/// call site.
@immutable
class InsightSelection<T> {
  final InsightCard<T> card;
  final T data;

  const InsightSelection(this.card, this.data);

  Widget build(BuildContext context) => card.build(context, data);
}
