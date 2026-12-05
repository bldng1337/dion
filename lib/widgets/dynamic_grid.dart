import 'dart:async';

import 'package:awesome_extensions/awesome_extensions.dart';
import 'package:dionysos/utils/color.dart';
import 'package:dionysos/utils/design_tokens.dart';
import 'package:dionysos/utils/log.dart';
import 'package:dionysos/utils/observer.dart';
import 'package:dionysos/widgets/buttons/clickable.dart';
import 'package:dionysos/widgets/buttons/textbutton.dart';
import 'package:dionysos/widgets/container/badge.dart';
import 'package:dionysos/widgets/errordisplay.dart';
import 'package:dionysos/widgets/image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dispose_scope/flutter_dispose_scope.dart';
import 'package:inline_result/inline_result.dart';

abstract class DataSource<T> {
  String name = 'Unknown';

  String? iconUrl;

  Object? error;
  StackTrace? errorTrace;
  StreamController<List<Result<T>>>? streamController;
  Future<void> requestMore();
  bool get isfinished;
  bool get requesting;
  void reset();

  int _generation = 0;
  Completer<void>? _pending;

  /// Bumps the generation, invalidating any in-flight request.
  void bumpGeneration() => _generation++;

  void _releasePending() {
    final pending = _pending;
    _pending = null;
    if (pending != null && !pending.isCompleted) pending.complete();
  }

  void fail(Object e, StackTrace? stack) {
    final exception = e is Exception ? e : Exception(e.toString());
    error = exception;
    errorTrace = stack;
    logger.e('Source "$name" failed', error: e, stackTrace: stack);
    streamController?.add(<Result<T>>[Result.failure(exception, stack)]);
  }
}

class StreamSource<T> extends DataSource<T> {
  final Stream<List<T>> Function(int index) loadmore;
  @override
  bool isfinished = false;
  int index = 0;
  @override
  bool requesting = false;
  StreamSubscription<List<T>>? _subscription;
  StreamSource(this.loadmore);

  @override
  Future<void> requestMore() async {
    if (requesting) return;
    if (isfinished) return;
    if (streamController == null) return;
    requesting = true;
    final generation = _generation;
    final completer = _pending = Completer<void>();
    _subscription = loadmore(index++).listen(
      (e) {
        if (generation != _generation) return;
        if (e.isEmpty) {
          isfinished = true;
          return;
        }
        streamController?.add(e.map((e) => Result.success(e)).toList());
      },
      onError: (Object e, Object stack) {
        if (generation != _generation) return;
        try {
          fail(e, stack is StackTrace ? stack : null);
        } finally {
          isfinished = true;
          requesting = false;
          if (!completer.isCompleted) completer.complete();
        }
      },
      cancelOnError: true,
      onDone: () {
        if (generation != _generation) return;
        requesting = false;
        completer.complete();
      },
    );
    await completer.future;
  }

  @override
  void reset() {
    bumpGeneration();
    _subscription?.cancel();
    _subscription = null;
    _releasePending();
    index = 0;
    isfinished = false;
    requesting = false;
    error = null;
    errorTrace = null;
  }

  @override
  String toString() {
    return 'AsyncStreamSource{loadmore: $loadmore, index: $index, isfinished: $isfinished, requesting: $requesting}';
  }

  @override
  bool operator ==(Object other) {
    return other is AsyncStreamSource<T> &&
        other.loadmore == loadmore &&
        other.index == index &&
        other.isfinished == isfinished &&
        other.requesting == requesting;
  }

  @override
  int get hashCode => Object.hash(loadmore, index, isfinished, requesting);
}

class SingleStreamSource<T> extends DataSource<T> {
  final Stream<T> Function(int index) loadmore;

  final int? pageSize;
  @override
  bool isfinished = false;
  int index = 0;
  @override
  bool requesting = false;
  StreamSubscription<T>? _subscription;
  SingleStreamSource(this.loadmore, {this.pageSize});

