import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dionysos/service/lansync/crypto_util.dart';
import 'package:dionysos/service/lansync/discovery.dart';
import 'package:dionysos/service/lansync/identity.dart';
import 'package:dionysos/service/lansync/pairing_store.dart';
import 'package:dionysos/service/lansync/protocol.dart';
import 'package:dionysos/service/lansync/signing.dart';
import 'package:dionysos/service/lansync/sync_task.dart';
import 'package:metis/adapter/sync/repo.dart';

/// Callback used to ask the local user (acting as A, the initiator) to
/// confirm a pairing after B's info is known. Returns `true` if accepted.
typedef InitiatorPrompt = Future<bool> Function(
  DeviceInfo peerInfo,
  String peerFingerprint,
  String sasCode,
);

// These run under the sync lock, so a peer that vanishes mid-request must not
// be able to hold it forever. Installing is slow: the peer downloads the
// extension before answering.
const _connectTimeout = Duration(seconds: 10);
const _unpairTimeout = Duration(seconds: 5);
const _extensionListTimeout = Duration(seconds: 30);
const _extensionInstallTimeout = Duration(minutes: 3);
// Each network step of the pairing handshake; the user's own decision in
// between is not bounded.
const _pairingStepTimeout = Duration(seconds: 30);
// Every response here is a small JSON document.
const _maxResponseBytes = 1024 * 1024;

/// Reads a response body, refusing one larger than [_maxResponseBytes]
/// instead of buffering whatever a peer sends.
Future<String> _readBody(HttpClientResponse res) async {
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in res) {
    if (bytes.length + chunk.length > _maxResponseBytes) {
      throw LanSyncException('response from peer is too large');
    }
    bytes.add(chunk);
  }
  return utf8.decode(bytes.takeBytes(), allowMalformed: true);
}

/// Posts [body] as one pairing step, bounded by [_pairingStepTimeout].
Future<(int, String)> _postPairingStep(
  HttpClient client,
  Uri url,
  String body,
) {
  Future<(int, String)> post() async {
    final req = await client.postUrl(url);
    req.headers.contentType = ContentType.json;
    req.headers.set(protocolVersionHeader, '$dionSyncProtocolVersion');
    req.write(body);
    final res = await req.close();
    return (res.statusCode, await _readBody(res));
  }

  return post().timeout(_pairingStepTimeout);
}

class LanSyncClient {
  final DeviceIdentity _identity;

  /// Notified whenever an authenticated peer response carries its current name.
  void Function(String deviceId, String fingerprint, String name)? onPeerName;

  LanSyncClient(this._identity, {this.onPeerName});

  void _recordPeerName(PairedDevice device, HttpClientResponse res) {
    final name = decodeDeviceNameHeader(res.headers.value(deviceNameHeader));
    if (name != null) {
      onPeerName?.call(device.deviceId, device.fingerprint, name);
    }
  }

  Future<DeviceInfo> fetchInfo(
    DiscoveredPeerOrAddress peer, {
    Duration timeout = _connectTimeout,
  }) async {
    final client = _pairingHttpClient()..connectionTimeout = timeout;
    String? peerFp;
    client.badCertificateCallback = (cert, host, port) {
      peerFp = fingerprintOf(cert.pem);
      return true;
    };
    Future<DeviceInfo> fetch() async {
      final req = await client.getUrl(Uri.parse('${peer.httpUrl}/info'));
      req.headers.set(protocolVersionHeader, '$dionSyncProtocolVersion');
      final res = await req.close();
      final body = await _readBody(res);
      if (res.statusCode != HttpStatus.ok) {
        throw LanSyncException('info failed: ${res.statusCode} $body');
      }
      final info = DeviceInfo.fromJson(
        jsonDecode(body) as Map<String, dynamic>,
      );
      if (peerFp == null || peerFp != info.fingerprint) {
        throw LanSyncException('peer cert fingerprint mismatch');
      }
      onPeerName?.call(info.deviceId, info.fingerprint, info.name);
      return info;
    }

    try {
      return await fetch().timeout(timeout);
    } finally {
      client.close(force: true);
    }
  }

