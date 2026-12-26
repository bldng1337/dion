import 'package:dionysos/utils/theme.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

class DionSwitch extends StatelessWidget {
  final bool value;
  final ValueChanged<bool>? onChanged;
  final String? tooltip;

  const DionSwitch({
    super.key,
    required this.value,
    this.onChanged,
    this.tooltip,
  });

  @override
  Widget build(BuildContext context) {
    final control = switch (context.diontheme.mode) {
      DionThemeMode.material => Transform.scale(
        scale: 0.8,
        child: Switch(value: value, onChanged: onChanged),
      ),
      DionThemeMode.cupertino => CupertinoSwitch(
        value: value,
        onChanged: onChanged,
      ),
    };
    final label = tooltip;
    return label == null ? control : Tooltip(message: label, child: control);
  }
}
