import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:basic_utils/basic_utils.dart';
import 'package:dionysos/service/lansync/crypto_util.dart';
import 'package:dionysos/service/lansync/identity.dart';
import 'package:dionysos/service/lansync/pairing_store.dart';
import 'package:dionysos/service/lansync/protocol.dart';
import 'package:dionysos/service/lansync/signing.dart';
import 'package:dionysos/service/lansync/sync_client.dart';
import 'package:dionysos/service/lansync/sync_server.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:metis/adapter/sync/repo.dart';
import 'package:metis/metis.dart';

/// In-memory [PairingKeyValueStore] so tests avoid platform channels.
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

/// Minimal [SyncRepo] that records calls; enough for [LanSyncServer] to start.
/// Extends [SyncRepo] to inherit its concrete `sync` implementation.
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

/// Build a [DeviceIdentity] in-process without touching platform storage.
DeviceIdentity _makeIdentity(String name) {
  final pair = CryptoUtils.generateRSAKeyPair();
  final priv = pair.privateKey as RSAPrivateKey;
  final pub = pair.publicKey as RSAPublicKey;
  final id = name;
  final csr = X509Utils.generateRsaCsrPem({'CN': id}, priv, pub);
  final certPem = X509Utils.generateSelfSignedCertificate(priv, csr, 3650);
  final privPem = CryptoUtils.encodeRSAPrivateKeyToPem(priv);
  return DeviceIdentity(
    deviceId: id,
    name: name,
    certPem: certPem,
    privateKeyPem: privPem,
    fingerprint: fingerprintOf(certPem),
  );
}

