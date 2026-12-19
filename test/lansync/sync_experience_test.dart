import 'dart:async';
import 'dart:io';

import 'package:basic_utils/basic_utils.dart';
import 'package:dionysos/service/lansync/identity.dart';
import 'package:dionysos/service/lansync/pairing_store.dart';
import 'package:dionysos/service/lansync/protocol.dart';
import 'package:dionysos/service/lansync/sync_client.dart';
import 'package:dionysos/service/lansync/sync_server.dart';
import 'package:dionysos/service/lansync/sync_task.dart';
import 'package:dionysos/service/task.dart';
import 'package:dionysos/utils/service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:metis/adapter/sync/repo.dart';
import 'package:metis/metis.dart';

class _MemoryStore implements PairingKeyValueStore {
  final Map<String, String> _map = {};

  @override
  Future<String?> read({required String key}) async => _map[key];

  @override
  Future<void> write({required String key, required String value}) async =>
      _map[key] = value;

  @override
  Future<void> delete({required String key}) async => _map.remove(key);
}

class _FakeSyncRepo extends SyncRepo {
  @override
  Future<SyncRepoData> getSyncPointData() async =>
      const SyncRepoData(tables: {}, version: 1, entries: 0);

  @override
  Stream<SyncData> querySyncData(DBRecord? after, int limit) async* {}

  @override
  Future<SyncData?> getSyncData(DBRecord id) async => null;

  @override
  Future<dynamic> pull(SyncData meta) async => null;

  @override
  Future<void> push(SyncData meta, Object? data) async {}
}

DeviceIdentity _makeIdentity(String id, {String? name}) {
  final pair = CryptoUtils.generateRSAKeyPair();
  final priv = pair.privateKey as RSAPrivateKey;
  final pub = pair.publicKey as RSAPublicKey;
  final csr = X509Utils.generateRsaCsrPem({'CN': id}, priv, pub);
  final certPem = X509Utils.generateSelfSignedCertificate(priv, csr, 3650);
  final privPem = CryptoUtils.encodeRSAPrivateKeyToPem(priv);
  return DeviceIdentity(
    deviceId: id,
    name: name ?? id,
    certPem: certPem,
    privateKeyPem: privPem,
    fingerprint: fingerprintOf(certPem),
  );
}

