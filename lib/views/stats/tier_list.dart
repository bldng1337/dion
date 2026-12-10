import 'dart:async';
import 'dart:math' as math;

import 'package:awesome_extensions/awesome_extensions.dart' hide NavigatorExt;
import 'package:dionysos/data/activity/rating.dart';
import 'package:dionysos/data/entry/entry_saved.dart';
import 'package:dionysos/data/rating.dart';
import 'package:dionysos/data/settings/appsettings.dart';
import 'package:dionysos/service/rating.dart';
import 'package:dionysos/utils/design_tokens.dart';
import 'package:dionysos/utils/media_type.dart';
import 'package:dionysos/utils/observer.dart';
import 'package:dionysos/utils/service.dart';
import 'package:dionysos/utils/share_image.dart';
import 'package:dionysos/views/activity/insights/insight_widgets.dart';
import 'package:dionysos/views/stats/rating_common.dart';
import 'package:dionysos/widgets/buttons/iconbutton.dart';
import 'package:dionysos/widgets/buttons/textbutton.dart';
import 'package:dionysos/widgets/progress.dart';
import 'package:dionysos/widgets/scaffold.dart';
import 'package:dionysos/widgets/settings/setting_toggle.dart';
import 'package:flutter/material.dart' show Icons;
import 'package:flutter/widgets.dart';
import 'package:flutter_dispose_scope/flutter_dispose_scope.dart';

const _tileWidth = 60.0;
const _tileHeight = 84.0;
const _tileGap = 6.0;
const _rowPad = 6.0;
const _labelWidth = 52.0;

const _poolPreview = 60;

typedef _Target = ({int? tier, int slot});

class TierListView extends StatefulWidget {
  const TierListView({super.key});

  @override
  State<TierListView> createState() => _TierListViewState();
}

