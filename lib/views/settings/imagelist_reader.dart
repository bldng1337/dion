import 'package:dionysos/data/settings/appsettings.dart';
import 'package:dionysos/data/settings/settings.dart';
import 'package:dionysos/utils/design_tokens.dart';
import 'package:dionysos/widgets/scaffold.dart';
import 'package:dionysos/widgets/settings/setting_bindings.dart';
import 'package:dionysos/widgets/settings/setting_dropdown.dart';
import 'package:dionysos/widgets/settings/setting_slider.dart';
import 'package:dionysos/widgets/settings/setting_title.dart';
import 'package:dionysos/widgets/settings/setting_toggle.dart';
import 'package:flutter/material.dart';

class ImageListReaderSettings extends StatelessWidget {
  const ImageListReaderSettings({super.key});

  @override
  Widget build(BuildContext context) {
    return NavScaff(
      child: ListView(
        padding: const EdgeInsets.only(bottom: DionSpacing.xxxl),
        children: [
          const ImageListDisplaySettings(),

          const ImageListAudioSettings(),

          SettingTitle(
            title: 'Controls',
            subtitle: 'Keybinds & gestures',
            children: [
              SettingBindings(
                title: 'Next Chapter',
                description: 'Inputs that advance to the next chapter',
                icon: Icons.skip_next,
                setting: settings
                    .readerSettings
                    .imagelistreader
                    .bindings
                    .nextChapter,
              ),
              SettingBindings(
                title: 'Previous Chapter',
                description: 'Inputs that go back to the previous chapter',
                icon: Icons.skip_previous,
                setting: settings
                    .readerSettings
                    .imagelistreader
                    .bindings
                    .prevChapter,
              ),
              SettingBindings(
                title: 'Toggle Bookmark',
                description: 'Inputs that toggle the chapter bookmark',
                icon: Icons.bookmark_border,
                setting: settings
                    .readerSettings
                    .imagelistreader
                    .bindings
                    .toggleBookmark,
              ),
              SettingBindings(
                title: 'Open Note',
                description: 'Inputs that open the chapter note',
                icon: Icons.sticky_note_2_outlined,
                setting:
                    settings.readerSettings.imagelistreader.bindings.openNote,
              ),
              SettingBindings(
                title: 'Jump Down',
                description: 'Inputs that scroll down or turn to the next page',
                icon: Icons.arrow_downward,
                setting:
                    settings.readerSettings.imagelistreader.bindings.jumpDown,
              ),
              SettingBindings(
                title: 'Jump Up',
                description:
                    'Inputs that scroll up or turn to the previous page',
                icon: Icons.arrow_upward,
                setting:
                    settings.readerSettings.imagelistreader.bindings.jumpUp,
              ),
              SettingBindings(
                title: 'Turn to Right Page',
                description: 'Inputs that turn to the page on the right in the left to right and right to left modes, before any chapter input',
                icon: Icons.keyboard_arrow_right,
                setting:
                    settings.readerSettings.imagelistreader.bindings.pageRight,
              ),
              SettingBindings(
                title: 'Turn to Left Page',
                description: 'Inputs that turn to the page on the left in the left to right and right to left modes, before any chapter input',
                icon: Icons.keyboard_arrow_left,
                setting:
                    settings.readerSettings.imagelistreader.bindings.pageLeft,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class ImageListDisplaySettings extends StatelessWidget {
  const ImageListDisplaySettings({super.key});

  @override
  Widget build(BuildContext context) {
    return SettingTitle(
      title: 'Display',
      subtitle: 'Image display settings',
      children: [
        SettingDropdown(
          title: 'Reader Mode',
          description: 'How images are displayed',
          setting: settings.readerSettings.imagelistreader.mode,
        ),
        SettingToggle(
          title: 'Adaptive Width',
          description: 'Auto-adjust width in portrait mode',
          setting: settings.readerSettings.imagelistreader.adaptivewidth,
        ),
        SettingSlider(
          title: 'Image Width',
          description: 'Maximum width of images (%)',
          min: 10.0,
          max: 100.0,
          step: 5.0,
          setting: settings.readerSettings.imagelistreader.width,
        ),
        SettingSlider(
          title: 'Top Margin',
          description:
              'Space above each page, or above the chapter when scrolling',
          min: 0,
          max: 200,
          step: 4,
          setting: settings.readerSettings.imagelistreader.margin.top,
        ),
        SettingSlider(
          title: 'Bottom Margin',
          description:
              'Space below each page, or below the chapter when scrolling',
          min: 0,
          max: 200,
          step: 4,
          setting: settings.readerSettings.imagelistreader.margin.bottom,
        ),
      ],
    );
  }
}

class ImageListAudioSettings extends StatelessWidget {
  const ImageListAudioSettings({super.key});

  @override
  Widget build(BuildContext context) {
    return SettingTitle(
      title: 'Audio',
      subtitle: 'Background music settings',
      children: [
        SettingToggle(
          title: 'Background Music',
          description: 'Play music while reading',
          setting: settings.readerSettings.imagelistreader.music,
        ),
        SettingSlider(
          title: 'Music Volume',
          description: 'Volume level for background music',
          min: 0.0,
          max: 200.0,
          step: 5.0,
          setting: settings.readerSettings.imagelistreader.volume,
        ).conditional(settings.readerSettings.imagelistreader.music),
      ],
    );
  }
}
