import 'dart:async';

import 'package:awesome_extensions/awesome_extensions.dart' hide NavigatorExt;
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
import 'package:dionysos/service/network.dart';
import 'package:dionysos/service/player.dart';
import 'package:dionysos/utils/design_tokens.dart';
import 'package:dionysos/utils/observer.dart';
import 'package:dionysos/utils/open_url.dart';
import 'package:dionysos/utils/safe_set_state.dart';
import 'package:dionysos/utils/service.dart';
import 'package:dionysos/views/note/note_editor.dart';
import 'package:dionysos/views/view/paragraphlist/reader.dart';
import 'package:dionysos/views/view/paragraphlist/tts_controller.dart';
import 'package:dionysos/views/view/session.dart';
import 'package:dionysos/widgets/binding_dispatcher.dart';
import 'package:dionysos/widgets/buttons/iconbutton.dart';
import 'package:dionysos/widgets/buttons/textbutton.dart';
import 'package:dionysos/widgets/scaffold.dart';
import 'package:dionysos/widgets/text_scroll.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dispose_scope/flutter_dispose_scope.dart';
import 'package:go_router/go_router.dart';
import 'package:media_kit/media_kit.dart';
import 'package:super_sliver_list/super_sliver_list.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

class SimpleParagraphlistReader extends StatefulWidget {
  final SourcePath source;
  final SourceSupplier supplier;
  Source_Paragraphlist get sourcedata => source.source as Source_Paragraphlist;
  const SimpleParagraphlistReader({
    super.key,
    required this.source,
    required this.supplier,
  });

  @override
  _SimpleParagraphlistReaderState createState() =>
      _SimpleParagraphlistReaderState();
}

