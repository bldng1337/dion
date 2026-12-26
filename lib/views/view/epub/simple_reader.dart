import 'dart:async';

import 'package:dionysos/data/settings/appsettings.dart';
import 'package:dionysos/data/source.dart';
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
import 'package:dionysos/utils/async.dart';
import 'package:dionysos/utils/file_utils.dart';
import 'package:dionysos/utils/log.dart';
import 'package:dionysos/utils/observer.dart';
import 'package:dionysos/utils/open_url.dart';
import 'package:dionysos/views/note/note_editor.dart';
import 'package:dionysos/views/view/reader/reader_collapsing_top_bar.dart';
import 'package:dionysos/views/view/reader/reader_contents.dart';
import 'package:dionysos/views/view/reader/reader_frame.dart';
import 'package:dionysos/views/view/reader/reader_position.dart';
import 'package:dionysos/views/view/session.dart';
import 'package:dionysos/views/view/source_file.dart';
import 'package:dionysos/widgets/binding_dispatcher.dart';
import 'package:dionysos/widgets/errordisplay.dart';
import 'package:dionysos/widgets/progress.dart';
import 'package:dionysos/widgets/scaffold.dart';
import 'package:dionysos/widgets/settings/setting_slider.dart';
import 'package:dionysos/widgets/settings/setting_title.dart';
import 'package:epub_view/epub_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dispose_scope/flutter_dispose_scope.dart';

class SimpleEpubReader extends StatefulWidget {
  final SourcePath source;
  final SourceSupplier supplier;
  Source_Epub get sourcedata => source.source as Source_Epub;

  const SimpleEpubReader({
    super.key,
    required this.source,
    required this.supplier,
  });

  @override
  State<SimpleEpubReader> createState() => _SimpleEpubReaderState();
}

