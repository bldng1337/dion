import 'dart:math' as math;

import 'package:audio_video_progress_bar/audio_video_progress_bar.dart';
import 'package:dionysos/views/view/chapters/chapter_controller.dart';
import 'package:dionysos/views/view/chapters/chapter_track.dart';
import 'package:flutter/material.dart';

class ChapterProgressBar extends StatelessWidget {
  final ChapterController controller;
  final Duration progress;
  final Duration total;
  final Duration buffered;
  final void Function(Duration) onSeek;

  const ChapterProgressBar({
    super.key,
    required this.controller,
    required this.progress,
    required this.total,
    required this.buffered,
    required this.onSeek,
  });

  static const double _barHeight = 5;
  static const double _thumbRadius = 10;

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final segmented = controller.hasChapters && total > Duration.zero;
        final bar = ProgressBar(
          progress: progress,
          total: total,
          buffered: buffered,
          onSeek: onSeek,
          baseBarColor: segmented ? Colors.transparent : null,
          bufferedBarColor: segmented ? Colors.transparent : null,
          progressBarColor: segmented ? Colors.transparent : null,
        );
        if (!segmented) return bar;
        final current = controller.currentChapter;
        return Stack(
          children: [
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: math.max(2 * _thumbRadius, _barHeight),
              child: IgnorePointer(
                child: CustomPaint(
                  painter: _SegmentedTrackPainter(
                    chapters: controller.chapters,
                    total: total,
                    progress: progress,
                    buffered: buffered,
                    currentStart: current?.start,
                    currentEnd: current == null
                        ? null
                        : controller.endOf(current),
                    barHeight: _barHeight,
                    baseColor: primary.withValues(alpha: 0.24),
                    currentColor: primary.withValues(alpha: 0.14),
                    bufferedColor: primary.withValues(alpha: 0.24),
                    progressColor: primary,
                  ),
                ),
              ),
            ),
            bar,
          ],
        );
      },
    );
  }
}

class _SegmentedTrackPainter extends CustomPainter {
  final List<PlaybackChapter> chapters;
  final Duration total;
  final Duration progress;
  final Duration buffered;
  final Duration? currentStart;
  final Duration? currentEnd;
  final double barHeight;
  final Color baseColor;
  final Color currentColor;
  final Color bufferedColor;
  final Color progressColor;

  _SegmentedTrackPainter({
    required this.chapters,
    required this.total,
    required this.progress,
    required this.buffered,
    required this.currentStart,
    required this.currentEnd,
    required this.barHeight,
    required this.baseColor,
    required this.currentColor,
    required this.bufferedColor,
    required this.progressColor,
  });

  static const double _raise = 3;

  @override
  void paint(Canvas canvas, Size size) {
    if (total <= Duration.zero || size.width <= barHeight) return;
    final capRadius = barHeight / 2;
    double toX(double fraction) =>
        fraction.clamp(0.0, 1.0) * (size.width - barHeight) + capRadius;
    double xOf(Duration d) => toX(d.inMilliseconds / total.inMilliseconds);

    final bounds = Offset.zero & size;
    final centerY = size.height / 2;
    final track = Path()
      ..addRRect(
        RRect.fromLTRBR(
          0,
          centerY - capRadius,
          size.width,
          centerY + capRadius,
          Radius.circular(capRadius),
        ),
      );

    Rect? currentRect;
    final cs = currentStart;
    final ce = currentEnd;
    if (cs != null && ce != null && ce > cs) {
      final left = cs <= Duration.zero ? 0.0 : xOf(cs);
      final right = ce >= total ? size.width : xOf(ce);
      if (right - left >= 0.5) {
        final raised = barHeight + _raise;
        track.addRRect(
          RRect.fromLTRBR(
            left,
            centerY - raised / 2,
            right,
            centerY + raised / 2,
            Radius.circular(raised / 2),
          ),
        );
        currentRect = Rect.fromLTRB(left, 0, right, size.height);
      }
    }

    final boundaries = ChapterBoundaries.compute(
      chapters: chapters,
      total: total,
      start: 0,
      end: size.width,
      toX: toX,
    );

    canvas.saveLayer(bounds, Paint());
    canvas.clipPath(track);
    canvas.drawRect(bounds, Paint()..color = baseColor);
    if (currentRect != null) {
      canvas.drawRect(currentRect, Paint()..color = currentColor);
    }
    canvas.drawRect(
      Rect.fromLTRB(0, 0, xOf(buffered), size.height),
      Paint()..color = bufferedColor,
    );
    canvas.drawRect(
      Rect.fromLTRB(0, 0, xOf(progress), size.height),
      Paint()..color = progressColor,
    );
    final gapPaint = Paint()
      ..blendMode = BlendMode.dstOut
      ..color = Colors.black.withValues(alpha: boundaries.strength);
    final halfGap = boundaries.gap / 2;
    for (final x in boundaries.positions) {
      canvas.drawRect(
        Rect.fromLTRB(x - halfGap, 0, x + halfGap, size.height),
        gapPaint,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_SegmentedTrackPainter oldDelegate) =>
      oldDelegate.chapters != chapters ||
      oldDelegate.total != total ||
      oldDelegate.progress != progress ||
      oldDelegate.buffered != buffered ||
      oldDelegate.currentStart != currentStart ||
      oldDelegate.currentEnd != currentEnd ||
      oldDelegate.barHeight != barHeight ||
      oldDelegate.baseColor != baseColor ||
      oldDelegate.currentColor != currentColor ||
      oldDelegate.bufferedColor != bufferedColor ||
      oldDelegate.progressColor != progressColor;
}
