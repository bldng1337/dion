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
import 'package:dionysos/utils/log.dart';
import 'package:dionysos/utils/media_tls.dart';
import 'package:dionysos/utils/media_type.dart';
import 'package:dionysos/utils/observer.dart';
import 'package:dionysos/utils/open_url.dart';
import 'package:dionysos/utils/service.dart';
import 'package:dionysos/views/note/note_editor.dart';
import 'package:dionysos/views/view/chapters/chapter_controller.dart';
import 'package:dionysos/views/view/chapters/chapter_markers.dart';
import 'package:dionysos/views/view/chapters/chapter_progress_bar.dart';
import 'package:dionysos/views/view/chapters/chapter_sheet.dart';
import 'package:dionysos/views/view/resume.dart';
import 'package:dionysos/views/view/session.dart';
import 'package:dionysos/widgets/binding_dispatcher.dart';
import 'package:dionysos/widgets/buttons/iconbutton.dart';
import 'package:dionysos/widgets/dropdown/single_dropdown.dart';
import 'package:dionysos/widgets/errordisplay.dart';
import 'package:dionysos/widgets/image.dart';
import 'package:dionysos/widgets/progress.dart';
import 'package:dionysos/widgets/scaffold.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show Icons;
import 'package:flutter/widgets.dart';
import 'package:flutter_dispose_scope/flutter_dispose_scope.dart';
import 'package:go_router/go_router.dart';
import 'package:inline_result/inline_result.dart';
import 'package:media_kit/media_kit.dart';

class SimpleAudioListener extends StatefulWidget {
  final SourceSupplier source;
  const SimpleAudioListener({super.key, required this.source});

  @override
  State<SimpleAudioListener> createState() => _SimpleAudioListenerState();
}

