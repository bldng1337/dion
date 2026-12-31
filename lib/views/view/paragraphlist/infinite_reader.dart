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
import 'package:dionysos/utils/observer.dart';
import 'package:dionysos/views/note/note_editor.dart';
import 'package:dionysos/views/settings/paragraph_reader.dart';
import 'package:dionysos/views/view/paragraphlist/reader.dart';
import 'package:dionysos/views/view/reader/reader_collapsing_top_bar.dart';
import 'package:dionysos/views/view/reader/reader_contents.dart';
import 'package:dionysos/views/view/reader/reader_frame.dart';
import 'package:dionysos/views/view/reader/reader_margin.dart';
import 'package:dionysos/views/view/reader/reader_position.dart';
import 'package:dionysos/views/view/session.dart';
import 'package:dionysos/widgets/binding_dispatcher.dart';
import 'package:dionysos/widgets/large_list.dart';
import 'package:dionysos/widgets/progress.dart';
import 'package:dionysos/widgets/scaffold.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dispose_scope/flutter_dispose_scope.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';

class InfiniteParagraphListReader extends StatefulWidget {
  final SourceSupplier supplier;
  const InfiniteParagraphListReader({super.key, required this.supplier});

  @override
  State<InfiniteParagraphListReader> createState() =>
      _InfiniteParagraphListReaderState();
}

class _InfiniteParagraphListReaderState
    extends State<InfiniteParagraphListReader>
    with StateDisposeScopeMixin {
  bool loading = true;
  final _scrollController = ItemScrollController();
  late final _position = ValueNotifier<ReaderPosition>(unknownReaderPosition)
    ..disposedBy(scope);

  void _updatePosition() {
    final episode = widget.supplier.episode;
    _position.value = (
      fraction: null,
      label: '${episode.episodenumber + 1} / ${episode.episodes.length}',
    );
  }

  @override
  void initState() {
    Observer(_updatePosition, widget.supplier).disposedBy(scope);
    widget.supplier.cache.get(widget.supplier.episode).then((_) {
      if (mounted) {
        setState(() {
          loading = false;
        });
      }
    });
    super.initState();
  }

  @override
  void dispose() {
    widget.supplier.episode.save();
    super.dispose();
  }

  Future<void> _toggleBookmark() async {
    widget.supplier.episode.data.bookmark =
        !widget.supplier.episode.data.bookmark;
    await widget.supplier.episode.save();
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _openNote() async {
    await openChapterNote(context, widget.supplier.episode);
    if (mounted) {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    if (loading) {
      return const NavScaff(
        title: Text('Loading'),
        child: Center(child: DionProgressBar()),
      );
    }
    return ListenableBuilder(
      listenable: psettings.text.selectable,
      builder: (context, _) => BindingDispatcher(
        // Mouse drags must go to the SelectionArea when text is
        // selectable, otherwise the swipe recognizers win the gesture
        // arena and drag selection never starts.
        mouseDrags: !psettings.text.selectable.value,
        actions: [
          BindingAction(
            setting:
                settings.readerSettings.paragraphreader.bindings.toggleBookmark,
            onTrigger: _toggleBookmark,
          ),
          BindingAction(
            setting: settings.readerSettings.paragraphreader.bindings.openNote,
            onTrigger: () => _openNote(),
          ),
        ],
        // Scrolling switches the current episode through the supplier, so
        // everything around the page follows it.
        child: ListenableBuilder(
          listenable: widget.supplier,
          child: Builder(builder: _buildList),
          builder: (context, list) => ReaderFrame(
            episode: widget.supplier.episode,
            position: _position,
            settingsPath: '/settings/paragraphreader',
            onToggleBookmark: _toggleBookmark,
            onOpenNote: _openNote,
            contents: (context, close) => ReaderContents(
              items: episodeContents(widget.supplier.episode, (index) {
                widget.supplier.jumpToEpisode(index);
                _scrollController.jumpTo(index: index);
              }),
              onSelected: close,
            ),
            display: const [
              ParagraphTypographySettings(),
              ParagraphLayoutSettings(),
            ],
            builder: (context, topBar) =>
                ReaderCollapsingTopBar(topBar: topBar, child: list!),
          ),
        ),
      ),
    );
  }

  Widget _buildList(BuildContext context) {
    return ScrollConfiguration(
      behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
      child: HugeListView(
        scrollController: _scrollController,
        padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
        firstShown: (value) {
          SessionData.of(context)?.manager.keepSessionAlive();
          if (value == widget.supplier.episode.episodenumber) return;
          widget.supplier.setEpisodeByIndex(value);
        },
        totalCount:
            widget.supplier.episode.entry.episodes.lastIndexWhere(
              (episode) => episode.announced != true,
            ) +
            1,
        startIndex: widget.supplier.episode.episodenumber,
        pageFuture: (int pageIndex) async {
          return await widget.supplier.getIndex(pageIndex);
        },
        itemBuilder: (BuildContext context, int index, dynamic test) {
          final sourcepath = test as SourcePath;
          final source = sourcepath.source as Source_Paragraphlist;
          return ListenableBuilder(
            listenable: settings.readerSettings.paragraphreader.title,
            builder: (context, child) {
              if (!settings.readerSettings.paragraphreader.title.value) {
                return child!;
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  EpisodeTitle(episode: sourcepath.episode),
                  child!,
                ],
              );
            },
            child: ReaderSelectable(
              selectionContextItems: (text) =>
                  readerContextItems(context, sourcepath.episode, text),
              child: ReaderMargin(
                margin: psettings.margin,
                child: ReaderWrapScreen(
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: source.paragraphs
                        .map(
                          (e) => ReaderRenderParagraph(
                            e,
                            widget.supplier.episode.entry.extension,
                            entry: widget.supplier.episode.entry,
                          ),
                        )
                        .toList(),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