  @override
  Future<void> requestMore() async {
    if (requesting) return;
    if (isfinished) return;
    if (streamController == null) return;
    requesting = true;
    final generation = _generation;
    var hasdelivered = false;
    var delivered = 0;
    final completer = _pending = Completer<void>();
    _subscription = loadmore(index++).listen(
      (e) {
        if (generation != _generation) return;
        hasdelivered = true;
        delivered++;
        streamController?.add([Result.success(e)]);
      },
      onError: (Object e, Object stack) {
        if (generation != _generation) return;
        try {
          fail(e, stack is StackTrace ? stack : null);
        } finally {
          isfinished = true;
          requesting = false;
          if (!completer.isCompleted) completer.complete();
        }
      },
      cancelOnError: true,
      onDone: () {
        if (generation != _generation) return;
        completer.complete();
        requesting = false;
        final pageSize = this.pageSize;
        if (!hasdelivered || (pageSize != null && delivered < pageSize)) {
          isfinished = true;
        }
      },
    );
    await completer.future;
  }

  @override
  void reset() {
    bumpGeneration();
    _subscription?.cancel();
    _subscription = null;
    _releasePending();
    index = 0;
    isfinished = false;
    requesting = false;
    error = null;
    errorTrace = null;
  }

  @override
  String toString() {
    return 'SingleStreamSource{loadmore: $loadmore, index: $index, isfinished: $isfinished, requesting: $requesting}';
  }

  @override
  bool operator ==(Object other) {
    return other is SingleStreamSource<T> &&
        other.loadmore == loadmore &&
        other.pageSize == pageSize &&
        other.index == index &&
        other.isfinished == isfinished &&
        other.requesting == requesting;
  }

  @override
  int get hashCode =>
      Object.hash(loadmore, pageSize, index, isfinished, requesting);
}

class AsyncStreamSource<T> extends DataSource<T> {
  final Future<Stream<List<T>>> Function(int index) loadmore;
  @override
  bool isfinished = false;
  int index = 0;
  @override
  bool requesting = false;
  StreamSubscription<List<T>>? _subscription;
  AsyncStreamSource(this.loadmore);

  @override
  Future<void> requestMore() async {
    if (requesting) return;
    if (isfinished) return;
    if (streamController == null) return;
    requesting = true;
    final generation = _generation;
    final completer = _pending = Completer<void>();
    final stream = await loadmore(index++);
    // A reset() may have happened while awaiting the stream.
    if (generation != _generation) {
      requesting = false;
      return;
    }
    _subscription = stream.listen(
      (e) {
        if (generation != _generation) return;
        if (e.isEmpty) {
          isfinished = true;
          return;
        }
        streamController?.add(e.map((e) => Result.success(e)).toList());
      },
      onError: (Object e, Object stack) {
        if (generation != _generation) return;
        try {
          fail(e, stack is StackTrace ? stack : null);
        } finally {
          isfinished = true;
          requesting = false;
          if (!completer.isCompleted) completer.complete();
        }
      },
      cancelOnError: true,
      onDone: () {
        if (generation != _generation) return;
        completer.complete();
        requesting = false;
      },
    );
    await completer.future;
  }

  @override
  void reset() {
    bumpGeneration();
    _subscription?.cancel();
    _subscription = null;
    _releasePending();
    index = 0;
    isfinished = false;
    requesting = false;
    error = null;
    errorTrace = null;
  }

  @override
  String toString() {
    return 'AsyncSource{loadmore: $loadmore, index: $index, isfinished: $isfinished, requesting: $requesting}';
  }

  @override
  bool operator ==(Object other) {
    return other is AsyncSource<T> &&
        other.loadmore == loadmore &&
        other.index == index &&
        other.isfinished == isfinished &&
        other.requesting == requesting;
  }

  @override
  int get hashCode => Object.hash(loadmore, index, isfinished, requesting);
}

class AsyncSource<T> extends DataSource<T> {
  final Future<List<T>> Function(int index) loadmore;
  @override
  bool isfinished = false;
  int index = 0;
  @override
  bool requesting = false;
  AsyncSource(this.loadmore);

