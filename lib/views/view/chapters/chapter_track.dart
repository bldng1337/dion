import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:dionysos/views/view/chapters/chapter_controller.dart';

class ChapterBoundaries {
  final List<double> positions;

  final double gap;

  final double strength;

  const ChapterBoundaries._(this.positions, this.gap, this.strength);

  static const empty = ChapterBoundaries._([], 0, 0);

  factory ChapterBoundaries.compute({
    required List<PlaybackChapter> chapters,
    required Duration total,
    required double start,
    required double end,
    required double Function(double fraction) toX,
  }) {
    final width = end - start;
    if (chapters.length < 2 || total <= Duration.zero || width <= 0) {
      return empty;
    }
    final averageSpacing = width / chapters.length;
    final t =
        ((averageSpacing - _denseSpacing) / (_sparseSpacing - _denseSpacing))
            .clamp(0.0, 1.0);
    final gap = lerpDouble(_minGap, _maxGap, t)!;
    final strength = lerpDouble(_minStrength, 1, t)!;
    final minSpacing = math.max(_minSegment, gap * 2.5);

    final positions = <double>[];
    var last = start;
    for (final chapter in chapters) {
      if (chapter.start <= Duration.zero || chapter.start >= total) continue;
      final x = toX(chapter.start.inMilliseconds / total.inMilliseconds);
      if (x - last < minSpacing || end - x < minSpacing) continue;
      positions.add(x);
      last = x;
    }
    return ChapterBoundaries._(positions, gap, strength);
  }

  static const double _minGap = 1;
  static const double _maxGap = 3;
  static const double _minStrength = 0.5;
  static const double _denseSpacing = 6;
  static const double _sparseSpacing = 28;
  static const double _minSegment = 3;
}
