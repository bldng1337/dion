import 'package:dionysos/utils/design_tokens.dart';
import 'package:dionysos/widgets/buttons/iconbutton.dart';
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';

class SoundIndicator extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  const SoundIndicator({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) => DionIconbutton(
    tooltip: tooltip,
    icon: Icon(icon, color: DionColors.primary),
    onPressed: onPressed,
  );
}

class MusicIndicator extends StatelessWidget {
  final Player player;
  final VoidCallback onPressed;

  const MusicIndicator({
    super.key,
    required this.player,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) => StreamBuilder<bool>(
    stream: player.stream.playing,
    initialData: player.state.playing,
    builder: (context, snapshot) => snapshot.data ?? false
        ? SoundIndicator(
            icon: Icons.music_note,
            tooltip: 'Background music is playing',
            onPressed: onPressed,
          )
        : const SizedBox.shrink(),
  );
}