  @override
  Future<void> requestMore() async {
    if (requesting) return;
    if (isfinished) return;
    if (streamController == null) return;
    requesting = true;
    final generation = _generation;
    try {
      final e = await loadmore(index++);
      // A reset() may have happened while awaiting.
      if (generation != _generation) {
        requesting = false;
        return;
      }
      if (e.isEmpty) {
        isfinished = true;
        requesting = false;
        return;
      }
      streamController?.add(e.map((e) => Result.success(e)).toList());
    } catch (e, stack) {
      if (generation != _generation) {
        requesting = false;
        return;
      }
      try {
        fail(e, stack);
      } catch (e1) {
        logger.e(
          'Error putting error $e1 into stream',
          error: e1,
          stackTrace: stack,
        );
      } finally {
        isfinished = true;
      }
    }
    requesting = false;
  }

  @override
  void reset() {
    bumpGeneration();
    index = 0;
    isfinished = false;
    requesting = false;
    error = null;
    errorTrace = null;
  }

  @override
  String toString() {
    return 'DataSource{loadmore: $loadmore, index: $index, isfinished: $isfinished, requesting: $requesting}';
  }

  @override
  bool operator ==(Object other) {
    return other is AsyncSource<T> &&
        other.loadmore == loadmore &&
        other.index == index &&
        other.isfinished == isfinished &&
        other.requesting == requesting;
  }

  @override
  int get hashCode => Object.hash(loadmore, index, isfinished, requesting);
}

class Page<T> {
  final List<T> items;
  final bool isLastPage;
  Page(this.items, this.isLastPage);
  Page.last(this.items) : isLastPage = true;
  Page.more(this.items) : isLastPage = false;
  Page.empty() : items = [], isLastPage = true;
}

class PageAsyncSource<T> extends DataSource<T> {
  final Future<Page<T>?> Function(int index) loadmore;
  @override
  bool isfinished = false;
  int index = 0;
  @override
  bool requesting = false;
  PageAsyncSource(this.loadmore);

  @override
  Future<void> requestMore() async {
    if (requesting) return;
    if (isfinished) return;
    if (streamController == null) return;
    requesting = true;
    final generation = _generation;
    try {
      final e = await loadmore(index++);
      // A reset() may have happened while awaiting.
      if (generation != _generation) {
        requesting = false;
        return;
      }
      if (e == null) {
        isfinished = true;
        requesting = false;
        return;
      }
      if (e.isLastPage) {
        isfinished = true;
      }
      if (e.items.isEmpty) {
        isfinished = true;
        requesting = false;
        return;
      }
      streamController?.add(e.items.map((e) => Result.success(e)).toList());
    } catch (e, stack) {
      if (generation != _generation) {
        requesting = false;
        return;
      }
      try {
        fail(e, stack);
      } catch (e1) {
        logger.e(
          'Error putting error $e1 into stream',
          error: e1,
          stackTrace: stack,
        );
      } finally {
        isfinished = true;
      }
    }
    requesting = false;
  }

  @override
  void reset() {
    bumpGeneration();
    index = 0;
    isfinished = false;
    requesting = false;
    error = null;
    errorTrace = null;
  }

  @override
  String toString() {
    return 'DataSource{loadmore: $loadmore, index: $index, isfinished: $isfinished, requesting: $requesting}';
  }

  @override
  bool operator ==(Object other) {
    return other is AsyncSource<T> &&
        other.loadmore == loadmore &&
        other.index == index &&
        other.isfinished == isfinished &&
        other.requesting == requesting;
  }

  @override
  int get hashCode => Object.hash(loadmore, index, isfinished, requesting);
}

class DataSourceController<T> extends ChangeNotifier {
  final List<DataSource<T>> sources;
  final List<Result<T>> items = List.empty(growable: true);
  final StreamController<List<Result<T>>> streamController =
      StreamController<List<Result<T>>>();
  int index = 0;
  bool loading = false;
  bool finished = false;