class _TierListViewState extends State<TierListView>
    with StateDisposeScopeMixin, RatedLibraryMixin {
  late final ScrollController _scroll = ScrollController()..disposedBy(scope);
  final _rowKeys = <int?, GlobalKey>{};
  final _captureKey = GlobalKey();
  ScrollableState? _scrollable;
  EdgeDraggingAutoScroller? _autoScroller;

  bool _showAllUnrated = false;
  EntrySaved? _dragging;
  _Target? _target;

  @override
  void initState() {
    super.initState();
    scope.addDispose(() => _autoScroller?.stopAutoScroll());
    final display = settings.library.rating.tierList;
    Observer(
      () => setState(() {}),
      Listenable.merge([
        display.showScores,
        display.showProgress,
        display.showMedium,
      ]),
      callOnInit: false,
    ).disposedBy(scope);
  }

  GlobalKey _rowKey(int? tier) => _rowKeys.putIfAbsent(tier, GlobalKey.new);

  static int _perRow(double width) => math.max(
    1,
    ((width - 2 * _rowPad + _tileGap) / (_tileWidth + _tileGap)).floor(),
  );

  int? _slotAt(int? tier, Offset global, int count) {
    final box = _rowKey(tier).currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.attached) return null;
    final local = box.globalToLocal(global);
    final perRow = _perRow(box.size.width);
    final rows = math.max(1, (count + perRow - 1) ~/ perRow);
    final row = ((local.dy - _rowPad) / (_tileHeight + _tileGap)).floor().clamp(
      0,
      rows - 1,
    );
    final column =
        ((local.dx - _rowPad + _tileGap / 2) / (_tileWidth + _tileGap))
            .round()
            .clamp(0, perRow);
    return (row * perRow + column).clamp(0, count);
  }

  TierPlacement<EntrySaved>? _placement(
    RatingTier<EntrySaved> tier,
    int slot,
    EntrySaved entry,
  ) {
    final current = tier.items.indexWhere((i) => identical(i.value, entry));
    if (current >= 0 && (slot == current || slot == current + 1)) return null;
    final index = current >= 0 && slot > current ? slot - 1 : slot;
    return placeInTier(tier, index, moving: entry);
  }

  void _hover(int? tier, Offset global, int count) {
    final slot = _slotAt(tier, global, count);
    if (slot == null) return;
    final target = (tier: tier, slot: slot);
    if (target != _target) setState(() => _target = target);
  }

  void _drop(int? tierIndex, EntrySaved entry) {
    final target = _target;
    setState(() => _target = null);
    final service = locate<RatingService>();
    if (tierIndex == null) {
      unawaited(service.setRating(entry, null, RatingSource.tierList));
      return;
    }
    if (target == null || target.tier != tierIndex) return;
    final tiers = ratingTiers;
    if (tierIndex >= tiers.length) return;
    final placement = _placement(tiers[tierIndex], target.slot, entry);
    if (placement == null) return;
    unawaited(
      service.setRating(
        entry,
        placement.rating,
        RatingSource.tierList,
        adjusted: placement.adjusted,
      ),
    );
  }

  void _endDrag() {
    _autoScroller?.stopAutoScroll();
    setState(() {
      _dragging = null;
      _target = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final display = settings.library.rating.tierList;
    final showScores = display.showScores.value;
    return NavScaff(
      title: const Text('Tier list'),
      actions: [
        DionIconbutton(
          tooltip: showScores ? 'Hide scores' : 'Show scores',
          icon: Icon(showScores ? Icons.pin : Icons.pin_outlined),
          onPressed: () => display.showScores.value = !showScores,
        ),
        DionIconbutton(
          tooltip: 'Share as image',
          icon: const Icon(Icons.share),
          onPressed: libraryLoaded
              ? () => shareBoundaryAsImage(_captureKey, name: 'tier-list')
              : null,
        ),
        DionIconbutton(
          tooltip: 'Options',
          icon: const Icon(Icons.tune),
          onPressed: () => showRatingOptionsDialog(
            context,
            extra: [
              SettingToggle(title: 'Show scores', setting: display.showScores),
              SettingToggle(
                title: 'Show progress',
                setting: display.showProgress,
              ),
              SettingToggle(title: 'Show medium', setting: display.showMedium),
            ],
          ),
        ),
      ],
      child: !libraryLoaded
          ? const Center(child: DionProgressBar())
          : Stack(
              children: [
                Positioned.fill(
                  child: SingleChildScrollView(
                    controller: _scroll,
                    child: Builder(
                      builder: (context) {
                        final scrollable = Scrollable.of(context);
                        if (!identical(scrollable, _scrollable)) {
                          _autoScroller?.stopAutoScroll();
                          _scrollable = scrollable;
                          _autoScroller = EdgeDraggingAutoScroller(
                            scrollable,
                            velocityScalar: 50,
                          );
                        }
                        return _buildRows(context);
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
    final target = _target;
    if (target == null) return const Text('Drop between two entries');
    final tierIndex = target.tier;
    if (tierIndex == null) {
      return Text(
        dragging.userRating == null
            ? 'Already unrated'
            : 'Release to clear the rating',
      );
    }
    final tiers = ratingTiers;
    if (tierIndex >= tiers.length) return const SizedBox.shrink();
    final tier = tiers[tierIndex];
    final placement = _placement(tier, target.slot, dragging);
    if (placement == null) return const Text('Stays where it is');
    final others = [
      for (final item in tier.items)
        if (!identical(item.value, dragging)) item,
    ];
    final current = tier.items.indexWhere((i) => identical(i.value, dragging));
    final index = current >= 0 && target.slot > current
        ? target.slot - 1
        : target.slot;
    final above = index > 0 ? others[index - 1].value.title : null;
    final below = index < others.length ? others[index].value.title : null;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'Tier ${tierLabel(tierIndex)}  →  '
          '${placement.rating.toStringAsFixed(2)}',
          style: DionTypography.titleSmall(context.textPrimary)
              .copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
        ),
        Text(
          tier.isPlaceholder
              ? 'Starts this tier'
              : 'between ${above ?? 'the top of the tier'} '
                    'and ${below ?? 'the bottom of the tier'}',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: DionTypography.bodySmall(context.textTertiary),
        ),
      ],
    );
  }

  Widget _buildRows(BuildContext context) {
    final tiers = ratingTiers;
    final unrated = unratedEntries;
    final shownUnrated = _showAllUnrated
        ? unrated
        : unrated.take(_poolPreview).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        RepaintBoundary(
          key: _captureKey,
          child: ColoredBox(
            color: context.isDarkMode
                ? DionColors.surfaceDark
                : DionColors.surfaceLight,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (index, tier) in tiers.indexed)
                  _buildRow(
                    context,
                    tier: index,
                    entries: [for (final item in tier.items) item.value],
                    label: Text(
                      tierLabel(index),
                      textScaler: TextScaler.noScaling,
                      style: const TextStyle(
                        fontSize: 30 * 0.52,
                        fontWeight: FontWeight.w800,
                        color:  Color(0xFFFFFFFF),
                      ),
                    ),
                    caption: tier.isPlaceholder
                        ? 'empty'
                        : tier.top == tier.bottom
                        ? tier.top.toStringAsFixed(1)
                        : '${tier.bottom.toStringAsFixed(1)}–'
                              '${tier.top.toStringAsFixed(1)}',
                    color: DionColors.tier(index)
                        .withValues(alpha: tier.isPlaceholder ? 0.08 : 0.16),
                    empty: 'Drop entries here',
                  ),
              ],
            ),
          ),
        ),
        _buildRow(
          context,
          tier: null,
          entries: shownUnrated,
          label: Icon(
            Icons.help_outline,
            size: 22,
            color: context.textTertiary,
          ),
          caption: 'unrated',
          color: context.surfaceMuted,
          empty: 'Drop an entry here to clear its rating',
          footer: shownUnrated.length < unrated.length
              ? DionTextbutton(
                  onPressed: () => setState(() => _showAllUnrated = true),
                  child: Text('Show all ${unrated.length}'),
                )
              : null,
        ),
        Padding(
          padding: const EdgeInsets.all(DionSpacing.lg),
          child: Text(
            'Dropping between two entries gives the midpoint of their '
            'scores; at a tier edge the tier bound is used. Tiers form '
            'wherever your ratings leave a gap of at least the tier gap, '
            'the same as on the rating beam.',
            style: DionTypography.bodySmall(context.textTertiary),
          ),
        ),
      ],
    );
  }

  Widget _buildRow(
    BuildContext context, {
    required int? tier,
    required List<EntrySaved> entries,
    required Widget label,
    required String caption,
    required Color color,
    required String empty,
    Widget? footer,
  }) {
    final target = _target;
    final targeted = _dragging != null && target != null && target.tier == tier;
    return DragTarget<EntrySaved>(
      onWillAcceptWithDetails: (details) =>
          tier != null || details.data.userRating != null,
      onMove: (details) => _hover(tier, details.offset, entries.length),
      onLeave: (_) {
        if (_target?.tier == tier) setState(() => _target = null);
      },
      onAcceptWithDetails: (details) => _drop(tier, details.data),
      builder: (context, _, _) => DecoratedBox(
        decoration: BoxDecoration(
          color: targeted ? DionColors.primary.withValues(alpha: 0.08) : null,
          border: Border(bottom: BorderSide(color: context.dionDivider)),
        ),
        child: Stack(
          children: [
            Padding(
              padding: const EdgeInsets.only(left: _labelWidth),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  LayoutBuilder(
                    key: _rowKey(tier),
                    builder: (context, constraints) => _buildTiles(
                      context,
                      entries,
                      constraints.maxWidth,
                      caret: targeted ? target.slot : null,
                      empty: empty,
                    ),
                  ),
                  ?footer,
                ],
              ),
            ),
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              width: _labelWidth,
              child: ColoredBox(
                color: color,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    label,
                    const SizedBox(height: DionSpacing.xs),
                    Text(
                      caption,
                      textAlign: TextAlign.center,
                      style: DionTypography.labelSmall(context.textSecondary)
                          .copyWith(fontSize: 9.5),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTiles(
    BuildContext context,
    List<EntrySaved> entries,
    double width, {
    required int? caret,
    required String empty,
  }) {
    final perRow = _perRow(width);
    Offset? caretAt;
    if (caret != null) {
      var row = caret ~/ perRow;
      var column = caret % perRow;
      if (caret == entries.length && column == 0 && caret > 0) {
        row--;
        column = perRow;
      }
      caretAt = Offset(
        _rowPad + column * (_tileWidth + _tileGap) - _tileGap / 2 - 1.5,
        _rowPad + row * (_tileHeight + _tileGap),
      );
    }
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: _tileHeight + 2 * _rowPad),
      child: Stack(
        children: [
          Padding(
            padding: const EdgeInsets.all(_rowPad),
            child: entries.isEmpty
                ? SizedBox(
                    height: _tileHeight,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        empty,
                        style: DionTypography.bodySmall(context.textTertiary),
                      ).paddingOnly(left: DionSpacing.sm),
                    ),
                  )
                : Wrap(
                    spacing: _tileGap,
                    runSpacing: _tileGap,
                    children: [
                      for (final entry in entries) _buildTile(context, entry),
                    ],
                  ),
          ),
          if (caretAt != null)
            Positioned(
              left: math.max(0, caretAt.dx),
              top: caretAt.dy,
              child: Container(
                width: 3,
                height: _tileHeight,
                decoration: BoxDecoration(
                  color: DionColors.primary,
                  borderRadius: BorderRadius.circular(DionRadius.xs),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildTile(BuildContext context, EntrySaved entry) {
    final display = settings.library.rating.tierList;
    final tile = _Tile(
      entry: entry,
      showScore: display.showScores.value,
      showProgress: display.showProgress.value,
      showMedium: display.showMedium.value,
    );
    final feedback = DefaultTextStyle(
      style: DionTypography.bodySmall(context.textPrimary),
      child: Transform.translate(
        offset: const Offset(-_tileWidth / 2, -_tileHeight / 2),
        child: tile,
      ),
    );
    final whileDragging = Opacity(opacity: 0.3, child: tile);
    void started() => setState(() => _dragging = entry);
    void update(DragUpdateDetails details) =>
        _autoScroller?.startAutoScrollIfNecessary(
          Rect.fromCenter(center: details.globalPosition, width: 1, height: 80),
        );
    if (dragNeedsLongPress) {
      return LongPressDraggable<EntrySaved>(
        data: entry,
        feedback: feedback,
        childWhenDragging: whileDragging,
        dragAnchorStrategy: pointerDragAnchorStrategy,
        onDragStarted: started,
        onDragUpdate: update,
        onDragEnd: (_) => _endDrag(),
        child: tile,
      );
    }
    return Draggable<EntrySaved>(
      data: entry,
      feedback: feedback,
      childWhenDragging: whileDragging,
      dragAnchorStrategy: pointerDragAnchorStrategy,
      onDragStarted: started,
      onDragUpdate: update,
      onDragEnd: (_) => _endDrag(),
      child: tile,
    );
  }
}

class _Tile extends StatelessWidget {
  final EntrySaved entry;
  final bool showScore;
  final bool showProgress;
  final bool showMedium;

  const _Tile({
    required this.entry,
    required this.showScore,
    required this.showProgress,
    required this.showMedium,
  });

  @override
  Widget build(BuildContext context) {
    final rating = entry.userRating;
    const white = Color(0xFFFFFFFF);
    final total = entry.totalEpisodes;
    final done = entry.latestEpisode;
    return SizedBox(
      width: _tileWidth,
      height: _tileHeight,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(DionRadius.md),
        child: Stack(
          fit: StackFit.expand,
          children: [
            InsightCover(entry: entry),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: IgnorePointer(
                child: Container(
                  padding: const EdgeInsets.fromLTRB(3, 12, 3, 3),
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Color(0x00000000), Color(0xC0000000)],
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (showProgress && total > 0)
                        _Pill(
                          color: done >= total
                              ? DionColors.success.withValues(alpha: 0.85)
                              : const Color(0x99000000),
                          child: Text(
                            '$done/$total',
                            textScaler: TextScaler.noScaling,
                            style: DionTypography.labelSmall(white).copyWith(
                              fontSize: 8,
                              fontWeight: FontWeight.w700,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ).paddingOnly(bottom: 2),
                      Text(
                        entry.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textScaler: TextScaler.noScaling,
                        style: DionTypography.labelSmall(white)
                            .copyWith(fontSize: 8.5, height: 1.15),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (showMedium)
              Positioned(
                top: 2,
                left: 2,
                child: IgnorePointer(
                  child: _Pill(
                    color: const Color(0x99000000),
                    child: Icon(entry.mediaType.icon, size: 10, color: white),
                  ),
                ),
              ),
            if (showScore && rating != null)
              Positioned(
                top: 2,
                right: 2,
                child: IgnorePointer(
                  child: _Pill(
                    color: const Color(0x99000000),
                    child: Text(
                      rating.toStringAsFixed(2),
                      textScaler: TextScaler.noScaling,
                      style: DionTypography.labelSmall(white).copyWith(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w700,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  final Color color;
  final Widget child;

  const _Pill({required this.color, required this.child});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 1),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(DionRadius.sm),
      ),
      child: child,
    );
  }
}
