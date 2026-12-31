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
import 'package:dionysos/service/image_store.dart';
import 'package:dionysos/service/network.dart';
import 'package:dionysos/service/player.dart';
import 'package:dionysos/utils/design_tokens.dart';
import 'package:dionysos/utils/observer.dart';
import 'package:dionysos/utils/safe_set_state.dart';
import 'package:dionysos/utils/service.dart';
import 'package:dionysos/views/note/note_editor.dart';
import 'package:dionysos/views/settings/imagelist_reader.dart';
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
import 'package:dionysos/widgets/context_menu.dart';
import 'package:dionysos/widgets/drawer.dart';
import 'package:dionysos/widgets/image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart'
    show ScaffoldMessenger, SnackBar, kToolbarHeight;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_dispose_scope/flutter_dispose_scope.dart';
import 'package:media_kit/media_kit.dart';
import 'package:super_sliver_list/super_sliver_list.dart';

final psettings = settings.readerSettings.imagelistreader;

class SimpleImageListReader extends StatefulWidget {
  final SourcePath source;
  final SourceSupplier supplier;
  final ReaderMode mode;
  final ReaderLanding? landing;
  Source_Imagelist get sourcedata => source.source as Source_Imagelist;
  const SimpleImageListReader({
    super.key,
    required this.source,
    required this.supplier,
    this.mode = ReaderMode.paginated,
    this.landing,
  });

  @override
  State<SimpleImageListReader> createState() => _SimpleImageListReaderState();
}