  bool get refreshing => _refreshBuffer != null;
  List<Result<T>>? _refreshBuffer;
  int _generation = 0;
  late final StreamSubscription<List<Result<T>>> _streamSub;
  DataSourceController(this.sources) {
    for (final source in sources) {
      source.streamController = streamController;
    }
    _streamSub = streamController.stream.listen(
      (items) {
        final buffer = _refreshBuffer;
        if (buffer != null) {
          buffer.addAll(items);
          return;
        }
        this.items.addAll(items);
        notifyListeners();
      },
      onError: (e) {
        logger.e('DataSourceController failed stream: ', error: e);
      },
    );
  }

  Future<void> requestMore() async {
    if (loading || finished) return;
    loading = true;
    final generation = _generation;
    final futures = Future.wait(sources.map((source) => source.requestMore()));
    notifyListeners();
    await futures;
    if (generation != _generation) return;
    loading = false;
    finished = sources.every((e) => e.isfinished);
    notifyListeners();
  }

  void _resetSources() {
    _generation++;
    _refreshBuffer = null;
    for (final source in sources) {
      source.reset();
    }
    index = 0;
    finished = false;
    loading = false;
  }

  void reset() {
    _resetSources();
    items.clear();
    notifyListeners();
  }

  Future<void> refresh() async {
    final wasFinished = finished;
    _resetSources();
    final generation = _generation;
    final target = items.length;
    final buffer = _refreshBuffer = [];
    finished = wasFinished;
    loading = true;
    notifyListeners();
    do {
      await Future.wait(sources.map((source) => source.requestMore()));
      await Future<void>.delayed(Duration.zero);
      if (generation != _generation) return;
    } while (buffer.length < target && !sources.every((e) => e.isfinished));
    _refreshBuffer = null;
    items
      ..clear()
      ..addAll(buffer);
    loading = false;
    finished = sources.every((e) => e.isfinished);
    notifyListeners();
  }

  @override
  void dispose() {
    _resetSources();
    _streamSub.cancel();
    streamController.close();
    super.dispose();
  }
}

class SourceIndicator<T> extends StatelessWidget {
  final DataSource<T> source;
  const SourceIndicator({super.key, required this.source});

  @override
  Widget build(BuildContext context) {
    final errored = source.error != null;
    return Clickable(
      onLongTap: errored
          ? () =>
                showErrorPopup(context, e: source.error!, s: source.errorTrace)
          : null,
      child: DionBadge(
        color: errored
            ? context.theme.colorScheme.error.withValues(alpha: 0.2)
            : source.isfinished
            ? source.name.color.withValues(alpha: 0.4)
            : source.name.color,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (source.iconUrl?.isNotEmpty ?? false)
              DionImage(
                imageUrl: source.iconUrl,
                width: 16,
                height: 16,
                errorWidget: const Icon(Icons.extension, size: 14),
              ).paddingOnly(right: DionSpacing.xs),
            Text(source.name).paddingOnly(right: DionSpacing.xs),
            if (source.requesting)
              SizedBox(
                width: 20,
                height: 20,
                child: const CircularProgressIndicator(
                  color: Colors.white70,
                  strokeWidth: 2,
                ).paddingAll(2),
              )
            else if (errored)
              Icon(
                Icons.report_problem,
                size: 20,
                color: context.theme.colorScheme.error,
              ).paddingAll(2)
            else if (source.isfinished)
              const Icon(Icons.done_all, size: 20).paddingAll(2)
            else
              const Icon(Icons.check, size: 20).paddingAll(2),
          ],
        ),
      ),
    );
  }
}

class DynamicGrid<T> extends StatefulWidget {
  final Widget Function(BuildContext context, T item) itemBuilder;
  final Widget Function(BuildContext context, Object error, StackTrace? trace)?
  errorBuilder;
  final DataSourceController<T> controller;
  final double preload;
  final bool showDataSources;
  const DynamicGrid({
    super.key,
    required this.itemBuilder,
    this.errorBuilder,
    required this.controller,
    this.preload = 0.7,
    this.showDataSources = true,
  }) : assert(preload >= 0 && preload <= 1);

  @override
  _DynamicGridState createState() => _DynamicGridState<T>();
}

mixin _DeferredLoadMore<W extends StatefulWidget> on State<W> {
  bool _loadScheduled = false;

  Future<void> loadMore();

  void scheduleLoadMore() {
    if (_loadScheduled) return;
    _loadScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadScheduled = false;
      if (mounted) loadMore();
    });
  }
}

