import 'dart:math' as math;

import 'package:awesome_extensions/awesome_extensions.dart' hide NavigatorExt;
import 'package:dionysos/data/rating.dart';
import 'package:dionysos/utils/design_tokens.dart';
import 'package:dionysos/views/activity/insights/insight_card.dart';
import 'package:dionysos/views/activity/insights/insight_widgets.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

class RatingsData {
  final List<double> ratings;

  final List<(double, double)> tiers;

  const RatingsData({required this.ratings, required this.tiers});

  double get average => ratings.reduce((a, b) => a + b) / ratings.length;
}

class RatingsCard extends InsightCard<RatingsData> {
  const RatingsCard();

  @override
  String get id => 'ratings';

  @override
  String get label => 'Your ratings';

  @override
  IconData get icon => Icons.star_rounded;

  @override
  Future<RatingsData?> compute(InsightContext context) async {
    final ratings = context.ratings;
    if (ratings.length < 3) return null;
    final tiers = buildRatingTiers(
      [for (final (i, r) in ratings.indexed) RatedItem(i, r, '$i')],
      gap: context.ratingTierGap,
      minTiers: 0,
    );
    return RatingsData(
      ratings: ratings,
      tiers: [for (final tier in tiers) (tier.top, tier.bottom)],
    );
  }

  @override
  Widget build(BuildContext context, RatingsData data) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => context.push('/stats/beam'),
      child: InsightBody(
        fillBottom: true,
        minBottomHeight: 28,
        top: InsightHero(
          value: data.average.toStringAsFixed(2),
          unit: 'average',
          caption:
              '${data.ratings.length} rated · ${data.tiers.length} '
              '${pluralize(data.tiers.length, 'tier')}',
          captionLines: 1,
        ),
        bottom: CustomPaint(
          painter: _RatingStripPainter(
            ratings: data.ratings,
            tiers: data.tiers,
            dot: context.theme.colorScheme.onSurface,
            axis: InsightStyles.axis(context),
          ),
        ),
      ),
    );
  }
}

class _RatingStripPainter extends CustomPainter {
  final List<double> ratings;
  final List<(double, double)> tiers;
  final Color dot;
  final TextStyle axis;

  _RatingStripPainter({
    required this.ratings,
    required this.tiers,
    required this.dot,
    required this.axis,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    final labels = [
      for (final value in [0, 5])
        TextPainter(
          text: TextSpan(text: '$value', style: axis),
          textDirection: TextDirection.ltr,
        )..layout(),
    ];
    final labelWidth = labels.map((l) => l.width).reduce(math.max) + 4;
    final left = labelWidth;
    final right = size.width - labelWidth;
    if (right <= left) return;
    double xOf(double rating) => left + rating / maxUserRating * (right - left);

    labels[0].paint(
      canvas,
      Offset(0, size.height - labels[0].height),
    );
    labels[1].paint(
      canvas,
      Offset(size.width - labels[1].width, size.height - labels[1].height),
    );
    for (final label in labels) {
      label.dispose();
    }

    const radius = 2.5;
    for (final (index, (top, bottom)) in tiers.indexed) {
      canvas.drawRRect(
        RRect.fromLTRBR(
          xOf(bottom) - radius * 2,
          0,
          xOf(top) + radius * 2,
          size.height,
          const Radius.circular(DionRadius.sm),
        ),
        Paint()..color = DionColors.tier(index).withValues(alpha: 0.28),
      );
    }

    final paint = Paint()..color = dot;
    final placed = <double>[];
    final bucket = radius * 2.4 / (right - left) * maxUserRating;
    for (final rating in [...ratings]..sort()) {
      final level = placed.where((r) => (r - rating).abs() < bucket).length;
      placed.add(rating);
      final y = size.height - radius - 2 - level * radius * 2.2;
      if (y < radius) continue;
      canvas.drawCircle(Offset(xOf(rating), y), radius, paint);
    }
  }

  @override
  bool shouldRepaint(_RatingStripPainter old) =>
      old.ratings != ratings || old.tiers != tiers || old.dot != dot;
}