class _SimpleImageListReaderState extends State<SimpleImageListReader>
    with StateDisposeScopeMixin {
  late final ScrollController scrollController;
  late final ListController listController;
  final _pagesKey = GlobalKey<PagedReaderViewState>();
  late final int _initialPage = _findInitialPage();
  late final Observer supplierObserver;
  Player? player;
  bool _ctrlIsPressed = false;
  int _currentIndex = 0;
  Map<int, Future<void>> loadingMap = {};
  late final _position = ValueNotifier<ReaderPosition>(unknownReaderPosition)
    ..disposedBy(scope);
  late final _zoomController = TransformationController()..disposedBy(scope);
  late final _zoomed = ValueNotifier(false)..disposedBy(scope);

  void _updateZoomed() =>
      _zoomed.value = _zoomController.value.getMaxScaleOnAxis() > 1.001;

  void _updatePosition() {
    final fraction = scrollFraction(scrollController);
    if (fraction == null || !listController.isAttached) return;
    final count = widget.sourcedata.links.length;
    final first = listController.visibleRange?.$1 ?? _currentIndex;
    final page = fraction == 1 ? count : first + 1;
    _position.value = (fraction: fraction, label: '$page / $count');
  }

  void play() {
    if (player == null) return;
    if (player!.state.playlist.medias.isNotEmpty &&
        player!.state.playlist.medias[0].extras!['from']! as int <
            _currentIndex &&
        player!.state.playlist.medias[0].extras!['to']! as int >
            _currentIndex) {
      return;
    }
    final audio = widget.sourcedata.audio!
        .where((e) => _currentIndex >= e.from && _currentIndex <= e.to)
        .firstOrNull;
    if (audio == null) return;
    if (player!.state.playlist.medias.isNotEmpty &&
        player!.state.playlist.medias[0].extras!['link']! as Link ==
            audio.link) {
      return;
    }
    player!.open(
      Media(
        resolveProxyUrl(audio.link.url),
        httpHeaders: audio.link.header,
        extras: {'from': audio.from, 'to': audio.to, 'link': audio.link},
      ),
    );
  }

  Future<void> initPlayer() async {
    if (this.player != null) return;
    if (widget.sourcedata.audio?.isEmpty ?? true) return;
    final player = this.player = Player(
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
    if (this.player != player) {
      await handler.dispose();
      return;
    }
    locate<PlayerService>().setSession(handler..disposedBy(scope));
    player.setPlaylistMode(PlaylistMode.loop);
    player.setVolume(psettings.volume.value);
    play();
  }

  void onScroll() {
    final epdata = widget.source.episode.data;
    SessionData.of(context)?.manager.keepSessionAlive();
    if (scrollController.hasClients &&
        scrollController.offset > 0 &&
        scrollController.position.atEdge) {
      widget.source.episode.markFinished();
      return;
    }

    if (listController.isAttached) {
      final position = listController.unobstructedVisibleRange?.$1;
      if (widget.source.episode.hasnext &&
          (listController.visibleRange?.$2 ?? 0) >=
              widget.sourcedata.links.length / 2) {
        widget.supplier.cache.preload(widget.source.episode.next);
      }

      if (position != null && position != _currentIndex) {
        _currentIndex = position;
        if (position != 0) {
          epdata.progress = position.toString();
        }
        play();
        _preloadImages(position);
      }
    }
    if (lastscrollOffset < scrollController.offset - 500) {
      SessionData.of(context)?.manager.keepSessionAlive(saveToDb: true);
      lastscrollOffset = scrollController.offset.toInt();
    }
  }

  void _preloadImages(int position) {
    for (int i = 0; i < 5; i++) {
      if (loadingMap.containsKey(i + position)) {
        continue;
      }
      if (position + i >= widget.sourcedata.links.length) {
        break;
      }
      loadingMap[position + i] = DionImage.preload(
        widget.sourcedata.links[position + i].url,
        headers: widget.sourcedata.links[position + i].header,
      );
    }
  }

  int _findInitialPage() {
    final episode = widget.source.episode;
    final landing = widget.landing?.take(episode);
    if (landing != null) return landing;
    final saved = int.tryParse(episode.data.progress ?? '') ?? 0;
    final atEnd = saved >= widget.sourcedata.links.length - 1;
    return episode.data.finished && atEnd ? 0 : saved;
  }

  void _onPageChanged(int page, int count) {
    final episode = widget.source.episode;
    _zoomController.value = Matrix4.identity();
    _currentIndex = page;
    episode.data.progress = page.toString();
    _position.value = pagePosition(page, count);
    if (page == count - 1) episode.markFinished();
    play();
    _preloadImages(page);
    SessionData.of(context)?.manager.keepSessionAlive(saveToDb: true);
  }

  void _turnPage(int delta) => _pagesKey.currentState?.turn(delta);

  int lastscrollOffset = 0;
  void jumpToProgress() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!listController.isAttached || !scrollController.hasClients) {
        return;
      }
      final epdata = widget.source.episode.data;
      final int pos = int.tryParse(epdata.progress ?? '0') ?? 0;
      _currentIndex = pos;
      if (pos == 0 && !widget.source.episode.hasprev) return;
      listController.jumpToItem(
        index: pos,
        alignment: 0.0,
        scrollController: scrollController,
      );
      if (epdata.finished && pos > 0) _restartIfAtEnd();
    });
  }

  /// A finished chapter saved on its last screen starts over. Only after the
  /// jump does the list know whether the saved image is on that screen.
  void _restartIfAtEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !scrollController.hasClients) return;
      final position = scrollController.position;
      if (position.pixels > 0 && position.extentAfter < 1) {
        _currentIndex = 0;
        scrollController.jumpTo(0);
      }
    });
  }

  @override
  void initState() {
    // Registered first so the scope (which disposes LIFO) releases the
    // player last, after the handlers and listeners that still use it.
    scope.addDispose(() async {
      final player = this.player;
      this.player = null;
      await player?.dispose();
    });
    final epdata = widget.source.episode.data;
    _currentIndex = int.tryParse(epdata.progress ?? '0') ?? 0;

    scrollController = ScrollController(
      onAttach: (position) => jumpToProgress(),
    )..disposedBy(scope);
    listController = ListController()..disposedBy(scope);
    Observer(
      onScroll,
      listController,
      callOnInit: false,
      callIndirectly: false,
    ).disposedBy(scope);
    if (!widget.mode.isPaged) {
      Observer(_updatePosition, scrollController).disposedBy(scope);
    }
    Observer(
      _updateZoomed,
      _zoomController,
      callOnInit: false,
      callIndirectly: false,
    ).disposedBy(scope);

    Observer(() async {
      if (psettings.music.value) {
        await initPlayer();
        safeSetState();
      } else {
        safeSetState(() {
          player?.dispose();
          player = null;
          locate<PlayerService>().clearSession();
        });
      }
    }, psettings.music).disposedBy(scope);
    Observer(() {
      player?.setVolume(psettings.volume.value);
    }, psettings.volume).disposedBy(scope);

    supplierObserver = Observer(jumpToProgress, widget.supplier)
      ..disposedBy(scope);

    KeyObserver((event) {
      if (_ctrlIsPressed != HardwareKeyboard.instance.isControlPressed) {
        setState(() {
          _ctrlIsPressed = HardwareKeyboard.instance.isControlPressed;
        });
      }
      return false;
    }).disposedBy(scope);

    super.initState();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    supplierObserver.swapListener(widget.supplier);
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
    if (!scrollController.hasClients) return;
    final position = scrollController.position;
    final distance = (position.viewportDimension * 0.85).clamp(
      64.0,
      double.infinity,
    );
    scrollController.animateTo(
      (position.pixels + distance).clamp(0.0, position.maxScrollExtent),
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOut,
    );
    SessionData.of(context)?.manager.keepSessionAlive(saveToDb: true);
  }

  void _jumpUp() {
    if (widget.mode.isPaged) return _turnPage(-1);
    if (!scrollController.hasClients) return;
    final position = scrollController.position;
    final distance = (position.viewportDimension * 0.85).clamp(
      64.0,
      double.infinity,
    );
    scrollController.animateTo(
      (position.pixels - distance).clamp(0.0, position.maxScrollExtent),
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOut,
    );
    SessionData.of(context)?.manager.keepSessionAlive(saveToDb: true);
  }

  Widget wrapScreen(BuildContext context, Widget child) {
    return ListenableBuilder(
      listenable: Listenable.merge([psettings.width, psettings.adaptivewidth]),
      builder: (context, child) {
        if (psettings.adaptivewidth.value && context.width < context.height) {
          return child!;
        }
        final width = context.width * (1 - (psettings.width.value / 100));
        final padding = width / 2;
        return child!.paddingOnly(left: padding, right: padding);
      },
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    final episode = widget.source.episode;
    final player = this.player;
    return ValueListenableBuilder(
      valueListenable: _zoomed,
      builder: (context, zoomed, child) => BindingDispatcher(
        swipes: !zoomed,
        actions: [
          ...pageTurnActions(
            mode: widget.mode,
            right: psettings.bindings.pageRight,
            left: psettings.bindings.pageLeft,
            onTurn: _turnPage,
          ),
          BindingAction(
            setting:
                settings.readerSettings.imagelistreader.bindings.nextChapter,
            onTrigger: _nextChapter,
          ),
          BindingAction(
            setting:
                settings.readerSettings.imagelistreader.bindings.prevChapter,
            onTrigger: _prevChapter,
          ),
          BindingAction(
            setting:
                settings.readerSettings.imagelistreader.bindings.toggleBookmark,
            onTrigger: _toggleBookmark,
          ),
          BindingAction(
            setting: settings.readerSettings.imagelistreader.bindings.openNote,
            onTrigger: () => _openNote(),
          ),
          BindingAction(
            setting: settings.readerSettings.imagelistreader.bindings.jumpDown,
            onTrigger: _jumpDown,
          ),
          BindingAction(
            setting: settings.readerSettings.imagelistreader.bindings.jumpUp,
            onTrigger: _jumpUp,
          ),
        ],
        child: child!,
      ),
      child: ReaderFrame(
        episode: episode,
        position: _position,
        settingsPath: '/settings/imagelistreader',
        onToggleBookmark: _toggleBookmark,
        onOpenNote: _openNote,
        contents: (context, close) => ReaderContents(
          items: episodeContents(episode, widget.supplier.jumpToEpisode),
          onSelected: close,
        ),
        display: const [ImageListDisplaySettings()],
        sound: widget.sourcedata.audio?.isNotEmpty ?? false
            ? const [ImageListAudioSettings()]
            : null,
        soundIndicator: player == null
            ? null
            : (openSound) =>
                  MusicIndicator(player: player, onPressed: openSound),
        builder: (context, topBar) => ValueListenableBuilder(
          valueListenable: _zoomed,
          builder: (context, zoomed, _) => widget.mode.isPaged
              ? _buildPages(topBar, zoomed: zoomed)
              : _buildScrollView(topBar, zoomed: zoomed),
        ),
      ),
    );
  }

  Widget _buildPages(Widget topBar, {required bool zoomed}) {
    return ReaderCollapsingTopBar(
      topBar: topBar,
      child: InteractiveViewer(
        transformationController: _zoomController,
        minScale: 1,
        maxScale: 10,
        panEnabled: zoomed,
        scaleEnabled: _ctrlIsPressed || isMobilePlatform,
        trackpadScrollCausesScale: _ctrlIsPressed,
        child: PagedReaderView(
          key: _pagesKey,
          source: widget.source,
          supplier: widget.supplier,
          mode: widget.mode,
          landing: widget.landing,
          pages: _imagePages,
          initialPage: _initialPage,
          onPageChanged: _onPageChanged,
          swipeable: !zoomed && !_ctrlIsPressed,
        ),
      ),
    );
  }

  ReaderPages? _imagePages(SourcePath path) {
    final source = path.source;
    if (source is! Source_Imagelist) return null;
    final images = source.links;
    if (images.isEmpty) {
      return (count: 1, builder: (_, _) => const SizedBox.expand());
    }
    return (
      count: images.length,
      builder: (context, page) => ReaderMargin(
        margin: psettings.margin,
        child: Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.paddingOf(context).bottom,
          ),
          child: wrapScreen(
            context,
            makeImage(context, images[page], path.episode, fit: BoxFit.contain),
          ),
        ),
      ),
    );
  }

  Widget _buildScrollView(Widget topBar, {required bool zoomed}) {
    final episode = widget.source.episode;
    final images = widget.sourcedata.links;
    return ReaderCollapsingTopBar(
      topBar: zoomed ? topBar : null,
      child: InteractiveViewer(
        transformationController: _zoomController,
        minScale: 0.1,
        maxScale: 10,
        panAxis: PanAxis.horizontal,
        scaleEnabled: _ctrlIsPressed,
        trackpadScrollCausesScale: _ctrlIsPressed,
        child: CustomScrollView(
          controller: scrollController,
          physics: _ctrlIsPressed
              ? const NeverScrollableScrollPhysics()
              : const ClampingScrollPhysics(),
          slivers: [
            if (zoomed)
              SliverToBoxAdapter(
                child: SizedBox(
                  height: kToolbarHeight + MediaQuery.paddingOf(context).top,
                ),
              )
            else
              topBar,
            if (episode.hasprev)
              SliverToBoxAdapter(
                child: DionTextbutton(
                  onPressed: _prevChapter,
                  child: const Text('Previous')
                      .paddingSymmetric(vertical: DionSpacing.lg),
                ),
              ),
            ReaderMargin(
              margin: psettings.margin,
              sliver: true,
              child: SuperSliverList.builder(
                layoutKeptAliveChildren: true,
                delayPopulatingCacheArea: false,
                listController: listController,
                itemBuilder: (context, index) => wrapScreen(
                  context,
                  makeImage(context, images[index], episode),
                ),
                itemCount: images.length,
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
        ),
      ),
    );
  }

  Widget makeImage(
    BuildContext context,
    Link image,
    EpisodePath episode, {
    BoxFit fit = BoxFit.fitWidth,
  }) {
    final canSave = episode.entry is EntrySaved;
    return ContextMenu(
      active: canSave,
      contextItems: [
        ContextMenuItem(
          label: 'Save Image',
          onTap: () async {
            if (episode.entry is! EntrySaved) return;
            episode.data.images.add(
              SavedImage(
                url: image.url,
                headers: image.header,
                savedAt: DateTime.now(),
              ),
            );
            await episode.save();
            // Keep a permanent copy; the expiring image cache would lose it.
            unawaited(
              locate<ImageStoreService>().storeLink(
                ImageStoreKind.quoteImage,
                image,
              ),
            );
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('Image saved'),
                  duration: Duration(seconds: 2),
                ),
              );
            }
          },
        ),
      ],
      child: DionImage(
        imageUrl: image.url,
        boxFit: fit,
        httpHeaders: image.header,
        shouldAnimate: false,
        loadingBuilder: (context) => Container(
          height: context.height * 1.2,
          color: context.surfaceMuted,
        ).applyShimmer(),
      ),
    );
  }
}
