import 'dart:io';

import 'package:dionysos/utils/exit.dart';
import 'package:restart_app/restart_app.dart';

Future<void> restartApp() async {
  if (Platform.isWindows) {
    // restart_app has no Windows implementation
    await Process.start(
      Platform.resolvedExecutable,
      const [],
      mode: ProcessStartMode.detached,
    );
    exitApp();
  }
  await Restart.restartApp();
}
