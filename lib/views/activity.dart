import 'package:awesome_extensions/awesome_extensions.dart' hide NavigatorExt;
import 'package:dionysos/data/activity/activity.dart';
import 'package:dionysos/data/activity/episode.dart';
import 'package:dionysos/data/activity/rating.dart';
import 'package:dionysos/data/entry/entry.dart';
import 'package:dionysos/data/entry/entry_saved.dart';
import 'package:dionysos/service/database.dart';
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
import 'package:dionysos/utils/design_tokens.dart';
import 'package:dionysos/utils/media_type.dart';
import 'package:dionysos/utils/service.dart';
import 'package:dionysos/utils/time.dart';
import 'package:dionysos/widgets/buttons/clickable.dart';
import 'package:dionysos/widgets/container/container.dart';
import 'package:dionysos/widgets/dynamic_grid.dart';
import 'package:dionysos/widgets/image.dart';
import 'package:dionysos/widgets/scaffold.dart';
import 'package:flutter/material.dart' show Colors, Icons;
import 'package:flutter/widgets.dart';
import 'package:flutter_dispose_scope/flutter_dispose_scope.dart';
import 'package:go_router/go_router.dart';
import 'package:moment_dart/moment_dart.dart';

abstract class IRenderable {
  Widget render(BuildContext context);
}

/// A header to separate activities by day. Replaces the previous `Divider` name.
class DateHeader implements IRenderable {
  final DateTime date;
  final Duration duration;
  const DateHeader(this.date, this.duration);

  @override
  Widget render(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        20,
        DionSpacing.xxl,
        20,
        DionSpacing.sm,
      ),
      child: Row(
        children: [
          Text(
            date.toDateString(),
            style: context.titleLarge?.copyWith(
              fontWeight: FontWeight.w600,
              letterSpacing: -0.5,
              color: context.theme.colorScheme.onSurface,
            ),
          ),
          const Spacer(),
          if (duration > Duration.zero)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              child: DionContainer(
                color: context.theme.colorScheme.surfaceContainerHighest,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.timelapse,
                      size: 13,
                      color: context.theme.colorScheme.onSurfaceVariant,
                    ).paddingOnly(right: DionSpacing.xs),
                    Text(
                      duration.formatrelative(),
                      style: context.labelSmall?.copyWith(
                        color: context.theme.colorScheme.onSurfaceVariant,
                        fontWeight: FontWeight.w500,
                        letterSpacing: 0.2,
                      ),
                    ),
                  ],
                ).paddingAll(6),
              ),
            ),
        ],
      ),
    );
  }
}

abstract class ActivityItem<T extends Activity> implements IRenderable {
  final T activity;

  const ActivityItem(this.activity);

  Future<void> init();

  /// Null for activity types this version cannot show (e.g. synced from a
  /// newer one).
  static Future<ActivityItem?> getActionItem(Activity activity) async {
    switch (activity) {
      case final EpisodeActivity activity:
        final item = EpisodeActivityItem(activity);
        await item.init();
        return item;
      case final RatingActivity activity:
        final item = RatingActivityItem(activity);
        await item.init();
        return item;
    }
    return null;
  }
}

class EpisodeActivityItem extends ActivityItem<EpisodeActivity> {
  Extension? extension;
  EntrySaved? savedentry;
  EpisodeActivityItem(super.activity);

  @override
  Future<void> init() async {
    extension = activity.entry.extension;
    savedentry = await locate<Database>().isSaved(activity.entry);
  }

