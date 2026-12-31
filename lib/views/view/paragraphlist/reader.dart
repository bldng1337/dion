import 'dart:math';

import 'package:awesome_extensions/awesome_extensions.dart' hide NavigatorExt;
import 'package:dionysos/data/entry/entry_detailed.dart';
import 'package:dionysos/data/entry/entry_saved.dart';
import 'package:dionysos/data/settings/appsettings.dart';
import 'package:dionysos/data/source.dart';
import 'package:dionysos/data/text_replacement.dart';
import 'package:dionysos/service/extension.dart'
    hide
        Alignment,
        ButtonType,
        ContainerType,
        CrossAxisAlignment,
        EdgeInsets,
        MainAxisAlignment,
        MainAxisSize,
        StackFit,
        TextStyle,
        WrapAlignment;
import 'package:dionysos/service/network.dart';
import 'package:dionysos/utils/async.dart';
import 'package:dionysos/utils/design_tokens.dart';
import 'package:dionysos/utils/log.dart';
import 'package:dionysos/views/customui.dart';
import 'package:dionysos/views/dialog/edit_entry.dart';
import 'package:dionysos/views/dialog/text_replacement.dart';
import 'package:dionysos/views/view/paragraphlist/infinite_reader.dart';
import 'package:dionysos/views/view/paragraphlist/simple_reader.dart';
import 'package:dionysos/views/view/paragraphlist/tts_controller.dart';
import 'package:dionysos/views/view/reader/paged_reader.dart';
import 'package:dionysos/views/view/session.dart';
import 'package:dionysos/views/view/view.dart';
import 'package:dionysos/views/view/wrapper.dart';
import 'package:dionysos/widgets/buttons/iconbutton.dart';
import 'package:dionysos/widgets/context_menu.dart';
import 'package:dionysos/widgets/image.dart';
import 'package:dionysos/widgets/progress.dart';
import 'package:dionysos/widgets/scaffold.dart';
import 'package:dionysos/widgets/selection.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dispose_scope/flutter_dispose_scope.dart';
import 'package:inline_result/inline_result.dart';
import 'package:rdion_runtime/rdion_runtime.dart' as runtime;

final psettings = settings.readerSettings.paragraphreader;

TextStyle? _applyRuntimeStyle(TextStyle? base, runtime.TextStyle? style) {
  if (style == null) return base;
  final decorations = <TextDecoration>[
    if (style.underline == true || style.link != null) TextDecoration.underline,
    if (style.strikethrough == true) TextDecoration.lineThrough,
  ];
  return (base ?? const TextStyle()).copyWith(
    fontWeight: style.bold == true ? FontWeight.bold : null,
    fontStyle: style.italic == true ? FontStyle.italic : null,
    decoration: decorations.isEmpty
        ? null
        : TextDecoration.combine(decorations),
    fontSize: style.fontSize?.toDouble(),
    fontFamily: style.code == true ? 'monospace' : null,
    color: style.link != null ? Colors.blue : null,
  );
}

class ParagraphListReader extends StatefulWidget {
  const ParagraphListReader({super.key});

  @override
  State<ParagraphListReader> createState() => _ParagraphListReaderState();
}

class _ParagraphListReaderState extends State<ParagraphListReader>
    with StateDisposeScopeMixin {
  late final TtsController tts;
  final _landing = ReaderLanding();
  SourceSupplier? _supplier;

  @override
  void initState() {
    super.initState();
    tts = TtsController()..disposedBy(scope);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final supplier = SourceSuplierData.of(context)!.supplier;
    if (_supplier != supplier) {
      _supplier = supplier;
      tts.onLoadNextChapter = () async {
        final supplier = _supplier;
        if (supplier == null) return null;
        final ep = supplier.episode;
        if (!ep.hasnext) return null;
        await ep.goNext(supplier);
        // Load the source for the now-current episode.
        final result = await supplier.sourceFuture;
        final sourcePath = result.getOrThrow;
        final source = sourcePath.source as Source_Paragraphlist;
        return (
          paragraphs: source.paragraphs,
          hasNext: supplier.episode.hasnext,
          media: ttsMediaInfoFor(supplier.episode),
          chapter: supplier.episode,
        );
      };
    }
  }

  @override
  Widget build(BuildContext context) {
    return TtsStateData(
      controller: tts,
      child: ListenableBuilder(
        listenable: psettings.font,
        builder: (context, child) => LoadingBuilder(
          future: psettings.font.value.toTextStyle(),
          loading: (context) =>
              const NavScaff(child: Center(child: DionProgressBar())),
          builder: (context, value) => ListenableBuilder(
            listenable: psettings.mode,
            builder: (context, child) => switch (psettings.mode.value) {
              ReaderMode.infinite => InfiniteParagraphListReader(
                supplier: SourceSuplierData.of(context)!.supplier,
              ),
              final mode => SourceWrapper(
                builder: (context, source) => SimpleParagraphlistReader(
                  key: ValueKey((source.episode, mode)),
                  source: source,
                  supplier: SourceSuplierData.of(context)!.supplier,
                  mode: mode,
                  landing: _landing,
                ),
                source: SourceSuplierData.of(context)!.supplier,
              ),
            },
          ),
        ),
      ),
    );
  }
}

