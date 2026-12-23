import 'dart:async';

import 'package:dionysos/data/settings/appsettings.dart';
import 'package:dionysos/data/source.dart';
import 'package:dionysos/utils/battery.dart';
import 'package:dionysos/utils/design_tokens.dart';
import 'package:dionysos/utils/observer.dart';
import 'package:dionysos/utils/safe_set_state.dart';
import 'package:dionysos/views/view/reader/reader_position.dart';
import 'package:dionysos/views/view/session.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dispose_scope/flutter_dispose_scope.dart';

String formatSessionTime(Duration duration) {
  final hours = duration.inHours;
  final minutes = duration.inMinutes.remainder(60);
  return hours > 0 ? '$hours h $minutes min' : '$minutes min';
}

class ReaderDock extends StatefulWidget {
  static const double floatingInset = 60;

  final EpisodePath episode;
  final ValueListenable<ReaderPosition> position;

  final Widget? header;
  final ValueListenable<bool>? headerVisible;

  const ReaderDock({
    super.key,
    required this.episode,
    required this.position,
    this.header,
    this.headerVisible,
  });

  @override
  State<ReaderDock> createState() => _ReaderDockState();
}

class _ReaderDockState extends State<ReaderDock> with StateDisposeScopeMixin {
  final _dock = settings.readerSettings.dock;
  late final Observer _positionObserver;
  int? _batteryLevel;

  bool get _showsBattery =>
      _dock.enabled.value &&
      [
        _dock.left,
        _dock.middle,
        _dock.right,
      ].any((slot) => slot.value == ReaderDockInfo.battery);

  @override
  void initState() {
    super.initState();
    _positionObserver = Observer(
      safeSetState,
      widget.position,
      callOnInit: false,
    )..disposedBy(scope);
    Observer(
      _refresh,
      Listenable.merge([
        _dock.enabled,
        _dock.left,
        _dock.middle,
        _dock.right,
        _dock.progressBar,
        _dock.style,
        widget.headerVisible,
      ]),
    ).disposedBy(scope);
    final timer = Timer.periodic(
      const Duration(seconds: 15),
      (_) => _refresh(),
    );
    scope.addDispose(timer.cancel);
  }

  @override
  void didUpdateWidget(ReaderDock oldWidget) {
    super.didUpdateWidget(oldWidget);
    _positionObserver.swapListener(widget.position);
  }

  Future<void> _refresh() async {
    safeSetState();
    if (!_showsBattery) return;
    final level = await batteryLevel();
    if (level != _batteryLevel) safeSetState(() => _batteryLevel = level);
  }

  String _text(BuildContext context, ReaderDockInfo info) {
    final session = SessionData.of(context)?.manager.session;
    switch (info) {
      case ReaderDockInfo.position:
        return widget.position.value.label;
      case ReaderDockInfo.chapterName:
        return widget.episode.name;
      case ReaderDockInfo.sessionTime:
        if (session == null) return '';
        return formatSessionTime(DateTime.now().difference(session.time));
      case ReaderDockInfo.clock:
        return TimeOfDay.now().format(context);
      case ReaderDockInfo.sessionChapters:
        if (session == null) return '';
        final count = session.toepisode - session.fromepisode + 1;
        return count == 1 ? '1 chapter' : '$count chapters';
      case ReaderDockInfo.battery:
        return _batteryLevel == null ? '' : '$_batteryLevel%';
      case ReaderDockInfo.none:
        return '';
    }
  }

  Widget _slot(BuildContext context, ReaderDockInfo info, Alignment alignment) {
    return Expanded(
      flex: info == ReaderDockInfo.chapterName ? 2 : 1,
      child: Align(
        alignment: alignment,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (info == ReaderDockInfo.battery && _batteryLevel != null)
              Icon(Icons.battery_full, size: 14, color: context.textSecondary),
            Flexible(
              child: Text(
                _text(context, info),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: DionTypography.labelMedium(
                  context.textSecondary,
                ).copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _information(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: DionSpacing.lg,
        vertical: DionSpacing.sm,
      ),
      child: Row(
        spacing: DionSpacing.sm,
        children: [
          _slot(context, _dock.left.value, Alignment.centerLeft),
          _slot(context, _dock.middle.value, Alignment.center),
          _slot(context, _dock.right.value, Alignment.centerRight),
        ],
      ),
    );
  }

  Widget? _progressBar(BuildContext context) {
    final fraction = widget.position.value.fraction;
    if (!_dock.progressBar.value || fraction == null) return null;
    return LinearProgressIndicator(
      value: fraction,
      minHeight: 3,
      color: DionColors.primary,
      backgroundColor: context.textPrimary.withValues(alpha: 0.12),
      semanticsLabel: 'Chapter progress',
    );
  }

  @override
  Widget build(BuildContext context) {
    final header = widget.headerVisible?.value ?? false ? widget.header : null;
    final enabled = _dock.enabled.value;
    if (!enabled && header == null) return const SizedBox.shrink();
    final floating = _dock.style.value == ReaderDockStyle.floating;
    final progressBar = _progressBar(context);
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (header != null)
          Material(type: MaterialType.transparency, child: header),
        if (enabled)
          // Information only: touches fall through to the page behind a
          // floating dock.
          IgnorePointer(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!floating) ?progressBar,
                _information(context),
                if (floating) ?progressBar,
              ],
            ),
          ),
      ],
    );
    if (!floating) {
      return Material(
        color: Theme.of(context).colorScheme.surface,
        child: SafeArea(top: false, child: content),
      );
    }
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.all(DionSpacing.sm),
        child: Align(
          alignment: Alignment.bottomCenter,
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Stack(
              children: [
                Positioned.fill(
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: context.surfaceMuted,
                        borderRadius: BorderRadius.circular(DionRadius.xl),
                        border: Border.all(color: context.borderColor),
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x40000000),
                            blurRadius: 16,
                            offset: Offset(0, 4),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                ClipRRect(
                  borderRadius: BorderRadius.circular(DionRadius.xl),
                  child: content,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
