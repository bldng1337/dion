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
import 'package:dionysos/utils/open_url.dart';
import 'package:dionysos/utils/safe_set_state.dart';
import 'package:dionysos/utils/service.dart';
import 'package:dionysos/views/note/note_editor.dart';
import 'package:dionysos/views/view/session.dart';
import 'package:dionysos/widgets/binding_dispatcher.dart';
import 'package:dionysos/widgets/buttons/iconbutton.dart';
import 'package:dionysos/widgets/buttons/textbutton.dart';
import 'package:dionysos/widgets/context_menu.dart';
import 'package:dionysos/widgets/image.dart';
import 'package:dionysos/widgets/progress.dart';
import 'package:dionysos/widgets/scaffold.dart';
import 'package:dionysos/widgets/text_scroll.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart'
    show Colors, Icons, ScaffoldMessenger, SliverAppBar, SnackBar;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_dispose_scope/flutter_dispose_scope.dart';
import 'package:go_router/go_router.dart';
import 'package:media_kit/media_kit.dart';
import 'package:super_sliver_list/super_sliver_list.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

final psettings = settings.readerSettings.imagelistreader;

class SimpleImageListReader extends StatefulWidget {
  final SourcePath source;
  final SourceSupplier supplier;
  Source_Imagelist get sourcedata => source.source as Source_Imagelist;
  const SimpleImageListReader({
    super.key,
    required this.source,
    required this.supplier,
  });

  @override
  State<SimpleImageListReader> createState() => _SimpleImageListReaderState();
}

class _SimpleImageListReaderState extends State<SimpleImageListReader>
    with StateDisposeScopeMixin {
  late final ScrollController scrollController;
  late final ListController listController;
  late final Observer supplierObserver;
  Player? player;
  bool _ctrlIsPressed = false;
  int _currentIndex = 0;
  Map<int, Future<void>> loadingMap = {};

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
    if (player != null) return;
    if (widget.sourcedata.audio?.isEmpty ?? true) return;
    player = Player(
      configuration: const PlayerConfiguration(
        title: 'dion',
        logLevel: kDebugMode ? MPVLogLevel.debug : MPVLogLevel.info,
      ),
    );
    final handler = await AudioPlayerHandler.create(
      widget.supplier,
      player!,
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
      await player!.dispose();
      player = null;
      return;
    }
    locate<PlayerService>().setSession(handler..disposedBy(scope));
    player!.setPlaylistMode(PlaylistMode.loop);
    player!.setVolume(psettings.volume.value);
    play();
  }

  void onScroll() {
    final epdata = widget.source.episode.data;
    SessionData.of(context)?.manager.keepSessionAlive();
    if (scrollController.hasClients &&
        scrollController.offset > 0 &&
        scrollController.position.atEdge) {
      if (epdata.finished) return;
      epdata.finished = true;
      widget.source.episode.save();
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
    }
    if (lastscrollOffset < scrollController.offset - 500) {
      SessionData.of(context)?.manager.keepSessionAlive(saveToDb: true);
      lastscrollOffset = scrollController.offset.toInt();
    }
  }

  int lastscrollOffset = 0;
  void jumpToProgress() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!listController.isAttached || !scrollController.hasClients) {
        return;
      }
      final epdata = widget.source.episode.data;
      final int pos = int.tryParse(epdata.progress ?? '0') ?? 0;
      _currentIndex = pos;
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

    WakelockPlus.toggle(enable: true);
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
    final epdata = widget.source.episode.data;
    final images = widget.sourcedata.links;
    return NavScaff(
      showNavbar: false,
      child: BindingDispatcher(
        actions: [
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
        child: ScrollConfiguration(
          behavior: ScrollConfiguration.of(context).copyWith(),
          child: InteractiveViewer(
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
                SliverAppBar(
                  floating: true,
                  title: DionTextScroll(widget.source.name),
                  actions: [
                    if (player != null)
                      StreamBuilder(
                        stream: player!.stream.playing,
                        builder: (context, snapshot) => Stack(
                          alignment: Alignment.center,
                          fit: StackFit.passthrough,
                          children: [
                            DionIconbutton(
                              tooltip: (snapshot.data ?? false)
                                  ? 'Pause'
                                  : 'Play',
                              icon: Icon(
                                (snapshot.data ?? false)
                                    ? Icons.pause
                                    : Icons.play_arrow,
                              ),
                              onPressed: () async {
                                if (player!.state.playing) {
                                  await player!.pause();
                                } else {
                                  await player!.play();
                                }
                              },
                            ),
                            Positioned(
                              bottom: 0,
                              child: StreamBuilder(
                                stream: player!.stream.position,
                                builder: (context, snapshot) {
                                  final position =
                                      snapshot.data ?? Duration.zero;
                                  final total = player!.state.duration;
                                  if (total == Duration.zero) {
                                    return const SizedBox.shrink();
                                  }
                                  return SizedBox(
                                    width: DionSpacing.xl,
                                    height: 2,
                                    child: DionProgressBar(
                                      type: DionProgressType.linear,
                                      value: position.inMilliseconds.toDouble(),
                                      max: total.inMilliseconds.toDouble(),
                                      color: Colors.white,
                                    ),
                                  );
                                },
                              ),
                            ),
                          ],
                        ),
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
                      onPressed: () async {
                        epdata.bookmark = !epdata.bookmark;
                        await widget.source.episode.save();
                        if (mounted) {
                          setState(() {});
                        }
                      },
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
                      onPressed: () =>
                          openExternalUrl(widget.source.episode.episode.url),
                    ),
                    DionIconbutton(
                      tooltip: 'Settings',
                      icon: const Icon(Icons.settings),
                      onPressed: () =>
                          context.push('/settings/imagelistreader'),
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
                SuperSliverList.builder(
                  layoutKeptAliveChildren: true,
                  delayPopulatingCacheArea: false,
                  listController: listController,
                  itemBuilder: (context, index) =>
                      wrapScreen(context, makeImage(context, images[index])),
                  itemCount: images.length,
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
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget makeImage(BuildContext context, Link image) {
    final canSave = widget.source.episode.entry is EntrySaved;
    return ContextMenu(
      active: canSave,
      contextItems: [
        ContextMenuItem(
          label: 'Save Image',
          onTap: () async {
            final ep = widget.source.episode;
            if (ep.entry is! EntrySaved) return;
            ep.data.images.add(
              SavedImage(
                url: image.url,
                headers: image.header,
                savedAt: DateTime.now(),
              ),
            );
            await ep.save();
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
        boxFit: BoxFit.fitWidth,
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