TtsMediaInfo ttsMediaInfoFor(EpisodePath ep) {
  final cover = ep.cover ?? ep.entry.cover;
  return TtsMediaInfo(
    title: ep.name,
    album: ep.entry.title,
    artist: ep.entry.author?.isNotEmpty == true ? ep.entry.author!.first : null,
    artUri: cover != null ? Uri.tryParse(resolveProxyUrl(cover.url)) : null,
    artHeaders: cover?.header,
  );
}

double readerSidePadding(BuildContext context) {
  final size = MediaQuery.sizeOf(context);
  if (psettings.text.adaptivewidth.value && size.width < size.height) return 0;
  return size.width * (1 - psettings.text.linewidth.value / 100) / 2;
}

class ReaderWrapScreen extends StatelessWidget {
  final Widget child;
  const ReaderWrapScreen(this.child, {super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        psettings.text.linewidth,
        psettings.text.adaptivewidth,
      ]),
      builder: (context, child) => Padding(
        padding: EdgeInsets.symmetric(horizontal: readerSidePadding(context)),
        child: child,
      ),
      child: child,
    );
  }
}

class ReaderSelectable extends StatelessWidget {
  final Widget child;
  final List<ContextMenuItem> Function(String selectedText)?
  selectionContextItems;
  const ReaderSelectable({
    super.key,
    required this.child,
    this.selectionContextItems,
  });

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: psettings.text.selectable,
      builder: (context, child) {
        if (psettings.text.selectable.value) {
          return Selection(
            selectionContextItems: selectionContextItems,
            child: child!,
          );
        }
        return child!;
      },
      child: child,
    );
  }
}

class ReaderImageViewer extends StatelessWidget {
  final EntryDetailed? entry;
  final Widget child;
  const ReaderImageViewer({
    super.key,
    required this.entry,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final saved = _savedEntry(entry);
    return CustomUIImageViewer(
      actions: saved == null
          ? null
          : (context, image) => _imageActions(context, saved, image),
      child: child,
    );
  }
}

class ReaderRenderParagraph extends StatelessWidget {
  final Paragraph text;
  final Extension? extension;

  final EntryDetailed? entry;
  const ReaderRenderParagraph(
    this.text,
    this.extension, {
    super.key,
    this.entry,
  });

  @override
  Widget build(BuildContext context) =>
      ReaderImageViewer(entry: entry, child: _build(context));

  Widget _build(BuildContext context) {
    return ListenableBuilder(
      listenable: psettings.text.paragraphspacing,
      builder: (context, child) =>
          child!.paddingOnly(bottom: psettings.text.paragraphspacing.value * 5),
      child: ListenableBuilder(
        listenable: Listenable.merge([
          psettings.text.linespacing,
          psettings.text.size,
          psettings.text.weight,
          psettings.text.bionic,
          psettings.replacements,
          _savedEntry(entry)?.savedSettings.replacements,
        ]),
        builder: (context, child) => makeParagraph(context, replaced(text)),
      ),
    );
  }

  Paragraph replaced(Paragraph paragraph) {
    final rules = effectiveReplacements(entry);
    if (rules.isEmpty) return paragraph;
    return switch (paragraph) {
      final Paragraph_Text text => text.copyWith(
        content: applyTextReplacements(text.content, rules),
      ),
      final Paragraph_Mixed mixed => mixed.copyWith(
        content: [
          for (final content in mixed.content)
            if (content is MixedContent_Text)
              content.copyWith(
                content: applyTextReplacements(content.content, rules),
              )
            else
              content,
        ],
      ),
      _ => paragraph,
    };
  }

