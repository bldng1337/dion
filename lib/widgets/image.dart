import 'dart:math';
import 'dart:ui';

import 'package:awesome_extensions/awesome_extensions.dart';
import 'package:dionysos/main.dart';
import 'package:dionysos/service/cache.dart';
import 'package:dionysos/service/extension.dart'
    hide Alignment, CrossAxisAlignment, MainAxisSize, StackFit;
import 'package:dionysos/service/image_store.dart';
import 'package:dionysos/service/network.dart';
import 'package:dionysos/utils/design_tokens.dart';
import 'package:dionysos/utils/file_utils.dart';
import 'package:dionysos/utils/log.dart';
import 'package:dionysos/utils/open_url.dart';
import 'package:dionysos/utils/safe_set_state.dart';
import 'package:dionysos/utils/service.dart';
import 'package:dionysos/utils/share.dart';
import 'package:dionysos/utils/toast.dart';
import 'package:dionysos/widgets/buttons/clickable.dart';
import 'package:dionysos/widgets/buttons/iconbutton.dart';
import 'package:dionysos/widgets/container/badge.dart';
import 'package:dionysos/widgets/errordisplay.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_dispose_scope/flutter_dispose_scope.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:rdion_runtime/rdion_runtime.dart' as rust;

bool isSvgSource(String url) {
  final path = url.split('?').first.split('#').first;
  return path.toLowerCase().endsWith('.svg');
}

class DionImage extends StatefulWidget {
  final String? imageUrl;
  final double? width;
  final double? height;

  final double? cacheWidth;
  final double? cacheHeight;
  final Map<String, String>? httpHeaders;
  final FilterQuality? filterQuality;
  final BoxFit? boxFit;
  final bool shouldAnimate;
  final bool hasPopup;

  final List<Widget> Function(BuildContext context)? popupActions;
  final Function()? onTap;
  final BorderRadiusGeometry? borderRadius;
  // final String? cacheKey;
  final Widget? errorWidget;
  final Color? color;
  final Alignment? alignment;
  final Widget Function(BuildContext context)? loadingBuilder;
  final String? semanticLabel;

  const DionImage({
    super.key,
    required this.imageUrl,
    this.width,
    this.height,
    this.cacheWidth,
    this.cacheHeight,
    this.boxFit,
    this.errorWidget,
    this.color,
    this.alignment,
    this.httpHeaders,
    this.filterQuality,
    this.loadingBuilder,
    this.shouldAnimate = true,
    this.borderRadius,
    this.hasPopup = false,
    this.popupActions,
    this.onTap,
    this.semanticLabel,
  }) : assert(
         (hasPopup ^ (onTap != null)) || (hasPopup == false && onTap == null),
       );

  factory DionImage.fromLink({
    Link? link,
    double? width,
    double? height,
    double? cacheWidth,
    double? cacheHeight,
    FilterQuality? filterQuality,
    BoxFit? boxFit,
    bool shouldAnimate = true,
    bool hasPopup = false,
    List<Widget> Function(BuildContext context)? popupActions,
    Function()? onTap,
    BorderRadiusGeometry? borderRadius,
    Widget? errorWidget,
    Color? color,
    Alignment? alignment,
    Widget Function(BuildContext context)? loadingBuilder,
    String? semanticLabel,
  }) => DionImage(
    imageUrl: link?.url,
    httpHeaders: link?.header,
    width: width,
    height: height,
    cacheWidth: cacheWidth,
    cacheHeight: cacheHeight,
    filterQuality: filterQuality,
    boxFit: boxFit,
    shouldAnimate: shouldAnimate,
    hasPopup: hasPopup,
    popupActions: popupActions,
    onTap: onTap,
    borderRadius: borderRadius,
    errorWidget: errorWidget,
    color: color,
    alignment: alignment,
    loadingBuilder: loadingBuilder,
    semanticLabel: semanticLabel,
  );

  @override
  _DionImageState createState() => _DionImageState();

  static Future<void> preload(
    String url, {
    Map<String, String>? headers,
  }) async {
    if (url.startsWith('mihon:')) {
      //We ignore mihon scheme urls
      return;
    }
    final store = ImageStoreService.maybeStored(url);
    if (isSvgSource(url)) {
      if (store != null) {
        // Stored SVGs load from disk in [_DionSvgImage]; nothing to warm.
        return;
      }
      // SVGs are not [ImageProvider]s, so just warm the cache.
      final cache = locate<CacheService>().imgcache;
      await cache
          .getFileStream(url, headers: headers)
          .where((e) => e is FileInfo)
          .last;
      return;
    }
    await precacheImage(
      DionNetworkImage(url, httpHeaders: headers),
      navigatorKey.currentContext!,
    );
  }
}

