import 'dart:io';

import 'package:awesome_extensions/awesome_extensions.dart' hide NavigatorExt;
import 'package:dionysos/data/entry/entry_saved.dart';
import 'package:dionysos/data/rating.dart';
import 'package:dionysos/data/settings/appsettings.dart';
import 'package:dionysos/service/database.dart';
import 'package:dionysos/utils/design_tokens.dart';
import 'package:dionysos/utils/observer.dart';
import 'package:dionysos/utils/safe_set_state.dart';
import 'package:dionysos/utils/service.dart';
import 'package:dionysos/views/activity/insights/insight_widgets.dart';
import 'package:dionysos/widgets/dialog.dart';
import 'package:dionysos/widgets/settings/setting_slider.dart';
import 'package:flutter/material.dart' show showDialog;
import 'package:flutter/widgets.dart';
import 'package:flutter_dispose_scope/flutter_dispose_scope.dart';

mixin RatedLibraryMixin<W extends StatefulWidget> on StateDisposeScopeMixin<W> {
  List<EntrySaved>? _entries;

  bool get libraryLoaded => _entries != null;

  @override
  void initState() {
    super.initState();
    final db = locate<Database>();
    Observer(_load, db.getListenable(DBEvent.entryAddedOrRemoved))
        .disposedBy(scope);
    // Entries are shared instances updated in place, so a change only needs
    // a rebuild, not a reload.
    Observer(
      () => safeSetState(() {}),
      Listenable.merge([
        db.getListenable(DBEvent.entryUpdated),
        settings.library.rating.tierGap,
      ]),
      callOnInit: false,
    ).disposedBy(scope);
  }

  Future<void> _load() async {
    final entries = await locate<Database>().getAllEntries().toList();
    safeSetState(() => _entries = entries);
  }

  List<RatedItem<EntrySaved>> get ratedItems => [
    for (final entry in _entries ?? const <EntrySaved>[])
      if (entry.userRating case final rating?)
        RatedItem(entry, rating, entry.title.toLowerCase()),
  ]..sort(compareRated);

  List<EntrySaved> get unratedEntries => [
    for (final entry in _entries ?? const <EntrySaved>[])
      if (entry.userRating == null) entry,
  ]..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));

  double get tierGap => settings.library.rating.tierGap.value;

  List<RatingTier<EntrySaved>> get ratingTiers =>
      buildRatingTiers(ratedItems, gap: tierGap);
}

bool get dragNeedsLongPress => Platform.isAndroid || Platform.isIOS;

Future<void> showTierGapDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (context) => DionDialog(
      child: Padding(
        padding: const EdgeInsets.all(DionSpacing.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Tiers',
              style: DionTypography.titleMedium(context.textPrimary),
            ),
            const SizedBox(height: DionSpacing.xs),
            Text(
              'A gap of at least this size between two neighbouring ratings '
              'starts a new tier. The rating beam and the tier list share it.',
              style: DionTypography.bodySmall(context.textSecondary),
            ),
            SettingSlider<double>(
              title: 'Tier gap',
              setting: settings.library.rating.tierGap,
              min: 0.1,
              max: 1,
              step: 0.05,
            ),
          ],
        ),
      ),
    ),
  );
}

class TierBadge extends StatelessWidget {
  final int index;
  final double size;
  final bool placeholder;

  const TierBadge({
    super.key,
    required this.index,
    this.size = 22,
    this.placeholder = false,
  });

  @override
  Widget build(BuildContext context) {
    final color = DionColors.tier(index);
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: placeholder ? color.withValues(alpha: 0.35) : color,
        borderRadius: BorderRadius.circular(DionRadius.md),
      ),
      child: Text(
        tierLabel(index),
        textScaler: TextScaler.noScaling,
        style: TextStyle(
          fontSize: size * 0.52,
          fontWeight: FontWeight.w800,
          color: const Color(0xFFFFFFFF),
        ),
      ),
    );
  }
}

class RatingChip extends StatelessWidget {
  final EntrySaved entry;
  final double width;
  final bool highlighted;
  final bool showRating;

  static const height = 32.0;

  const RatingChip({
    super.key,
    required this.entry,
    required this.width,
    this.highlighted = false,
    this.showRating = true,
  });

  @override
  Widget build(BuildContext context) {
    final rating = entry.userRating;
    return Container(
      width: width,
      height: height,
      padding: const EdgeInsets.only(left: 3, right: DionSpacing.sm),
      decoration: BoxDecoration(
        color: context.isDarkMode
            ? DionColors.surfaceMutedDark
            : DionColors.surfaceLight,
        borderRadius: BorderRadius.circular(DionRadius.lg),
        border: Border.all(
          color: highlighted ? DionColors.primary : context.borderColor,
          width: highlighted ? 1.5 : 1,
        ),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 26,
            height: 26,
            child: InsightCover(entry: entry),
          ),
          const SizedBox(width: DionSpacing.sm - 2),
          Expanded(
            child: Text(
              entry.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: DionTypography.labelMedium(context.textPrimary),
            ),
          ),
          if (showRating && rating != null)
            Text(
              rating.toStringAsFixed(2),
              style: DionTypography.labelSmall(context.textTertiary).copyWith(
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ).paddingOnly(left: DionSpacing.xs),
        ],
      ),
    );
  }
}

class DragHint extends StatelessWidget {
  final Widget child;

  const DragHint({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: DionSpacing.md,
          vertical: DionSpacing.sm,
        ),
        decoration: BoxDecoration(
          color: context.isDarkMode
              ? DionColors.surfaceMutedDark
              : DionColors.surfaceLight,
          borderRadius: BorderRadius.circular(DionRadius.xl),
          border: Border.all(color: context.borderColor),
          boxShadow: const [
            BoxShadow(
              color: Color(0x33000000),
              blurRadius: 12,
              offset: Offset(0, 4),
            ),
          ],
        ),
        child: DefaultTextStyle(
          style: DionTypography.bodySmall(context.textPrimary),
          child: child,
        ),
      ),
    );
  }
}
