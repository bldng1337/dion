import 'package:dionysos/service/lansync/lansync_service.dart';
import 'package:dionysos/service/lansync/protocol.dart';
import 'package:dionysos/utils/theme.dart';
import 'package:dionysos/views/dialog/pairing.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const sampleExtensions = [
    ExtensionSyncInfo(
      id: 'ext.alpha',
      name: 'Alpha Reader',
      version: '1.2.0',
      url: 'https://example.com/alpha.json',
    ),
    ExtensionSyncInfo(
      id: 'ext.beta',
      name: 'Beta Reader',
      version: '2.0.0',
      url: 'https://example.com/beta.json',
    ),
  ];

  Widget wrapWithApp(
    Widget dialog,
    void Function(ExtensionInstallDecision?) onResult,
  ) {
    return MaterialApp(
      theme: getTheme(Brightness.light),
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () async {
                final res = await showDialog<ExtensionInstallDecision>(
                  context: context,
                  builder: (_) => dialog,
                );
                onResult(res);
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('allows installing all and trusting peer in one dialog', (
    tester,
  ) async {
    ExtensionInstallDecision? decision;
    await tester.pumpWidget(
      wrapWithApp(
        const SharedExtensionsInstallDialog(
          peerName: 'Work PC',
          extensions: sampleExtensions,
        ),
        (res) => decision = res,
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    expect(find.text('Install 2 Extensions'), findsOneWidget);
    expect(find.text('Alpha Reader'), findsOneWidget);
    expect(find.text('Beta Reader'), findsOneWidget);
    expect(find.text('Install All (2)'), findsOneWidget);

    await tester.tap(find.text('Always trust "Work PC"'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Install All (2)'));
    await tester.pumpAndSettle();

    expect(decision, isNotNull);
    expect(decision!.trustPeer, isTrue);
    expect(decision!.accepted.map((e) => e.id).toList(), [
      'ext.alpha',
      'ext.beta',
    ]);
  });

  testWidgets('supports selective install and Skip All', (tester) async {
    ExtensionInstallDecision? decision;
    await tester.pumpWidget(
      wrapWithApp(
        const SharedExtensionsInstallDialog(
          peerName: 'Work PC',
          extensions: sampleExtensions,
        ),
        (res) => decision = res,
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    // Uncheck Beta Reader -> label updates to Install (1).
    await tester.tap(find.text('Beta Reader'));
    await tester.pumpAndSettle();
    expect(find.text('Install (1)'), findsOneWidget);

    await tester.tap(find.text('Install (1)'));
    await tester.pumpAndSettle();
    expect(decision!.accepted.map((e) => e.id).toList(), ['ext.alpha']);
    expect(decision!.trustPeer, isFalse);

    // Re-open and test Skip All.
    decision = null;
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Skip All'));
    await tester.pumpAndSettle();
    expect(decision!.accepted, isEmpty);
    expect(decision!.trustPeer, isFalse);
  });
}
