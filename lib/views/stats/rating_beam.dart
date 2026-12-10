import 'dart:async';
import 'dart:math' as math;

import 'package:dionysos/data/activity/rating.dart';
import 'package:dionysos/data/entry/entry_saved.dart';
import 'package:dionysos/data/rating.dart';
import 'package:dionysos/service/rating.dart';
import 'package:dionysos/utils/design_tokens.dart';
import 'package:dionysos/utils/service.dart';
import 'package:dionysos/utils/share_image.dart';
import 'package:dionysos/views/stats/rating_common.dart';
import 'package:dionysos/widgets/buttons/iconbutton.dart';
import 'package:dionysos/widgets/progress.dart';
import 'package:dionysos/widgets/scaffold.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart' show Icons;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_dispose_scope/flutter_dispose_scope.dart';
import 'package:go_router/go_router.dart';

const _pad = 28.0;
const _basePointHeight = 110.0;
const _minZoom = 0.25;
const _maxZoom = 40.0;
const _zoomStep = 1.5;
const _beamX = 54.0;
const _chipsLeft = 66.0;
const _laneGap = 6.0;
const _minChipWidth = 130.0;
const _maxLanes = 4;

class RatingBeamView extends StatefulWidget {
  const RatingBeamView({super.key});

  @override
  State<RatingBeamView> createState() => _RatingBeamViewState();
}