  /// Run the initiator side of the pairing handshake against [peer].
  ///
  /// 1. `POST /pair/init` with our info and a commitment to our nonce => B
  ///    responds with its info, a sessionId and its nonce.
  /// 2. `POST /pair/reveal` opens our commitment, and B prompts its user.
  /// 3. [onPrompt] asks our user (A) to confirm, showing the SAS code derived
  ///    from both TLS identities and both nonces.
  /// 4. `POST /pair/confirm`: both sides persist the pairing.
  ///
  /// Returns the newly paired [PairedDevice], or `null` if either side
  /// declined. Throws [LanSyncException] on protocol/transport errors.
  Future<PairedDevice?> pairWith(
    DiscoveredPeerOrAddress peer,
    InitiatorPrompt onPrompt,
  ) async {
    final client = _pairingHttpClient();
    String? peerFp;
    try {
      client.badCertificateCallback = (cert, host, port) {
        // TOFU: accept the peer's self-signed cert. Capture its fingerprint
        // so the SAS code reflects the *actual* TLS identity, not the body.
        peerFp = fingerprintOf(cert.pem);
        return true;
      };

      // 1. init wrap our info in a PairInitMessage and sign the canonical
      // encoding so the responder can verify we hold the private key for the
      // cert in the body (the pairing client does not present a TLS client
      // certificate, so identity is established via this signature).
      final info = _identity.toInfo();
      final nonce = pairingNonce();
      final commitment = pairingCommitment(nonce);
      final tbs = canonicalPairingTbs(info, commitment);
      final signature = signPayload(_identity.privateKeyPem, tbs);
      final (initStatus, initBody) = await _postPairingStep(
        client,
        Uri.parse('${peer.httpUrl}/pair/init'),
        PairInitMessage(
          info: info,
          signature: signature,
          commitment: commitment,
        ).encode(),
      );
      if (initStatus != HttpStatus.ok) {
        throw LanSyncException('pair/init failed: $initStatus $initBody');
      }
      final initMsg = PairInitMessage.decode(initBody);
      final peerInfo = initMsg.info;
      if (peerFp == null || peerFp != peerInfo.fingerprint) {
        throw LanSyncException('peer cert fingerprint mismatch');
      }
      final sessionId = initMsg.sessionId;
      if (sessionId == null) {
        throw LanSyncException('server did not return a session id');
      }
      final peerNonce = _decodeNonce(initMsg.nonce);
      if (peerNonce == null) {
        throw LanSyncException('peer needs a newer version of dion to pair');
      }

      // 2. reveal our nonce now that B's is fixed.
      final (revealStatus, revealBody) = await _postPairingStep(
        client,
        Uri.parse('${peer.httpUrl}/pair/reveal'),
        PairRevealMessage(
          sessionId: sessionId,
          nonce: base64.encode(nonce),
        ).encode(),
      );
      if (revealStatus != HttpStatus.ok) {
        throw LanSyncException('pair/reveal failed: $revealStatus $revealBody');
      }

      // 3. local prompt (A)
      final sas = sasCodeString(
        initiatorFingerprint: _identity.fingerprint,
        responderFingerprint: peerFp!,
        initiatorNonce: nonce,
        responderNonce: peerNonce,
      );
      final accepted = await onPrompt(peerInfo, peerFp!, sas);
      if (!accepted) {
        // Still inform B so it can discard the session.
        await _sendConfirm(client, peer.httpUrl, sessionId, false);
        return null;
      }
      // 4. confirm: sign the acceptance to prove continued possession.
      final confirmSig = signPayload(
        _identity.privateKeyPem,
        canonicalPairingConfirmTbs(
          sessionId: sessionId,
          initiatorFingerprint: _identity.fingerprint,
          responderFingerprint: peerFp!,
          initiatorNonce: nonce,
          responderNonce: peerNonce,
        ),
      );
      final result = await _sendConfirm(
        client,
        peer.httpUrl,
        sessionId,
        true,
        signature: confirmSig,
      );
      if (!result.paired) {
        // B declined (or its session expired).
        return null;
      }

      return PairedDevice(
        deviceId: peerInfo.deviceId,
        name: peerInfo.name,
        certPem: peerInfo.certPem,
        fingerprint: peerFp!,
      );
    } finally {
      client.close(force: true);
    }
  }