@immutable
class DionNetworkImage extends ImageProvider<DionNetworkImage> {
  final String url;
  final Map<String, String>? httpHeaders;

  /// The scale to place in the [ImageInfo] object of the image.
  final double scale;

  const DionNetworkImage(this.url, {this.httpHeaders, this.scale = 1.0});

  @override
  int get hashCode => Object.hash(
    url,
    scale,
    httpHeaders == null
        ? null
        : Object.hashAllUnordered(
            httpHeaders!.entries.map((e) => Object.hash(e.key, e.value)),
          ),
  );

  @override
  bool operator ==(Object other) {
    if (other.runtimeType != runtimeType) {
      return false;
    }
    return other is DionNetworkImage &&
        other.url == url &&
        other.scale == scale &&
        mapEquals(other.httpHeaders, httpHeaders);
  }

  @override
  ImageStreamCompleter loadImage(
    DionNetworkImage key,
    ImageDecoderCallback decode,
  ) {
    return MultiFrameImageStreamCompleter(
      codec: _loadAsync(key, decode: decode),
      scale: key.scale,
      debugLabel: key.url,
      informationCollector: () => <DiagnosticsNode>[
        ErrorDescription('URL: $url'),
      ],
    );
  }

  @override
  Future<DionNetworkImage> obtainKey(ImageConfiguration configuration) {
    return SynchronousFuture<DionNetworkImage>(this);
  }

  @override
  String toString() =>
      '${objectRuntimeType(this, 'DionNetworkImage')}("$url", scale: ${scale.toStringAsFixed(1)})';

  Future<Codec> _loadAsync(
    DionNetworkImage key, {
    required Future<Codec> Function(ImmutableBuffer buffer) decode,
  }) async {
    assert(key == this);
    if (isFileUrl(url)) {
      return decode(await ImmutableBuffer.fromFilePath(fileFromUrl(url).path));
    }
    // Permanent store wins over the expiring cache so saved images keep
    // working offline without a second network download.
    final stored = ImageStoreService.maybeStored(url);
    if (stored != null) {
      return decode(await ImmutableBuffer.fromFilePath(stored.path));
    }
    final cache = locate<CacheService>().imgcache;
    final fileinfo = await cache
        .getFileStream(url, headers: httpHeaders)
        .where((e) => e is FileInfo)
        .last;
    final file = (fileinfo as FileInfo).file;
    final int lengthInBytes = await file.length();
    if (lengthInBytes == 0) {
      // The file may become available later.
      PaintingBinding.instance.imageCache.evict(key);
      throw StateError('$file is empty and cannot be loaded as an image.');
    }
    return decode(await ImmutableBuffer.fromFilePath(file.path));
  }
}

class _DionImageState extends State<DionImage> with StateDisposeScopeMixin {
  Key? _imageKey;

  @override
  Widget build(BuildContext context) {
    if (widget.borderRadius == null) {
      return buildClickable(context);
    }
    return ClipRRect(
      borderRadius: widget.borderRadius!,
      child: buildClickable(context),
    );
  }