class _SimpleEpubReaderState extends State<SimpleEpubReader>
    with StateDisposeScopeMixin {
  EpubController? _controller;
  bool _disposed = false;
  DateTime _lastProgressSave = DateTime.now();
  final SourceFileCancel _sourceCancel = SourceFileCancel();
  late final Future<EpubController> _loader = _load();

  Future<EpubController> _load() async {
    final epdata = widget.source.episode.data;
    final saved = epdata.progress;
    final file = await resolveSourceFile(
      widget.sourcedata.link,
      cancel: _sourceCancel,
    );
    final bytes = await file.readAsBytes();
    if (!isFileUrl(widget.sourcedata.link.url)) {
      // The book is fully in memory now, the temporary download is dead weight.
      unawaited(deleteResolvedSource(widget.sourcedata.link, file));
    }
    final controller = EpubController(
      document: EpubDocument.openData(bytes),
      epubCfi: saved == null || saved.isEmpty ? null : saved,
    );
    if (_disposed) {
      controller.dispose();
      return controller;
    }
    _controller = controller;
    Observer(
      _onPositionChanged,
      controller.currentValueListenable,
      callOnInit: false,
      callIndirectly: false,
    ).disposedBy(scope);
    return controller;
  }

  late bool _restartIfAtEnd = widget.source.episode.data.finished;

  static const _defaultBuilders = EpubViewBuilders<DefaultBuilderOptions>(
    options: DefaultBuilderOptions(),
  );

  final _scrollPosition = ValueNotifier<ReaderPosition>(unknownReaderPosition);
  int _paragraphCount = 0;

  void _updatePosition() {
    final position = _controller?.currentValueListenable.value?.position;
    if (position == null || _paragraphCount == 0) return;
    final height = position.itemTrailingEdge - position.itemLeadingEdge;
    final read = height <= 0
        ? 0.0
        : (-position.itemLeadingEdge / height).clamp(0.0, 1.0);
    _scrollPosition.value = percentPosition(
      ((position.index + read) / _paragraphCount).clamp(0.0, 1.0),
    );
  }

  void _onPositionChanged() {
    if (!mounted) return;
    _updatePosition();
    final manager = SessionData.of(context)?.manager;
    manager?.keepSessionAlive();
    if (DateTime.now().difference(_lastProgressSave) <
        const Duration(seconds: 1)) {
      return;
    }
    _lastProgressSave = DateTime.now();
    final cfi = _controller?.generateEpubCfi();
    if (cfi == null) return;
    widget.source.episode.data.progress = cfi;
    manager?.keepSessionAlive(saveToDb: true);
  }

  bool _onScrollMetrics(ScrollMetricsNotification notification) {
    if (!mounted || notification.depth != 0) return false;
    final metrics = notification.metrics;
    final atEnd = metrics.extentAfter < 1;
    if (_restartIfAtEnd) {
      _restartIfAtEnd = false;
      if (atEnd && metrics.extentBefore > 0) _controller?.jumpTo(index: 0);
      return false;
    }
    if (atEnd) {
      _scrollPosition.value = percentPosition(1);
      widget.source.episode.markFinished();
    }
    return false;
  }

  @override
  void initState() {
    super.initState();
    // Registered first so the scope (which disposes LIFO) releases the
    // controller last, after the observer listening to it.
    scope.addDispose(() => _controller?.dispose());
    _scrollPosition.disposedBy(scope);
  }

  @override
  void dispose() {
    _disposed = true;
    _sourceCancel.cancel();
    // Progress writes are throttled; keep the position of a quick exit.
    final cfi = _controller?.generateEpubCfi();
    if (cfi != null) {
      widget.source.episode.data.progress = cfi;
    }
    widget.source.episode.save();
    super.dispose();
  }

  Future<void> _toggleBookmark() async {
    final epdata = widget.source.episode.data;
    epdata.bookmark = !epdata.bookmark;
    await widget.source.episode.save();
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _openNote() async {
    await openChapterNote(context, widget.source.episode);
    if (mounted) {
      setState(() {});
    }
  }

  Widget _buildContents(EpubController controller, VoidCallback? close) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        controller.tableOfContentsListenable,
        controller.currentValueListenable,
      ]),
      builder: (context, _) {
        final chapters = controller.tableOfContentsListenable.value;
        final index = controller.currentValue?.position.index ?? 0;
        final current = chapters.lastIndexWhere(
          (chapter) => chapter.startIndex <= index,
        );
        return ReaderContents(
          onSelected: close,
          items: documentContents(
            [
              for (final (i, chapter) in chapters.indexed)
                ReaderContentsItem(
                  title: chapter.title?.trim() ?? '',
                  depth: chapter.type == 'subchapter' ? 1 : 0,
                  current: i == current,
                  onTap: () => controller.scrollTo(index: chapter.startIndex),
                ),
            ],
            widget.source.episode,
            widget.supplier.jumpToEpisode,
          ),
        );
      },
    );
  }

  Widget _buildBook(EpubController controller) {
    final text = settings.readerSettings.epubreader.text;
    return ListenableBuilder(
      listenable: Listenable.merge([text.size, text.linespacing]),
      builder: (context, _) {
        final bottomInset = MediaQuery.paddingOf(context).bottom;
        return EpubView(
          controller: controller,
          builders: EpubViewBuilders<DefaultBuilderOptions>(
            options: DefaultBuilderOptions(
              textStyle: TextStyle(
                fontSize: text.size.value.toDouble(),
                height: text.linespacing.value,
              ),
            ),
            chapterBuilder:
                (
                  context,
                  builders,
                  document,
                  chapters,
                  paragraphs,
                  index,
                  chapterIndex,
                  paragraphIndex,
                  onExternalLinkPressed,
                ) {
                  _paragraphCount = paragraphs.length;
                  return Padding(
                    padding: EdgeInsets.only(
                      bottom: index == paragraphs.length - 1 ? bottomInset : 0,
                    ),
                    child: _defaultBuilders.chapterBuilder(
                      context,
                      builders,
                      document,
                      chapters,
                      paragraphs,
                      index,
                      chapterIndex,
                      paragraphIndex,
                      onExternalLinkPressed,
                    ),
                  );
                },
          ),
          onExternalLinkPressed: (href) => openExternalUrl(href),
          onDocumentError: (error) =>
              logger.e('Error loading epub document', error: error),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return LoadingBuilder(
      future: _loader,
      loading: (context) => const NavScaff(
        title: Text('Loading...'),
        child: Center(child: DionProgressBar()),
      ),
      error: (context, error, stackTrace) {
        logger.e(
          'Error loading epub source',
          error: error,
          stackTrace: stackTrace,
        );
        return NavScaff(
          title: const Text('Error'),
          child: ErrorDisplay(
            e: error,
            s: stackTrace,
            message: 'Error loading epub source',
          ),
        );
      },
      builder: (context, controller) => BindingDispatcher(
        actions: [
          BindingAction(
            setting: settings.readerSettings.epubreader.bindings.openNote,
            onTrigger: () => _openNote(),
          ),
        ],
        child: ReaderFrame(
          episode: widget.source.episode,
          onToggleBookmark: _toggleBookmark,
          onOpenNote: _openNote,
          position: _scrollPosition,
          contents: (context, close) => _buildContents(controller, close),
          display: const [EpubTextSettings()],
          builder: (context, topBar) => ReaderCollapsingTopBar(
            topBar: topBar,
            child: NotificationListener<ScrollMetricsNotification>(
              onNotification: _onScrollMetrics,
              child: _buildBook(controller),
            ),
          ),
        ),
      ),
    );
  }
}

class EpubTextSettings extends StatelessWidget {
  const EpubTextSettings({super.key});

  @override
  Widget build(BuildContext context) {
    final text = settings.readerSettings.epubreader.text;
    return SettingTitle(
      title: 'Text',
      children: [
        SettingSlider(title: 'Text Size', min: 10, max: 40, setting: text.size),
        SettingSlider(
          title: 'Line Spacing',
          min: 1.0,
          max: 3.0,
          step: 0.25,
          setting: text.linespacing,
        ),
      ],
    );
  }
}