  static Uint8List? _decodeNonce(String? encoded) {
    if (encoded == null) return null;
    try {
      final nonce = base64.decode(encoded);
      return isValidPairingNonce(nonce) ? nonce : null;
    } on FormatException {
      return null;
    }
  }

  Future<PairConfirmResult> _sendConfirm(
    HttpClient client,
    String baseUrl,
    String sessionId,
    bool accept, {
    String? signature,
  }) async {
    final (status, body) = await _postPairingStep(
      client,
      Uri.parse('$baseUrl/pair/confirm'),
      PairConfirmMessage(
        sessionId: sessionId,
        accept: accept,
        signature: signature,
      ).encode(),
    );
    if (status != HttpStatus.ok) {
      throw LanSyncException('pair/confirm failed: $status $body');
    }
    return PairConfirmResult.decode(body);
  }

  /// Build an mTLS [HttpClient] that presents our own client cert and pins the
  /// server identity to [pairedDevice]'s recorded fingerprint. Used for sync
  /// (protected routes).
  ///
  /// The peer's cert is added to the trust store, but that alone is not
  /// sufficient: BoringSSL still performs hostname/SAN verification, and our
  /// self-signed device certs carry no SAN, so a connection to an IP-address
  /// peer fails with `CERTIFICATE_VERIFY_FAILED: IP address mismatch`. The
  /// `badCertificateCallback` therefore accepts the cert **only** when its
  /// fingerprint equals the paired device's — binding the connection to the
  /// exact peer we paired with, rather than to hostname matching.
  HttpClient _mtlsHttpClientFor(PairedDevice pairedDevice) {
    final context = _identity.buildContext(
      trustedCertPems: [pairedDevice.certPem],
    );
    final client = HttpClient(context: context)
      ..connectionTimeout = _connectTimeout;
    client.badCertificateCallback = (cert, host, port) {
      return fingerprintOf(cert.pem) == pairedDevice.fingerprint;
    };
    return client;
  }

  /// Build an [HttpClient] for the pairing handshake. It does **not** present
  /// a client certificate: the server requests one (it must, so that mTLS sync
  /// works after pairing), but during pairing our cert is not yet in the peer's
  /// trust store, and presenting an untrusted client cert causes BoringSSL to
  /// abort the TLS handshake (`Connection closed before full header was
  /// received`). Identity is instead proven via the request-body signature
  /// (see [signing.dart]).
  ///
  /// The caller sets `badCertificateCallback` to TOFU-accept the peer's
  /// self-signed server cert and capture its fingerprint.
  HttpClient _pairingHttpClient() {
    // withTrustedRoots: false so the system root store is never consulted —
    // only TOFU-accepted peer certs (via badCertificateCallback) are trusted.
    // ignore: avoid_redundant_argument_values
    final context = SecurityContext(withTrustedRoots: false);
    return HttpClient(context: context)..connectionTimeout = _connectTimeout;
  }

  /// Build an mTLS [SyncHttpClient] against [baseUrl] for [pairedDevice].
  /// Callers must dispose it when done.
  SyncHttpClient remoteRepoFor({
    required PairedDevice pairedDevice,
    required String baseUrl,
  }) {
    return SyncHttpClient(
      url: baseUrl,
      client: _mtlsHttpClientFor(pairedDevice),
    );
  }

