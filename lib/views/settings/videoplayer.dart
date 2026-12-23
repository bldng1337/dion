import 'package:dionysos/data/settings/appsettings.dart';
import 'package:dionysos/utils/design_tokens.dart';
import 'package:dionysos/widgets/scaffold.dart';
import 'package:dionysos/widgets/settings/setting_bindings.dart';
import 'package:dionysos/widgets/settings/setting_slider.dart';
import 'package:dionysos/widgets/settings/setting_title.dart';
import 'package:dionysos/widgets/settings/setting_toggle.dart';
import 'package:flutter/material.dart';

class VideoPlayerSettings extends StatelessWidget {
  const VideoPlayerSettings({super.key});

  @override
  Widget build(BuildContext context) {
    final chapters = settings.videoSettings.chapters;
    return NavScaff(
      child: ListView(
        padding: const EdgeInsets.only(bottom: DionSpacing.xxxl),
        children: [
          SettingTitle(
            title: 'Playback',
            subtitle: 'Video playback settings',
            children: [
              SettingSlider(
                title: 'Volume',
                description: 'Master volume level',
                min: 1.0,
                max: 200.0,
                step: 5.0,
                setting: settings.videoSettings.volume,
              ),
              SettingSlider(
                title: 'Playback Speed',
                description: 'Video playback speed multiplier',
                min: 0.5,
                max: 4.0,
                step: 0.25,
                setting: settings.videoSettings.speed,
              ),
              SettingToggle(
                title: 'Allow insecure HTTPS',
                description:
                    'Play and download streams from servers with an invalid or expired '
                    'HTTPS certificate. This is not recommended for security reasons.',
                icon: Icons.lock_open,
                setting: settings.network.allowInsecureHttps,
              ),
            ],
          ),

          SettingTitle(
            title: 'Chapters',
            subtitle: 'Automatically skip chapters of the chosen types',
            children: [
              SettingToggle(
                title: 'Skip Intros',
                description: 'Automatically skip opening chapters',
                icon: Icons.skip_next,
                setting: chapters.intro,
              ),
              SettingToggle(
                title: 'Skip Outros',
                description: 'Automatically skip ending/credits chapters',
                icon: Icons.skip_next,
                setting: chapters.outro,
              ),
              SettingToggle(
                title: 'Skip Recaps',
                description: 'Automatically skip recap chapters',
                icon: Icons.skip_next,
                setting: chapters.recap,
              ),
              SettingToggle(
                title: 'Skip Filler',
                description: 'Automatically skip filler chapters',
                icon: Icons.skip_next,
                setting: chapters.filler,
              ),
              SettingToggle(
                title: 'Skip Previews',
                description: 'Automatically skip preview chapters',
                icon: Icons.skip_next,
                setting: chapters.preview,
              ),
            ],
          ),

          SettingTitle(
            title: 'Controls',
            subtitle: 'Keybinds & gestures',
            children: [
              SettingBindings(
                title: 'Play / Pause',
                description: 'Inputs that toggle playback',
                icon: Icons.play_arrow,
                setting: settings.videoSettings.bindings.playPause,
              ),
              SettingBindings(
                title: 'Seek Forward',
                description: 'Inputs that skip forward 5 seconds',
                icon: Icons.fast_forward,
                setting: settings.videoSettings.bindings.seekForward,
              ),
              SettingBindings(
                title: 'Seek Backward',
                description: 'Inputs that skip back 5 seconds',
                icon: Icons.fast_rewind,
                setting: settings.videoSettings.bindings.seekBackward,
              ),
              SettingBindings(
                title: 'Volume Up',
                description: 'Inputs that raise the volume',
                icon: Icons.volume_up,
                setting: settings.videoSettings.bindings.volumeUp,
              ),
              SettingBindings(
                title: 'Volume Down',
                description: 'Inputs that lower the volume',
                icon: Icons.volume_down,
                setting: settings.videoSettings.bindings.volumeDown,
              ),
              SettingBindings(
                title: 'Toggle Fullscreen',
                description: 'Inputs that enter or leave fullscreen',
                icon: Icons.fullscreen,
                setting: settings.videoSettings.bindings.toggleFullscreen,
              ),
              SettingBindings(
                title: 'Next Chapter',
                description: 'Inputs that advance to the next chapter',
                icon: Icons.skip_next,
                setting: settings.videoSettings.bindings.nextChapter,
              ),
              SettingBindings(
                title: 'Previous Chapter',
                description: 'Inputs that go back to the previous chapter',
                icon: Icons.skip_previous,
                setting: settings.videoSettings.bindings.prevChapter,
              ),
              SettingBindings(
                title: 'Toggle Bookmark',
                description: 'Inputs that toggle the chapter bookmark',
                icon: Icons.bookmark_border,
                setting: settings.videoSettings.bindings.toggleBookmark,
              ),
              SettingBindings(
                title: 'Open Note',
                description: 'Inputs that open the chapter note',
                icon: Icons.sticky_note_2_outlined,
                setting: settings.videoSettings.bindings.openNote,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
