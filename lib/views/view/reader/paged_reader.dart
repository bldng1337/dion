import 'dart:async';

import 'package:dionysos/data/settings/appsettings.dart';
import 'package:dionysos/data/settings/binding.dart';
import 'package:dionysos/data/settings/settings.dart';
import 'package:dionysos/data/source.dart';
import 'package:dionysos/utils/design_tokens.dart';
import 'package:dionysos/utils/safe_set_state.dart';
import 'package:dionysos/views/view/reader/reader_position.dart';
import 'package:dionysos/widgets/binding_dispatcher.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_dispose_scope/flutter_dispose_scope.dart';
import 'package:inline_result/inline_result.dart';

typedef ReaderPages = ({int count, IndexedWidgetBuilder builder});

ReaderPosition pagePosition(int page, int count) => (
  fraction: count <= 1 ? 1 : page / (count - 1),
  label: '${page + 1} / $count',
);

List<BindingAction> pageTurnActions({
  required ReaderMode mode,
  required Setting<List<InputBinding>, dynamic> right,
  required Setting<List<InputBinding>, dynamic> left,
  required void Function(int delta) onTurn,
}) {
  if (!mode.isPaged || mode == ReaderMode.pagedTopToBottom) return const [];
  final towardsRight = mode == ReaderMode.pagedLeftToRight ? 1 : -1;
  return [
    BindingAction(setting: right, onTrigger: () => onTurn(towardsRight)),
    BindingAction(setting: left, onTrigger: () => onTurn(-towardsRight)),
  ];
}

class ReaderLanding {
  EpisodePath? _episode;
  int _page = 0;

  void prepare(EpisodePath episode, int page) {
    _episode = episode;
    _page = page;
  }

  int? take(EpisodePath episode) {
    final page = _episode == episode ? _page : null;
    _episode = null;
    return page;
  }
}

class PagedReaderView extends StatefulWidget {
  final SourcePath source;
  final SourceSupplier supplier;
  final ReaderMode mode;
  final ReaderLanding? landing;

  final ReaderPages? Function(SourcePath source) pages;

  final int initialPage;

  final void Function(int page, int count) onPageChanged;
  final bool mouseDrags;
  final bool swipeable;

  const PagedReaderView({
    super.key,
    required this.source,
    required this.supplier,
    required this.mode,
    required this.pages,
    required this.initialPage,
    required this.onPageChanged,
    this.landing,
    this.mouseDrags = true,
    this.swipeable = true,
  });

  @override
  State<PagedReaderView> createState() => PagedReaderViewState();
}

class PagedReaderViewState extends State<PagedReaderView>
    with StateDisposeScopeMixin {
  late final PageController _controller;
  int? _turningTo;
  bool _leaving = false;

  EpisodePath get _episode => widget.source.episode;
  int get _leadingPages => _episode.hasprev ? 1 : 0;
  int get _pageCount => widget.pages(widget.source)!.count;

  @override
  void initState() {
    super.initState();
    final count = _pageCount;
    final initial = widget.initialPage;
    final page = (initial < 0 ? count + initial : initial).clamp(0, count - 1);
    _controller = PageController(
      initialPage: _leadingPages + page,
      keepPage: false,
    )..disposedBy(scope);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _reportPage(page);
    });
  }

  void turn(int delta) {
    if (!_controller.hasClients) return;
    _animateTo((_turningTo ?? _controller.page!.round()) + delta);
  }

  void showPage(int page) => _animateTo(_leadingPages + page);

  Future<void> _animateTo(int index) async {
    if (!_controller.hasClients) return;
    final target = index.clamp(0, _itemCount - 1);
    _turningTo = target;
    await _controller.animateToPage(
      target,
      duration: DionDuration.slow,
      curve: Curves.easeOut,
    );
    if (_turningTo == target) _turningTo = null;
  }

  int get _itemCount =>
      _leadingPages +
      _pageCount +
      (_episode.hasnext ? _neighbour(_episode.next).count : 0);

  ReaderPages _neighbour(EpisodePath episode) {
    final source = widget.supplier.cache.getValue(episode)?.getOrNull;
    final pages = source == null ? null : widget.pages(source);
    return pages ??
        (count: 1, builder: (_, _) => _ChapterPlaceholder(episode: episode));
  }

  void _reportPage(int page) {
    final count = _pageCount;
    if (page < 0 || page >= count) return;
    if (_episode.hasnext && page + 1 >= count / 2) {
      unawaited(
        widget.supplier.cache
            .get(_episode.next)
            .then((_) => safeSetState(), onError: (Object _) {}),
      );
    }
    widget.onPageChanged(page, count);
  }

  bool _onScroll(ScrollNotification notification) {
    if (notification.depth == 0 && notification is ScrollEndNotification) {
      _leaveIfSettledOutside();
    }
    return true;
  }

  void _leaveIfSettledOutside() {
    final position = _controller.page!;
    final page = position.round() - _leadingPages;
    final count = _pageCount;
    final settled = position == position.roundToDouble();
    if (_leaving || !settled || (page >= 0 && page < count)) return;
    _leaving = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (page < 0) {
        widget.landing?.prepare(_episode.prev, page);
        _episode.goPrev(widget.supplier);
      } else {
        widget.landing?.prepare(_episode.next, page - count);
        _episode.goNext(widget.supplier);
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    if (HardwareKeyboard.instance.isControlPressed) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      if (_turningTo != null) return;
      final horizontal = widget.mode == ReaderMode.pagedRightToLeft
          ? -event.scrollDelta.dx
          : event.scrollDelta.dx;
      final delta = event.scrollDelta.dy != 0
          ? event.scrollDelta.dy
          : horizontal;
      if (delta != 0) turn(delta > 0 ? 1 : -1);
    });
  }

  @override
  Widget build(BuildContext context) {
    final leading = _leadingPages;
    final previous = leading > 0 ? _neighbour(_episode.prev) : null;
    final current = widget.pages(widget.source)!;
    final next = _episode.hasnext ? _neighbour(_episode.next) : null;
    final behavior = ScrollConfiguration.of(context);
    return NotificationListener<ScrollNotification>(
      onNotification: _onScroll,
      child: PageView.builder(
        controller: _controller,
        scrollDirection: widget.mode == ReaderMode.pagedTopToBottom
            ? Axis.vertical
            : Axis.horizontal,
        reverse: widget.mode == ReaderMode.pagedRightToLeft,
        allowImplicitScrolling: true,
        physics: widget.swipeable ? null : const NeverScrollableScrollPhysics(),
        scrollBehavior: behavior.copyWith(
          scrollbars: false,
          dragDevices: {
            ...behavior.dragDevices,
            if (widget.mouseDrags) PointerDeviceKind.mouse,
          },
        ),
        onPageChanged: (index) => _reportPage(index - leading),
        itemCount: leading + current.count + (next?.count ?? 0),
        itemBuilder: (context, index) {
          final page = index - leading;
          return Listener(
            behavior: HitTestBehavior.opaque,
            onPointerSignal: _onPointerSignal,
            child: page < 0
                ? previous!.builder(context, previous.count + page)
                : page < current.count
                ? current.builder(context, page)
                : next!.builder(context, page - current.count),
          );
        },
      ),
    );
  }
}

class _ChapterPlaceholder extends StatelessWidget {
  final EpisodePath episode;

  const _ChapterPlaceholder({required this.episode});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(DionSpacing.xl),
        child: Text(
          episode.name,
          textAlign: TextAlign.center,
          style: DionTypography.titleMedium(context.textSecondary),
        ),
      ),
    );
  }
}
