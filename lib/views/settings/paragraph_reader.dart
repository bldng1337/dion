import 'package:dionysos/data/settings/appsettings.dart';
import 'package:dionysos/data/settings/settings.dart';
import 'package:dionysos/utils/async.dart';
import 'package:dionysos/utils/design_tokens.dart';
import 'package:dionysos/widgets/dropdown/single_dropdown.dart';
import 'package:dionysos/widgets/scaffold.dart';
import 'package:dionysos/widgets/settings/setting_bindings.dart';
import 'package:dionysos/widgets/settings/setting_dropdown.dart';
import 'package:dionysos/widgets/settings/setting_font.dart';
import 'package:dionysos/widgets/settings/setting_replace_list.dart';
import 'package:dionysos/widgets/settings/setting_slider.dart';
import 'package:dionysos/widgets/settings/setting_title.dart';
import 'package:dionysos/widgets/settings/setting_toggle.dart';
import 'package:flutter/material.dart';
import 'package:flutter_tts/flutter_tts.dart';

class ParagraphReaderSettings extends StatelessWidget {
  const ParagraphReaderSettings({super.key});

  @override
  Widget build(BuildContext context) {
    return NavScaff(
      child: ListView(
        padding: const EdgeInsets.only(bottom: DionSpacing.xxxl),
        children: [
          // Top-level settings without a section
          SettingItem(
            child: SettingDropdown(
              title: 'Reader Mode',
              description: 'How the reader displays content',
              setting: settings.readerSettings.paragraphreader.mode,
            ),
          ),

          const SizedBox(height: DionSpacing.sm),

          SettingItem(
            child: SettingToggle(
              title: 'Show Title',
              description: 'Display the chapter title at the top',
              setting: settings.readerSettings.paragraphreader.title,
            ),
          ),

          // Title Settings Section
          SettingTitle(
            title: 'Title Appearance',
            subtitle: 'Customize how chapter titles are displayed',
            children: [
              SettingSlider(
                title: 'Title Size',
                description: 'Size of the chapter title text',
                min: 10,
                max: 60,
                setting:
                    settings.readerSettings.paragraphreader.titleSettings.size,
              ),
              SettingToggle(
                title: 'Thumbnail Banner',
                description: 'Show thumbnail image behind the title',
                setting: settings
                    .readerSettings
                    .paragraphreader
                    .titleSettings
                    .thumbBanner,
              ),
            ],
          ).conditional(settings.readerSettings.paragraphreader.title),

          // Text Settings Section
          const ParagraphTypographySettings(),

          // Text Replacement Section
          SettingTitle(
            title: 'Text Replacement',
            subtitle: 'Replace text in every entry. Select text in the reader to add rules per entry.',
            children: [
              SettingReplaceList(
                setting: settings.readerSettings.paragraphreader.replacements,
              ),
            ],
          ),

          // Layout Settings Section
          const ParagraphLayoutSettings(),

          // Interaction Settings Section
          SettingTitle(
            title: 'Interaction',
            subtitle: 'Reading interaction options',
            children: [
              SettingToggle(
                title: 'Selectable Text',
                description: 'Allow selecting and copying text',
                setting:
                    settings.readerSettings.paragraphreader.text.selectable,
              ),
            ],
          ),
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
                    .paragraphreader
                    .bindings
                    .nextChapter,
              ),
              SettingBindings(
                title: 'Previous Chapter',
                description: 'Inputs that go back to the previous chapter',
                icon: Icons.skip_previous,
                setting: settings
                    .readerSettings
                    .paragraphreader
                    .bindings
                    .prevChapter,
              ),
              SettingBindings(
                title: 'Toggle Bookmark',
                description: 'Inputs that toggle the chapter bookmark',
                icon: Icons.bookmark_border,
                setting: settings
                    .readerSettings
                    .paragraphreader
                    .bindings
                    .toggleBookmark,
              ),
              SettingBindings(
                title: 'Open Note',
                description: 'Inputs that open the chapter note',
                icon: Icons.sticky_note_2_outlined,
                setting:
                    settings.readerSettings.paragraphreader.bindings.openNote,
              ),
              SettingBindings(
                title: 'Jump Down',
                description: 'Inputs that scroll down or turn to the next page',
                icon: Icons.arrow_downward,
                setting:
                    settings.readerSettings.paragraphreader.bindings.jumpDown,
              ),
              SettingBindings(
                title: 'Jump Up',
                description:
                    'Inputs that scroll up or turn to the previous page',
                icon: Icons.arrow_upward,
                setting:
                    settings.readerSettings.paragraphreader.bindings.jumpUp,
              ),
              SettingBindings(
                title: 'Turn to Right Page',
                description: 'Inputs that turn to the page on the right in the left to right and right to left modes, before any chapter input',
                icon: Icons.keyboard_arrow_right,
                setting:
                    settings.readerSettings.paragraphreader.bindings.pageRight,
              ),
              SettingBindings(
                title: 'Turn to Left Page',
                description: 'Inputs that turn to the page on the left in the left to right and right to left modes, before any chapter input',
                icon: Icons.keyboard_arrow_left,
                setting:
                    settings.readerSettings.paragraphreader.bindings.pageLeft,
              ),
              SettingBindings(
                title: 'Read Aloud',
                description: 'Inputs that toggle text-to-speech playback',
                icon: Icons.record_voice_over,
                setting:
                    settings.readerSettings.paragraphreader.bindings.toggleTts,
              ),
            ],
          ),

          // Bionic Reading Section
          SettingTitle(
            title: 'Bionic Reading',
            subtitle: 'Speed reading assistance',
            children: [
              SettingToggle(
                title: 'Enable Bionic Reading',
                description: 'Highlight the first part of each word',
                setting: settings.readerSettings.paragraphreader.text.bionic,
              ),
            ],
          ),

          // Bionic Settings (conditional)
          SettingTitle(
            title: 'Bionic Settings',
            subtitle: 'Customize the bionic reading effect',
            children: [
              SettingSlider(
                title: 'Highlight Weight',
                description: 'Thickness of highlighted letters',
                min: 0.1,
                max: 1.0,
                step: 0.1,
                setting: settings
                    .readerSettings
                    .paragraphreader
                    .text
                    .bionicSettings
                    .bionicWheight,
              ),
              SettingSlider(
                title: 'Highlight Size',
                description: 'Size of highlighted letters',
                min: 10,
                max: 40,
                setting: settings
                    .readerSettings
                    .paragraphreader
                    .text
                    .bionicSettings
                    .bionicSize,
              ),
              SettingSlider(
                title: 'Letters to Highlight',
                description: 'Number of letters per word to highlight',
                min: 1,
                max: 5,
                setting: settings
                    .readerSettings
                    .paragraphreader
                    .text
                    .bionicSettings
                    .letters,
              ),
            ],
          ).conditional(settings.readerSettings.paragraphreader.text.bionic),

          const ParagraphAudioSettings(),

          const ParagraphSpeechSettings(),

          // Text Regularisation Section
          SettingTitle(
            title: 'Text Regularisation',
            subtitle: 'Clean up text before reading aloud',
            children: [
              SettingToggle(
                title: 'Enable Regularisation',
                description: 'Strip formatting-only artefacts from spoken text',
                setting: settings
                    .readerSettings
                    .paragraphreader
                    .tts
                    .regularise
                    .enabled,
              ),
              SettingToggle(
                title: 'Strip Separators',
                description: 'Remove separator lines like ---------- or *****',
                setting: settings
                    .readerSettings
                    .paragraphreader
                    .tts
                    .regularise
                    .stripSeparators,
              ).conditional(
                settings.readerSettings.paragraphreader.tts.regularise.enabled,
              ),
              SettingToggle(
                title: 'Collapse Blank Lines',
                description: 'Reduce runs of blank lines to a single gap',
                setting: settings
                    .readerSettings
                    .paragraphreader
                    .tts
                    .regularise
                    .collapseBlankLines,
              ).conditional(
                settings.readerSettings.paragraphreader.tts.regularise.enabled,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class ParagraphTypographySettings extends StatelessWidget {
  const ParagraphTypographySettings({super.key});

  @override
  Widget build(BuildContext context) {
    return SettingTitle(
      title: 'Typography',
      subtitle: 'Font and text formatting options',
      children: [
        SettingFont(
          title: 'Font',
          description: 'The font used for reading',
          setting: settings.readerSettings.paragraphreader.font,
        ),
        SettingSlider(
          title: 'Text Size',
          description: 'Size of the body text',
          min: 10,
          max: 30,
          setting: settings.readerSettings.paragraphreader.text.size,
        ),
        SettingSlider(
          title: 'Text Weight',
          description: 'Thickness of the text',
          min: 0.1,
          max: 1.0,
          step: 0.1,
          setting: settings.readerSettings.paragraphreader.text.weight,
        ),
      ],
    );
  }
}

class ParagraphLayoutSettings extends StatelessWidget {
  const ParagraphLayoutSettings({super.key});

  @override
  Widget build(BuildContext context) {
    return SettingTitle(
      title: 'Layout',
      subtitle: 'Spacing and width settings',
      children: [
        SettingToggle(
          title: 'Adaptive Width',
          description: 'Auto-adjust line width in portrait mode',
          setting: settings.readerSettings.paragraphreader.text.adaptivewidth,
        ),
        SettingSlider(
          title: 'Line Width',
          description: 'Maximum width of text lines (%)',
          min: 10.0,
          max: 100.0,
          step: 5.0,
          setting: settings.readerSettings.paragraphreader.text.linewidth,
        ),
        SettingSlider(
          title: 'Top Margin',
          description:
              'Space above each page, or above the chapter when scrolling',
          min: 0,
          max: 200,
          step: 4,
          setting: settings.readerSettings.paragraphreader.margin.top,
        ),
        SettingSlider(
          title: 'Bottom Margin',
          description:
              'Space below each page, or below the chapter when scrolling',
          min: 0,
          max: 200,
          step: 4,
          setting: settings.readerSettings.paragraphreader.margin.bottom,
        ),
        SettingSlider(
          title: 'Line Spacing',
          description: 'Space between lines of text',
          min: 1.0,
          max: 10.0,
          step: 0.5,
          setting: settings.readerSettings.paragraphreader.text.linespacing,
        ),
        SettingSlider(
          title: 'Paragraph Spacing',
          description: 'Space between paragraphs',
          min: 1.0,
          max: 10.0,
          step: 0.5,
          setting:
              settings.readerSettings.paragraphreader.text.paragraphspacing,
        ),
      ],
    );
  }
}

class ParagraphAudioSettings extends StatelessWidget {
  const ParagraphAudioSettings({super.key});

  @override
  Widget build(BuildContext context) {
    return SettingTitle(
      title: 'Audio',
      subtitle: 'Background narration audio provided by the source',
      children: [
        SettingToggle(
          title: 'Background Audio',
          description: 'Play the chapter audio while reading',
          setting: settings.readerSettings.paragraphreader.music,
        ),
        SettingSlider(
          title: 'Audio Volume',
          description: 'Volume level for background audio',
          min: 0.0,
          max: 200.0,
          step: 5.0,
          setting: settings.readerSettings.paragraphreader.volume,
        ).conditional(settings.readerSettings.paragraphreader.music),
      ],
    );
  }
}

class ParagraphSpeechSettings extends StatelessWidget {
  const ParagraphSpeechSettings({super.key});

  @override
  Widget build(BuildContext context) {
    return SettingTitle(
      title: 'Text to Speech',
      subtitle: 'Voice playback preferences',
      children: [
        _TtsLanguageSetting(
          setting: settings.readerSettings.paragraphreader.tts.language,
        ),
        SettingSlider(
          title: 'Speech Rate',
          description: 'How fast the voice speaks',
          min: 0.1,
          max: 1.0,
          step: 0.05,
          setting: settings.readerSettings.paragraphreader.tts.rate,
        ),
        SettingSlider(
          title: 'Pitch',
          description: 'Voice tone and height',
          min: 0.5,
          max: 2.0,
          step: 0.1,
          setting: settings.readerSettings.paragraphreader.tts.pitch,
        ),
        SettingSlider(
          title: 'Volume',
          description: 'Voice volume level',
          min: 0.0,
          max: 2.0,
          step: 0.05,
          setting: settings.readerSettings.paragraphreader.tts.volume,
        ),
      ],
    );
  }
}

class _TtsLanguageSetting extends StatefulWidget {
  final Setting<String, dynamic> setting;

  const _TtsLanguageSetting({required this.setting});

  @override
  State<_TtsLanguageSetting> createState() => _TtsLanguageSettingState();
}

class _TtsLanguageSettingState extends State<_TtsLanguageSetting> {
  final FlutterTts _tts = FlutterTts();
  late final Future<List<String>> _languagesFuture = _loadLanguages();

  Future<List<String>> _loadLanguages() async {
    final result = await _tts.getLanguages;
    final list = (result as Iterable).map((e) => e.toString()).toSet().toList()
      ..sort();
    return list;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.setting,
      builder: (context, child) {
        return LoadingBuilder<List<String>>(
          future: _languagesFuture,
          loading: (context) => Text(
            'Loading...',
            style: DionTypography.bodySmall(context.textTertiary),
          ),
          error: (context, _, _) => Text(
            'Unable to load languages',
            style: DionTypography.bodySmall(context.textTertiary),
          ),
          builder: (context, langs) {
            final current = widget.setting.value;
            final items = <DionDropdownItem<String>>[];
            if (!langs.contains(current)) {
              items.add(DionDropdownItem(label: current, value: current));
            }
            items.addAll(
              langs.map((lang) => DionDropdownItem(label: lang, value: lang)),
            );

            return Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: DionSpacing.lg,
                vertical: DionSpacing.md,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Language',
                          style: DionTypography.titleSmall(context.textPrimary),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Select the voice language',
                          style: DionTypography.bodySmall(context.textTertiary),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: DionSpacing.md),
                  DionDropdown<String>(
                    items: items,
                    value: current,
                    onChanged: (value) {
                      if (value == null) return;
                      widget.setting.value = value;
                    },
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}
