import 'dart:math';

import 'package:dionysos/data/entry/entry_saved.dart';
import 'package:dionysos/data/source.dart';
import 'package:dionysos/utils/design_tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dispose_scope/flutter_dispose_scope.dart';

class ReaderContentsItem {
  final String title;
  final bool isHeader;
  final bool current;
  final bool finished;
  final int depth;
  final VoidCallback? onTap;

  const ReaderContentsItem({
    required this.title,
    this.current = false,
    this.finished = false,
    this.depth = 0,
    this.onTap,
  }) : isHeader = false;

  const ReaderContentsItem.header(this.title)
    : isHeader = true,
      current = false,
      finished = false,
      depth = 0,
      onTap = null;
}

List<ReaderContentsItem> episodeContents(
  EpisodePath current,
  void Function(int index) onOpen,
) {
  final entry = current.entry;
  return [
    for (final (index, episode) in entry.episodes.indexed)
      ReaderContentsItem(
        title: episode.name,
        current: index == current.episodenumber,
        finished:
            entry is EntrySaved &&
            (entry.episodedata[episode.id.uid]?.finished ?? false),
        onTap: episode.announced == true || index == current.episodenumber
            ? null
            : () => onOpen(index),
      ),
  ];
}

List<ReaderContentsItem> documentContents(
  List<ReaderContentsItem> outline,
  EpisodePath current,
  void Function(int index) onOpen,
) {
  final hasSiblings = current.episodes.length > 1;
  if (!hasSiblings) return outline;
  if (outline.isEmpty) return episodeContents(current, onOpen);
  return [
    const ReaderContentsItem.header('This book'),
    ...outline,
    const ReaderContentsItem.header('All books'),
    ...episodeContents(current, onOpen),
  ];
}

class ReaderContents extends StatefulWidget {
  final List<ReaderContentsItem> items;

  final VoidCallback? onSelected;

  const ReaderContents({super.key, required this.items, this.onSelected});

  @override
  State<ReaderContents> createState() => _ReaderContentsState();
}

class _ReaderContentsState extends State<ReaderContents>
    with StateDisposeScopeMixin {
  static const double _rowHeight = 44;
  static const int _rowsAboveCurrent = 3;

  ScrollController? _controller;

  ScrollController _controllerFor(double rowHeight) =>
      _controller ??= ScrollController(
        initialScrollOffset:
            max(
              0,
              widget.items.indexWhere((item) => item.current) -
                  _rowsAboveCurrent,
            ) *
            rowHeight,
      )..disposedBy(scope);

  @override
  Widget build(BuildContext context) {
    if (widget.items.isEmpty) {
      return Center(
        child: Text(
          'No table of contents',
          style: DionTypography.bodyMedium(context.textTertiary),
        ),
      );
    }
    final rowHeight = MediaQuery.textScalerOf(context).scale(_rowHeight);
    return ListView.builder(
      controller: _controllerFor(rowHeight),
      padding: const EdgeInsets.all(DionSpacing.sm),
      itemExtent: rowHeight,
      itemCount: widget.items.length,
      itemBuilder: (context, index) => _row(context, widget.items[index]),
    );
  }

  Widget _row(BuildContext context, ReaderContentsItem item) {
    if (item.isHeader) {
      return Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: DionSpacing.md,
          vertical: DionSpacing.sm,
        ),
        child: Align(
          alignment: Alignment.bottomLeft,
          child: Text(
            item.title.toUpperCase(),
            style: DionTypography.sectionHeader(context.textTertiary),
          ),
        ),
      );
    }
    final onTap = item.onTap;
    final color = item.current
        ? context.textPrimary
        : onTap == null || item.finished
        ? context.textTertiary
        : context.textSecondary;
    return Semantics(
      selected: item.current,
      child: Material(
        color: item.current
            ? DionColors.primary.withValues(alpha: 0.15)
            : Colors.transparent,
        borderRadius: DionRadius.medium,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap == null
              ? null
              : () {
                  widget.onSelected?.call();
                  onTap();
                },
          child: Padding(
            padding: EdgeInsets.only(
              left: DionSpacing.md + item.depth * DionSpacing.lg,
              right: DionSpacing.md,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    item.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: item.current
                        ? DionTypography.titleSmall(color)
                        : DionTypography.bodyMedium(color),
                  ),
                ),
                if (item.finished)
                  Icon(
                    Icons.check,
                    size: 16,
                    color: context.textTertiary,
                    semanticLabel: 'Finished',
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