class _SimpleAudioListenerState extends State<SimpleAudioListener>
    with StateDisposeScopeMixin {
  Player? player;
  Observer? sourceObserver;
  ChapterController? chapterController;
  Source_Audio? currentAudio;
  final ValueNotifier<int> streamIndex = ValueNotifier(0);
  Object? exception;
  bool loading = false;

  int _loadGeneration = 0;
  int _openGeneration = 0;

  int getStreamIndex() {
    if ((currentAudio?.sources.length ?? 0) <= streamIndex.value) {
      return 0;
    }
    return streamIndex.value;
  }

  Future<void> initPlayer() async {
    try {
      await _setupPlayer();
    } catch (e, s) {
      logger.e('Failed to initialize audio player', error: e, stackTrace: s);
      if (mounted) {
        setState(() {
          exception = e;
        });
      }
    }
  }

  Future<void> _setupPlayer() async {
    final player = Player(
      configuration: const PlayerConfiguration(
        logLevel: kDebugMode ? MPVLogLevel.debug : MPVLogLevel.info,
        title: 'dion',
      ),
    );
    this.player = player;
    await applyTlsVerification(player);
    _progressStream = _buildProgressStream(player);
    chapterController = ChapterController(
      player: player,
      autoSkip: settings.audioBookSettings.chapters,
    )..disposedBy(scope);
    sourceObserver = Observer(
      () async {
        final generation = ++_loadGeneration;
        if (mounted) {
          setState(() {
            loading = true;
          });
        }
        final res = await widget.source.cache.get(widget.source.episode);
        if (generation != _loadGeneration) return;
        if (res.isFailure) {
          if (mounted) {
            setState(() {
              exception = res.exceptionOrNull;
            });
          }
          return;
        }
        final source = res.getOrThrow;
        if (source.source is! Source_Audio) {
          if (mounted) {
            setState(() {
              exception = Exception(
                'Unexpected Type Expected Source_Audio got ${source.source.runtimeType}',
              );
            });
          }
          return;
        }
        if ((source.source as Source_Audio).sources.isEmpty) {
          if (mounted) {
            setState(() {
              exception = Exception('The extension returned no audio streams');
            });
          }
          return;
        }
        final startduration = Duration(
          milliseconds: int.tryParse(source.episode.data.progress ?? '0') ?? 0,
        );
        if (mounted) {
          setState(() {
            exception = null;
            currentAudio = source.source as Source_Audio;
          });
        }
        final stream = currentAudio!.sources[getStreamIndex()];
        logger.d('Opening audio stream at position $startduration');
        _openGeneration = generation;
        await player.open(
          Media(
            resolveProxyUrl(stream.url.url),
            httpHeaders: stream.url.header,
            start: startduration,
          ),
        );
        if (generation != _loadGeneration) return;
        if (source.episode.data.finished) {
          unawaited(
            restartIfAtEnd(
              player,
              startduration,
              isCurrent: () => mounted && generation == _loadGeneration,
            ),
          );
        }
        unawaited(
          chapterController?.onMediaOpened(chapters: currentAudio!.chapters),
        );
        if (mounted) {
          setState(() {
            loading = false;
          });
        }
      },
      widget.source,
      callIndirectly: false,
    )..disposedBy(scope);

    Observer(
      () async {
        final audio = currentAudio;
        if (audio == null) return;
        if (mounted) {
          setState(() {
            loading = true;
          });
        }
        final startduration = player.state.position;
        final stream = audio.sources[getStreamIndex()];
        _openGeneration = _loadGeneration;
        await player.open(
          Media(
            resolveProxyUrl(stream.url.url),
            httpHeaders: stream.url.header,
            start: startduration,
          ),
        );
        unawaited(chapterController?.onMediaOpened(chapters: audio.chapters));
        if (mounted) {
          setState(() {
            loading = false;
          });
          SessionData.of(context)?.manager.keepSessionAlive(saveToDb: true);
        }
      },
      streamIndex,
      callOnInit: false,
      callIndirectly: false,
    ).disposedBy(scope);

    final handler = await AudioPlayerHandler.create(
      widget.source,
      player,
      gonext: () {
        if (mounted) {
          widget.source.episode.goNext(widget.source);
        }
      },
      goprev: () {
        if (mounted) {
          widget.source.episode.goPrev(widget.source);
        }
      },
    );
    if (!mounted) {
      // The view was disposed while the handler was created; dispose it so
      // its source listener and stream subscriptions do not leak
      // (disposedBy would throw on the already-disposed scope).
      await handler.dispose();
      return;
    }
    locate<PlayerService>().setSession(handler..disposedBy(scope));
    Observer(
      () {
        player.setVolume(settings.audioBookSettings.volume.value);
      },
      settings.audioBookSettings.volume,
      callIndirectly: false,
    ).disposedBy(scope);
    Observer(
      () {
        player.setRate(settings.audioBookSettings.speed.value);
      },
      settings.audioBookSettings.speed,
      callIndirectly: false,
    ).disposedBy(scope);
    Observer(
      () => applyTlsVerification(player),
      settings.network.allowInsecureHttps,
      callOnInit: false,
      callIndirectly: false,
    ).disposedBy(scope);
    await player.setPlaylistMode(PlaylistMode.none);
    if (!mounted) return;

    player.stream.completed
        .listen((event) {
          if (!event) {
            return;
          }
          if (!mounted) {
            return;
          }
          if (player.state.playlist.index <
              player.state.playlist.medias.length - 1) {
            return;
          }
          if (loading) return;
          final episode = widget.source.episode;
          if (episode.hasnext) {
            episode.goNext(widget.source);
          } else {
            episode.markFinished();
          }
        })
        .disposedBy(scope);
    player.stream.position
        .listen((event) {
          if (mounted == false) return;
          if (loading) return;
          if (exception != null) {
            setState(() => exception = null);
          }
          SessionData.of(context)?.manager.keepSessionAlive();
          widget.source.episode.data.progress = '${event.inMilliseconds}';
          final secs = event.inSeconds;
          if (secs != 0 && secs % 5 == 0) {
            SessionData.of(context)?.manager.keepSessionAlive(saveToDb: true);
          }
          final total = player.state.duration.inMilliseconds;
          if (widget.source.episode.hasnext &&
              total > 0 &&
              event.inMilliseconds / total > 0.5) {
            widget.source.cache.preload(widget.source.episode.next);
          }
        })
        .disposedBy(scope);
    player.stream.log
        .listen((log) {
          if (!isTlsFailure(log)) return;
          if (_openGeneration != _loadGeneration) return;
          if (!mounted) return;
          setState(() {
            exception = tlsFailureException(log);
          });
        })
        .disposedBy(scope);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    sourceObserver?.swapListener(widget.source);
  }

  @override
  void initState() {
    scope.addDispose(() async {
      await player?.dispose();
    });
    streamIndex.disposedBy(scope);
    initPlayer();
    super.initState();
  }

  @override
  void dispose() {
    widget.source.episode.save();
    super.dispose();
  }

  Future<void> _playPause() async {
    await player?.playOrPause();
    if (!mounted) return;
    SessionData.of(context)?.manager.keepSessionAlive(saveToDb: true);
  }

  void _seekBy(int milliseconds) {
    final player = this.player;
    if (player == null) return;
    final target = player.state.position + Duration(milliseconds: milliseconds);
    final duration = player.state.duration;
    // An unknown duration (still loading) is zero; clamping to it would jump
    // to the start.
    final clamped = target < Duration.zero
        ? Duration.zero
        : duration > Duration.zero && target > duration
        ? duration
        : target;
    player.seek(clamped);
    widget.source.episode.data.progress = '${clamped.inMilliseconds}';
    SessionData.of(context)?.manager.keepSessionAlive(saveToDb: true);
  }

  void _seekForward() => _seekBy(5000);

  void _seekBackward() => _seekBy(-5000);

  Future<void> _nextChapter() async {
    if (chapterController != null && await chapterController!.nextChapter()) {
      return;
    }
    if (!widget.source.episode.hasnext) return;
    widget.source.episode.goNext(widget.source);
  }

  Future<void> _prevChapter() async {
    if (chapterController != null && await chapterController!.prevChapter()) {
      return;
    }
    if (!widget.source.episode.hasprev) return;
    widget.source.episode.goPrev(widget.source);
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

  String getTitle(Player player) {
    if (player.state.playlist.medias.isEmpty ||
        player.state.playlist.medias.length <= player.state.playlist.index) {
      return widget.source.episode.name;
    }
    final title =
        player
                .state
                .playlist
                .medias[player.state.playlist.index]
                .extras?['title']
            as String?;
    if (title == null || title == 'default') {
      return widget.source.episode.name;
    }
    return title;
  }

  Stream<void> _progressStream = const Stream<void>.empty();

  Stream<void> _buildProgressStream(Player p) {
    final controller = StreamController<void>.broadcast()..disposedBy(scope);
    final subs = <StreamSubscription<dynamic>>[];
    void addPeers() {
      for (final stream in [
        p.stream.duration,
        p.stream.position,
        p.stream.buffer,
      ]) {
        subs.add(
          stream.listen((event) {
            if (!controller.isClosed) controller.add(null);
          }),
        );
      }
    }

    void cancelAll() {
      for (final s in subs) {
        s.cancel();
      }
      subs.clear();
    }

    controller.onListen = addPeers;
    controller.onCancel = cancelAll;
    return controller.stream;
  }

  @override
  Widget build(BuildContext context) {
    final player = this.player;
    if (exception != null) {
      return NavScaff(
        title: Text('Error loading ${widget.source.episode.name}'),
        child: ErrorDisplay(
          e: exception,
          actions: [ErrorAction(label: 'Retry', onTap: widget.source.retry)],
        ),
      );
    }
    if (currentAudio == null || player == null) {
      return const NavScaff(
        title: Text('Loading...'),
        child: Center(child: DionProgressBar()),
      );
    }
    final epdata = widget.source.episode.data;
    return NavScaff(
      actions: [
        DionIconbutton(
          tooltip: epdata.bookmark ? 'Remove Bookmark' : 'Add Bookmark',
          icon: Icon(epdata.bookmark ? Icons.bookmark : Icons.bookmark_border),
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
            tooltip:
                '${widget.source.episode.entry.mediaType.episodeName} Note',
            icon: Icon(
              epdata.note == null
                  ? Icons.sticky_note_2_outlined
                  : Icons.sticky_note_2,
            ),
            onPressed: _openNote,
          ),
        ListenableBuilder(
          listenable: chapterController!,
          builder: (context, _) {
            if (!chapterController!.hasChapters) {
              return const SizedBox.shrink();
            }
            return DionIconbutton(
              tooltip: 'Chapters',
              icon: const Icon(Icons.format_list_numbered),
              onPressed: () => showChapterSheet(context, chapterController!),
            );
          },
        ),
        DionIconbutton(
          tooltip: 'Open in Browser',
          icon: const Icon(Icons.open_in_browser),
          onPressed: () => openExternalUrl(widget.source.episode.episode.url),
        ),
        DionIconbutton(
          tooltip: 'Settings',
          icon: const Icon(Icons.settings),
          onPressed: () => context.push('/settings/audiolistener'),
        ),
      ],
      title: StreamBuilder(
        stream: player.stream.playlist,
        builder: (context, snapshot) {
          if (!snapshot.hasData) return Text(widget.source.episode.name);
          return Text(getTitle(player));
        },
      ),
      child: BindingDispatcher(
        actions: [
          BindingAction(
            setting: settings.audioBookSettings.bindings.playPause,
            onTrigger: _playPause,
          ),
          BindingAction(
            setting: settings.audioBookSettings.bindings.seekForward,
            onTrigger: _seekForward,
          ),
          BindingAction(
            setting: settings.audioBookSettings.bindings.seekBackward,
            onTrigger: _seekBackward,
          ),
          BindingAction(
            setting: settings.audioBookSettings.bindings.nextChapter,
            onTrigger: _nextChapter,
          ),
          BindingAction(
            setting: settings.audioBookSettings.bindings.prevChapter,
            onTrigger: _prevChapter,
          ),
          BindingAction(
            setting: settings.audioBookSettings.bindings.toggleBookmark,
            onTrigger: _toggleBookmark,
          ),
          BindingAction(
            setting: settings.audioBookSettings.bindings.openNote,
            onTrigger: () => _openNote(),
          ),
        ],
        child: Container(
          margin: const EdgeInsets.all(20),
          child: Column(
            children: [
              Expanded(
                // The skip pill floats over the cover instead of sitting in the
                // controls column, so its appearance never shifts the layout.
                child: Stack(
                  children: [
                    Center(
                      child: DionImage(
                        imageUrl: widget.source.episode.cover?.url,
                        httpHeaders: widget.source.episode.cover?.header,
                      ).paddingOnly(bottom: 10),
                    ),
                    Positioned(
                      right: DionSpacing.sm,
                      bottom: DionSpacing.sm,
                      child: ChapterSkipButton(controller: chapterController!),
                    ),
                  ],
                ),
              ),
              if (loading)
                50.0.heightBox
              else
                Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      StreamBuilder(
                        stream: _progressStream,
                        builder: (context, snapshot) {
                          return Semantics(
                            label: 'Playback position',
                            value:
                                '${player.state.position.inMinutes}:${(player.state.position.inSeconds % 60).toString().padLeft(2, '0')}'
                                ' of '
                                '${player.state.duration.inMinutes}:${(player.state.duration.inSeconds % 60).toString().padLeft(2, '0')}',
                            child: ChapterProgressBar(
                              controller: chapterController!,
                              progress: player.state.position,
                              total: player.state.duration,
                              buffered: player.state.buffer,
                              onSeek: (value) {
                                player.seek(value);
                                widget.source.episode.data.progress =
                                    '${value.inMilliseconds}';
                                SessionData.of(context)?.manager
                                    .keepSessionAlive(saveToDb: true);
                              },
                            ),
                          );
                        },
                      ),
                      ListenableBuilder(
                        listenable: chapterController!,
                        builder: (context, _) {
                          final chapter = chapterController!.currentChapter;
                          if (!chapterController!.hasChapters ||
                              chapter == null) {
                            return const SizedBox.shrink();
                          }
                          return Padding(
                            padding: const EdgeInsets.only(top: DionSpacing.xs),
                            child: Text(
                              chapter.title,
                              textAlign: TextAlign.center,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.theme.textTheme.bodySmall
                                  ?.copyWith(
                                    color: context
                                        .theme
                                        .colorScheme
                                        .onSurfaceVariant,
                                  ),
                            ),
                          );
                        },
                      ),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          DionIconbutton(
                            tooltip: 'Previous Chapter',
                            icon: const Icon(Icons.skip_previous),
                            onPressed: () async {
                              if (chapterController != null &&
                                  await chapterController!.prevChapter()) {
                                return;
                              }
                              if (player.state.playlist.index == 0) {
                                if (mounted) {
                                  widget.source.episode.goPrev(widget.source);
                                }
                                return;
                              }
                              await player.previous();
                            },
                          ),
                          DionIconbutton(
                            tooltip: 'Seek Backward',
                            icon: const Icon(Icons.navigate_before),
                            onPressed: _seekBackward,
                          ),
                          StreamBuilder(
                            stream: player.stream.playing,
                            initialData: player.state.playing,
                            builder: (context, snapshot) {
                              final data =
                                  snapshot.data ?? player.state.playing;
                              final icon = data
                                  ? Icons.pause
                                  : Icons.play_arrow;
                              return DionIconbutton(
                                tooltip: data ? 'Pause' : 'Play',
                                icon: Icon(icon),
                                onPressed: () async {
                                  await player.playOrPause();
                                  if (context.mounted) {
                                    SessionData.of(context)?.manager
                                        .keepSessionAlive(saveToDb: true);
                                  }
                                },
                              );
                            },
                          ),
                          DionIconbutton(
                            tooltip: 'Seek Forward',
                            icon: const Icon(Icons.navigate_next),
                            onPressed: _seekForward,
                          ),
                          DionIconbutton(
                            tooltip: 'Next Chapter',
                            icon: const Icon(Icons.skip_next),
                            onPressed: () async {
                              if (chapterController != null &&
                                  await chapterController!.nextChapter()) {
                                return;
                              }
                              if (player.state.playlist.index ==
                                  player.state.playlist.medias.length - 1) {
                                if (mounted) {
                                  widget.source.episode.goNext(widget.source);
                                }
                                return;
                              }
                              await player.next();
                            },
                          ),
                          if (currentAudio!.sources.length > 1)
                            DionDropdown(
                              items: currentAudio!.sources.indexed
                                  .map(
                                    (item) => DionDropdownItem(
                                      value: item.$1,
                                      label:
                                          '${item.$2.name} (${item.$2.lang})',
                                    ),
                                  )
                                  .toList(),
                              value: getStreamIndex(),
                              onChanged: (val) {
                                if (val == null) return;
                                streamIndex.value = val;
                              },
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