class _SimpleParagraphlistReaderState extends State<SimpleParagraphlistReader>
    with StateDisposeScopeMixin {
  late final ListController listController;
  late final Observer supplierObserver;
  late final ScrollController controller;

  TtsController? _tts;
  List<Observer>? _ttsObservers;
  Player? _musicPlayer;
  int _currentIndex = 0;

  void onScroll() {
    final epdata = widget.source.episode.data;
    SessionData.of(context)?.manager.keepSessionAlive();
    if (controller.hasClients &&
        controller.offset > 0 &&
        controller.position.atEdge) {
      if (epdata.finished) return;
      epdata.finished = true;
      widget.source.episode.save();
      return;
    }
    if (listController.isAttached) {
      final position = listController.unobstructedVisibleRange?.$1;

      if (widget.supplier.episode.hasnext &&
          (listController.visibleRange?.$2 ?? 0) >=
              listController.numberOfItems / 2) {
        widget.supplier.cache.preload(widget.supplier.episode.next);
      }
      if (position != null && position != 0) {
        widget.source.episode.data.progress = position.toString();
      }
      if (position != null && position != _currentIndex) {
        _currentIndex = position;
        _playBackgroundAudio();
      }
    }
    if (lastscrollOffset < controller.offset - 500) {
      SessionData.of(context)?.manager.keepSessionAlive(saveToDb: true);
      lastscrollOffset = controller.offset.toInt();
    }
  }

  int lastscrollOffset = 0;

  void jumpToProgress() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!listController.isAttached || !controller.hasClients) {
        return;
      }
      final epdata = widget.source.episode.data;
      final int pos = int.tryParse(epdata.progress ?? '0') ?? 0;
      if (pos == 0) return;
      listController.jumpToItem(
        index: pos,
        alignment: 0.0,
        scrollController: controller,
      );
      if (epdata.finished) _restartIfAtEnd();
    });
  }

  /// A finished chapter saved on its last screen starts over. Only after the
  /// jump does the list know whether the saved item is on that screen.
  void _restartIfAtEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !controller.hasClients) return;
      final position = controller.position;
      if (position.pixels > 0 && position.extentAfter < 1) {
        controller.jumpTo(0);
      }
    });
  }

  void _followTts() {
    if (!listController.isAttached || !controller.hasClients) return;
    final tts = _tts;
    if (tts == null) return;
    final index = tts.currentParagraphIndex;
    if (index < 0) return;
    final range = listController.visibleRange;
    if (range != null && index >= range.$1 && index <= range.$2) return;
    listController.animateToItem(
      index: index,
      alignment: 0.0,
      scrollController: controller,
      duration: (estimatedDistance) => Duration(
        milliseconds: (200 + (estimatedDistance / 5).clamp(0, 300)).round(),
      ),
      curve: (estimatedDistance) => Curves.easeOut,
    );
  }

  /// Starts the audio span covering the current paragraph, if the source
  /// provides one. Background audio stays paused while read-aloud is active
  /// so narration is not talked over.
  void _playBackgroundAudio() {
    final player = _musicPlayer;
    if (player == null) return;
    final tts = _tts;
    if (tts != null && tts.state != TtsState.stopped) {
      if (player.state.playing) player.pause();
      return;
    }
    final spans = widget.sourcedata.audio;
    if (spans == null || spans.isEmpty) return;
    final span = spans
        .where((e) => _currentIndex >= e.from && _currentIndex <= e.to)
        .firstOrNull;
    if (span == null) {
      if (player.state.playing) player.pause();
      return;
    }
    final medias = player.state.playlist.medias;
    if (player.state.playing &&
        medias.isNotEmpty &&
        medias[0].extras?['url'] == span.link.url) {
      return;
    }
    player.open(
      Media(
        resolveProxyUrl(span.link.url),
        httpHeaders: span.link.header,
        extras: {'url': span.link.url},
      ),
    );
  }

  void _syncMusicWithTts() {
    final tts = _tts;
    if (tts == null) return;
    switch (tts.state) {
      case TtsState.playing:
        if (_musicPlayer?.state.playing ?? false) _musicPlayer!.pause();
      case TtsState.stopped:
        _playBackgroundAudio();
      case TtsState.paused:
        break;
    }
  }

  Future<void> _initMusicPlayer() async {
    if (_musicPlayer != null) return;
    if (widget.sourcedata.audio?.isEmpty ?? true) return;
    _musicPlayer = Player(
      configuration: const PlayerConfiguration(
        title: 'dion',
        logLevel: kDebugMode ? MPVLogLevel.debug : MPVLogLevel.info,
      ),
    );
    final handler = await AudioPlayerHandler.create(
      widget.supplier,
      _musicPlayer!,
      gonext: () {
        if (mounted) {
          widget.source.episode.goNext(widget.supplier);
        }
      },
      goprev: () {
        if (mounted) {
          widget.source.episode.goPrev(widget.supplier);
        }
      },
    );
    if (!mounted) {
      // The reader was closed while the handler was created; dispose the
      // handler (detaching its source listener) and the player instead of
      // registering them (disposedBy would throw on the disposed scope).
      await handler.dispose();
      await _musicPlayer!.dispose();
      _musicPlayer = null;
      return;
    }
    locate<PlayerService>().setSession(handler..disposedBy(scope));
    _musicPlayer!.setPlaylistMode(PlaylistMode.loop);
    _musicPlayer!.setVolume(psettings.volume.value);
    _playBackgroundAudio();
  }

  @override
  void initState() {
    // Registered first so the scope (which disposes LIFO) releases the
    // player last, after the handlers and listeners that still use it.
    scope.addDispose(() async {
      final player = _musicPlayer;
      _musicPlayer = null;
      await player?.dispose();
    });
    WakelockPlus.toggle(enable: true);
    _currentIndex =
        int.tryParse(widget.source.episode.data.progress ?? '0') ?? 0;
    controller = ScrollController(onAttach: (position) => jumpToProgress())
      ..disposedBy(scope);

    listController = ListController()..disposedBy(scope);
    Observer(
      onScroll,
      listController,
      callOnInit: false,
      callIndirectly: false,
    ).disposedBy(scope);

    supplierObserver = Observer(jumpToProgress, widget.supplier)
      ..disposedBy(scope);

    Observer(() async {
      if (psettings.music.value) {
        await _initMusicPlayer();
        safeSetState();
      } else {
        safeSetState(() {
          _musicPlayer?.dispose();
          _musicPlayer = null;
          // Only drop the media session if it is ours; read-aloud may own it.
          if (locate<PlayerService>().currentSession is AudioPlayerHandler) {
            locate<PlayerService>().clearSession();
          }
        });
      }
    }, psettings.music).disposedBy(scope);
    Observer(() {
      _musicPlayer?.setVolume(psettings.volume.value);
    }, psettings.volume).disposedBy(scope);

    super.initState();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    supplierObserver.swapListener(widget.supplier);
    _attachTts();
  }

  void _attachTts() {
    final tts = TtsStateData.of(context);
    if (tts == null) return;
    _tts = tts;
    if (_ttsObservers case final observers?) {
      for (final observer in observers) {
        observer.swapListener(tts);
      }
    } else {
      _ttsObservers = [
        for (final callback in [_followTts, _syncMusicWithTts])
          Observer(callback, tts, callOnInit: false, callIndirectly: false)
            ..disposedBy(scope),
      ];
    }
    final episode = widget.source.episode;
    if (tts.state == TtsState.stopped) {
      tts.loadParagraphs(
        widget.sourcedata.paragraphs,
        hasNextChapter: episode.hasnext,
        mediaInfo: ttsMediaInfoFor(episode),
        chapter: episode,
      );
    } else if (tts.chapter != episode) {
      // The chapter was changed by hand while narration was running or
      // paused; the loaded paragraphs still belong to the previous one.
      unawaited(
        tts.switchChapter(
          widget.sourcedata.paragraphs,
          chapter: episode,
          hasNextChapter: episode.hasnext,
          mediaInfo: ttsMediaInfoFor(episode),
        ),
      );
    } else {
      tts.setMediaInfo(ttsMediaInfoFor(episode));
    }
  }

  @override
  void dispose() {
    widget.source.episode.save();
    WakelockPlus.toggle(enable: false);
    super.dispose();
  }

  void _nextChapter() {
    if (!widget.source.episode.hasnext) return;
    widget.source.episode.goNext(widget.supplier);
  }

  void _prevChapter() {
    if (!widget.source.episode.hasprev) return;
    widget.source.episode.goPrev(widget.supplier);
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

  void _jumpDown() {
    if (!controller.hasClients) return;
    final position = controller.position;
    final distance = (position.viewportDimension * 0.85).clamp(
      64.0,
      double.infinity,
    );
    controller.animateTo(
      (position.pixels + distance).clamp(0.0, position.maxScrollExtent),
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOut,
    );
    SessionData.of(context)?.manager.keepSessionAlive(saveToDb: true);
  }

  void _jumpUp() {
    if (!controller.hasClients) return;
    final position = controller.position;
    final distance = (position.viewportDimension * 0.85).clamp(
      64.0,
      double.infinity,
    );
    controller.animateTo(
      (position.pixels - distance).clamp(0.0, position.maxScrollExtent),
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOut,
    );
    SessionData.of(context)?.manager.keepSessionAlive(saveToDb: true);
  }

  void _toggleTts() {
    final fromParagraph = listController.isAttached
        ? listController.unobstructedVisibleRange?.$1
        : null;
    _tts?.togglePlayPause(fromParagraph: fromParagraph);
    if (fromParagraph != null && fromParagraph != 0) {
      widget.source.episode.data.progress = fromParagraph.toString();
    }
    SessionData.of(context)?.manager.keepSessionAlive(saveToDb: true);
  }

  @override
  Widget build(BuildContext context) {
    final epdata = widget.source.episode.data;
    final paragraphs = widget.sourcedata.paragraphs;
    final tts = _tts;
    return NavScaff(
      showNavbar: false,
      child: ListenableBuilder(
        listenable: psettings.text.selectable,
        builder: (context, _) => BindingDispatcher(
          // Mouse drags must go to the SelectionArea when text is
          // selectable, otherwise the swipe recognizers win the gesture
          // arena and drag selection never starts.
          mouseDrags: !psettings.text.selectable.value,
          actions: [
            BindingAction(
              setting:
                  settings.readerSettings.paragraphreader.bindings.nextChapter,
              onTrigger: _nextChapter,
            ),
            BindingAction(
              setting:
                  settings.readerSettings.paragraphreader.bindings.prevChapter,
              onTrigger: _prevChapter,
            ),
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
            BindingAction(
              setting:
                  settings.readerSettings.paragraphreader.bindings.jumpDown,
              onTrigger: _jumpDown,
            ),
            BindingAction(
              setting: settings.readerSettings.paragraphreader.bindings.jumpUp,
              onTrigger: _jumpUp,
            ),
            BindingAction(
              setting:
                  settings.readerSettings.paragraphreader.bindings.toggleTts,
              onTrigger: _toggleTts,
            ),
          ],
          child: ReaderSelectable(
            selectionContextItems: (text) =>
                readerContextItems(context, widget.source.episode, text),
            child: Stack(
              children: [
                ScrollConfiguration(
                  behavior: ScrollConfiguration.of(context).copyWith(),
                  child: CustomScrollView(
                    controller: controller,
                    slivers: [
                      SliverAppBar(
                        floating: true,
                        title: DionTextScroll(widget.source.name),
                        leading: DionIconbutton(
                          tooltip: 'Back',
                          icon: const Icon(Icons.arrow_back),
                          onPressed: () {
                            context.pop();
                          },
                        ),
                        actions: [
                          if (_musicPlayer != null)
                            StreamBuilder<bool>(
                              stream: _musicPlayer!.stream.playing,
                              builder: (context, snapshot) => DionIconbutton(
                                tooltip: 'Background Audio',
                                icon: Icon(
                                  (snapshot.data ?? false)
                                      ? Icons.music_off
                                      : Icons.music_note,
                                ),
                                onPressed: () async {
                                  final player = _musicPlayer;
                                  if (player == null) return;
                                  if (player.state.playing) {
                                    await player.pause();
                                  } else {
                                    await player.play();
                                  }
                                },
                              ),
                            ),
                          if (tts != null)
                            ListenableBuilder(
                              listenable: tts,
                              builder: (context, _) {
                                return DionIconbutton(
                                  tooltip: 'Read aloud',
                                  icon: Icon(
                                    tts.state == TtsState.playing
                                        ? Icons.stop
                                        : Icons.play_arrow,
                                  ),
                                  onPressed: _toggleTts,
                                );
                              },
                            ),
                          DionIconbutton(
                            tooltip: epdata.bookmark
                                ? 'Remove Bookmark'
                                : 'Add Bookmark',
                            icon: Icon(
                              epdata.bookmark
                                  ? Icons.bookmark
                                  : Icons.bookmark_border,
                            ),
                            onPressed: _toggleBookmark,
                          ),
                          if (widget.source.episode.entry is EntrySaved)
                            DionIconbutton(
                              tooltip: 'Chapter Note',
                              icon: Icon(
                                epdata.note == null
                                    ? Icons.sticky_note_2_outlined
                                    : Icons.sticky_note_2,
                              ),
                              onPressed: _openNote,
                            ),
                          DionIconbutton(
                            tooltip: 'Open in Browser',
                            icon: const Icon(Icons.open_in_browser),
                            onPressed: () => openExternalUrl(
                              widget.source.episode.episode.url,
                            ),
                          ),
                          DionIconbutton(
                            tooltip: 'Settings',
                            icon: const Icon(Icons.settings),
                            onPressed: () =>
                                context.push('/settings/paragraphreader'),
                          ),
                        ],
                      ),
                      if (widget.source.episode.hasprev)
                        SliverToBoxAdapter(
                          child: DionTextbutton(
                            child: const Text('Previous')
                                .paddingSymmetric(vertical: DionSpacing.lg),
                            onPressed: () =>
                                widget.source.episode.goPrev(widget.supplier),
                          ),
                        ),
                      SliverToBoxAdapter(
                        child: EpisodeTitle(episode: widget.source.episode),
                      ),
                      SliverPadding(
                        padding: const EdgeInsets.symmetric(
                          vertical: DionSpacing.xxl,
                        ),
                        sliver: SuperSliverList.builder(
                          listController: listController,
                          itemBuilder: (context, index) =>
                              _buildParagraphItem(context, index, paragraphs),
                          itemCount: paragraphs.length,
                        ),
                      ),
                      if (widget.source.episode.hasnext)
                        SliverToBoxAdapter(
                          child: DionTextbutton(
                            child: const Text('Next')
                                .paddingSymmetric(vertical: DionSpacing.lg),
                            onPressed: () =>
                                widget.source.episode.goNext(widget.supplier),
                          ),
                        ),
                      // Space so the last paragraph isn't hidden behind the popup.
                      if (tts != null &&
                          tts.state != TtsState.stopped &&
                          !tts.isLoadingNextChapter)
                        const SliverToBoxAdapter(child: SizedBox(height: 96)),
                    ],
                  ),
                ),
                if (tts != null)
                  Positioned(
                    left: DionSpacing.sm,
                    right: DionSpacing.sm,
                    bottom: DionSpacing.sm,
                    child: TtsPlayerBar(tts: tts),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildParagraphItem(
    BuildContext context,
    int index,
    List<Paragraph> paragraphs,
  ) {
    final tts = _tts;
    final paragraph = ReaderWrapScreen(
      ReaderRenderParagraph(
        paragraphs[index],
        widget.supplier.episode.entry.extension!,
        entry: widget.supplier.episode.entry,
      ),
    );
    if (tts == null) return paragraph;
    return ListenableBuilder(
      listenable: tts,
      builder: (context, _) {
        final narrating = tts.state != TtsState.stopped;
        final active = narrating && index == tts.currentParagraphIndex;
        return DecoratedBox(
          decoration: BoxDecoration(
            color: active
                ? Theme.of(context).colorScheme.primary.withValues(alpha: 0.10)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(DionRadius.sm),
          ),
          child: paragraph,
        );
      },
    );
  }
}

class TtsPlayerBar extends StatelessWidget {
  final TtsController tts;
  const TtsPlayerBar({super.key, required this.tts});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: tts,
      builder: (context, _) {
        if (tts.state == TtsState.stopped) {
          return const SizedBox.shrink();
        }
        final theme = Theme.of(context);
        final playing = tts.state == TtsState.playing;
        final loading = tts.isLoadingNextChapter;
        final segmentCount = tts.segmentCount;
        final progress = segmentCount > 0
            ? (tts.segmentIndex + 1) / segmentCount
            : 0.0;

        return SafeArea(
          top: false,
          child: Material(
            elevation: 8,
            borderRadius: BorderRadius.circular(DionRadius.xl),
            color: theme.colorScheme.surface,
            surfaceTintColor: theme.colorScheme.surfaceTint,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: DionSpacing.md,
                vertical: DionSpacing.sm,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          loading ? 'Loading next chapter…' : 'Read aloud',
                          style: DionTypography.titleSmall(
                            theme.colorScheme.onSurface,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      DionIconbutton(
                        tooltip: 'Previous paragraph',
                        icon: const Icon(Icons.skip_previous, size: 22),
                        onPressed: loading
                            ? null
                            : () {
                                tts.skipToPreviousParagraph();
                                SessionData.of(context)?.manager
                                    .keepSessionAlive(saveToDb: true);
                              },
                      ),
                      DionIconbutton(
                        tooltip: playing ? 'Pause' : 'Play',
                        icon: loading
                            ? SizedBox(
                                width: 22,
                                height: 22,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: theme.colorScheme.primary,
                                ),
                              )
                            : Icon(
                                playing ? Icons.pause : Icons.play_arrow,
                                size: 28,
                              ),
                        onPressed: loading
                            ? null
                            : () {
                                if (playing) {
                                  tts.pause();
                                } else {
                                  tts.resume();
                                }
                                SessionData.of(context)?.manager
                                    .keepSessionAlive(saveToDb: true);
                              },
                      ),
                      DionIconbutton(
                        tooltip: 'Next paragraph',
                        icon: const Icon(Icons.skip_next, size: 22),
                        onPressed: loading
                            ? null
                            : () {
                                tts.skipToNextParagraph();
                                SessionData.of(context)?.manager
                                    .keepSessionAlive(saveToDb: true);
                              },
                      ),
                      DionIconbutton(
                        tooltip: 'Stop',
                        icon: const Icon(Icons.close, size: 22),
                        onPressed: () {
                          tts.stop();
                          SessionData.of(context)?.manager
                              .keepSessionAlive(saveToDb: true);
                        },
                      ),
                    ],
                  ),
                  if (!loading)
                    Semantics(
                      label: 'Read aloud progress',
                      value:
                          '${(progress.clamp(0.0, 1.0) * 100).round()} percent',
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(DionRadius.xs),
                        child: LinearProgressIndicator(
                          value: progress.clamp(0.0, 1.0),
                          minHeight: 3,
                          color: theme.colorScheme.primary,
                          backgroundColor: theme.colorScheme.primary.withValues(
                            alpha: 0.15,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
