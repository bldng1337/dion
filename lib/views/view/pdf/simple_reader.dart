import 'dart:async';
import 'dart:io';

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
import 'package:dionysos/utils/design_tokens.dart';
import 'package:dionysos/utils/log.dart';
import 'package:dionysos/utils/observer.dart';
import 'package:dionysos/utils/safe_set_state.dart';
import 'package:dionysos/views/note/note_editor.dart';
import 'package:dionysos/views/view/reader/reader_collapsing_top_bar.dart';
import 'package:dionysos/views/view/reader/reader_contents.dart';
import 'package:dionysos/views/view/reader/reader_frame.dart';
import 'package:dionysos/views/view/reader/reader_position.dart';
import 'package:dionysos/views/view/session.dart';
import 'package:dionysos/views/view/source_file.dart';
import 'package:dionysos/widgets/binding_dispatcher.dart';
import 'package:dionysos/widgets/buttons/iconbutton.dart';
import 'package:dionysos/widgets/errordisplay.dart';
import 'package:dionysos/widgets/progress.dart';
import 'package:dionysos/widgets/scaffold.dart';
import 'package:dionysos/widgets/settings/setting_title.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dispose_scope/flutter_dispose_scope.dart';
import 'package:pdfrx/pdfrx.dart';

class SimplePdfReader extends StatefulWidget {
  final SourcePath source;
  final SourceSupplier supplier;
  Source_Pdf get sourcedata => source.source as Source_Pdf;

  const SimplePdfReader({
    super.key,
    required this.source,
    required this.supplier,
  });

  @override
  State<SimplePdfReader> createState() => _SimplePdfReaderState();
}