  Widget makeParagraph(BuildContext context, Paragraph text) {
    switch (text) {
      case final Paragraph_Mixed mixed:
        return Text.rich(
          TextSpan(
            children: mixed.content
                .map(
                  (e) => wrapMixedContent(
                    context,
                    e,
                    extension,
                    const TextStyle(),
                    entry: entry,
                  ),
                )
                .toList(growable: false),
          ),
        );
      case final Paragraph_Text text:
        if (psettings.text.bionic.value) {
          return ListenableBuilder(
            listenable: Listenable.merge([
              psettings.text.bionicSettings.bionicWheight,
              psettings.text.bionicSettings.bionicSize,
              psettings.text.bionicSettings.letters,
              psettings.font,
            ]),
            builder: (context, child) {
              return LoadingBuilder(
                future: psettings.font.value.toTextStyle(),
                builder: (context, style) => Text.rich(
                  getBionicText(
                    content: text.content,
                    basicStyle: _applyRuntimeStyle(
                      (context.bodyLarge ?? style)
                          .merge(style)
                          .copyWith(
                            height: psettings.text.linespacing.value,
                            fontSize: psettings.text.size.value.toDouble(),
                            fontWeight: FontWeight.lerp(
                              FontWeight.w100,
                              FontWeight.w900,
                              psettings.text.weight.value,
                            ),
                          ),
                      text.style,
                    ),
                    letters: psettings.text.bionicSettings.letters.value,
                    markStyle: _applyRuntimeStyle(
                      (context.bodyLarge ?? style)
                          .merge(style)
                          .copyWith(
                            height: psettings.text.linespacing.value,
                            fontSize: psettings
                                .text
                                .bionicSettings
                                .bionicSize
                                .value
                                .toDouble(),
                            fontWeight: FontWeight.lerp(
                              FontWeight.w100,
                              FontWeight.w900,
                              psettings.text.bionicSettings.bionicWheight.value,
                            ),
                          ),
                      text.style,
                    ),
                  ),
                ),
                error: (context, _, _) => Text.rich(
                  getBionicText(
                    content: text.content,
                    basicStyle: _applyRuntimeStyle(
                      context.bodyLarge?.copyWith(
                        height: psettings.text.linespacing.value,
                        fontSize: psettings.text.size.value.toDouble(),
                        fontWeight: FontWeight.lerp(
                          FontWeight.w100,
                          FontWeight.w900,
                          psettings.text.weight.value,
                        ),
                      ),
                      text.style,
                    ),
                    letters: psettings.text.bionicSettings.letters.value,
                    markStyle: _applyRuntimeStyle(
                      context.bodyLarge?.copyWith(
                        height: psettings.text.linespacing.value,
                        fontSize: psettings.text.bionicSettings.bionicSize.value
                            .toDouble(),
                        fontWeight: FontWeight.lerp(
                          FontWeight.w100,
                          FontWeight.w900,
                          psettings.text.bionicSettings.bionicWheight.value,
                        ),
                      ),
                      text.style,
                    ),
                  ),
                ),
                loading: (context) => Text.rich(
                  getBionicText(
                    content: text.content,
                    basicStyle: _applyRuntimeStyle(
                      context.bodyLarge?.copyWith(
                        height: psettings.text.linespacing.value,
                        fontSize: psettings.text.size.value.toDouble(),
                        fontWeight: FontWeight.lerp(
                          FontWeight.w100,
                          FontWeight.w900,
                          psettings.text.weight.value,
                        ),
                      ),
                      text.style,
                    ),
                    letters: psettings.text.bionicSettings.letters.value,
                    markStyle: _applyRuntimeStyle(
                      context.bodyLarge?.copyWith(
                        height: psettings.text.linespacing.value,
                        fontSize: psettings.text.bionicSettings.bionicSize.value
                            .toDouble(),
                        fontWeight: FontWeight.lerp(
                          FontWeight.w100,
                          FontWeight.w900,
                          psettings.text.bionicSettings.bionicWheight.value,
                        ),
                      ),
                      text.style,
                    ),
                  ),
                ),
              );
            },
          );
        }
        return ListenableBuilder(
          listenable: psettings.font,
          builder: (context, child) {
            return Text(
              text.content,
              style: _applyRuntimeStyle(
                (context.bodyLarge ?? const TextStyle())
                    .copyWith(
                      height: psettings.text.linespacing.value,
                      fontSize: psettings.text.size.value.toDouble(),
                      fontWeight: FontWeight.lerp(
                        FontWeight.w100,
                        FontWeight.w900,
                        psettings.text.weight.value,
                      ),
                    )
                    .merge(psettings.font.value.syncTextStyle),
                text.style,
              ),
            );
            // return LoadingBuilder(
            //   future: psettings.font.value.toTextStyle(),
            //   builder: (context, style) => Text(
            //     text.content,
            //     style: (context.bodyLarge ?? style)
            //         .merge(style)
            //         .copyWith(
            //           height: psettings.text.linespacing.value,
            //           fontSize: psettings.text.size.value.toDouble(),
            //           fontWeight: FontWeight.lerp(
            //             FontWeight.w100,
            //             FontWeight.w900,
            //             psettings.text.weight.value,
            //           ),
            //         ),
            //   ),
            //   loading: (context) => Text(
            //     text.content,
            //     style: context.bodyLarge?.copyWith(
            //       height: psettings.text.linespacing.value,
            //       fontSize: psettings.text.size.value.toDouble(),
            //       fontWeight: FontWeight.lerp(
            //         FontWeight.w100,
            //         FontWeight.w900,
            //         psettings.text.weight.value,
            //       ),
            //     ),
            //   ),
            //   error: (context, _, _) => Text(
            //     text.content,
            //     style: context.bodyLarge?.copyWith(
            //       height: psettings.text.linespacing.value,
            //       fontSize: psettings.text.size.value.toDouble(),
            //       fontWeight: FontWeight.lerp(
            //         FontWeight.w100,
            //         FontWeight.w900,
            //         psettings.text.weight.value,
            //       ),
            //     ),
            //   ),
            // );
          },
        );
      case final Paragraph_CustomUI customUi:
        return _buildCustomUI(customUi.ui, extension);
      case final Paragraph_Table table:
        return Table(
          border: TableBorder.all(color: Colors.grey.shade300),
          defaultVerticalAlignment: TableCellVerticalAlignment.middle,
          children: [
            for (final row in table.columns)
              TableRow(
                children: [
                  for (final cell in row.cells)
                    Padding(
                      padding: const EdgeInsets.all(DionSpacing.sm),
                      child: ReaderRenderParagraph(
                        cell,
                        extension,
                        entry: entry,
                      ),
                    ),
                ],
              ),
          ],
        );
    }
  }
}

class EpisodeTitle extends StatelessWidget {
  final EpisodePath episode;
  const EpisodeTitle({super.key, required this.episode});
  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        psettings.title,
        psettings.titleSettings.size,
        psettings.titleSettings.thumbBanner,
      ]),
      builder: (context, child) {
        if (!psettings.title.value) {
          return const SizedBox.shrink();
        }
        final cover = episode.cover ?? episode.entry.cover;
        final baseStyle = context.headlineMedium?.copyWith(
          fontWeight: FontWeight.bold,
          fontSize: psettings.titleSettings.size.value.toDouble(),
          letterSpacing: 0.2,
          height: 1.1,
        );
        final title = Container(
          padding: const EdgeInsets.only(
            bottom: 20,
            left: DionSpacing.lg,
            right: DionSpacing.lg,
          ),
          alignment: Alignment.center,
          child: Text(
            episode.name,
            style: baseStyle,
            textAlign: TextAlign.center,
            softWrap: true,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
          ),
        );

        if (cover != null && psettings.titleSettings.thumbBanner.value) {
          final titleOnImageStyle =
              baseStyle?.copyWith(
                color: Colors.white,
                shadows: [
                  const Shadow(
                    offset: Offset(0, 1),
                    blurRadius: 4,
                    color: Colors.black54,
                  ),
                ],
              ) ??
              const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.bold,
                shadows: [
                  Shadow(
                    offset: Offset(0, 1),
                    blurRadius: 4,
                    color: Colors.black54,
                  ),
                ],
              );

          final titleOnImage = Container(
            padding: const EdgeInsets.only(
              bottom: 60,
              left: DionSpacing.lg,
              right: DionSpacing.lg,
              top: 30,
            ),
            alignment: Alignment.center,
            child: Text(
              episode.name,
              style: titleOnImageStyle,
              textAlign: TextAlign.center,
              softWrap: true,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
          );
          return Stack(
            alignment: Alignment.center,
            children: [
              Positioned.fill(
                child: DionImage(
                  imageUrl: cover.url,
                  httpHeaders: cover.header,
                  boxFit: BoxFit.cover,
                ),
              ),
              Positioned.fill(
                child: Container(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.transparent,
                        Color.fromRGBO(0, 0, 0, 0.45),
                      ],
                    ),
                  ),
                ),
              ),
              titleOnImage,
              (psettings.titleSettings.size.value.toDouble() * 5).heightBox,
              ListenableBuilder(
                listenable: psettings.titleSettings.progressBar,
                builder: (context, child) {
                  final manager = SessionData.of(context)!.manager;
                  final totalEpisodes = episode.entry.episodes.length;
                  if (!psettings.titleSettings.progressBar.value ||
                      totalEpisodes == 0) {
                    return const SizedBox.shrink();
                  }
                  const barHeight = 6.0;
                  return Positioned(
                    bottom: 0,
                    left: 0,
                    right: 0,
                    child: ListenableBuilder(
                      listenable: manager.sessionNotifier,
                      child: Container(
                        height: barHeight,
                        color: Colors.black.withValues(alpha: 0.15),
                      ),
                      builder: (context, child) {
                        final session = manager.sessionNotifier.value;
                        final fromFraction =
                            session.fromepisode / totalEpisodes;
                        final toFraction = session.toepisode / totalEpisodes;
                        return Stack(
                          children: [
                            child!,
                            FractionallySizedBox(
                              alignment: Alignment.centerLeft,
                              widthFactor: toFraction.clamp(0.0, 1.0),
                              child: Container(
                                height: barHeight,
                                color: context.theme.colorScheme.primary
                                    .lighten(25),
                              ),
                            ),
                            FractionallySizedBox(
                              alignment: Alignment.centerLeft,
                              widthFactor: fromFraction.clamp(0.0, 1.0),
                              child: Container(
                                height: barHeight,
                                color: context.theme.colorScheme.primary,
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  );
                },
              ),
            ],
          ).paddingOnly(bottom: 20);
        }
        return title;
      },
    );
  }
}

