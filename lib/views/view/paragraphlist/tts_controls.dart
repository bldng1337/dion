import 'package:dionysos/utils/design_tokens.dart';
import 'package:dionysos/views/view/paragraphlist/tts_controller.dart';
import 'package:dionysos/widgets/buttons/iconbutton.dart';
import 'package:flutter/material.dart';

String _progressLabel(TtsController tts) => tts.segmentCount == 0
    ? ''
    : 'Paragraph ${tts.segmentIndex + 1} of ${tts.segmentCount}';

class TtsTransport extends StatelessWidget {
  final TtsController tts;

  final VoidCallback onToggle;
  final VoidCallback onInteraction;

  const TtsTransport({
    super.key,
    required this.tts,
    required this.onToggle,
    required this.onInteraction,
  });

  @override
  Widget build(BuildContext context) {
    final playing = tts.state == TtsState.playing;
    final loading = tts.isLoadingNextChapter;
    final canSkip = tts.state != TtsState.stopped && !loading;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        DionIconbutton(
          tooltip: 'Previous paragraph',
          icon: const Icon(Icons.skip_previous, size: 22),
          onPressed: canSkip
              ? () {
                  tts.skipToPreviousParagraph();
                  onInteraction();
                }
              : null,
        ),
        DionIconbutton(
          tooltip: playing ? 'Pause reading aloud' : 'Read aloud',
          icon: loading
              ? const SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: DionColors.primary,
                  ),
                )
              : Icon(playing ? Icons.pause : Icons.play_arrow, size: 28),
          onPressed: loading ? null : onToggle,
        ),
        DionIconbutton(
          tooltip: 'Next paragraph',
          icon: const Icon(Icons.skip_next, size: 22),
          onPressed: canSkip
              ? () {
                  tts.skipToNextParagraph();
                  onInteraction();
                }
              : null,
        ),
      ],
    );
  }
}

class TtsDockBar extends StatelessWidget {
  final TtsController tts;
  final VoidCallback onToggle;
  final VoidCallback onInteraction;

  const TtsDockBar({
    super.key,
    required this.tts,
    required this.onToggle,
    required this.onInteraction,
  });

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: tts,
      builder: (context, _) => DecoratedBox(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: context.borderColor)),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            DionSpacing.lg,
            DionSpacing.xs,
            DionSpacing.sm,
            DionSpacing.xs,
          ),
          child: Row(
            children: [
              const Icon(
                Icons.record_voice_over,
                size: 20,
                color: DionColors.primary,
              ),
              const SizedBox(width: DionSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      tts.isLoadingNextChapter
                          ? 'Loading next chapter…'
                          : tts.state == TtsState.paused
                          ? 'Paused'
                          : 'Reading aloud',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: DionTypography.titleSmall(context.textPrimary),
                    ),
                    Text(
                      _progressLabel(tts),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: DionTypography.bodySmall(context.textSecondary),
                    ),
                  ],
                ),
              ),
              TtsTransport(
                tts: tts,
                onToggle: onToggle,
                onInteraction: onInteraction,
              ),
              DionIconbutton(
                tooltip: 'Stop reading aloud',
                icon: const Icon(Icons.close, size: 22),
                onPressed: () {
                  tts.stop();
                  onInteraction();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Read aloud controls on the sound page of the reader panel.
class TtsPanelControls extends StatelessWidget {
  final TtsController tts;
  final VoidCallback onToggle;
  final VoidCallback onInteraction;

  const TtsPanelControls({
    super.key,
    required this.tts,
    required this.onToggle,
    required this.onInteraction,
  });

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: tts,
      builder: (context, _) => Padding(
        padding: const EdgeInsets.fromLTRB(
          DionSpacing.lg,
          DionSpacing.lg,
          DionSpacing.lg,
          0,
        ),
        child: Row(
          children: [
            const Icon(Icons.record_voice_over, color: DionColors.primary),
            const SizedBox(width: DionSpacing.md),
            Expanded(
              child: Text(
                'Read aloud',
                style: DionTypography.titleSmall(context.textPrimary),
              ),
            ),
            TtsTransport(
              tts: tts,
              onToggle: onToggle,
              onInteraction: onInteraction,
            ),
          ],
        ),
      ),
    );
  }
}
