import 'dart:math' as math;

import 'package:awesome_extensions/awesome_extensions.dart';
import 'package:dionysos/service/extension.dart' show ChapterKind;
import 'package:dionysos/utils/design_tokens.dart';
import 'package:dionysos/views/view/chapters/chapter_controller.dart';
import 'package:dionysos/views/view/chapters/chapter_track.dart';
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';

class SeekbarGeometry {
  final EdgeInsets seekBarMargin;
  final double seekBarHeight;
  final EdgeInsets buttonBarMargin;
  final double buttonBarHeight;
  final double thumbSize;

  const SeekbarGeometry({
    required this.seekBarMargin,
    required this.seekBarHeight,
    required this.buttonBarMargin,
    required this.buttonBarHeight,
    required this.thumbSize,
  });
}

class ChapterSeekbarOverlay extends StatelessWidget {
  final ChapterController controller;
  final SeekbarGeometry geometry;
  final Widget? trailing;

  const ChapterSeekbarOverlay({
    super.key,
    required this.controller,
    required this.geometry,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Stack(
        fit: StackFit.expand,
        clipBehavior: Clip.none,
        children: [
          // The row overlaps the seek bar's touch container; without
          // IgnorePointer this layer would steal taps meant for the seek bar.
          IgnorePointer(
            child: ListenableBuilder(
              listenable: controller,
              builder: (context, _) {
                final chapter = controller.currentChapter;
                return Stack(
                  fit: StackFit.expand,
                  clipBehavior: Clip.none,
                  children: [
                    if (controller.hasChapters)
                      StreamBuilder<Duration>(
                        stream: controller.player.stream.position,
                        initialData: controller.player.state.position,
                        builder: (context, snapshot) {
                          final duration = controller.player.state.duration;
                          return CustomPaint(
                            painter: _ChapterMarkerPainter(
                              chapters: controller.chapters,
                              duration: duration,
                              position: snapshot.data ?? Duration.zero,
                              currentStart: chapter?.start,
                              currentEnd: chapter == null
                                  ? null
                                  : controller.endOf(chapter),
                              geometry: geometry,
                            ),
                          );
                        },
                      ),
                    Positioned(
                      left: 0,
                      bottom: 0,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _PositionDurationLabel(player: controller.player),
                          if (chapter != null)
                            _OverlayText(
                              chapter.title,
                              fontSize: 11,
                            ).paddingOnly(top: 2),
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
          if (trailing != null)
            Align(alignment: Alignment.centerRight, child: trailing),
        ],
      ),
    );
  }
}

class _PositionDurationLabel extends StatelessWidget {
  final Player player;

  const _PositionDurationLabel({required this.player});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<Duration>(
      stream: player.stream.position,
      builder: (context, positionSnapshot) {
        return StreamBuilder<Duration>(
          stream: player.stream.duration,
          builder: (context, durationSnapshot) {
            final position = positionSnapshot.data ?? player.state.position;
            final duration = durationSnapshot.data ?? player.state.duration;
            return _OverlayText(
              '${_formatClock(position)} / ${_formatClock(duration)}',
            );
          },
        );
      },
    );
  }
}

class _OverlayText extends StatelessWidget {
  final String text;
  final double fontSize;

  const _OverlayText(this.text, {this.fontSize = 12});

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: Colors.white,
        fontSize: fontSize,
        shadows: const [Shadow(blurRadius: 4, color: Colors.black54)],
      ),
    );
  }
}

String _formatClock(Duration duration) {
  final hours = duration.inHours;
  final minutes = duration.inMinutes.remainder(60).toString().padLeft(2, '0');
  final seconds = duration.inSeconds.remainder(60).toString().padLeft(2, '0');
  return hours > 0 ? '$hours:$minutes:$seconds' : '$minutes:$seconds';
}

/// Cuts the chapter gaps into media_kit's seek bar and brightens what is left
/// of the current chapter. Everything stays within the bar's height; the
/// overlay paints above the thumb, so the thumb's area is left untouched.
class _ChapterMarkerPainter extends CustomPainter {
  final List<PlaybackChapter> chapters;
  final Duration duration;
  final Duration position;
  final Duration? currentStart;
  final Duration? currentEnd;
  final SeekbarGeometry geometry;

  _ChapterMarkerPainter({
    required this.chapters,
    required this.duration,
    required this.position,
    required this.currentStart,
    required this.currentEnd,
    required this.geometry,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (duration <= Duration.zero) return;
    final g = geometry;
    // The overlay widget spans the button bar row; the seek bar sits above
    // it, inset by the difference of the two margins.
    final leftInset = g.seekBarMargin.left - g.buttonBarMargin.left;
    final rightInset = g.seekBarMargin.right - g.buttonBarMargin.right;
    if (leftInset < 0 ||
        rightInset < 0 ||
        leftInset + rightInset >= size.width) {
      return;
    }
    final barWidth = size.width - leftInset - rightInset;
    final barLeft = leftInset;
    final barRight = leftInset + barWidth;
    double toX(double fraction) =>
        barLeft + fraction.clamp(0.0, 1.0) * barWidth;
    double xOf(Duration d) => toX(d.inMilliseconds / duration.inMilliseconds);
    // Vertical positions measured upward from the controls' bottom edge,
    // then converted into the overlay widget's top-down coordinates.
    final markerTopFromBottom = g.buttonBarMargin.bottom + g.buttonBarHeight;
    final barCenterY =
        markerTopFromBottom - g.seekBarMargin.bottom - g.seekBarHeight / 2;
    final barTop = barCenterY - g.seekBarHeight / 2;
    final barBottom = barCenterY + g.seekBarHeight / 2;

    // media_kit positions its thumb with this (slightly off-center) formula.
    final fraction = (position.inMilliseconds / duration.inMilliseconds).clamp(
      0.0,
      1.0,
    );
    final thumbLeft = barLeft + (barWidth - g.thumbSize / 2) * fraction;
    final thumbRight = thumbLeft + g.thumbSize;

    final cs = currentStart;
    final ce = currentEnd;
    if (cs != null && ce != null && ce > cs) {
      final left = math.max(xOf(cs), thumbRight);
      final right = math.min(xOf(ce), barRight);
      if (right > left) {
        canvas.drawRect(
          Rect.fromLTRB(left, barTop, right, barBottom),
          Paint()..color = Colors.white.withValues(alpha: 0.28),
        );
      }
    }

    final boundaries = ChapterBoundaries.compute(
      chapters: chapters,
      total: duration,
      start: barLeft,
      end: barRight,
      toX: toX,
    );
    final halfGap = boundaries.gap / 2;
    final gapPaint = Paint()
      ..color = Colors.black.withValues(alpha: 0.55 * boundaries.strength);
    for (final x in boundaries.positions) {
      if (x + halfGap > thumbLeft && x - halfGap < thumbRight) continue;
      canvas.drawRect(
        Rect.fromLTRB(x - halfGap, barTop, x + halfGap, barBottom),
        gapPaint,
      );
    }
  }

  @override
  bool shouldRepaint(_ChapterMarkerPainter oldDelegate) =>
      oldDelegate.chapters != chapters ||
      oldDelegate.duration != duration ||
      oldDelegate.position != position ||
      oldDelegate.currentStart != currentStart ||
      oldDelegate.currentEnd != currentEnd ||
      oldDelegate.geometry != geometry;
}

class ChapterSkipButton extends StatefulWidget {
  final ChapterController controller;
  final Color? color;

  const ChapterSkipButton({super.key, required this.controller, this.color});

  @override
  State<ChapterSkipButton> createState() => _ChapterSkipButtonState();
}

class _ChapterSkipButtonState extends State<ChapterSkipButton> {
  ChapterKind? _shownKind;

  ChapterController get controller => widget.controller;
  Color? get color => widget.color;

  static const _kindLabels = {
    ChapterKind.intro: 'Intro',
    ChapterKind.outro: 'Outro',
    ChapterKind.recap: 'Recap',
    ChapterKind.filler: 'Filler',
    ChapterKind.preview: 'Preview',
  };

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final current = controller.currentChapter?.kind;
        final visible = controller.canSkipCurrent && current != null;
        if (visible) _shownKind = current;
        final kind = _shownKind;
        return AnimatedOpacity(
          opacity: visible ? 1 : 0,
          duration: DionDuration.normal,
          curve: Curves.easeInOut,
          child: IgnorePointer(
            ignoring: !visible,
            child: Material(
              color: color ?? Colors.black.withValues(alpha: 0.6),
              borderRadius: const BorderRadius.all(
                Radius.circular(DionRadius.sm),
              ),
              child: InkWell(
                borderRadius: const BorderRadius.all(
                  Radius.circular(DionRadius.sm),
                ),
                onTap: controller.skipCurrent,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: DionSpacing.md,
                    vertical: DionSpacing.sm,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Skip ${_kindLabels[kind]}',
                        style: const TextStyle(color: Colors.white),
                      ),
                      4.widthBox,
                      const Icon(
                        Icons.skip_next,
                        size: 18,
                        color: Colors.white,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