Widget _buildCustomUI(CustomUI ui, Extension? extension) => extension == null
    ? const SizedBox.shrink()
    : CustomUIWidget.fromUI(ui: ui, extension: extension);

InlineSpan wrapMixedContent(
  BuildContext context,
  MixedContent content,
  Extension? extension,
  TextStyle style, {
  EntryDetailed? entry,
}) {
  switch (content) {
    case final MixedContent_Text text:
      if (psettings.text.bionic.value) {
        return getBionicText(
          content: text.content,
          basicStyle: _applyRuntimeStyle(
            (context.bodyLarge ?? style)
                .merge(style)
                .copyWith(
                  height: psettings.text.linespacing.value,
                  fontSize: psettings.text.size.value.toDouble(),
                  fontWeight: FontWeight.lerp(
                    FontWeight.w100,
                    FontWeight.w900,
                    psettings.text.weight.value,
                  ),
                ),
            text.style,
          ),
          letters: psettings.text.bionicSettings.letters.value,
          markStyle: _applyRuntimeStyle(
            (context.bodyLarge ?? style)
                .merge(style)
                .copyWith(
                  height: psettings.text.linespacing.value,
                  fontSize: psettings.text.bionicSettings.bionicSize.value
                      .toDouble(),
                  fontWeight: FontWeight.lerp(
                    FontWeight.w100,
                    FontWeight.w900,
                    psettings.text.bionicSettings.bionicWheight.value,
                  ),
                ),
            text.style,
          ),
        );
      }
      return TextSpan(
        text: text.content,
        style: _applyRuntimeStyle(
          (context.bodyLarge ?? style)
              .merge(style)
              .copyWith(
                height: psettings.text.linespacing.value,
                fontSize: psettings.text.size.value.toDouble(),
                fontWeight: FontWeight.lerp(
                  FontWeight.w100,
                  FontWeight.w900,
                  psettings.text.weight.value,
                ),
              ),
          text.style,
        ),
      );
    case final MixedContent_CustomUI customUi:
      return WidgetSpan(child: _buildCustomUI(customUi.ui, extension));
    case final MixedContent_Table image:
      return WidgetSpan(
        child: Table(
          border: TableBorder.all(color: Colors.grey.shade300),
          defaultVerticalAlignment: TableCellVerticalAlignment.middle,
          children: [
            for (final row in image.columns)
              TableRow(
                children: [
                  for (final cell in row.cells)
                    Padding(
                      padding: const EdgeInsets.all(DionSpacing.sm),
                      child: ReaderRenderParagraph(
                        cell,
                        extension,
                        entry: entry,
                      ),
                    ),
                ],
              ),
          ],
        ),
      );
  }
}

