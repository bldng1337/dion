import 'package:dionysos/data/entry/entry_saved.dart';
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
import 'package:dionysos/views/note/note_editor.dart';
import 'package:dionysos/views/view/paragraphlist/reader.dart';
import 'package:dionysos/views/view/session.dart';
import 'package:dionysos/widgets/binding_dispatcher.dart';
import 'package:dionysos/widgets/buttons/iconbutton.dart';
import 'package:dionysos/widgets/large_list.dart';
import 'package:dionysos/widgets/progress.dart';
import 'package:dionysos/widgets/scaffold.dart';
import 'package:dionysos/widgets/text_scroll.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dispose_scope/flutter_dispose_scope.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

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
  @override
  void initState() {
    WakelockPlus.toggle(enable: true);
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
    WakelockPlus.toggle(enable: false);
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
    return NavScaff(
      title: ListenableBuilder(
        listenable: widget.supplier,
        builder: (context, child) =>
            DionTextScroll(widget.supplier.episode.name),
      ),
      // Scrolling switches the current episode through the supplier, so the
      // per-episode actions follow it instead of the episode at build time.
      actions: [
        ListenableBuilder(
          listenable: widget.supplier,
          builder: (context, _) => DionIconbutton(
            tooltip: widget.supplier.episode.data.bookmark
                ? 'Remove Bookmark'
                : 'Add Bookmark',
            icon: Icon(
              widget.supplier.episode.data.bookmark
                  ? Icons.bookmark
                  : Icons.bookmark_border,
            ),
            onPressed: () async {
              widget.supplier.episode.data.bookmark =
                  !widget.supplier.episode.data.bookmark;
              await widget.supplier.episode.save();
              if (mounted) {
                setState(() {});
              }
            },
          ),
        ),
        if (widget.supplier.episode.entry is EntrySaved)
          ListenableBuilder(
            listenable: widget.supplier,
            builder: (context, _) => DionIconbutton(
              tooltip: 'Chapter Note',
              icon: Icon(
                widget.supplier.episode.data.note == null
                    ? Icons.sticky_note_2_outlined
                    : Icons.sticky_note_2,
              ),
              onPressed: _openNote,
            ),
          ),
        DionIconbutton(
          tooltip: 'Open in Browser',
          icon: const Icon(Icons.open_in_browser),
          onPressed: () =>
              launchUrl(Uri.parse(widget.supplier.episode.episode.url)),
        ),
        DionIconbutton(
          tooltip: 'Settings',
          icon: const Icon(Icons.settings),
          onPressed: () => context.push('/settings/paragraphreader'),
        ),
      ],
      child: ListenableBuilder(
        listenable: psettings.text.selectable,
        builder: (context, _) => BindingDispatcher(
          // Mouse drags must go to the SelectionArea when text is
          // selectable, otherwise the swipe recognizers win the gesture
          // arena and drag selection never starts.
          mouseDrags: !psettings.text.selectable.value,
          actions: [
            BindingAction(
              setting: settings
                  .readerSettings
                  .paragraphreader
                  .bindings
                  .toggleBookmark,
              onTrigger: _toggleBookmark,
            ),
            BindingAction(
              setting:
                  settings.readerSettings.paragraphreader.bindings.openNote,
              onTrigger: () => _openNote(),
            ),
          ],
          child: ScrollConfiguration(
            behavior: ScrollConfiguration.of(context)
                .copyWith(scrollbars: false),
            child: HugeListView(
              firstShown: (value) {
                SessionData.of(context)?.manager.keepSessionAlive();
                if (value == widget.supplier.episode.episodenumber) return;
                widget.supplier.setEpisodeByIndex(value);
              },
              totalCount: widget.supplier.episode.entry.episodes.length,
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
                    child: ReaderWrapScreen(
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: source.paragraphs
                            .map(
                              (e) => ReaderRenderParagraph(
                                e,
                                widget.supplier.episode.entry.extension!,
                                entry: widget.supplier.episode.entry,
                              ),
                            )
                            .toList(),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