  Future<void> syncWith({
    required PairedDevice pairedDevice,
    required String baseUrl,
    required SyncRepo syncRepo,
    void Function(int progress, int total)? onProgress,
    SyncCancelToken? cancelToken,
  }) async {
    if (cancelToken?.isCancelled ?? false) {
      throw const SyncCancelledException();
    }
    final client = _mtlsHttpClientFor(pairedDevice);
    cancelToken?.onCancel(() => client.close(force: true));
    final remote = SyncHttpClient(url: baseUrl, client: client);
    try {
      await syncRepo.sync(remote, onProgress: onProgress);
    } catch (_) {
      if (cancelToken?.isCancelled ?? false) {
        throw const SyncCancelledException();
      }
      rethrow;
    } finally {
      remote.dispose();
    }
  }

  /// Tells an online paired peer that this device has unpaired it, so both
  /// sides drop the pairing cleanly.
  Future<void> notifyUnpair({
    required PairedDevice pairedDevice,
    required String baseUrl,
  }) async {
    final client = _mtlsHttpClientFor(pairedDevice);
    Future<void> send() async {
      final req = await client.postUrl(Uri.parse('$baseUrl/unpair'));
      req.headers.contentType = ContentType.json;
      req.headers.set(protocolVersionHeader, '$dionSyncProtocolVersion');
      req.headers.set(deviceNameHeader, encodeDeviceNameHeader(_identity.name));
      req.write('{}');
      final res = await req.close();
      await _readBody(res);
      if (res.statusCode != HttpStatus.ok) {
        throw LanSyncException('unpair notify failed: ${res.statusCode}');
      }
    }

    try {
      await send().timeout(_unpairTimeout);
    } finally {
      client.close(force: true);
    }
  }

  /// Asks a paired peer for its installed extensions so this device can
  /// mirror the ones it is missing. Throws [LanSyncException] when the peer
  /// does not support extension sync (older protocol) or the request fails.
  Future<List<ExtensionSyncInfo>> fetchPeerExtensions({
    required PairedDevice pairedDevice,
    required String baseUrl,
    SyncCancelToken? cancelToken,
  }) async {
    if (cancelToken?.isCancelled ?? false) {
      throw const SyncCancelledException();
    }
    final client = _mtlsHttpClientFor(pairedDevice);
    cancelToken?.onCancel(() => client.close(force: true));
    Future<List<ExtensionSyncInfo>> fetch() async {
      final req = await client.postUrl(Uri.parse('$baseUrl/extensions/list'));
      req.headers.contentType = ContentType.json;
      req.headers.set(protocolVersionHeader, '$dionSyncProtocolVersion');
      req.headers.set(deviceNameHeader, encodeDeviceNameHeader(_identity.name));
      req.write('{}');
      final res = await req.close();
      _recordPeerName(pairedDevice, res);
      final body = await _readBody(res);
      if (res.statusCode != HttpStatus.ok) {
        throw LanSyncException(
          'extensions/list failed: ${res.statusCode} $body',
        );
      }
      final list = jsonDecode(body) as List<dynamic>;
      return list
          .map((e) => ExtensionSyncInfo.fromJson(e as Map<String, dynamic>))
          .toList();
    }

    try {
      return await fetch().timeout(_extensionListTimeout);
    } catch (_) {
      if (cancelToken?.isCancelled ?? false) {
        throw const SyncCancelledException();
      }
      rethrow;
    } finally {
      client.close(force: true);
    }
  }