class _RatingBeamViewState extends State<RatingBeamView>
    with StateDisposeScopeMixin, RatedLibraryMixin {
  late final ScrollController _scroll = ScrollController()..disposedBy(scope);
  final _canvasKey = GlobalKey();
  final _captureKey = GlobalKey();
  final _viewportKey = GlobalKey();
  ScrollableState? _scrollable;
  EdgeDraggingAutoScroller? _autoScroller;

  double _zoom = 1;
  EntrySaved? _dragging;
  double? _hover;
  bool _overTray = false;
  Offset? _lastPointer;

  final _touches = <int, Offset>{};
  double? _pinchStartSpan;
  double _pinchStartZoom = 1;
  double _panZoomStartZoom = 1;

  @override
  void initState() {
    super.initState();
    scope.addDispose(() => _autoScroller?.stopAutoScroll());
  }

  double get _pointHeight => _basePointHeight * _zoom;

  double _yOf(double rating) => _pad + (maxUserRating - rating) * _pointHeight;

  double _ratingAt(double y) =>
      (maxUserRating - (y - _pad) / _pointHeight).clamp(0.0, maxUserRating);

  double? _ratingAtGlobal(Offset global) {
    final box = _canvasKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.attached) return null;
    return snapRating(_ratingAt(box.globalToLocal(global).dy), RatingStep.free);
  }

  void _zoomTo(double zoom, double focalGlobalY) {
    final next = zoom.clamp(_minZoom, _maxZoom);
    if (next == _zoom || !_scroll.hasClients) return;
    final viewport =
        _viewportKey.currentContext?.findRenderObject() as RenderBox?;
    final focal = viewport == null
        ? 0.0
        : viewport.globalToLocal(Offset(0, focalGlobalY)).dy;
    final anchor = _ratingAt(_scroll.offset + focal);
    setState(() => _zoom = next);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      final position = _scroll.position;
      _scroll.jumpTo(
        (_yOf(anchor) - focal).clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        ),
      );
    });
  }

  void _zoomBy(double factor) {
    final viewport =
        _viewportKey.currentContext?.findRenderObject() as RenderBox?;
    if (viewport == null) return;
    _zoomTo(
      _zoom * factor,
      viewport.localToGlobal(viewport.size.center(Offset.zero)).dy,
    );
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent ||
        !HardwareKeyboard.instance.isControlPressed) {
      return;
    }
    GestureBinding.instance.pointerSignalResolver.register(event, (event) {
      final scroll = event as PointerScrollEvent;
      _zoomTo(
        _zoom * math.exp(-scroll.scrollDelta.dy / 400),
        scroll.position.dy,
      );
    });
  }

  void _onPointerDown(PointerDownEvent event) {
    if (event.kind != PointerDeviceKind.touch) return;
    _touches[event.pointer] = event.position;
    if (_touches.length == 2) {
      setState(() {
        _pinchStartSpan = _touchSpan();
        _pinchStartZoom = _zoom;
      });
    }
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (!_touches.containsKey(event.pointer)) return;
    _touches[event.pointer] = event.position;
    final start = _pinchStartSpan;
    if (_touches.length < 2 || start == null || start <= 0) return;
    final points = _touches.values.take(2).toList();
    _zoomTo(
      _pinchStartZoom * _touchSpan() / start,
      (points[0].dy + points[1].dy) / 2,
    );
  }

  void _onPointerEnd(PointerEvent event) {
    _touches.remove(event.pointer);
    if (_touches.length < 2 && _pinchStartSpan != null) {
      setState(() => _pinchStartSpan = null);
    }
  }

  double _touchSpan() {
    final points = _touches.values.take(2).toList();
    return (points[0] - points[1]).distance;
  }

  void _onDragUpdate(DragUpdateDetails details) {
    _lastPointer = details.globalPosition;
    final viewport =
        _viewportKey.currentContext?.findRenderObject() as RenderBox?;
    if (viewport == null) return;
    final bottom = viewport.localToGlobal(Offset(0, viewport.size.height)).dy;
    if (details.globalPosition.dy > bottom) {
      _autoScroller?.stopAutoScroll();
    } else {
      _autoScroller?.startAutoScrollIfNecessary(
        Rect.fromCenter(center: details.globalPosition, width: 1, height: 80),
      );
    }
  }

  void _onAutoScrolled() {
    final pointer = _lastPointer;
    if (pointer != null && _hover != null) _updateHover(pointer);
  }

  void _updateHover(Offset global) {
    final rating = _ratingAtGlobal(global);
    if (rating == _hover && !_overTray) return;
    setState(() {
      _hover = rating;
      _overTray = false;
    });
  }

  void _endDrag() {
    _autoScroller?.stopAutoScroll();
    setState(() {
      _dragging = null;
      _hover = null;
      _overTray = false;
    });
  }

  void _rate(EntrySaved entry, double? rating) {
    unawaited(
      locate<RatingService>().setRating(entry, rating, RatingSource.beam),
    );
  }

  Widget _draggable(
    EntrySaved entry,
    double width,
    Widget child, {
    Axis? affinity,
  }) {
    final feedback = DefaultTextStyle(
      style: DionTypography.bodySmall(context.textPrimary),
      child: Transform.translate(
        offset: Offset(-width / 2, -RatingChip.height / 2),
        child: RatingChip(entry: entry, width: width),
      ),
    );
    final whileDragging = Opacity(opacity: 0.3, child: child);
    void started() => setState(() => _dragging = entry);
    if (dragNeedsLongPress && affinity == null) {
      return LongPressDraggable<EntrySaved>(
        data: entry,
        feedback: feedback,
        childWhenDragging: whileDragging,
        dragAnchorStrategy: pointerDragAnchorStrategy,
        onDragStarted: started,
        onDragUpdate: _onDragUpdate,
        onDragEnd: (_) => _endDrag(),
        child: child,
      );
    }
    return Draggable<EntrySaved>(
      data: entry,
      affinity: affinity,
      feedback: feedback,
      childWhenDragging: whileDragging,
      dragAnchorStrategy: pointerDragAnchorStrategy,
      onDragStarted: started,
      onDragUpdate: _onDragUpdate,
      onDragEnd: (_) => _endDrag(),
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    return NavScaff(
      title: const Text('Rating beam'),
      actions: [
        DionIconbutton(
          tooltip: 'Zoom out (Ctrl+scroll or pinch)',
          icon: const Icon(Icons.zoom_out),
          onPressed: _zoom > _minZoom ? () => _zoomBy(1 / _zoomStep) : null,
        ),
        DionIconbutton(
          tooltip: 'Zoom in (Ctrl+scroll or pinch)',
          icon: const Icon(Icons.zoom_in),
          onPressed: _zoom < _maxZoom ? () => _zoomBy(_zoomStep) : null,
        ),
        DionIconbutton(
          tooltip: 'Share as image (at the current zoom)',
          icon: const Icon(Icons.share),
          onPressed: libraryLoaded
              ? () => shareBoundaryAsImage(_captureKey, name: 'rating-beam')
              : null,
        ),
        DionIconbutton(
          tooltip: 'Options',
          icon: const Icon(Icons.tune),
          onPressed: () => showRatingOptionsDialog(context),
        ),
      ],
      child: !libraryLoaded
          ? const Center(child: DionProgressBar())
          : Column(
              children: [
                Expanded(child: _buildBeam(context)),
                _buildTray(context),
              ],
            ),
    );
  }

  Widget _buildBeam(BuildContext context) {
    return Listener(
      onPointerDown: _onPointerDown,
      onPointerMove: _onPointerMove,
      onPointerUp: _onPointerEnd,
      onPointerCancel: _onPointerEnd,
      child: Stack(
        children: [
          Positioned.fill(
            child: SingleChildScrollView(
              key: _viewportKey,
              controller: _scroll,
              physics: _pinchStartSpan != null
                  ? const NeverScrollableScrollPhysics()
                  : null,
              child: Builder(
                builder: (context) {
                  final scrollable = Scrollable.of(context);
                  if (!identical(scrollable, _scrollable)) {
                    _autoScroller?.stopAutoScroll();
                    _scrollable = scrollable;
                    _autoScroller = EdgeDraggingAutoScroller(
                      scrollable,
                      onScrollViewScrolled: _onAutoScrolled,
                      velocityScalar: 50,
                    );
                  }
                  return Listener(
                    onPointerSignal: _onPointerSignal,
                    onPointerPanZoomStart: (_) => _panZoomStartZoom = _zoom,
                    onPointerPanZoomUpdate: (event) {
                      if (event.scale != 1) {
                        _zoomTo(
                          _panZoomStartZoom * event.scale,
                          event.position.dy,
                        );
                      }
                    },
                    child: DragTarget<EntrySaved>(
                      onMove: (details) => _updateHover(details.offset),
                      onLeave: (_) => setState(() => _hover = null),
                      onAcceptWithDetails: (details) =>
                          _rate(details.data, _ratingAtGlobal(details.offset)),
                      builder: (context, _, _) => LayoutBuilder(
                        builder: (context, constraints) =>
                            _buildCanvas(context, constraints.maxWidth),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
          if (_dragging != null)
            Positioned(
              top: DionSpacing.sm,
              left: DionSpacing.md,
              right: DionSpacing.md,
              child: Center(child: DragHint(child: _hintText(context))),
            ),
        ],
      ),
    );
  }

  Widget _hintText(BuildContext context) {
    final dragging = _dragging!;
    if (_overTray) {
      return Text(
        dragging.userRating == null
            ? 'Drop on the beam to rate'
            : 'Release to clear the rating',
      );
    }
    final hover = _hover;
    if (hover == null) return const Text('Drop on the beam to rate');
    final others = [
      for (final item in ratedItems)
        if (!identical(item.value, dragging)) item,
    ];
    final above = others.where((i) => i.rating >= hover).lastOrNull;
    final below = others.where((i) => i.rating < hover).firstOrNull;
    final rank = others.where((i) => i.rating > hover).length + 1;
    final muted = context.textTertiary;
    String describe(RatedItem<EntrySaved> i) =>
        '${i.value.title} ${i.rating.toStringAsFixed(2)}';
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '${hover.toStringAsFixed(2)}  ·  #$rank of ${others.length + 1}',
          style: DionTypography.titleSmall(context.textPrimary)
              .copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
        ),
        Text(
          '↑ ${above == null ? 'top' : describe(above)}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: DionTypography.bodySmall(muted),
        ),
        Text(
          '↓ ${below == null ? 'bottom' : describe(below)}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: DionTypography.bodySmall(muted),
        ),
      ],
    );
  }

  Widget _buildCanvas(BuildContext context, double width) {
    final items = ratedItems;
    final tiers = ratingTiers;
    final available = math.max(_minChipWidth, width - _chipsLeft - 8);
    final lanes = ((available + _laneGap) / (_minChipWidth + _laneGap))
        .floor()
        .clamp(1, _maxLanes);
    final chipWidth = (available - _laneGap * (lanes - 1)) / lanes;

    final hover = _hover;
    final neighbours = <EntrySaved>{};
    if (hover != null && _dragging != null) {
      final others = items.where((i) => !identical(i.value, _dragging));
      if (others.where((i) => i.rating >= hover).lastOrNull case final a?) {
        neighbours.add(a.value);
      }
      if (others.where((i) => i.rating < hover).firstOrNull case final b?) {
        neighbours.add(b.value);
      }
    }

    final laneBottoms = List.filled(lanes, double.negativeInfinity);
    final chips = <Widget>[];
    final leaders = <(double, Offset, Color)>[];
    var height = _yOf(0) + _pad;
    for (final item in items) {
      final y = _yOf(item.rating);
      final want = y - RatingChip.height / 2;
      var lane = 0;
      var top = double.infinity;
      for (var l = 0; l < lanes; l++) {
        final candidate = math.max(want, laneBottoms[l] + 3);
        if (candidate < top - 0.5) {
          top = candidate;
          lane = l;
        }
      }
      laneBottoms[lane] = top + RatingChip.height;
      height = math.max(height, top + RatingChip.height + 12);
      final left = _chipsLeft + lane * (chipWidth + _laneGap);
      final entry = item.value;
      final accent = colorForName(entry.title);
      leaders.add((y, Offset(left, top + RatingChip.height / 2), accent));
      chips.add(
        Positioned(
          key: ObjectKey(entry),
          left: left,
          top: top,
          child: _draggable(
            entry,
            chipWidth,
            GestureDetector(
              onTap: () => context.push('/detail', extra: [entry]),
              child: RatingChip(
                entry: entry,
                width: chipWidth,
                highlighted: neighbours.contains(entry),
                accent: accent,
              ),
            ),
          ),
        ),
      );
    }

    final scheme = context.textTertiary;
    return RepaintBoundary(
      key: _captureKey,
      child: ColoredBox(
        color: context.isDarkMode
            ? DionColors.surfaceDark
            : DionColors.surfaceLight,
        child: SizedBox(
          key: _canvasKey,
          width: width,
          height: height,
          child: Stack(
            children: [
              for (final (index, tier) in tiers.indexed) ...[
                Positioned(
                  left: 4,
                  right: 4,
                  top: _yOf(tier.top) - 18,
                  height: _yOf(tier.bottom) - _yOf(tier.top) + 36,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: DionColors.tier(index)
                          .withValues(alpha: tier.isPlaceholder ? 0.04 : 0.1),
                      borderRadius: BorderRadius.circular(DionRadius.xl),
                      border: Border.all(
                        color: DionColors.tier(index)
                            .withValues(alpha: tier.isPlaceholder ? 0.2 : 0.35),
                      ),
                    ),
                    child: tier.isPlaceholder
                        ? Padding(
                            padding: const EdgeInsets.only(
                              left: _chipsLeft - 4,
                            ),
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: Text(
                                'Empty tier, drop an entry here',
                                style: DionTypography.labelSmall(scheme),
                              ),
                            ),
                          )
                        : null,
                  ),
                ),
                Positioned(
                  left: 8,
                  top: (_yOf(tier.top) + _yOf(tier.bottom)) / 2 - 11,
                  child: Text(
                    tierLabel(index),
                    textScaler: TextScaler.noScaling,
                    style: const TextStyle(
                      fontSize: 22 * 0.52,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFFFFFFFF),
                    ),
                  ),
                ),
              ],
              Positioned.fill(
                child: CustomPaint(
                  painter: _BeamPainter(
                    pointHeight: _pointHeight,
                    leaders: leaders,
                    hover: _overTray ? null : hover,
                    lineColor: scheme,
                    labelStyle: DionTypography.labelSmall(scheme),
                    guideLabelStyle: DionTypography.labelSmall(
                      const Color(0xFF000000),
                    ).copyWith(fontWeight: FontWeight.w700),
                  ),
                ),
              ),
              ...chips,
              if (items.isEmpty && unratedEntries.isEmpty)
                Positioned(
                  left: _chipsLeft,
                  right: DionSpacing.lg,
                  top: _yOf(2.5) - 20,
                  child: Text(
                    'Add entries to your library to rate them here.',
                    style: DionTypography.bodySmall(scheme),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTray(BuildContext context) {
    final unrated = unratedEntries;
    final hot = _overTray && _dragging?.userRating != null;
    return DragTarget<EntrySaved>(
      onWillAcceptWithDetails: (details) => details.data.userRating != null,
      onMove: (_) {
        if (!_overTray) setState(() => _overTray = true);
      },
      onLeave: (_) => setState(() => _overTray = false),
      onAcceptWithDetails: (details) => _rate(details.data, null),
      builder: (context, _, _) => AnimatedContainer(
        duration: DionDuration.fast,
        padding: const EdgeInsets.fromLTRB(
          DionSpacing.md,
          DionSpacing.sm,
          DionSpacing.md,
          DionSpacing.md,
        ),
        decoration: BoxDecoration(
          color: hot
              ? DionColors.error.withValues(alpha: 0.12)
              : context.surfaceMuted,
          border: Border(top: BorderSide(color: context.borderColor)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              unrated.isEmpty
                  ? 'Everything is rated. Drop an entry here to clear its rating.'
                  : 'Unrated (${unrated.length}): drag onto the beam. '
                        'Drop here to clear a rating.',
              style: DionTypography.labelSmall(context.textTertiary),
            ),
            if (unrated.isNotEmpty) ...[
              const SizedBox(height: DionSpacing.sm),
              SizedBox(
                height: RatingChip.height,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: unrated.length,
                  separatorBuilder: (_, _) =>
                      const SizedBox(width: DionSpacing.sm),
                  itemBuilder: (context, index) {
                    final entry = unrated[index];
                    return _draggable(
                      entry,
                      150,
                      GestureDetector(
                        onTap: () => context.push('/detail', extra: [entry]),
                        child: RatingChip(entry: entry, width: 150),
                      ),
                      affinity: Axis.vertical,
                    );
                  },
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _BeamPainter extends CustomPainter {
  final double pointHeight;

  final List<(double, Offset, Color)> leaders;
  final double? hover;
  final Color lineColor;
  final TextStyle labelStyle;
  final TextStyle guideLabelStyle;

  _BeamPainter({
    required this.pointHeight,
    required this.leaders,
    required this.hover,
    required this.lineColor,
    required this.labelStyle,
    required this.guideLabelStyle,
  });

  double _yOf(double rating) => _pad + (maxUserRating - rating) * pointHeight;

  @override
  void paint(Canvas canvas, Size size) {
    final beam = Paint()
      ..color = lineColor.withValues(alpha: 0.5)
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(_beamX, _yOf(maxUserRating)),
      Offset(_beamX, _yOf(0)),
      beam,
    );

    final tick = Paint()
      ..color = lineColor.withValues(alpha: 0.6)
      ..strokeWidth = 1;
    // Finer ticks and labels appear once there is room for them. Steps are
    // in hundredths so the modulo checks stay exact.
    final (step, labelStep, decimals) = switch (pointHeight) {
      >= 3000 => (1, 5, 2),
      >= 1200 => (5, 10, 1),
      >= 300 => (10, 50, 1),
      >= 150 => (25, 100, 0),
      >= 60 => (50, 100, 0),
      _ => (100, 100, 0),
    };
    final count = (maxUserRating * 100 / step).round();
    final top = _yOf(maxUserRating);
    for (var i = 0; i <= count; i++) {
      final hundredths = i * step;
      final rating = hundredths / 100;
      final y = _yOf(rating);
      if (y < top - 1 || y > size.height + 1) continue;
      final whole = hundredths % 100 == 0;
      final labeled = hundredths % labelStep == 0;
      final half = whole
          ? 7.0
          : labeled
          ? 5.0
          : 3.0;
      canvas.drawLine(Offset(_beamX - half, y), Offset(_beamX + half, y), tick);
      if (labeled) {
        final label = TextPainter(
          text: TextSpan(
            text: rating.toStringAsFixed(whole ? 0 : decimals),
            style: labelStyle,
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        label.paint(
          canvas,
          Offset(_beamX - 12 - label.width, y - label.height / 2),
        );
        label.dispose();
      }
    }

    final leader = Paint()..strokeWidth = 1.5;
    final dot = Paint();
    final dotOutline = Paint()
      ..color = lineColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    for (final (y, chip, color) in leaders) {
      leader.color = color.withValues(alpha: 0.75);
      dot.color = color;
      canvas.drawLine(Offset(_beamX, y), chip, leader);
      canvas.drawCircle(Offset(_beamX, y), 4.5, dot);
      canvas.drawCircle(Offset(_beamX, y), 4.5, dotOutline);
    }

    final hover = this.hover;
    if (hover != null) {
      final y = _yOf(hover);
      final guide = Paint()
        ..color = DionColors.star
        ..strokeWidth = 2;
      for (var x = _beamX - 20; x < size.width - 60; x += 9) {
        canvas.drawLine(
          Offset(x, y),
          Offset(math.min(x + 5, size.width), y),
          guide,
        );
      }
      final label = TextPainter(
        text: TextSpan(text: hover.toStringAsFixed(2), style: guideLabelStyle),
        textDirection: TextDirection.ltr,
      )..layout();
      final box = Rect.fromLTWH(
        size.width - label.width - 12,
        y - label.height / 2 - 2,
        label.width + 8,
        label.height + 4,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(box, const Radius.circular(DionRadius.sm)),
        Paint()..color = DionColors.star,
      );
      label.paint(canvas, Offset(box.left + 4, box.top + 2));
      label.dispose();
    }
  }

  @override
  bool shouldRepaint(_BeamPainter old) =>
      old.pointHeight != pointHeight ||
      old.hover != hover ||
      old.lineColor != lineColor ||
      old.leaders.length != leaders.length ||
      !_sameLeaders(old.leaders, leaders);

  static bool _sameLeaders(
    List<(double, Offset, Color)> a,
    List<(double, Offset, Color)> b,
  ) {
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