class _DynamicGridState<T> extends State<DynamicGrid<T>>
    with StateDisposeScopeMixin, _DeferredLoadMore {
  late final ScrollController controller;

  @override
  void didUpdateWidget(DynamicGrid<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Only a new result set starts from the top
    if (widget.controller != oldWidget.controller) {
      if (controller.hasClients) controller.jumpTo(0);
      scheduleLoadMore();
    }
  }

  @override
  void initState() {
    controller = ScrollController()..disposedBy(scope);
    scheduleLoadMore();
    Observer(
      loadMore,
      controller,
      callOnInit: false,
      callIndirectly: false,
    ).disposedBy(scope);
    super.initState();
  }

  @override
  Future<void> loadMore() async {
    // The page may be left while a request is in flight.
    while (mounted && shouldrequest) {
      await widget.controller.requestMore();
    }
  }

  bool get shouldrequest {
    if (!controller.hasClients) {
      return !widget.controller.loading && !widget.controller.finished;
    }
    return controller.position.pixels >=
            controller.position.maxScrollExtent * widget.preload &&
        !widget.controller.loading &&
        !widget.controller.finished;
  }

  @override
  Widget build(BuildContext context) {
    // loadMore();
    return LayoutBuilder(
      builder: (context, constraints) {
        final boundedHeight = constraints.maxHeight.isFinite;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: boundedHeight ? MainAxisSize.max : MainAxisSize.min,
          children: [
            if (widget.showDataSources)
              Container(
                height: 40,
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(
                      color: context.theme.colorScheme.surfaceContainer,
                      width: 1.5,
                    ),
                  ),
                ),
                child: Center(
                  child: ListenableBuilder(
                    listenable: widget.controller,
                    builder: (context, child) => ListView(
                      padding: EdgeInsets.zero,
                      scrollDirection: Axis.horizontal,
                      children: [
                        for (final source in widget.controller.sources)
                          SourceIndicator(source: source).paddingHorizontal(4),
                      ],
                    ),
                  ),
                ),
              ),
            ListenableBuilder(
              listenable: widget.controller,
              builder: (context, child) {
                final items = widget.showDataSources
                    ? widget.controller.items
                          .where((r) => r.isSuccess)
                          .toList(growable: false)
                    : widget.controller.items;
                Widget content;
                if (widget.controller.finished && items.isEmpty) {
                  content = Center(
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        'No results found',
                        style: context.textTheme.bodyLarge,
                      ),
                    ),
                  );
                } else if (items.isEmpty && widget.controller.loading) {
                  content = const Center(child: CircularProgressIndicator());
                } else {
                  content = GridView.builder(
                    padding: EdgeInsets.zero,
                    controller: controller,
                    gridDelegate:
                        const SliverGridDelegateWithMaxCrossAxisExtent(
                          childAspectRatio: 0.69,
                          maxCrossAxisExtent: 220,
                        ),
                    itemCount:
                        items.length + (widget.controller.finished ? 0 : 1),
                    itemBuilder: (context, index) {
                      if (index == items.length) {
                        if (!widget.controller.loading) {
                          return DionTextbutton(
                            child: const Text('Load More'),
                            onPressed: () {
                              widget.controller.requestMore();
                            },
                          );
                        }
                        return const Center(child: CircularProgressIndicator());
                      }
                      return items[index].fold(
                        onSuccess: (item) => widget.itemBuilder(context, item),
                        onFailure: (e, stacktrace) {
                          if (widget.errorBuilder == null) {
                            return ErrorDisplay(
                              e: e,
                              s: stacktrace,
                              logError: false,
                            );
                          }
                          return widget.errorBuilder!(context, e, stacktrace);
                        },
                      );
                    },
                  ).paddingAll(0);
                }
                if (boundedHeight) {
                  return content.expanded();
                }
                // When height is unbounded (e.g. inside a
                // SingleChildScrollView), Expanded cannot be used. Give the
                // grid a bounded height so it can still scroll and paginate.
                return SizedBox(
                  height: MediaQuery.sizeOf(context).height,
                  child: content,
                );
              },
            ),
          ],
        );
      },
    );
  }
}