  /// Asks a paired peer to install a batch of extensions in one request,
  /// falling back to per-extension requests for older peers that do not expose
  /// `/extensions/install-batch`.
  Future<void> installPeerExtensions({
    required PairedDevice pairedDevice,
    required String baseUrl,
    required List<ExtensionSyncInfo> extensions,
    SyncCancelToken? cancelToken,
  }) async {
    if (extensions.isEmpty) return;
    if (cancelToken?.isCancelled ?? false) {
      throw const SyncCancelledException();
    }
    final client = _mtlsHttpClientFor(pairedDevice);
    cancelToken?.onCancel(() => client.close(force: true));
    var fallback = false;
    Future<void> sendBatch() async {
      final req = await client.postUrl(
        Uri.parse('$baseUrl/extensions/install-batch'),
      );
      req.headers.contentType = ContentType.json;
      req.headers.set(protocolVersionHeader, '$dionSyncProtocolVersion');
      req.headers.set(deviceNameHeader, encodeDeviceNameHeader(_identity.name));
      req.write(
        jsonEncode({
          'extensions': [for (final e in extensions) e.toJson()],
        }),
      );
      final res = await req.close();
      _recordPeerName(pairedDevice, res);
      final body = await _readBody(res);
      if (res.statusCode == HttpStatus.notFound) {
        fallback = true;
        return;
      }
      if (res.statusCode != HttpStatus.ok) {
        throw LanSyncException(
          'extensions/install-batch failed: ${res.statusCode} $body',
        );
      }
    }

    try {
      await sendBatch().timeout(_extensionListTimeout);
    } catch (_) {
      if (cancelToken?.isCancelled ?? false) {
        throw const SyncCancelledException();
      }
      rethrow;
    } finally {
      client.close(force: true);
    }

    if (fallback) {
      for (final info in extensions) {
        if (cancelToken?.isCancelled ?? false) {
          throw const SyncCancelledException();
        }
        await installPeerExtension(
          pairedDevice: pairedDevice,
          baseUrl: baseUrl,
          info: info,
          cancelToken: cancelToken,
        );
      }
    }
  }

  /// Asks a paired peer to install the extension described by [info] from its
  /// recorded location.
  Future<void> installPeerExtension({
    required PairedDevice pairedDevice,
    required String baseUrl,
    required ExtensionSyncInfo info,
    SyncCancelToken? cancelToken,
  }) async {
    if (cancelToken?.isCancelled ?? false) {
      throw const SyncCancelledException();
    }
    final client = _mtlsHttpClientFor(pairedDevice);
    cancelToken?.onCancel(() => client.close(force: true));
    Future<void> install() async {
      final req = await client.postUrl(
        Uri.parse('$baseUrl/extensions/install'),
      );
      req.headers.contentType = ContentType.json;
      req.headers.set(protocolVersionHeader, '$dionSyncProtocolVersion');
      req.headers.set(deviceNameHeader, encodeDeviceNameHeader(_identity.name));
      req.write(info.encode());
      final res = await req.close();
      _recordPeerName(pairedDevice, res);
      final body = await _readBody(res);
      if (res.statusCode != HttpStatus.ok) {
        throw LanSyncException(
          'extensions/install failed for ${info.id}: ${res.statusCode} $body',
        );
      }
    }

    try {
      await install().timeout(_extensionInstallTimeout);
    } catch (_) {
      if (cancelToken?.isCancelled ?? false) {
        throw const SyncCancelledException();
      }
      rethrow;
    } finally {
      client.close(force: true);
    }
  }
}

class DiscoveredPeerOrAddress {
  final String httpUrl;

  const DiscoveredPeerOrAddress._(this.httpUrl);

  factory DiscoveredPeerOrAddress.fromPeer(DiscoveredPeer peer) =>
      DiscoveredPeerOrAddress._(peer.httpUrl);

  factory DiscoveredPeerOrAddress.fromUrl(String httpUrl) =>
      DiscoveredPeerOrAddress._(httpUrl);

  factory DiscoveredPeerOrAddress.fromAddress(
    InternetAddress address,
    int port,
  ) => DiscoveredPeerOrAddress._(lanSyncHttpUrl(address, port));
}

class LanSyncException implements Exception {
  final String message;
  LanSyncException(this.message);
  @override
  String toString() => 'LanSyncException: $message';
}