void main() {
  group('signing helpers', () {
    test('sign/verify roundtrip over canonical pairing TBS', () {
      final id = _makeIdentity('signer');
      final info = id.toInfo();
      final tbs = canonicalPairingTbs(info, 'commitment');
      final sig = signPayload(id.privateKeyPem, tbs);
      expect(verifyPayload(id.certPem, tbs, sig), isTrue);
    });

    test('verification fails for tampered data', () {
      final id = _makeIdentity('signer');
      final info = id.toInfo();
      final tbs = canonicalPairingTbs(info, 'commitment');
      final sig = signPayload(id.privateKeyPem, tbs);
      final tampered = Uint8List.fromList([...tbs, 1]);
      expect(verifyPayload(id.certPem, tampered, sig), isFalse);
    });

    test('verification fails for a foreign cert', () {
      final a = _makeIdentity('a');
      final b = _makeIdentity('b');
      final tbs = canonicalPairingTbs(a.toInfo(), 'commitment');
      final sig = signPayload(a.privateKeyPem, tbs);
      expect(verifyPayload(b.certPem, tbs, sig), isFalse);
    });

    test('verification never throws on malformed input', () {
      expect(verifyPayload('not a cert', Uint8List(0), 'xx'), isFalse);
    });
  });

  group('pairing code', () {
    test('depends on both nonces', () {
      final a = pairingNonce();
      final b = pairingNonce();
      String code(Uint8List initiator, Uint8List responder) => sasCodeString(
        initiatorFingerprint: 'aa',
        responderFingerprint: 'bb',
        initiatorNonce: initiator,
        responderNonce: responder,
      );
      expect(code(a, b), code(a, b));
      final codes = {
        for (var i = 0; i < 20; i++) code(a, pairingNonce()),
        for (var i = 0; i < 20; i++) code(pairingNonce(), b),
      };
      expect(codes.length, greaterThan(30));
    });
  });

  group('pairing handshake (loopback TLS)', () {
    late DeviceIdentity initiator;
    late DeviceIdentity responder;
    late PairingStore responderStore;
    late LanSyncServer server;
    late int port;
    String? responderCode;

    setUp(() async {
      responderCode = null;
      initiator = _makeIdentity('initiator');
      responder = _makeIdentity('responder');
      responderStore = PairingStore(storage: _MemoryStore());
      await responderStore.load();
      server = LanSyncServer(
        identity: responder,
        pairingStore: responderStore,
        onPairingRequest: (_, _, sas, _) async {
          responderCode = sas;
          return true;
        },
        syncRepo: _FakeSyncRepo(),
      );
      // onPairingChanged triggers restart(); wire it up like the service does.
      server.onPairingChanged = server.restart;
      port = await server.start(address: InternetAddress.loopbackIPv4);
    });

    tearDown(() async {
      await server.stop();
    });

    test('happy path: pairWithoutClientCert completes and persists', () async {
      final client = LanSyncClient(initiator);
      String? initiatorCode;
      final paired = await client.pairWith(
        DiscoveredPeerOrAddress.fromAddress(InternetAddress.loopbackIPv4, port),
        (_, _, sas) async {
          initiatorCode = sas;
          return true;
        },
      );
      expect(paired, isNotNull);
      expect(initiatorCode, isNotNull);
      expect(initiatorCode, responderCode);
      expect(paired!.deviceId, responder.deviceId);
      // The fingerprint the initiator recorded is the responder's real cert fp.
      expect(paired.fingerprint, responder.fingerprint);
      // The responder stores the initiator's cert fingerprint (the peer).
      expect(responderStore.containsFingerprint(initiator.fingerprint), isTrue);
    });

    test('responder rejects an invalid signature with 403', () async {
      // Build a request with a signature over the *wrong* material.
      final http = HttpClient(
        // An empty trust store is the point: the tests validate the
        // handshake signatures themselves.
        // ignore: avoid_redundant_argument_values
        context: SecurityContext(withTrustedRoots: false),
      );
      http.badCertificateCallback = (cert, host, p) => true;
      final info = initiator.toInfo();
      final bogusSig = signPayload(
        initiator.privateKeyPem,
        Uint8List.fromList(utf8.encode('not-the-tbs')),
      );
      final req = await http.postUrl(
        Uri.parse('https://127.0.0.1:$port/pair/init'),
      );
      req.headers.contentType = ContentType.json;
      req.headers.set(protocolVersionHeader, '$dionSyncProtocolVersion');
      req.write(
        PairInitMessage(
          info: info,
          signature: bogusSig,
          commitment: pairingCommitment(pairingNonce()),
        ).encode(),
      );
      final res = await req.close();
      expect(res.statusCode, HttpStatus.forbidden);
      http.close(force: true);
    });

    test('responder rejects a fingerprint/cert mismatch with 403', () async {
      final http = HttpClient(
        // An empty trust store is the point: the tests validate the
        // handshake signatures themselves.
        // ignore: avoid_redundant_argument_values
        context: SecurityContext(withTrustedRoots: false),
      );
      http.badCertificateCallback = (cert, host, p) => true;
      // Sign honestly but lie about the fingerprint in the body.
      final info = DeviceInfo(
        deviceId: initiator.deviceId,
        name: initiator.name,
        protocolVersion: dionSyncProtocolVersion,
        certPem: initiator.certPem,
        fingerprint: 'deadbeef',
      );
      final commitment = pairingCommitment(pairingNonce());
      final sig = signPayload(
        initiator.privateKeyPem,
        canonicalPairingTbs(info, commitment),
      );
      final req = await http.postUrl(
        Uri.parse('https://127.0.0.1:$port/pair/init'),
      );
      req.headers.contentType = ContentType.json;
      req.headers.set(protocolVersionHeader, '$dionSyncProtocolVersion');
      req.write(
        PairInitMessage(
          info: info,
          signature: sig,
          commitment: commitment,
        ).encode(),
      );
      final res = await req.close();
      expect(res.statusCode, HttpStatus.forbidden);
      http.close(force: true);
    });

    test(
      'responder rejects a nonce that does not open the commitment',
      () async {
        final http = HttpClient(
          // An empty trust store is the point: the tests validate the
          // handshake signatures themselves.
          // ignore: avoid_redundant_argument_values
          context: SecurityContext(withTrustedRoots: false),
        );
        http.badCertificateCallback = (cert, host, p) => true;
        Future<HttpClientResponse> post(String path, String body) async {
          final req = await http.postUrl(
            Uri.parse('https://127.0.0.1:$port$path'),
          );
          req.headers.contentType = ContentType.json;
          req.headers.set(protocolVersionHeader, '$dionSyncProtocolVersion');
          req.write(body);
          return req.close();
        }

        final info = initiator.toInfo();
        final commitment = pairingCommitment(pairingNonce());
        final initRes = await post(
          '/pair/init',
          PairInitMessage(
            info: info,
            commitment: commitment,
            signature: signPayload(
              initiator.privateKeyPem,
              canonicalPairingTbs(info, commitment),
            ),
          ).encode(),
        );
        expect(initRes.statusCode, HttpStatus.ok);
        final init = PairInitMessage.decode(
          await utf8.decoder.bind(initRes).join(),
        );
        final revealRes = await post(
          '/pair/reveal',
          PairRevealMessage(
            sessionId: init.sessionId!,
            nonce: base64.encode(pairingNonce()),
          ).encode(),
        );
        await revealRes.drain<void>();
        expect(revealRes.statusCode, HttpStatus.forbidden);
        expect(responderCode, isNull);
        http.close(force: true);
      },
    );

    test('syncWith completes over mTLS against an IP-address peer', () async {
      // This is the regression guard for the hostname-verification bug: the
      // device certs carry no SAN, so connecting to an IP-address peer would
      // fail with `CERTIFICATE_VERIFY_FAILED: IP address mismatch` unless
      // _mtlsHttpClientFor pins the server identity to the paired fingerprint.
      // Pair first so each side trusts the other's cert.
      final client = LanSyncClient(initiator);
      final paired = await client.pairWith(
        DiscoveredPeerOrAddress.fromAddress(InternetAddress.loopbackIPv4, port),
        (_, _, _) async => true,
      );
      expect(paired, isNotNull);
      // syncWith uses _mtlsHttpClientFor under the hood and drives at least one
      // authenticated request (/getSyncPointData). With matching empty repos it
      // completes without further calls.
      await client.syncWith(
        pairedDevice: paired!,
        baseUrl: 'https://127.0.0.1:$port',
        syncRepo: _FakeSyncRepo(),
      );
    });

    test('syncWith rejects a server presenting a foreign cert', () async {
      // Pair against the responder, then point syncWith at a *different* server
      // (foreign identity) on a fresh port. _mtlsHttpClientFor must refuse the
      // mismatched cert rather than TOFU-accepting it.
      final client = LanSyncClient(initiator);
      final paired = await client.pairWith(
        DiscoveredPeerOrAddress.fromAddress(InternetAddress.loopbackIPv4, port),
        (_, _, _) async => true,
      );
      expect(paired, isNotNull);

      final foreign = _makeIdentity('foreign');
      final foreignStore = PairingStore(storage: _MemoryStore());
      await foreignStore.load();
      final foreignServer = LanSyncServer(
        identity: foreign,
        pairingStore: foreignStore,
        onPairingRequest: (_, _, _, _) async => true,
        syncRepo: _FakeSyncRepo(),
      );
      final foreignPort = await foreignServer.start(
        address: InternetAddress.loopbackIPv4,
      );
      try {
        expect(
          () => client.syncWith(
            pairedDevice: paired!,
            baseUrl: 'https://127.0.0.1:$foreignPort',
            syncRepo: _FakeSyncRepo(),
          ),
          // The mismatched cert is refused; depending on platform/timing this
          // surfaces as a HandshakeException, HttpException, or SocketException
          // — all subclasses of IOException.
          throwsA(isA<IOException>()),
        );
      } finally {
        await foreignServer.stop();
      }
    });
  });
}