class DynamicList<T> extends StatefulWidget {
  final Widget Function(BuildContext context, T item) itemBuilder;
  final Widget Function(BuildContext context, Object error, StackTrace? trace)?
  errorBuilder;
  final DataSourceController<T> controller;
  final double preload;
  final bool showDataSources;

  final bool Function(T item)? filter;

  final Widget? header;
  const DynamicList({
    super.key,
    required this.itemBuilder,
    this.errorBuilder,
    required this.controller,
    this.preload = 0.7,
    this.showDataSources = true,
    this.filter,
    this.header,
  }) : assert(preload >= 0 && preload <= 1);

  @override
  _DynamicListState createState() => _DynamicListState<T>();
}

class _DynamicListState<T> extends State<DynamicList<T>>
    with StateDisposeScopeMixin, _DeferredLoadMore {
  late final Observer controllerObserver;
  late final ScrollController controller;

  @override
  void initState() {
    controller = ScrollController()..disposedBy(scope);
    controllerObserver = Observer(() {
      if (mounted) {
        setState(() {});
      }
    }, widget.controller)..disposedBy(scope);
    scheduleLoadMore();
    Observer(
      loadMore,
      controller,
      callOnInit: false,
      callIndirectly: false,
    ).disposedBy(scope);
    super.initState();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    controllerObserver.swapListener(widget.controller);
  }

  @override
  void didUpdateWidget(DynamicList<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.controller != oldWidget.controller) {
      controllerObserver.swapListener(widget.controller);
    }
  }

  @override
  Future<void> loadMore() async {
    // The page may be left while a request is in flight.
    while (mounted && shouldrequest) {
      await widget.controller.requestMore();
    }
  }

  bool get shouldrequest {
    if (!controller.hasClients) {
      return !widget.controller.loading && !widget.controller.finished;
    }
    return controller.position.pixels >=
            controller.position.maxScrollExtent * widget.preload &&
        !widget.controller.loading &&
        !widget.controller.finished;
  }

  @override
  Widget build(BuildContext context) {
    scheduleLoadMore();
    final filter = widget.filter;
    final items = widget.controller.items
        .where(
          (r) => r.fold(
            onSuccess: (item) => filter?.call(item) ?? true,
            onFailure: (_, _) => !widget.showDataSources,
          ),
        )
        .toList(growable: false);
    return CustomScrollView(
      controller: controller,
      slivers: [
        if (widget.header != null) SliverToBoxAdapter(child: widget.header),
        if (widget.controller.finished && items.isEmpty)
          SliverToBoxAdapter(
            child: Center(
              child: Semantics(
                liveRegion: true,
                child: Text(
                  'No results found',
                  style: context.textTheme.bodyLarge,
                ),
              ).paddingAll(DionSpacing.lg),
            ),
          )
        else if (widget.controller.items.isEmpty && widget.controller.loading)
          const SliverToBoxAdapter(
            child: Center(child: CircularProgressIndicator()),
          ),
        if (widget.showDataSources)
          SliverToBoxAdapter(
            child: SizedBox(
              height: 40,
              child: ListView(
                padding: EdgeInsets.zero,
                scrollDirection: Axis.horizontal,
                children: [
                  for (final source in widget.controller.sources)
                    SourceIndicator(source: source).paddingHorizontal(4),
                ],
              ),
            ).paddingAll(5),
          ),
        SliverList.builder(
          itemCount: items.length + (widget.controller.finished ? 0 : 1),
          itemBuilder: (context, index) {
            if (index == items.length) {
              if (!widget.controller.loading) {
                return DionTextbutton(
                  child: const Text('Load More'),
                  onPressed: () {
                    widget.controller.requestMore();
                  },
                );
              }
              return const Center(child: CircularProgressIndicator());
            }
            return items[index].fold(
              onSuccess: (item) => widget.itemBuilder(context, item),
              onFailure: (e, stacktrace) {
                if (widget.errorBuilder == null) {
                  return ErrorDisplay(e: e, s: stacktrace, logError: false);
                }
                return widget.errorBuilder!(context, e, stacktrace);
              },
            );
          },
        ),
      ],
    );
  }
}

