import 'dart:async';

import 'package:awesome_extensions/awesome_extensions.dart' hide NavigatorExt;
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
import 'package:dionysos/utils/safe_set_state.dart';
import 'package:dionysos/utils/service.dart';
import 'package:dionysos/views/note/note_editor.dart';
import 'package:dionysos/views/settings/paragraph_reader.dart';
import 'package:dionysos/views/view/paragraphlist/paged_view.dart';
import 'package:dionysos/views/view/paragraphlist/reader.dart';
import 'package:dionysos/views/view/paragraphlist/tts_controller.dart';
import 'package:dionysos/views/view/paragraphlist/tts_controls.dart';
import 'package:dionysos/views/view/reader/paged_reader.dart';
import 'package:dionysos/views/view/reader/reader_collapsing_top_bar.dart';
import 'package:dionysos/views/view/reader/reader_contents.dart';
import 'package:dionysos/views/view/reader/reader_frame.dart';
import 'package:dionysos/views/view/reader/reader_margin.dart';
import 'package:dionysos/views/view/reader/reader_position.dart';
import 'package:dionysos/views/view/reader/sound_indicator.dart';
import 'package:dionysos/views/view/session.dart';
import 'package:dionysos/widgets/binding_dispatcher.dart';
import 'package:dionysos/widgets/buttons/textbutton.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dispose_scope/flutter_dispose_scope.dart';
import 'package:media_kit/media_kit.dart';
import 'package:super_sliver_list/super_sliver_list.dart';