TextSpan getBionicText({
  required String content,
  required int letters,
  TextStyle? markStyle,
  TextStyle? basicStyle,
}) {
  final display = content
      .split(' ')
      .map(
        (el) => renderSpan(
          el,
          letters: letters,
          markStyle: markStyle,
          basicStyle: basicStyle,
        ),
      )
      .toList(growable: false);
  return TextSpan(children: display);
}

TextSpan renderSpan(
  String content, {
  required int letters,
  TextStyle? markStyle,
  TextStyle? basicStyle,
}) {
  if (!content.startsWith(RegExp('[A-Za-z0-9]'))) {
    return TextSpan(text: '$content ', style: basicStyle);
  }
  if (content.length == 1) return TextSpan(text: '$content ', style: markStyle);

  final sub = min(letters, content.length);

  return TextSpan(
    children: [
      TextSpan(text: content.substring(0, sub), style: markStyle),
      TextSpan(
        text: '${content.substring(sub, content.length)} ',
        style: basicStyle,
      ),
    ],
  );
}

List<Widget> _imageActions(
  BuildContext context,
  EntrySaved entry,
  runtime.Link image,
) => [
  for (final (slot, icon) in [
    (EntryImageSlot.cover, Icons.portrait_outlined),
    (EntryImageSlot.banner, Icons.panorama_outlined),
  ])
    DionIconbutton(
      tooltip: 'Set as ${slot.label}',
      onPressed: () => _setEntryImage(context, entry, slot, image),
      icon: Icon(icon),
    ),
];

