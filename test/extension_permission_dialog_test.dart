import 'dart:async';

import 'package:dionysos/main.dart' show navigatorKey;
import 'package:dionysos/utils/theme.dart';
import 'package:dionysos/views/extension/permission_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:rdion_runtime/rdion_runtime.dart' as rust;

const _extData = rust.ExtensionData(
  id: 'test-ext',
  name: 'test-ext',
  url: 'https://example.com',
  icon: 'https://example.com/icon.png',
  author: [],
  tags: [],
  lang: [],
  nsfw: false,
  mediaType: {},
  extensionType: {},
  version: '1.0.0',
  license: 'MIT',
  compatible: true,
);

/// Guards the permission prompt against wedging the extension behind it: the
/// prompt's route can be destroyed without ever being popped (a declarative
/// router navigation clearing the stack while the dialog is up), and an
/// extension waiting on an answer that never comes wedges its single JS
/// executor until the app restarts.
///
/// Uses a minimal router bound to [navigatorKey] so no app services (database,
/// extensions) need to be registered, and bounded pumps because the dialog's
/// icon shimmers indefinitely under fake async.
void main() {
  GoRouter createRouter() {
    return GoRouter(
      navigatorKey: navigatorKey,
      initialLocation: '/home',
      routes: [
        GoRoute(
          path: '/home',
          builder: (_, _) => const Scaffold(body: Text('home')),
        ),
        GoRoute(
          path: '/other',
          builder: (_, _) => const Scaffold(body: Text('other')),
        ),
      ],
    );
  }

  Future<Object?> pumpUntilSettled(
    WidgetTester tester,
    Future<Object?> future, {
    Duration timeout = const Duration(seconds: 5),
  }) async {
    var outcome = Object() as Object?;
    var done = false;
    unawaited(
      future.then(
        (v) {
          outcome = v;
          done = true;
        },
        onError: (Object e) {
          outcome = e;
          done = true;
        },
      ),
    );
    var waited = Duration.zero;
    while (!done && waited < timeout) {
      await tester.pump(const Duration(milliseconds: 100));
      waited += const Duration(milliseconds: 100);
    }
    return done ? outcome : const _NotCompleted();
  }

  Future<void> pumpUntilGone(
    WidgetTester tester,
    Finder finder, {
    Duration timeout = const Duration(seconds: 5),
  }) async {
    var waited = Duration.zero;
    while (finder.evaluate().isNotEmpty && waited < timeout) {
      await tester.pump(const Duration(milliseconds: 100));
      waited += const Duration(milliseconds: 100);
    }
  }

  testWidgets('removed prompt route answers deny and clears pending map', (
    tester,
  ) async {
    final router = createRouter();
    await tester.pumpWidget(
      MaterialApp.router(
        theme: getTheme(DionTheme.material.brightness),
        routerConfig: router,
      ),
    );
    await tester.pump();

    final first = requestPermissionFromUser(
      extensionData: _extData,
      permission: const rust.Permission.actionPopup(),
      message: 'wants to open dialogs and pages',
    );
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Allow'), findsOneWidget);

    // Navigating declaratively replaces the page stack; the dialog route is
    // removed without a pop.
    router.go('/other');
    await pumpUntilGone(tester, find.text('Allow'));

    final firstOutcome = await pumpUntilSettled(tester, first);
    expect(
      find.text('Allow').evaluate().isEmpty,
      isTrue,
      reason: 'the dialog was not removed by declarative navigation',
    );
    expect(
      firstOutcome,
      isFalse,
      reason: 'a prompt removed without popping must answer deny, not hang',
    );

    // A follow-up request must show a fresh dialog, not reuse the old future.
    final second = requestPermissionFromUser(
      extensionData: _extData,
      permission: const rust.Permission.actionPopup(),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Allow'), findsOneWidget);
    await tester.tap(find.text('Allow'));
    expect(await pumpUntilSettled(tester, second), isTrue);
    await pumpUntilGone(tester, find.text('Allow'));
  });

  testWidgets('tapped Allow grants and tapped Deny denies', (tester) async {
    final router = createRouter();
    await tester.pumpWidget(
      MaterialApp.router(
        theme: getTheme(DionTheme.material.brightness),
        routerConfig: router,
      ),
    );
    await tester.pump();

    final granted = requestPermissionFromUser(
      extensionData: _extData,
      permission: const rust.Permission.actionPopup(),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Allow'), findsOneWidget);
    await tester.tap(find.text('Allow'));
    expect(await pumpUntilSettled(tester, granted), isTrue);
    await pumpUntilGone(tester, find.text('Allow'));

    final denied = requestPermissionFromUser(
      extensionData: _extData,
      permission: const rust.Permission.actionPopup(),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Deny'), findsOneWidget);
    await tester.tap(find.text('Deny'));
    expect(await pumpUntilSettled(tester, denied), isFalse);
    await pumpUntilGone(tester, find.text('Allow'));
  });

  testWidgets('duplicate request shares prompt and exiting route keeps newer', (
    tester,
  ) async {
    final router = createRouter();
    await tester.pumpWidget(
      MaterialApp.router(
        theme: getTheme(DionTheme.material.brightness),
        routerConfig: router,
      ),
    );
    await tester.pump();

    final firstA = requestPermissionFromUser(
      extensionData: _extData,
      permission: const rust.Permission.actionPopup(),
    );
    final firstB = requestPermissionFromUser(
      extensionData: _extData,
      permission: const rust.Permission.actionPopup(),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Allow'), findsOneWidget);

    await tester.tap(find.text('Allow'));
    // Immediately re-request before the first route's exit animation disposes it.
    await tester.pump();
    final second = requestPermissionFromUser(
      extensionData: _extData,
      permission: const rust.Permission.actionPopup(),
    );
    // Let the first route finish exiting and dispose.
    await tester.pump(const Duration(seconds: 1));

    expect(await pumpUntilSettled(tester, firstA), isTrue);
    expect(await pumpUntilSettled(tester, firstB), isTrue);

    // The newer prompt must still be deduped while on screen.
    final secondDup = requestPermissionFromUser(
      extensionData: _extData,
      permission: const rust.Permission.actionPopup(),
    );
    await tester.pump();
    expect(find.text('Allow'), findsOneWidget);
    await tester.tap(find.text('Deny'));
    expect(await pumpUntilSettled(tester, second), isFalse);
    expect(await pumpUntilSettled(tester, secondDup), isFalse);
    await pumpUntilGone(tester, find.text('Allow'));
  });
}

class _NotCompleted {
  const _NotCompleted();
}
