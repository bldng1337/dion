import 'package:flutter/widgets.dart';

void disposeAfterFrame(ChangeNotifier? notifier) {
  if (notifier == null) return;
  final binding = WidgetsBinding.instance;
  binding.addPostFrameCallback((_) => notifier.dispose());
  binding.ensureVisualUpdate();
}