  @override
  Widget render(BuildContext context) {
    final Entry entry = savedentry ?? activity.entry;
    final action = switch (entry.mediaType) {
      MediaType.audio => 'Listened to',
      MediaType.video => 'Watched',
      MediaType.book => 'Read',
      MediaType.comic => 'Read',
      _ => 'Consumed',
    };
    if (extension == null) {
      return Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: DionSpacing.lg,
          vertical: DionSpacing.xs,
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(DionRadius.sm),
          child: DionContainer(
            color: context.theme.colorScheme.surfaceContainer,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Cover Image
                if (entry.cover != null) _ActivityCover(entry: entry),

                // Content
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(
                      14,
                      14,
                      14,
                      DionSpacing.md,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Title
                        Text(
                          entry.title.trim(),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: context.titleMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                            height: 1.2,
                            letterSpacing: -0.3,
                          ),
                        ),
                        const SizedBox(height: 6),
                        _ActivityMetadata(
                          activity: activity,
                          extensionName: null,
                        ),
                        const SizedBox(height: 10),

                        // Action & Episode Info
                        Text(
                          (activity.fromepisode == activity.toepisode)
                              ? '$action ${entry.mediaType.getEpisodeNames(1).toLowerCase()} ${activity.fromepisode}'
                              : '$action ${entry.mediaType.getEpisodeNames(2).toLowerCase()} ${activity.fromepisode}–${activity.toepisode}',
                          style: context.bodySmall?.copyWith(
                            fontWeight: FontWeight.w500,
                            color: context.theme.colorScheme.onSurface
                                .withValues(alpha: 0.85),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: DionSpacing.lg,
        vertical: 5,
      ),
      child: Clickable(
        onTap: () {
          context.push('/detail', extra: [entry]);
        },
        child: ClipRRect(
          borderRadius: BorderRadius.circular(DionRadius.sm),
          child: DionContainer(
            color: context.theme.colorScheme.surfaceContainer,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Cover Image
                if (entry.cover != null) _ActivityCover(entry: entry),

                // Content
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(
                      14,
                      14,
                      14,
                      DionSpacing.md,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Title
                        Text(
                          entry.title.trim(),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: context.titleMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                            height: 1.2,
                            letterSpacing: -0.3,
                          ),
                        ),
                        const SizedBox(height: 6),
                        _ActivityMetadata(
                          activity: activity,
                          extensionName: extension!.name,
                        ),
                        const SizedBox(height: 10),

                        // Action & Episode Info
                        Text(
                          (activity.fromepisode == activity.toepisode)
                              ? '$action ${entry.mediaType.getEpisodeNames(1).toLowerCase()} ${activity.fromepisode}'
                              : '$action ${entry.mediaType.getEpisodeNames(2).toLowerCase()} ${activity.fromepisode}–${activity.toepisode}',
                          style: context.bodySmall?.copyWith(
                            fontWeight: FontWeight.w500,
                            color: context.theme.colorScheme.onSurface
                                .withValues(alpha: 0.85),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class RatingActivityItem extends ActivityItem<RatingActivity> {
  EntrySaved? savedentry;
  RatingActivityItem(super.activity);

  @override
  Future<void> init() async {
    savedentry = await locate<Database>().isSaved(activity.entry);
  }

  @override
  Widget render(BuildContext context) {
    final Entry entry = savedentry ?? activity.entry;
    final scheme = context.theme.colorScheme;
    final from = activity.from;
    final to = activity.to;
    final change = switch ((from, to)) {
      (null, final double to) => 'Rated ${to.toStringAsFixed(2)}',
      (final double from, null) => 'Cleared ${from.toStringAsFixed(2)}',
      (final double from, final double to) =>
        '${from.toStringAsFixed(2)} → ${to.toStringAsFixed(2)}',
      _ => 'Rating changed',
    };
    final rose = from != null && to != null && to > from;
    final fell = from != null && (to == null || to < from);
    final progress = activity.totalEpisodes > 0
        ? '${entry.mediaType.getEpisodeNames(1)} ${activity.episode} of '
              '${activity.totalEpisodes}'
        : null;
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: DionSpacing.lg,
        vertical: 5,
      ),
      child: Clickable(
        onTap: () => context.push('/detail', extra: [entry]),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(DionRadius.sm),
          child: DionContainer(
            color: scheme.surfaceContainer,
            child: Row(
              children: [
                SizedBox(
                  width: 48,
                  height: 68,
                  child: DionImage(
                    imageUrl: entry.cover?.url,
                    boxFit: BoxFit.cover,
                    cacheWidth: 48,
                    httpHeaders: entry.cover?.header,
                  ),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: DionSpacing.md,
                      vertical: DionSpacing.sm,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          entry.title.trim(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.titleSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: DionSpacing.xs),
                        Text(
                          [
                            ?progress,
                            'via ${activity.source.label}',
                            activity.time.formatrelative(),
                          ].join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.labelSmall?.copyWith(
                            color: scheme.onSurface.withValues(alpha: 0.5),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Icon(
                  rose
                      ? Icons.trending_up
                      : fell
                      ? Icons.trending_down
                      : Icons.star_rounded,
                  size: 16,
                  color: rose
                      ? DionColors.success
                      : fell
                      ? DionColors.error
                      : DionColors.star,
                ),
                Text(
                  change,
                  style: context.labelMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ).paddingOnly(left: DionSpacing.xs, right: DionSpacing.md),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ActivityCover extends StatelessWidget {
  final Entry entry;

  const _ActivityCover({required this.entry});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 95,
      height: 135,
      child: Stack(
        fit: StackFit.expand,
        children: [
          DionImage(
            imageUrl: entry.cover?.url,
            boxFit: BoxFit.cover,
            cacheWidth: 95,
            httpHeaders: entry.cover?.header,
          ),
          // Media Type Badge
          Positioned(
            top: 5,
            left: 5,
            child: DionContainer(
              color: context.theme.colorScheme.surfaceContainer,
              child: Icon(
                entry.mediaType.icon,
                size: 11,
                color: context.theme.colorScheme.onSurface,
              ).paddingAll(DionSpacing.xs),
            ),
          ),
        ],
      ),
    );
  }
}

class _ActivityMetadata extends StatelessWidget {
  final EpisodeActivity activity;
  final String? extensionName;

  const _ActivityMetadata({
    required this.activity,
    required this.extensionName,
  });

  @override
  Widget build(BuildContext context) {
    final compact = context.isCompactWindow;
    return Wrap(
      spacing: compact ? 4 : 12,
      runSpacing: 4,
      children: [
        _buildMetaItem(
          context,
          Icons.timer_outlined,
          activity.duration.formatrelative(
            form: compact ? Abbreviation.full : Abbreviation.none,
          ),
          compact,
        ),
        _buildMetaItem(
          context,
          Icons.extension_outlined,
          extensionName ?? 'Extension not found',
          compact,
          color: extensionName == null ? Colors.redAccent : null,
        ),
        _buildMetaItem(
          context,
          Icons.access_time,
          activity.time.formatrelative(),
          compact,
        ),
      ],
    );
  }

  Widget _buildMetaItem(
    BuildContext context,
    IconData icon,
    String text,
    bool compact, {
    Color? color,
  }) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          icon,
          size: 13,
          color:
              color ??
              context.theme.colorScheme.onSurface.withValues(alpha: 0.45),
        ).paddingOnly(right: compact ? 2.5 : 4),
        Text(
          text,
          style: context.labelSmall?.copyWith(
            color:
                color ??
                context.theme.colorScheme.onSurface.withValues(alpha: 0.5),
            fontSize: 11.5,
            letterSpacing: 0.1,
          ),
        ),
      ],
    );
  }
}

class ActivityView extends StatefulWidget {
  const ActivityView({super.key});

  @override
  State<ActivityView> createState() => _ActivityViewState();
}

class _ActivityViewState extends State<ActivityView>
    with StateDisposeScopeMixin {
  late final DataSourceController<IRenderable> controller;

  /// Day of the last activity yielded, carried across pages so a day that
  /// spans a page boundary gets a single header.
  DateTime? _lastDay;

  Stream<IRenderable> getActionStream(int index) async* {
    if (index == 0) _lastDay = null;
    final str = locate<Database>().getActivities(index, 10);
    await for (final e in str) {
      final item = await ActivityItem.getActionItem(e);
      if (item == null) continue;
      // The whole local date: the day of month alone merged e.g. Jan 5 and
      // Feb 5, and the stored UTC date splits days at UTC midnight.
      final local = e.time.toLocal();
      final day = DateTime(local.year, local.month, local.day);
      if (day != _lastDay) {
        _lastDay = day;
        final dur = await locate<Database>().getActivityDuration(
          day,
          DateTime(day.year, day.month, day.day + 1).difference(day),
        );
        yield DateHeader(day, dur);
      }
      yield item;
    }
  }

  @override
  void initState() {
    controller = DataSourceController([
      // Date headers add to the yielded count, so delivered >= queried rows
      // and a short page still proves the query exhausted.
      SingleStreamSource((i) => getActionStream(i), pageSize: 10),
    ])..disposedBy(scope);
    super.initState();
  }

  @override
  Widget build(BuildContext context) {
    return NavScaff(
      title: const Text('Activity'),
      child: DynamicList(
        showDataSources: false,
        controller: controller,
        itemBuilder: (context, item) => item.render(context),
      ),
    );
  }
}