class DynamicListSeperated<T> extends StatefulWidget {
  final Widget Function(BuildContext context, T item) itemBuilder;
  final Widget Function(BuildContext context, Object error, StackTrace? trace)?
  errorBuilder;
  final DataSourceController<T> controller;
  final double preload;
  final bool showDataSources;
  const DynamicListSeperated({
    super.key,
    required this.itemBuilder,
    this.errorBuilder,
    required this.controller,
    this.preload = 0.7,
    this.showDataSources = true,
  }) : assert(preload >= 0 && preload <= 1);

  @override
  _DynamicListSeperatedState createState() => _DynamicListSeperatedState<T>();
}

class _DynamicListSeperatedState<T> extends State<DynamicListSeperated<T>>
    with StateDisposeScopeMixin, _DeferredLoadMore {
  late final ScrollController controller;
  late final Observer controllerObserver;

  @override
  void initState() {
    controller = ScrollController()..disposedBy(scope);
    controllerObserver = Observer(() {
      if (mounted) {
        setState(() {});
      }
    }, widget.controller)..disposedBy(scope);
    scheduleLoadMore();
    Observer(
      loadMore,
      controller,
      callOnInit: false,
      callIndirectly: false,
    ).disposedBy(scope);
    super.initState();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    controllerObserver.swapListener(widget.controller);
  }

  @override
  void didUpdateWidget(DynamicListSeperated<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.controller != oldWidget.controller) {
      controllerObserver.swapListener(widget.controller);
    }
  }

  @override
  Future<void> loadMore() async {
    // The page may be left while a request is in flight.
    while (mounted && shouldrequest) {
      await widget.controller.requestMore();
    }
  }

  bool get shouldrequest {
    if (!controller.hasClients) {
      return !widget.controller.loading && !widget.controller.finished;
    }
    return controller.position.pixels >=
            controller.position.maxScrollExtent * widget.preload &&
        !widget.controller.loading &&
        !widget.controller.finished;
  }

  @override
  Widget build(BuildContext context) {
    scheduleLoadMore();
    final items = widget.showDataSources
        ? widget.controller.items
              .where((r) => r.isSuccess)
              .toList(growable: false)
        : widget.controller.items;
    return Column(
      children: [
        if (widget.controller.finished && items.isEmpty)
          Center(
            child: Semantics(
              liveRegion: true,
              child: Text(
                'No results found',
                style: context.textTheme.bodyLarge,
              ),
            ).paddingAll(DionSpacing.lg),
          )
        else if (items.isEmpty && widget.controller.loading)
          const Center(child: CircularProgressIndicator())
        else ...[
          if (widget.showDataSources)
            SizedBox(
              height: 40,
              child: ListView(
                padding: EdgeInsets.zero,
                scrollDirection: Axis.horizontal,
                children: [
                  for (final source in widget.controller.sources)
                    SourceIndicator(source: source).paddingHorizontal(4),
                ],
              ),
            ).paddingAll(5),
          ListView.builder(
            padding: EdgeInsets.zero,
            controller: controller,
            itemCount: items.length + (widget.controller.finished ? 0 : 1),
            itemBuilder: (context, index) {
              if (index == items.length) {
                if (!widget.controller.loading) {
                  return DionTextbutton(
                    child: const Text('Load More'),
                    onPressed: () {
                      widget.controller.requestMore();
                    },
                  );
                }
                return const Center(child: CircularProgressIndicator());
              }
              return items[index].fold(
                onSuccess: (item) => widget.itemBuilder(context, item),
                onFailure: (e, stacktrace) {
                  if (widget.errorBuilder == null) {
                    return ErrorDisplay(e: e, s: stacktrace, logError: false);
                  }
                  return widget.errorBuilder!(context, e, stacktrace);
                },
              );
            },
          ).paddingAll(10).expanded(),
        ],
      ],
    );
  }
}