  Widget buildClickable(BuildContext context) {
    if (widget.onTap != null) {
      return Clickable(onTap: widget.onTap, child: buildImage(context));
    }
    if (widget.hasPopup) {
      return Clickable(
        onTap: () {
          showDialog(
            context: context,
            builder: (context) => Dialog.fullscreen(
              backgroundColor: Colors.transparent,
              child: GestureDetector(
                child: Stack(
                  alignment: Alignment.bottomCenter,
                  children: [
                    InteractiveViewer(
                      minScale: 0.1,
                      maxScale: 10,
                      child: buildImage(context, fullscreen: true),
                    ),
                    DionBadge(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          DionIconbutton(
                            tooltip: 'Close',
                            onPressed: () {
                              Navigator.pop(context);
                            },
                            icon: const Icon(Icons.close),
                          ),
                          DionIconbutton(
                            tooltip: 'Share Image',
                            onPressed: () async {
                              try {
                                final file =
                                    ImageStoreService.maybeStored(
                                      widget.imageUrl!,
                                    ) ??
                                    (await locate<CacheService>().imgcache
                                                .getFileStream(
                                                  widget.imageUrl!,
                                                  headers: widget.httpHeaders,
                                                )
                                                .where((e) => e is FileInfo)
                                                .last
                                            as FileInfo)
                                        .file;
                                file.share();
                              } catch (e, stack) {
                                logger.e(
                                  'Failed to share image',
                                  error: e,
                                  stackTrace: stack,
                                );
                                showToast(
                                  'Could not load the image to share',
                                  rust.ToastKind.error,
                                );
                              }
                            },
                            icon: const Icon(Icons.share),
                          ),
                          DionIconbutton(
                            tooltip: 'Open in Browser',
                            onPressed: () async {
                              await openExternalUrl(
                                resolveProxyUrl(widget.imageUrl!),
                              );
                            },
                            icon: const Icon(Icons.open_in_browser),
                          ),
                          ...?widget.popupActions?.call(context),
                        ],
                      ),
                    ).paddingOnly(bottom: 5),
                  ],
                ).paddingAll(20),
                onTap: () {
                  Navigator.pop(context);
                },
              ),
            ),
          );
        },
        child: buildImage(context),
      );
    }
    return buildImage(context);
  }

  Widget buildImage(BuildContext context, {bool fullscreen = false}) {
    final width = fullscreen ? context.width : widget.width;
    final height = fullscreen ? context.height : widget.height;
    final boxfit = fullscreen
        ? BoxFit.contain
        : widget.boxFit ?? BoxFit.contain;
    if (widget.imageUrl == null) {
      return SizedBox(width: width, height: height, child: noImage(context));
    }
    if (widget.imageUrl!.startsWith('mihon:')) {
      //We ignore mihon scheme urls
      return SizedBox(width: width, height: height, child: noImage(context));
    }
    if (isSvgSource(widget.imageUrl!)) {
      return _DionSvgImage(
        url: widget.imageUrl!,
        width: width,
        height: height,
        httpHeaders: widget.httpHeaders,
        boxFit: boxfit,
        alignment: widget.alignment,
        color: widget.color,
        errorWidget: widget.errorWidget,
        loadingBuilder: widget.loadingBuilder,
        shouldAnimate: widget.shouldAnimate,
        semanticLabel: widget.semanticLabel,
      );
    }
    int? resolveCache(double? logical) => logical == null || !logical.isFinite
        ? null
        : (logical * MediaQuery.devicePixelRatioOf(context)).round().clamp(
            1,
            4096,
          );
    final hasCacheSize =
        widget.cacheWidth != null || widget.cacheHeight != null;
    final decodeWidth = resolveCache(hasCacheSize ? widget.cacheWidth : width);
    final decodeHeight = resolveCache(
      hasCacheSize ? widget.cacheHeight : height,
    );
    final networkImage = DionNetworkImage(
      widget.imageUrl!,
      httpHeaders: widget.httpHeaders,
    );
    final ImageProvider provider = decodeWidth == null && decodeHeight == null
        ? networkImage
        : ResizeImage(
            networkImage,
            width: decodeWidth,
            height: decodeHeight,
            policy: ResizeImagePolicy.fit,
          );
    return Image(
      key: _imageKey,
      // The default Image constructor has no cacheWidth/cacheHeight; the
      // decode bound goes through ResizeImage instead.
      image: provider,
      semanticLabel: widget.semanticLabel,
      filterQuality: widget.filterQuality ?? FilterQuality.high,
      width: width,
      height: height,
      fit: boxfit,
      alignment: widget.alignment ?? Alignment.center,
      errorBuilder: (context, error, stackTrace) {
        if (widget.errorWidget != null) {
          return widget.errorWidget!;
        }
        return SizedBox(
          width: width,
          height: height,
          child: ErrorDisplay(
            e: error,
            s: stackTrace,
            logError: false,
            message: 'Failed to load image ${widget.imageUrl}',
            actions: [
              ErrorAction(
                label: 'Try Again',
                onTap: () async {
                  await provider.evict();
                  await locate<CacheService>().imgcache.removeFile(
                    widget.imageUrl!,
                  );
                  safeSetState(() {
                    _imageKey = UniqueKey();
                  });
                },
              ),
            ],
          ),
        );
      },
      frameBuilder: (context, image, frame, wasSynchronouslyLoaded) {
        if (wasSynchronouslyLoaded) {
          return image;
        }
        final isLoaded = frame != null;
        final child = isLoaded ? image : getLoading(context);
        if (!widget.shouldAnimate) {
          return child;
        }
        return AnimatedSwitcher(
          duration: 400.milliseconds,
          layoutBuilder: (Widget? currentChild, List<Widget> previousChildren) {
            return Stack(
              fit: StackFit.passthrough,
              alignment: Alignment.center,
              children: <Widget>[
                ...previousChildren,
                if (currentChild != null) currentChild,
              ],
            );
          },
          child: child,
        );
      },
    );
  }

  Widget getLoading(BuildContext context) {
    if (widget.loadingBuilder != null) {
      return widget.loadingBuilder!(context);
    }
    return Container(
      color: context.surfaceMuted,
      width: widget.width ?? widget.height ?? 24,
      height: widget.height ?? widget.width ?? 24,
    ).applyShimmer(highlightColor: widget.color);
  }

  Widget noImage(BuildContext context) {
    return FittedBox(
      fit: widget.boxFit ?? BoxFit.contain,
      child:
          widget.errorWidget ??
          Icon(Icons.image, size: min(widget.width ?? 24, widget.height ?? 24)),
    );
  }
}