class _SimplePdfReaderState extends State<SimplePdfReader>
    with StateDisposeScopeMixin {
  PdfViewerController? _controller;
  int _savedPage = 0;
  final SourceFileCancel _sourceCancel = SourceFileCancel();
  late final Future<File> _sourceFile = resolveSourceFile(
    widget.sourcedata.link,
    cancel: _sourceCancel,
  );

  Future<List<PdfOutlineNode>>? _outline;
  late final _position = ValueNotifier<ReaderPosition>(unknownReaderPosition)
    ..disposedBy(scope);
  late final _topBarVisible = ValueNotifier(true)..disposedBy(scope);
  Rect _lastVisible = Rect.zero;
  Size _lastViewSize = Size.zero;

  void _updatePosition() {
    final controller = _controller;
    if (controller == null || !controller.isReady || !mounted) return;
    final visible = controller.visibleRect;
    final height = controller.documentSize.height;
    final range = height - visible.height;
    _position.value = (
      fraction: range <= 0 ? 1 : (visible.top / range).clamp(0.0, 1.0),
      label: '${controller.pageNumber ?? 1} / ${controller.pageCount}',
    );
    _updateTopBar(controller, visible);
  }

  void _updateTopBar(PdfViewerController controller, Rect visible) {
    final previous = _lastVisible;
    final resized = _lastViewSize != controller.viewSize;
    _lastVisible = visible;
    _lastViewSize = controller.viewSize;
    // Zooming and resizing move the visible area without scrolling.
    if (resized || (visible.width - previous.width).abs() > 0.5) return;
    final delta = (visible.top - previous.top) * controller.currentZoom;
    if (delta.abs() < 1) return;
    _topBarVisible.value =
        delta < 0 || visible.top * controller.currentZoom <= kToolbarHeight;
  }

  void _onViewChanged() {
    final controller = _controller;
    if (controller == null || !controller.isReady || !mounted) return;
    final page = controller.pageNumber;
    if (page == null || page == _savedPage) return;
    _savedPage = page;
    final epdata = widget.source.episode.data;
    if (page > 1) {
      epdata.progress = page.toString();
    }
    SessionData.of(context)?.manager.keepSessionAlive(saveToDb: true);
    _markFinishedIfLast(controller);
  }

  void _markFinishedIfLast(PdfViewerController controller) {
    if (controller.pageNumber == controller.pageCount) {
      widget.source.episode.markFinished();
    }
  }

  @override
  void dispose() {
    widget.source.episode.save();
    _sourceCancel.cancel();
    unawaited(
      _sourceFile
          .then((file) => deleteResolvedSource(widget.sourcedata.link, file))
          // A failed or cancelled download already cleaned up after itself.
          .catchError((Object _) {}),
    );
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

  Widget _buildContents(VoidCallback? close) {
    return FutureBuilder(
      future: _outline,
      builder: (context, snapshot) {
        if (_outline == null ||
            snapshot.connectionState == ConnectionState.waiting) {
          return const Center(child: DionProgressBar());
        }
        return ReaderContents(
          onSelected: close,
          items: documentContents(
            _outlineItems(snapshot.data ?? const []),
            widget.source.episode,
            widget.supplier.jumpToEpisode,
          ),
        );
      },
    );
  }

  List<ReaderContentsItem> _outlineItems(List<PdfOutlineNode> outline) {
    final nodes = <(PdfOutlineNode, int)>[];
    void collect(List<PdfOutlineNode> children, int depth) {
      for (final node in children) {
        nodes.add((node, depth));
        collect(node.children, depth + 1);
      }
    }

    collect(outline, 0);
    final page = _controller?.pageNumber ?? 1;
    final current = nodes.lastIndexWhere(
      (node) => (node.$1.dest?.pageNumber ?? page + 1) <= page,
    );
    return [
      for (final (index, (node, depth)) in nodes.indexed)
        ReaderContentsItem(
          title: node.title,
          depth: depth,
          current: index == current,
          onTap: node.dest == null
              ? null
              : () => _controller?.goToDest(node.dest),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final epdata = widget.source.episode.data;
    final savedPage = int.tryParse(epdata.progress ?? '') ?? 1;
    return LoadingBuilder(
      future: _sourceFile,
      loading: (context) => const NavScaff(
        title: Text('Loading...'),
        child: Center(child: DionProgressBar()),
      ),
      error: (context, error, stackTrace) {
        logger.e(
          'Error loading pdf source',
          error: error,
          stackTrace: stackTrace,
        );
        return NavScaff(
          title: const Text('Error'),
          child: ErrorDisplay(
            e: error,
            s: stackTrace,
            message: 'Error loading pdf source',
          ),
        );
      },
      builder: (context, file) => BindingDispatcher(
        actions: [
          BindingAction(
            setting: settings.readerSettings.pdfreader.bindings.openNote,
            onTrigger: () => _openNote(),
          ),
        ],
        child: ReaderFrame(
          episode: widget.source.episode,
          onToggleBookmark: _toggleBookmark,
          onOpenNote: _openNote,
          position: _position,
          contents: (context, close) => _buildContents(close),
          display: [
            if (_controller case final controller?)
              _PdfZoomSetting(controller: controller),
          ],
          builder: (context, topBar) => ReaderCollapsingTopBar(
            topBar: topBar,
            visible: _topBarVisible,
            child: PdfViewer.file(
              file.path,
              initialPageNumber: savedPage,
              params: PdfViewerParams(
                backgroundColor: Theme.of(context).colorScheme.surface,
                boundaryMargin: EdgeInsets.only(
                  bottom: MediaQuery.paddingOf(context).bottom,
                ),
                onViewerReady: (document, controller) {
                  if (_controller != null) return;
                  _controller = controller;
                  // A finished book saved on its last page starts over.
                  if (epdata.finished &&
                      savedPage > 1 &&
                      savedPage >= controller.pageCount) {
                    unawaited(
                      controller.goToPage(
                        pageNumber: 1,
                        duration: Duration.zero,
                      ),
                    );
                  }
                  _outline = document.loadOutline();
                  _savedPage = controller.pageNumber ?? savedPage;
                  // Opening on the last page (a single-page document) never
                  // changes the page, so the view listener would not see it.
                  _markFinishedIfLast(controller);
                  Observer(
                    _onViewChanged,
                    controller,
                    callOnInit: false,
                    callIndirectly: false,
                  ).disposedBy(scope);
                  Observer(
                    _updatePosition,
                    controller,
                    callOnInit: false,
                    callIndirectly: false,
                  ).disposedBy(scope);
                  _updatePosition();
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    safeSetState();
                  });
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PdfZoomSetting extends StatelessWidget {
  final PdfViewerController controller;

  const _PdfZoomSetting({required this.controller});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => SettingTitle(
        title: 'Page',
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: DionSpacing.lg,
              vertical: DionSpacing.sm,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Zoom',
                    style: DionTypography.titleSmall(context.textPrimary),
                  ),
                ),
                DionIconbutton(
                  tooltip: 'Zoom out',
                  icon: const Icon(Icons.remove, size: 20),
                  onPressed: () => controller.zoomDown(),
                ),
                Text(
                  controller.isReady
                      ? '${(controller.currentZoom * 100).round()}%'
                      : '',
                  style: DionTypography.labelLarge(context.textSecondary),
                ),
                DionIconbutton(
                  tooltip: 'Zoom in',
                  icon: const Icon(Icons.add, size: 20),
                  onPressed: () => controller.zoomUp(),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
