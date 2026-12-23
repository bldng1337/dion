import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:dionysos/data/settings/appsettings.dart';
import 'package:dionysos/routes.dart';
import 'package:dionysos/service/lansync/lansync_service.dart';
import 'package:dionysos/service/periodic_service.dart';
import 'package:dionysos/service/preference.dart';
import 'package:dionysos/utils/design_tokens.dart';
import 'package:dionysos/utils/exit.dart';
import 'package:dionysos/utils/log.dart';
import 'package:dionysos/utils/service.dart';
import 'package:dionysos/utils/theme.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:workmanager/workmanager.dart';

// ignore: unreachable_from_main
GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

GlobalKey<ScaffoldMessengerState> scaffoldMessengerKey =
    GlobalKey<ScaffoldMessengerState>();

GoRouter? appRouter;

Future<bool>? _exitShutdown;

Future<AppExitResponse> _handleExitRequest() async {
  final clean = await (_exitShutdown ??= _shutdownForExit());
  if (Platform.isWindows && !clean) {
    exitApp();
  }
  return AppExitResponse.exit;
}

Future<bool> _shutdownForExit() async {
  if (!has<LanSyncService>()) return true;
  final lanSync = locate<LanSyncService>();
  final tailnetUsed = lanSync.tailnet.wasInitialized;
  final clean = await lanSync.shutdown();
  if (Platform.isWindows && clean && tailnetUsed) {
    await Future<void>.delayed(const Duration(milliseconds: 300));
  }
  return clean;
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  AppLifecycleListener(onExitRequested: _handleExitRequest);
  FlutterError.onError = (details) {
    logger.e(
      'FlutterError',
      error: details.exception,
      stackTrace: details.stack,
    );
  };
  // Uncaught async errors do not force-close the app; route them into the
  // log store so users can report them at their own discretion.
  WidgetsBinding.instance.platformDispatcher.onError = (error, stack) {
    logger.e('Uncaught error', error: error, stackTrace: stack);
    return true;
  };
  if (!Platform.isWindows) {
    try {
      await Workmanager().initialize(backgroundTaskDispatcher);
    } catch (e, stack) {
      logger.e(
        'Failed to initialise background tasks',
        error: e,
        stackTrace: stack,
      );
    }
  }
  // The first frame already needs the theme setting.
  try {
    await PreferenceService.ensureInitialized();
  } catch (e, stack) {
    logger.e('Failed to load preferences', error: e, stackTrace: stack);
    // Without a widget tree the window would just stay blank.
    runApp(_StartupError(error: e));
    return;
  }
  final route = getRoutes();
  appRouter = route;
  initApp(route: route);
}

void initApp({required RouterConfig<Object> route}) {
  final appearance = settings.appearance.theme;
  runApp(
    ListenableBuilder(
      listenable: appearance,
      builder: (context, _) {
        final theme = DionTheme(
          mode: DionThemeMode.material,
          brightness: appearance.value == AppTheme.dark
              ? Brightness.dark
              : Brightness.light,
        );
        return InheritedDionTheme(
          theme: theme,
          child: switch (theme.mode) {
            DionThemeMode.material => MaterialApp.router(
              title: 'dion',
              theme: getTheme(theme.brightness),
              routerConfig: route,
              scaffoldMessengerKey: scaffoldMessengerKey,
            ),
            DionThemeMode.cupertino => CupertinoApp.router(
              title: 'dion',
              theme: MaterialBasedCupertinoThemeData(
                materialTheme: getTheme(theme.brightness),
              ),
              routerConfig: route,
            ),
          },
        );
      },
    ),
  );
}

class _StartupError extends StatelessWidget {
  final Object error;
  const _StartupError({required this.error});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'dion',
      home: Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(DionSpacing.lg),
            child: SelectableText('dion failed to start:\n$error'),
          ),
        ),
      ),
    );
  }
}