class SimpleParagraphlistReader extends StatefulWidget {
  final SourcePath source;
  final SourceSupplier supplier;
  final ReaderMode mode;
  final ReaderLanding? landing;
  Source_Paragraphlist get sourcedata => source.source as Source_Paragraphlist;
  const SimpleParagraphlistReader({
    super.key,
    required this.source,
    required this.supplier,
    this.mode = ReaderMode.paginated,
    this.landing,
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
  final _pagesKey = GlobalKey<PagedParagraphViewState>();

  TtsController? _tts;
  List<Observer>? _ttsObservers;
  Player? _musicPlayer;
  int _currentIndex = 0;
  late final _position = ValueNotifier<ReaderPosition>(unknownReaderPosition)
    ..disposedBy(scope);
  late final _narrating = ValueNotifier(false)..disposedBy(scope);

  void _updatePosition() =>
      _position.value = percentPosition(scrollFraction(controller));

  void _updateNarrating() =>
      _narrating.value = (_tts?.state ?? TtsState.stopped) != TtsState.stopped;

  void _keepSessionAlive() {
    if (!mounted) return;
    SessionData.of(context)?.manager.keepSessionAlive(saveToDb: true);
  }

  void onScroll() {
    SessionData.of(context)?.manager.keepSessionAlive();
    if (controller.hasClients &&
        controller.offset > 0 &&
        controller.position.atEdge) {
      widget.source.episode.markFinished();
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

  void _onPageChanged(int page, int count, int paragraph) {
    final episode = widget.source.episode;
    _currentIndex = paragraph;
    episode.data.progress = paragraph.toString();
    _position.value = pagePosition(page, count);
    if (page == count - 1) episode.markFinished();
    _playBackgroundAudio();
    _keepSessionAlive();
  }

  void _turnPage(int delta) => _pagesKey.currentState?.turn(delta);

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
    final player = _musicPlayer = Player(
      configuration: const PlayerConfiguration(
        title: 'dion',
        logLevel: kDebugMode ? MPVLogLevel.debug : MPVLogLevel.info,
      ),
    );
    final handler = await AudioPlayerHandler.create(
      widget.supplier,
      player,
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
    if (_musicPlayer != player) {
      // The reader was closed or the music switched off while the handler was
      // created; that already disposed the player.
      await handler.dispose();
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
    if (!widget.mode.isPaged) {
      Observer(_updatePosition, controller).disposedBy(scope);
    }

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
        for (final callback in [
          _followTts,
          _syncMusicWithTts,
          _updateNarrating,
        ])
          Observer(callback, tts, callOnInit: false, callIndirectly: false)
            ..disposedBy(scope),
      ];
    }
    _updateNarrating();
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
    if (widget.mode.isPaged) return _turnPage(1);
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
    if (widget.mode.isPaged) return _turnPage(-1);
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
    // The sound sheet outlives the reader when narration moves on to the
    // next chapter.
    if (!mounted) {
      _tts?.togglePlayPause();
      return;
    }
    final fromParagraph = widget.mode.isPaged
        ? _currentIndex
        : listController.isAttached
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
    final tts = _tts;
    final episode = widget.source.episode;
    return ListenableBuilder(
      listenable: psettings.text.selectable,
      builder: (context, _) => BindingDispatcher(
        mouseDrags: !psettings.text.selectable.value,
        actions: [
          ...pageTurnActions(
            mode: widget.mode,
            right: psettings.bindings.pageRight,
            left: psettings.bindings.pageLeft,
            onTurn: _turnPage,
          ),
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
            setting:
                settings.readerSettings.paragraphreader.bindings.toggleBookmark,
            onTrigger: _toggleBookmark,
          ),
          BindingAction(
            setting: settings.readerSettings.paragraphreader.bindings.openNote,
            onTrigger: () => _openNote(),
          ),
          BindingAction(
            setting: settings.readerSettings.paragraphreader.bindings.jumpDown,
            onTrigger: _jumpDown,
          ),
          BindingAction(
            setting: settings.readerSettings.paragraphreader.bindings.jumpUp,
            onTrigger: _jumpUp,
          ),
          BindingAction(
            setting: settings.readerSettings.paragraphreader.bindings.toggleTts,
            onTrigger: _toggleTts,
          ),
        ],
        child: ReaderFrame(
          episode: episode,
          position: _position,
          settingsPath: '/settings/paragraphreader',
          onToggleBookmark: _toggleBookmark,
          onOpenNote: _openNote,
          contents: (context, close) => ReaderContents(
            items: episodeContents(episode, widget.supplier.jumpToEpisode),
            onSelected: close,
          ),
          display: const [
            ParagraphTypographySettings(),
            ParagraphLayoutSettings(),
          ],
          sound: [
            if (tts != null)
              TtsPanelControls(
                tts: tts,
                onToggle: _toggleTts,
                onInteraction: _keepSessionAlive,
              ),
            const ParagraphSpeechSettings(),
            if (widget.sourcedata.audio?.isNotEmpty ?? false)
              const ParagraphAudioSettings(),
          ],
          soundIndicator: _buildSoundIndicator,
          dockHeaderVisible: _narrating,
          dockHeader: tts == null
              ? null
              : TtsDockBar(
                  tts: tts,
                  onToggle: _toggleTts,
                  onInteraction: _keepSessionAlive,
                ),
          builder: (context, topBar) => widget.mode.isPaged
              ? ReaderCollapsingTopBar(topBar: topBar, child: _buildPages())
              : _buildSelectable(_buildScrollView(topBar)),
        ),
      ),
    );
  }

  Widget _buildSelectable(Widget child) => ReaderSelectable(
    selectionContextItems: (text) =>
        readerContextItems(context, widget.source.episode, text),
    child: child,
  );

  Widget _buildPages() => _buildSelectable(
    PagedParagraphView(
      key: _pagesKey,
      source: widget.source,
      supplier: widget.supplier,
      mode: widget.mode,
      landing: widget.landing,
      tts: _tts,
      mouseDrags: !psettings.text.selectable.value,
      onPageChanged: _onPageChanged,
    ),
  );

  Widget _buildScrollView(Widget topBar) {
    final episode = widget.source.episode;
    final paragraphs = widget.sourcedata.paragraphs;
    return CustomScrollView(
      controller: controller,
      slivers: [
        topBar,
        if (episode.hasprev)
          SliverToBoxAdapter(
            child: DionTextbutton(
              onPressed: _prevChapter,
              child: const Text('Previous')
                  .paddingSymmetric(vertical: DionSpacing.lg),
            ),
          ),
        SliverToBoxAdapter(child: EpisodeTitle(episode: episode)),
        ReaderMargin(
          margin: psettings.margin,
          sliver: true,
          child: SuperSliverList.builder(
            listController: listController,
            itemBuilder: (context, index) =>
                _buildParagraphItem(index, paragraphs[index]),
            itemCount: paragraphs.length,
          ),
        ),
        if (episode.hasnext)
          SliverToBoxAdapter(
            child: DionTextbutton(
              onPressed: _nextChapter,
              child: const Text('Next')
                  .paddingSymmetric(vertical: DionSpacing.lg),
            ),
          ),
        const ReaderEndInset(),
      ],
    );
  }

  Widget _buildSoundIndicator(VoidCallback openSound) {
    final player = _musicPlayer;
    return ValueListenableBuilder(
      valueListenable: _narrating,
      builder: (context, narrating, _) => narrating
          ? SoundIndicator(
              icon: Icons.record_voice_over,
              tooltip: 'Reading aloud',
              onPressed: openSound,
            )
          : player == null
          ? const SizedBox.shrink()
          : MusicIndicator(player: player, onPressed: openSound),
    );
  }

  Widget _buildParagraphItem(int index, Paragraph paragraph) {
    final episode = widget.source.episode;
    return NarratedParagraph(
      tts: _tts,
      episode: episode,
      index: index,
      child: ReaderWrapScreen(
        ReaderRenderParagraph(
          paragraph,
          episode.entry.extension,
          entry: episode.entry,
        ),
      ),
    );
  }
}
