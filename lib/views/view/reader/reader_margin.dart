import 'package:dionysos/data/settings/settings.dart';
import 'package:flutter/widgets.dart';

typedef ReaderMarginSettings = ({
  Setting<int, dynamic> top,
  Setting<int, dynamic> bottom,
});

extension ReaderMarginInsets on ReaderMarginSettings {
  EdgeInsets get insets => EdgeInsets.only(
    top: top.value.toDouble(),
    bottom: bottom.value.toDouble(),
  );
}

class ReaderMargin extends StatelessWidget {
  final ReaderMarginSettings margin;
  final bool sliver;
  final Widget child;

  const ReaderMargin({
    super.key,
    required this.margin,
    required this.child,
    this.sliver = false,
  });

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([margin.top, margin.bottom]),
      builder: (context, child) => sliver
          ? SliverPadding(padding: margin.insets, sliver: child)
          : Padding(padding: margin.insets, child: child),
      child: child,
    );
  }
}
