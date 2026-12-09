import 'dart:math' as math;

const maxUserRating = 5.0;

const _tieEpsilon = 0.005;

const _tieSpread = 0.02;

enum RatingStep {
  half(0.5),
  tenth(0.1),
  free(0.01);

  final double size;
  const RatingStep(this.size);
}

enum UnratedSort { title, progress, completion, length }

double roundRating(double value) => (value * 10000).round() / 10000;

double snapRating(double raw, RatingStep step) => roundRating(
  ((raw / step.size).round() * step.size).clamp(step.size, maxUserRating),
);

class RatedItem<T> {
  final T value;
  final double rating;

  final String tieBreak;

  const RatedItem(this.value, this.rating, this.tieBreak);
}

int compareRated<T>(RatedItem<T> a, RatedItem<T> b) {
  final byRating = b.rating.compareTo(a.rating);
  return byRating != 0 ? byRating : a.tieBreak.compareTo(b.tieBreak);
}

class RatingTier<T> {
  final List<RatedItem<T>> items;

  final double upper;
  final double lower;

  const RatingTier(this.items, this.upper, this.lower);

  bool get isPlaceholder => items.isEmpty;

  double get top => items.isEmpty ? upper : items.first.rating;
  double get bottom => items.isEmpty ? lower : items.last.rating;
}

String tierLabel(int index) =>
    index == 0 ? 'S' : String.fromCharCode(0x41 + (index - 1) % 26);

List<RatingTier<T>> buildRatingTiers<T>(
  Iterable<RatedItem<T>> items, {
  required double gap,
  int minTiers = 4,
}) {
  final sorted = items.toList()..sort(compareRated);
  final islands = <List<RatedItem<T>>>[];
  for (final item in sorted) {
    if (islands.isEmpty ||
        islands.last.last.rating - item.rating >= gap - _tieEpsilon) {
      islands.add([item]);
    } else {
      islands.last.add(item);
    }
  }

  final free = <(double, double)>[];
  var upper = maxUserRating;
  for (final island in islands) {
    final lower = island.first.rating + gap;
    if (upper >= lower) free.add((upper, lower));
    upper = island.last.rating - gap;
  }
  if (upper >= 0) free.add((upper, 0));

  final counts = List.filled(free.length, 0);
  for (var tiers = islands.length; tiers < minTiers; tiers++) {
    var best = -1;
    var bestSpacing = -1.0;
    for (var i = 0; i < free.length; i++) {
      final (hi, lo) = free[i];
      final k = counts[i] + 1;
      final spacing = (hi - lo) / k;
      if (k > 1 && spacing < gap) continue;
      if (spacing > bestSpacing) {
        best = i;
        bestSpacing = spacing;
      }
    }
    if (best < 0) break;
    counts[best]++;
  }

  final groups = <(double, List<RatedItem<T>>)>[
    for (final island in islands) (island.first.rating, island),
    for (var i = 0; i < free.length; i++)
      for (var j = 0; j < counts[i]; j++)
        (
          roundRating(
            free[i].$1 - (free[i].$1 - free[i].$2) * (j + 0.5) / counts[i],
          ),
          <RatedItem<T>>[],
        ),
  ]..sort((a, b) => b.$1.compareTo(a.$1));

  double topOf((double, List<RatedItem<T>>) g) =>
      g.$2.isEmpty ? g.$1 : g.$2.first.rating;
  double bottomOf((double, List<RatedItem<T>>) g) =>
      g.$2.isEmpty ? g.$1 : g.$2.last.rating;

  final edge = gap / 2;
  return [
    for (var i = 0; i < groups.length; i++)
      if (groups[i].$2.isEmpty)
        RatingTier(groups[i].$2, groups[i].$1, groups[i].$1)
      else
        RatingTier(
          groups[i].$2,
          math.max(
            topOf(groups[i]),
            math.min(
              math.min(maxUserRating, topOf(groups[i]) + edge),
              i > 0 ? bottomOf(groups[i - 1]) - gap : maxUserRating,
            ),
          ),
          math.min(
            bottomOf(groups[i]),
            math.max(
              math.max(0, bottomOf(groups[i]) - edge),
              i < groups.length - 1 ? topOf(groups[i + 1]) + gap : 0,
            ),
          ),
        ),
  ];
}

class TierPlacement<T> {
  final double rating;

  final Map<T, double> adjusted;

  const TierPlacement(this.rating, this.adjusted);
}

TierPlacement<T> placeInTier<T>(RatingTier<T> tier, int index, {T? moving}) {
  final items = [
    for (final item in tier.items)
      if (item.value != moving) item,
  ];
  final at = index.clamp(0, items.length);
  final ratings = [for (final item in items) item.rating];
  final adjusted = <T, double>{};

  if (at > 0 &&
      at < items.length &&
      ratings[at - 1] - ratings[at] < _tieEpsilon) {
    var start = at - 1;
    while (start > 0 && ratings[start - 1] - ratings[start] < _tieEpsilon) {
      start--;
    }
    var end = at;
    while (end < items.length - 1 &&
        ratings[end] - ratings[end + 1] < _tieEpsilon) {
      end++;
    }
    final value = ratings[start];
    final above = (start > 0 ? ratings[start - 1] : tier.upper) - value;
    final below =
        value - (end < items.length - 1 ? ratings[end + 1] : tier.lower);
    final count = end - start + 1;
    final span = math.min(_tieSpread * (count - 1), (above + below) / 2);
    final top = math.max(
      math.min(value + span / 2, value + above / 2),
      value - below / 2 + span,
    );
    for (var j = 0; j < count; j++) {
      final rating = roundRating(top - span * j / (count - 1));
      ratings[start + j] = rating;
      if (rating != items[start + j].rating) {
        adjusted[items[start + j].value] = rating;
      }
    }
  }

  final upper = at > 0 ? ratings[at - 1] : tier.upper;
  final lower = at < items.length ? ratings[at] : tier.lower;
  return TierPlacement(roundRating((upper + lower) / 2), adjusted);
}