void main() {
  group('device name header & PairingStore', () {
    test('device name header roundtrips ASCII and unicode', () {
      for (final sample in ['Work Laptop', 'Toby’s Phone 📱', '日本語デバイス']) {
        final encoded = encodeDeviceNameHeader(sample);
        expect(decodeDeviceNameHeader(encoded), sample);
      }
      expect(decodeDeviceNameHeader(null), isNull);
      expect(decodeDeviceNameHeader(''), isNull);
      expect(decodeDeviceNameHeader('not valid base64!!!'), isNull);
    });

    test('PairingStore updates name and persists trustExtensions', () async {
      final storage = _MemoryStore();
      final store = PairingStore(storage: storage);
      await store.load();
      await store.add(
        const PairedDevice(
          deviceId: 'dev-1',
          name: 'Old Name',
          certPem: 'cert',
          fingerprint: 'fp-1',
        ),
      );
      await store.updateName('dev-1', 'New Name');
      await store.setTrustExtensions('dev-1', true);

      final reloaded = PairingStore(storage: storage);
      await reloaded.load();
      final device = reloaded.byId('dev-1');
      expect(device, isNotNull);
      expect(device!.name, 'New Name');
      expect(device.trustExtensions, isTrue);
      expect(reloaded.byFingerprint('fp-1')?.deviceId, 'dev-1');
    });
  });

  group('loopback TLS sync improvements', () {
    late DeviceIdentity initiator;
    late DeviceIdentity responder;
    late PairingStore responderStore;
    late LanSyncServer server;
    late int port;

    setUp(() async {
      initiator = _makeIdentity('initiator-id', name: 'Phone Old');
      responder = _makeIdentity('responder-id', name: 'Desktop Old');
      responderStore = PairingStore(storage: _MemoryStore());
      await responderStore.load();
      server = LanSyncServer(
        identity: responder,
        pairingStore: responderStore,
        onPairingRequest: (_, _, _, _) async => true,
        syncRepo: _FakeSyncRepo(),
      );
      server.onPairingChanged = server.restart;
      server.extensionLister = () async => const [];
      port = await server.start(address: InternetAddress.loopbackIPv4);
    });

    tearDown(() async {
      await server.stop();
    });

    test(
      'renames propagate bidirectionally over authenticated traffic',
      () async {
        final observedNames = <(String, String, String)>[];
        final client = LanSyncClient(
          initiator,
          onPeerName: (id, fp, name) => observedNames.add((id, fp, name)),
        );
        final paired = await client.pairWith(
          DiscoveredPeerOrAddress.fromAddress(
            InternetAddress.loopbackIPv4,
            port,
          ),
          (_, _, _) async => true,
        );
        expect(paired, isNotNull);
        expect(responderStore.byId(initiator.deviceId)?.name, 'Phone Old');

        // Both devices rename after pairing.
        initiator.name = 'Phone New';
        responder.name = 'Desktop New';

        await client.fetchPeerExtensions(
          pairedDevice: paired!,
          baseUrl: 'https://127.0.0.1:$port',
        );
        await pumpEventQueue();

        expect(responderStore.byId(initiator.deviceId)?.name, 'Phone New');
        expect(
          observedNames,
          contains((responder.deviceId, responder.fingerprint, 'Desktop New')),
        );
      },
    );

    test(
      'mutual unpair removes pairing on online peer and revokes mTLS',
      () async {
        final remoteUnpaired = <String>[];
        server.onRemoteUnpaired = (deviceId) async {
          remoteUnpaired.add(deviceId);
          await responderStore.remove(deviceId);
        };

        final client = LanSyncClient(initiator);
        final paired = await client.pairWith(
          DiscoveredPeerOrAddress.fromAddress(
            InternetAddress.loopbackIPv4,
            port,
          ),
          (_, _, _) async => true,
        );
        expect(paired, isNotNull);
        expect(
          responderStore.containsFingerprint(initiator.fingerprint),
          isTrue,
        );

        await client.notifyUnpair(
          pairedDevice: paired!,
          baseUrl: 'https://127.0.0.1:$port',
        );
        await pumpEventQueue();

        expect(remoteUnpaired, [initiator.deviceId]);
        expect(
          responderStore.containsFingerprint(initiator.fingerprint),
          isFalse,
        );

        // Subsequent mTLS calls are rejected now that the peer unpaired us.
        await expectLater(
          () => client.fetchPeerExtensions(
            pairedDevice: paired,
            baseUrl: 'https://127.0.0.1:$port',
          ),
          throwsA(anyOf(isA<IOException>(), isA<LanSyncException>())),
        );
      },
    );

    test('unauthenticated /unpair is rejected with 401', () async {
      final http = HttpClient(
        // An empty trust store is intentional for testing unauthenticated requests.
        // ignore: avoid_redundant_argument_values
        context: SecurityContext(withTrustedRoots: false),
      )..badCertificateCallback = (_, _, _) => true;
      try {
        final req = await http.postUrl(
          Uri.parse('https://127.0.0.1:$port/unpair'),
        );
        req.headers.contentType = ContentType.json;
        req.headers.set(protocolVersionHeader, '$dionSyncProtocolVersion');
        req.write('{}');
        final res = await req.close();
        await res.drain<void>();
        expect(res.statusCode, HttpStatus.unauthorized);
      } finally {
        http.close(force: true);
      }
    });

    test(
      're-pairing succeeds when responder still holds a stale pairing',
      () async {
        final client = LanSyncClient(initiator);
        final first = await client.pairWith(
          DiscoveredPeerOrAddress.fromAddress(
            InternetAddress.loopbackIPv4,
            port,
          ),
          (_, _, _) async => true,
        );
        expect(first, isNotNull);
        expect(
          responderStore.containsFingerprint(initiator.fingerprint),
          isTrue,
        );

        // Simulate initiator having unpaired while responder was offline, then
        // initiating pairing again.
        final second = await client.pairWith(
          DiscoveredPeerOrAddress.fromAddress(
            InternetAddress.loopbackIPv4,
            port,
          ),
          (_, _, _) async => true,
        );
        expect(second, isNotNull);
        expect(second!.deviceId, responder.deviceId);
      },
    );

    test('installPeerExtensions delivers all extensions in one batch without blocking', () async {
      final batchReceived = Completer<(List<ExtensionSyncInfo>, String)>();
      final slowPromptGate = Completer<void>();
      server.extensionBatchInstaller = (infos, fp) async {
        batchReceived.complete((infos, fp));
        // Simulate a modal dialog waiting on the user.
        await slowPromptGate.future;
      };

      final client = LanSyncClient(initiator);
      final paired = await client.pairWith(
        DiscoveredPeerOrAddress.fromAddress(InternetAddress.loopbackIPv4, port),
        (_, _, _) async => true,
      );
      expect(paired, isNotNull);

      const offered = [
        ExtensionSyncInfo(
          id: 'ext.one',
          name: 'One',
          version: '1.0.0',
          url: 'https://example.com/one.json',
        ),
        ExtensionSyncInfo(
          id: 'ext.two',
          name: 'Two',
          version: '2.0.0',
          url: 'https://example.com/two.json',
        ),
      ];

      // HTTP call returns immediately without waiting for slowPromptGate.
      await client.installPeerExtensions(
        pairedDevice: paired!,
        baseUrl: 'https://127.0.0.1:$port',
        extensions: offered,
      );

      final (received, fp) = await batchReceived.future.timeout(
        const Duration(seconds: 5),
      );
      expect(fp, initiator.fingerprint);
      expect(received.map((e) => e.id).toList(), ['ext.one', 'ext.two']);
      slowPromptGate.complete();
    });
  });

  group('SyncTask background execution', () {
    test('reports progress, cancels cooperatively, and auto-sync suppresses stale errors', () async {
      final manager = TaskManager();
      register<TaskManager>(manager);

      // Manual task reports progress and cancels cleanly.
      final started = Completer<void>();
      final cancelled = Completer<void>();
      final manualTask = SyncTask(
        deviceId: 'd1',
        peerName: 'Desktop',
        runner: (task, token) async {
          task.status = 'Syncing library (5/10)';
          task.progress = 0.5;
          token.onCancel(() {
            if (!cancelled.isCompleted) cancelled.complete();
          });
          started.complete();
          await cancelled.future;
          throw const SyncCancelledException();
        },
      );
      manager.root.createOrGetCategory('sync', 'Sync').enqueue(manualTask);
      await started.future;
      expect(manualTask.progress, 0.5);
      expect(manualTask.status, 'Syncing library (5/10)');

      manualTask.cancel();
      await pumpEventQueue();
      expect(manualTask.finished, isTrue);
      expect(manualTask.error, isNull);

      // Automatic task logs failures without leaving a failed task stuck.
      final autoTask = SyncTask(
        deviceId: 'd2',
        peerName: 'Tablet',
        automatic: true,
        runner: (_, _) async => throw Exception('peer left network'),
      );
      manager.root.createOrGetCategory('sync', 'Sync').enqueue(autoTask);
      await pumpEventQueue();
      expect(autoTask.finished, isTrue);
      expect(autoTask.error, isNull);

      // Manual task keeps its error for Retry / Dismiss.
      final failingManual = SyncTask(
        deviceId: 'd3',
        peerName: 'Laptop',
        runner: (_, _) async => throw Exception('connection refused'),
      );
      manager.root.createOrGetCategory('sync', 'Sync').enqueue(failingManual);
      await pumpEventQueue();
      expect(failingManual.error, isNotNull);
      expect(failingManual.finished, isFalse);
      failingManual.dismiss();
    });
  });
}
