import 'package:dionysos/utils/design_tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dispose_scope/flutter_dispose_scope.dart';

class ReaderCollapsingTopBar extends StatefulWidget {
  final Widget? topBar;

  final ValueNotifier<bool>? visible;
  final Widget child;

  const ReaderCollapsingTopBar({
    super.key,
    required this.topBar,
    required this.child,
    this.visible,
  });

  @override
  State<ReaderCollapsingTopBar> createState() => _ReaderCollapsingTopBarState();
}

class _ReaderCollapsingTopBarState extends State<ReaderCollapsingTopBar>
    with StateDisposeScopeMixin {
  late final ValueNotifier<bool> _visible =
      widget.visible ?? (ValueNotifier(true)..disposedBy(scope));

  bool _onScroll(ScrollUpdateNotification notification) {
    final metrics = notification.metrics;
    final delta = notification.scrollDelta ?? 0;
    if (notification.depth != 0 || metrics.axis != Axis.vertical) return false;
    if (delta == 0) return false;
    _visible.value = delta < 0 || metrics.extentBefore <= kToolbarHeight;
    return false;
  }

  Widget _buildTopBar(Widget topBar) {
    return ValueListenableBuilder(
      valueListenable: _visible,
      builder: (context, visible, topBar) => ClipRect(
        child: AnimatedAlign(
          alignment: Alignment.bottomCenter,
          heightFactor: visible ? 1 : 0,
          duration: DionDuration.normal,
          curve: Curves.easeOut,
          child: ExcludeSemantics(
            excluding: !visible,
            child: ExcludeFocus(excluding: !visible, child: topBar!),
          ),
        ),
      ),
      child: CustomScrollView(
        primary: false,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        slivers: [topBar],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final topBar = widget.topBar;
    return Column(
      children: [
        if (topBar != null) _buildTopBar(topBar),
        Expanded(
          child: MediaQuery.removePadding(
            context: context,
            removeTop: topBar != null,
            child: NotificationListener<ScrollUpdateNotification>(
              onNotification: _onScroll,
              child: widget.child,
            ),
          ),
        ),
      ],
    );
  }
}