Future<void> _setEntryImage(
  BuildContext viewerContext,
  EntrySaved entry,
  EntryImageSlot slot,
  runtime.Link image,
) async {
  // The viewer has no Scaffold of its own, so a snackbar shown while it is
  // open would land behind its barrier.
  final messenger = ScaffoldMessenger.of(viewerContext);
  Navigator.of(viewerContext).pop();
  String message;
  try {
    await setEntryImage(entry, slot, image);
    message = '${slot.label} updated';
  } catch (e, stack) {
    logger.e('Failed to set entry ${slot.name}', error: e, stackTrace: stack);
    message = 'Failed to set ${slot.label.toLowerCase()}';
  }
  messenger.showSnackBar(
    SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
  );
}

EntrySaved? _savedEntry(EntryDetailed? entry) =>
    entry is EntrySaved ? entry : null;

List<TextReplacement> effectiveReplacements(EntryDetailed? entry) {
  final saved = _savedEntry(entry);
  return [
    ...psettings.replacements.value,
    if (saved != null) ...saved.savedSettings.replacements.value,
  ];
}

List<ContextMenuItem> readerContextItems(
  BuildContext context,
  EpisodePath episode,
  String selectedText,
) {
  if (episode.entry is! EntrySaved) return const [];
  final entry = episode.entry as EntrySaved;
  return [
    ContextMenuItem(
      label: 'Save as Quote',
      onTap: () async {
        episode.data.quotes.add(
          SavedQuote(text: selectedText, savedAt: DateTime.now()),
        );
        await episode.save();
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Quote saved'),
              duration: Duration(seconds: 2),
            ),
          );
        }
      },
    ),
    ContextMenuItem(
      label: 'Add to Replace List',
      icon: Icons.find_replace,
      onTap: () => _addReplacement(
        context,
        entry,
        episode,
        TextReplacement(find: selectedText),
      ),
    ),
    ContextMenuItem(
      label: 'Replace With…',
      icon: Icons.edit_note,
      onTap: () async {
        final rule = await showReplacementEditor(
          context,
          find: selectedText,
          autofocusReplacement: true,
        );
        if (rule == null || !context.mounted) return;
        await _addReplacement(context, entry, episode, rule);
      },
    ),
  ];
}

Future<void> _addReplacement(
  BuildContext context,
  EntrySaved entry,
  EpisodePath episode,
  TextReplacement rule,
) async {
  entry.savedSettings.replacements.value = [
    ...entry.savedSettings.replacements.value,
    rule,
  ];
  await episode.save();
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          rule.isStripping
              ? '"${rule.find}" added to replace list'
              : '"${rule.find}" will be replaced',
        ),
        duration: const Duration(seconds: 2),
      ),
    );
  }
}
