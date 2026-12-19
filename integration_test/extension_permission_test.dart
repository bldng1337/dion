import 'dart:convert';
import 'dart:io';

import 'package:dionysos/data/entry/entry_saved.dart';
import 'package:dionysos/main.dart' show scaffoldMessengerKey;
import 'package:dionysos/routes.dart';
import 'package:dionysos/service/extension.dart';
import 'package:dionysos/utils/service.dart';
import 'package:dionysos/utils/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:rdion_runtime/rdion_runtime.dart' as rust;

import 'utils/screenshot_harness.dart';

/// Reproduces the reported novellist hang: pressing the extension's Bind
/// button (navSearch trigger -> doAction(Nav)) shows the "Extension wants to
/// open dialogs and pages" permission prompt. The flow is racy: sometimes the
/// accepted prompt never resolves and the extension's single JS executor
/// wedges permanently (also for other entries).
///
/// The bind/prompt cycle is therefore repeated, revoking the permission each
/// round. Waits are bounded step pumps: loading images and slots shimmer
/// forever, so `pumpAndSettle` can never settle once such a widget is up.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Future<void> pumpFor(
    WidgetTester tester, {
    Duration total = const Duration(seconds: 3),
    Duration step = const Duration(milliseconds: 100),
  }) async {
    var remaining = total;
    while (remaining > Duration.zero) {
      final next = remaining < step ? remaining : step;
      await tester.pump(next);
      remaining -= next;
    }
  }

  Future<void> pumpUntil(
    WidgetTester tester,
    Finder finder, {
    Duration timeout = const Duration(seconds: 15),
  }) async {
    var waited = Duration.zero;
    while (finder.evaluate().isEmpty) {
      if (waited >= timeout) return; // Caller's expect() reports the failure.
      await pumpFor(tester, total: const Duration(seconds: 1));
      waited += const Duration(seconds: 1);
    }
  }

  testWidgets('novellist bind entry permission prompts complete', (
    tester,
  ) async {
    await bootstrapScreenshots();
    final service = locate<ExtensionService>();

    final bundlePath =
        Platform.environment['NOVELLIST_BUNDLE'] ??
        'C:/Users/bldng/DEV/dion-extensions/.index/novellist.dion.js';
    final bundle = File(bundlePath);
    expect(await bundle.exists(), isTrue, reason: 'novellist bundle missing');
    await service.install(Uri.file(bundle.absolute.path).toString());

    final manifest = (await bundle.readAsLines()).first.replaceFirst(
      RegExp('^//'),
      '',
    );
    final extId =
        (jsonDecode(manifest) as Map<String, dynamic>)['id'] as String;

    final novellist = service.getExtensions().firstWhere((e) => e.id == extId);
    await novellist.enable();

    // One saved entry with novellist attached as an entry extension.
    final saved = (await seedMockLibrary()).first;
    saved.entryExtensions = [
      EntryExtension(extensionId: novellist.id, extensionSettings: {}),
    ];
    await saved.save();
    await novellist.refreshEntryExtension(saved, novellist);
    await saved.save();
    expect(
      saved.entryExtensions.single.extensionSettings['novellist_novel']?.ui,
      isNotNull,
      reason: 'novellist mapEntry did not produce its setting UI',
    );

    final router = getRoutes(initialLocation: '/library');
    final app = MaterialApp.router(
      theme: getTheme(DionTheme.material.brightness),
      routerConfig: router,
      scaffoldMessengerKey: scaffoldMessengerKey,
    );
    await tester.pumpWidget(app);
    await pumpFor(tester);

    router.push('/detail', extra: [saved]);
    await pumpFor(tester, total: const Duration(seconds: 5));

    // The Bind button lives in the entry's settings panel.
    final settingsButton = find.byTooltip('Entry Settings');
    expect(settingsButton, findsOneWidget);
    await tester.tap(settingsButton);
    await pumpFor(tester, total: const Duration(seconds: 2));

    final bindButton = find.text('Bind');
    await pumpUntil(tester, bindButton);
    expect(
      bindButton,
      findsOneWidget,
      reason: 'the Novellist state tile did not render its Bind button',
    );
    await tester.ensureVisible(bindButton);
    await pumpFor(tester);

    /// Probes that the extension executor still processes tasks; a stuck
    /// trigger task wedges the single JS thread permanently.
    Future<bool> executorHealthy() async {
      try {
        await novellist
            .mapEntry(saved.entry, const {})
            .timeout(const Duration(seconds: 20));
        return true;
      } on Exception {
        return false;
      }
    }

    // Repeat the bind -> prompt -> accept cycle: the permission is revoked
    // each round so the prompt shows again. The app shares the machine's
    // flutter_secure_storage, so a grant from an earlier run or from the
    // installed app would otherwise skip the prompt entirely.
    const rounds = 6;
    for (var round = 0; round < rounds; round++) {
      debugPrint('=== bind round $round ===');
      await novellist.removePermission(const rust.Permission.actionPopup());
      await novellist.save();
      expect(
        await novellist.hasPermission(const rust.Permission.actionPopup()),
        isFalse,
        reason: 'round $round: revoking the permission did not land',
      );
      await pumpFor(tester, total: const Duration(seconds: 1));

      await tester.tap(find.text('Bind'));

      // Like the real app, another entry's work hits the same executor
      // while the prompt is open: it must queue behind the trigger, not
      // derail it.
      final backgroundMap = novellist.mapEntry(saved.entry, const {});

      final allow = find.text('Allow');
      await pumpUntil(tester, allow, timeout: const Duration(seconds: 10));
      expect(
        allow,
        findsOneWidget,
        reason: 'round $round: the permission dialog did not appear',
      );
      await tester.tap(allow);
      await pumpFor(tester, total: const Duration(seconds: 4));

      // Ground truth: did the grant reach the runtime's permission store?
      // (Logs can lie about ordering; this cannot.)
      var granted = false;
      var waited = Duration.zero;
      while (waited < const Duration(seconds: 10)) {
        granted = await novellist.hasPermission(
          const rust.Permission.actionPopup(),
        );
        if (granted) break;
        await pumpFor(tester, total: const Duration(seconds: 1));
        waited += const Duration(seconds: 1);
      }
      debugPrint('round $round: grant reached runtime: $granted');

      debugPrint(
        'round $round: ${find.text('Allow').evaluate().length} '
        'Allow(s) still on screen',
      );

      final navView = find.text('Bind to Novellist');
      await pumpUntil(tester, navView, timeout: const Duration(seconds: 10));
      if (navView.evaluate().isEmpty) {
        debugPrint('round $round: NAV VIEW NEVER APPEARED');
        final healthy = await executorHealthy();
        debugPrint('round $round: executor healthy: $healthy');
        expect(
          healthy,
          isTrue,
          reason:
              'round $round: the trigger wedged the extension '
              'executor (mapEntry timed out)',
        );
        fail('round $round: nav view missing but executor healthy');
      }
      // The queued background task must complete now the trigger is done.
      await backgroundMap.timeout(const Duration(seconds: 10));
      // Close the pushed view so the next round starts from the panel.
      router.pop();
      await pumpFor(tester, total: const Duration(seconds: 2));
    }

    expect(
      await executorHealthy(),
      isTrue,
      reason: 'the executor wedged after the bind rounds',
    );
  }, timeout: const Timeout(Duration(minutes: 5)));
}