class _DionSvgImage extends StatefulWidget {
  final String url;
  final double? width;
  final double? height;
  final Map<String, String>? httpHeaders;
  final BoxFit? boxFit;
  final Alignment? alignment;
  final Color? color;
  final Widget? errorWidget;
  final Widget Function(BuildContext context)? loadingBuilder;
  final bool shouldAnimate;
  final String? semanticLabel;

  const _DionSvgImage({
    required this.url,
    this.width,
    this.height,
    this.httpHeaders,
    this.boxFit,
    this.alignment,
    this.color,
    this.errorWidget,
    this.loadingBuilder,
    this.shouldAnimate = true,
    this.semanticLabel,
  });

  @override
  State<_DionSvgImage> createState() => _DionSvgImageState();
}

class _DionSvgImageState extends State<_DionSvgImage> {
  Uint8List? _bytes;
  Object? _error;
  StackTrace? _stackTrace;
  int _loadGeneration = 0;

  @override
  Widget build(BuildContext context) {
    Widget current;
    if (_error != null) {
      current = _errorWidget(context, _error!, _stackTrace);
    } else if (_bytes == null) {
      current = _loading(context);
    } else {
      current = SvgPicture.memory(
        _bytes!,
        width: widget.width,
        height: widget.height,
        fit: widget.boxFit ?? BoxFit.contain,
        alignment: widget.alignment ?? Alignment.center,
        colorFilter: widget.color == null
            ? null
            : ColorFilter.mode(widget.color!, BlendMode.srcIn),
        errorBuilder: _errorWidget,
      );
      if (widget.semanticLabel != null) {
        current = Semantics(
          label: widget.semanticLabel,
          image: true,
          child: current,
        );
      }
    }
    if (!widget.shouldAnimate) {
      return current;
    }
    return AnimatedSwitcher(
      duration: 400.milliseconds,
      layoutBuilder: (Widget? currentChild, List<Widget> previousChildren) {
        return Stack(
          fit: StackFit.passthrough,
          alignment: Alignment.center,
          children: <Widget>[
            ...previousChildren,
            if (currentChild != null) currentChild,
          ],
        );
      },
      child: current,
    );
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant _DionSvgImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url ||
        !mapEquals(oldWidget.httpHeaders, widget.httpHeaders)) {
      _load();
    }
  }

  Widget _errorWidget(
    BuildContext context,
    Object error,
    StackTrace? stackTrace,
  ) {
    if (widget.errorWidget != null) {
      return widget.errorWidget!;
    }
    return SizedBox(
      width: widget.width,
      height: widget.height,
      child: ErrorDisplay(
        e: error,
        s: stackTrace,
        logError: false,
        message: 'Failed to load image ${widget.url}',
        actions: [
          ErrorAction(
            label: 'Try Again',
            onTap: () async {
              await locate<CacheService>().imgcache.removeFile(widget.url);
              await _load();
            },
          ),
        ],
      ),
    );
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    safeSetState(() {
      _bytes = null;
      _error = null;
      _stackTrace = null;
    });
    try {
      final bytes = await _loadBytes();
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _bytes = bytes;
      });
    } catch (e, s) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _error = e;
        _stackTrace = s;
      });
    }
  }

  Future<Uint8List> _loadBytes() async {
    final url = widget.url;
    if (isFileUrl(url)) {
      return fileFromUrl(url).readAsBytes();
    }
    final stored = ImageStoreService.maybeStored(url);
    if (stored != null) {
      return stored.readAsBytes();
    }
    final cache = locate<CacheService>().imgcache;
    final fileinfo = await cache
        .getFileStream(url, headers: widget.httpHeaders)
        .where((e) => e is FileInfo)
        .last;
    return (fileinfo as FileInfo).file.readAsBytes();
  }

  Widget _loading(BuildContext context) {
    if (widget.loadingBuilder != null) {
      return widget.loadingBuilder!(context);
    }
    return Container(
      color: context.surfaceMuted,
      width: widget.width ?? widget.height ?? 24,
      height: widget.height ?? widget.width ?? 24,
    ).applyShimmer(highlightColor: widget.color);
  }
}
