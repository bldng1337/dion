import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dionysos/service/lansync/crypto_util.dart';
import 'package:dionysos/service/lansync/identity.dart';
import 'package:dionysos/service/lansync/live_sync.dart';
import 'package:dionysos/service/lansync/pairing_store.dart';
import 'package:dionysos/service/lansync/protocol.dart';
import 'package:dionysos/service/lansync/signing.dart';
import 'package:dionysos/utils/log.dart';
import 'package:metis/adapter/sync/repo.dart';
import 'package:uuid/uuid.dart';

/// A pending pairing session created by [/pair/init], opened by
/// [/pair/reveal] and consumed by [/pair/confirm]. Sessions expire after
/// [_kSessionTtl].
class _PairSession {
  final String sessionId;
  final DeviceInfo peerInfo;
  final String peerFingerprint;

  /// The initiator's commitment to [initiatorNonce], sent before it saw
  /// [responderNonce].
  final String commitment;
  final Uint8List responderNonce;

  /// Set once the initiator revealed a nonce matching [commitment].
  Uint8List? initiatorNonce;

  /// Completes with the local user's answer to the pairing prompt.
  final Completer<bool> decision = Completer();

  /// Completes when the prompt became moot (initiator declined, session
  /// expired, server stopped) so the UI can close it.
  final Completer<void> _dismissed = Completer();
  Future<void> get dismissed => _dismissed.future;
  void dismiss() {
    if (!_dismissed.isCompleted) _dismissed.complete();
  }

  final DateTime expires;

  _PairSession({
    required this.sessionId,
    required this.peerInfo,
    required this.peerFingerprint,
    required this.commitment,
    required this.responderNonce,
    required this.expires,
  });

  bool get isExpired => DateTime.now().isAfter(expires);
}

/// Callback used to ask the local user to confirm an incoming pairing request
/// (the device acting as B in the handshake). Returns `true` if accepted.
typedef PairingPrompt = Future<bool> Function(
  DeviceInfo peerInfo,
  String peerFingerprint,
  String sasCode,
  Future<void> dismissed,
);

/// The TLS-secured dion sync HTTP server.
///
/// Routes:
/// - `GET  /info`            open: returns the local [DeviceInfo].
/// - `POST /pair/init`       open: begins a pairing session from the
///   initiator's nonce commitment, returns B's info, sessionId and nonce.
/// - `POST /pair/reveal`     open: the initiator opens its commitment; prompts
///   the local user to accept.
/// - `POST /pair/confirm`    open: completes a pairing session if the local
///   user previously accepted.
/// - `POST /getSyncData`, `/getSyncPointData`, `/pull`, `/push`,
///   `/querySyncData`        mTLS-protected: the caller must present a paired
///   client certificate; requests are delegated to metis's [SyncHttpHandler].
/// - `POST /extensions/list`, `/extensions/install`, `/extensions/install-batch`
///   mTLS-protected: exchange installed extensions so both devices can adopt
///   what the other has.
/// - `POST /unpair`
///   mTLS-protected: notifies this device that the authenticated peer has
///   unpaired it, so both sides drop the pairing cleanly.
class LanSyncServer {
  final DeviceIdentity _identity;
  final PairingStore _pairingStore;
  final PairingPrompt _onPairingRequest;
  final SyncRepo _syncRepo;

  /// Invoked after a pairing is added or removed on this side, so the service
  /// can rebuild the [SecurityContext] (see [restart]). Not invoked for
  /// non-structural changes such as [PairingStore.markSynced].
  Future<void> Function()? onPairingChanged;

  /// Invoked when a paired peer asks to unpair via `POST /unpair`. When null,
  /// the server removes the device from [_pairingStore] directly.
  Future<void> Function(String deviceId)? onRemoteUnpaired;

  /// Invoked when [restart] had to bind a different port than before, so the
  /// advertisement can follow.
  void Function(int port)? onPortChanged;

  /// Lists the locally installed extensions for a paired peer asking through
  /// `POST /extensions/list`. Returns an empty list until wired up.
  Future<List<ExtensionSyncInfo>> Function()? extensionLister;

  /// Installs an extension requested by the paired peer with
  /// [peerFingerprint] through `POST /extensions/install`. May be null (route
  /// then reports not implemented).
  Future<void> Function(ExtensionSyncInfo info, String peerFingerprint)?
  extensionInstaller;

  /// Handles a batch of extensions offered by the paired peer with
  /// [peerFingerprint] through `POST /extensions/install-batch` (and single
  /// `POST /extensions/install` requests when wired). Runs asynchronously
  /// outside the HTTP request queue so user confirmation prompts never block
  /// other sync traffic.
  Future<void> Function(List<ExtensionSyncInfo> infos, String peerFingerprint)?
  extensionBatchInstaller;

  HttpServer? _server;
  dynamic _boundAddress;
  final Map<String, _PairSession> _sessions = {};
  static const _kSessionTtl = Duration(minutes: 2);
  Timer? _sessionSweeper;

  final SyncLock _requestQueue = SyncLock();

  /// Serializes start/stop/restart; overlapping calls would bind twice or
  /// close the server another call just bound.
  final SyncLock _lifecycle = SyncLock();

  bool _promptOpen = false;
  DateTime _promptBlockedUntil = DateTime.fromMillisecondsSinceEpoch(0);

  static const _kDeniedCooldown = Duration(seconds: 10);
  static const _kMaxJsonBytes = 1024 * 1024;
  static const _kBodyIdleTimeout = Duration(seconds: 30);

  LanSyncServer({
    required this._identity,
    required this._pairingStore,
    required this._onPairingRequest,
    required this._syncRepo,
    this.onPairingChanged,
  });

  int? get port => _server?.port;
  bool get isRunning => _server != null;

  Future<int> start({dynamic address, int port = 0}) =>
      _lifecycle.run(() => _start(address: address, port: port));

  Future<int> _start({dynamic address, int port = 0}) async {
    if (_server != null) return _server!.port;
    final bindAddress = address ?? InternetAddress.anyIPv4;
    final context = _identity.buildContext(
      trustedCertPems: _pairingStore.trustedCertPems,
    );
    _server = await HttpServer.bindSecure(
      bindAddress,
      port,
      context,
      requestClientCertificate: true,
    );
    _boundAddress = bindAddress;
    _sessionSweeper ??= Timer.periodic(
      const Duration(seconds: 30),
      (_) => _sweepSessions(),
    );
    logger.i(
      'LAN sync server listening on ${_server!.address}:${_server!.port}',
    );
    _serve();
    return _server!.port;
  }

  /// Rebuild the [SecurityContext] (e.g. after a pairing change) and rebind.
  /// The port is preserved so mDNS advertisement stays valid.
  Future<void> restart() => _lifecycle.run(() async {
    final boundPort = _server?.port;
    final boundAddress = _boundAddress;
    await _stop();
    try {
      await _start(address: boundAddress, port: boundPort ?? 0);
    } on SocketException catch (e) {
      if (boundPort == null) rethrow;
      // Something took the port in between; any port beats staying down
      // while the service still reports running.
      logger.w('LAN sync server: port $boundPort is taken', error: e);
      onPortChanged?.call(await _start(address: boundAddress));
    }
  });

  Future<void> stop() => _lifecycle.run(_stop);

  Future<void> _stop() async {
    _sessionSweeper?.cancel();
    _sessionSweeper = null;
    for (final session in _sessions.values) {
      session.dismiss();
    }
    _sessions.clear();
    final s = _server;
    _server = null;
    if (s != null) {
      try {
        await s.close(force: true);
      } catch (e) {
        logger.w('LAN sync server: error closing', error: e);
      }
    }
  }

  void _serve() {
    final server = _server;
    if (server == null) return;
    () async {
      await for (final req in server) {
        final path = req.requestedUri.path;
        if (path == '/info' || path.startsWith('/pair/')) {
          unawaited(_dispatch(req));
        } else {
          unawaited(_requestQueue.run(() => _dispatch(req)));
        }
      }
    }();
  }

  Future<void> _dispatch(HttpRequest req) async {
    try {
      await _handle(req);
    } catch (e, st) {
      logger.e('LAN sync server: unhandled error', error: e, stackTrace: st);
      // The handler may have sent headers already, in which case all that is left to do is drop the connection.
      try {
        await _respond(req, HttpStatus.internalServerError, {
          'error': 'internal error',
        });
      } catch (_) {
        unawaited(
          req.response
              .detachSocket()
              .then((s) => s.destroy())
              .catchError((_) {}),
        );
      }
    }
  }

  Future<void> _handle(HttpRequest req) async {
    final path = req.requestedUri.path;
    final pv = req.headers.value(protocolVersionHeader);
    // /info and /pair/* are the entry points: a version mismatch there is a
    // hard error. For sync routes the metis sync() call also checks schema
    // versions, but we still gate on protocol version.
    if (path == '/info' && req.method == 'GET') {
      await _respond(
        req,
        HttpStatus.ok,
        _identity.toInfo().toJson(),
        version: dionSyncProtocolVersion,
      );
      return;
    }

    if (pv != null && int.tryParse(pv) != dionSyncProtocolVersion) {
      await _respond(req, HttpStatus.badRequest, {
        'error': 'protocol version mismatch',
      }, version: dionSyncProtocolVersion);
      return;
    }

    if (path == '/pair/init' && req.method == 'POST') {
      await _handlePairInit(req);
      return;
    }
    if (path == '/pair/reveal' && req.method == 'POST') {
      await _handlePairReveal(req);
      return;
    }
    if (path == '/pair/confirm' && req.method == 'POST') {
      await _handlePairConfirm(req);
      return;
    }

    // Everything else requires mTLS: metis sync routes delegate to the metis
    // handler, the extension routes let a paired peer mirror installations.
    if (_isMtlsRoute(path)) {
      final authorized = _authorize(req);
      if (!authorized) {
        await _respond(req, HttpStatus.unauthorized, {
          'error': 'client cert required',
        }, version: dionSyncProtocolVersion);
        return;
      }
      _maybeUpdatePeerName(req);
      if (path == '/unpair' && req.method == 'POST') {
        await _handleUnpair(req);
        return;
      }
      if (path == '/extensions/list' && req.method == 'POST') {
        await _handleExtensionList(req);
        return;
      }
      if (path == '/extensions/install' && req.method == 'POST') {
        await _handleExtensionInstall(req);
        return;
      }
      if (path == '/extensions/install-batch' && req.method == 'POST') {
        await _handleExtensionInstallBatch(req);
        return;
      }
      req.response.headers.set(
        deviceNameHeader,
        encodeDeviceNameHeader(_identity.name),
      );
      final metisServer = SyncHttpHandler(repo: _syncRepo);
      await metisServer.handle(req, path);
      return;
    }

    await _respond(req, HttpStatus.notFound, {
      'error': 'not found',
    }, version: dionSyncProtocolVersion);
  }

  static const _syncRoutes = {
    '/getSyncData',
    '/getSyncPointData',
    '/pull',
    '/push',
    '/querySyncData',
  };

  static const _extensionRoutes = {
    '/extensions/list',
    '/extensions/install',
    '/extensions/install-batch',
  };

  static const _pairingMtlsRoutes = {'/unpair'};

  bool _isMtlsRoute(String path) =>
      _syncRoutes.contains(path) ||
      _extensionRoutes.contains(path) ||
      _pairingMtlsRoutes.contains(path);

  void _maybeUpdatePeerName(HttpRequest req) {
    final name = decodeDeviceNameHeader(req.headers.value(deviceNameHeader));
    if (name == null) return;
    final fp = _peerFingerprint(req);
    if (fp == null) return;
    final paired = _pairingStore.byFingerprint(fp);
    if (paired == null || paired.name == name) return;
    unawaited(_pairingStore.updateName(paired.deviceId, name));
  }

  Future<void> _handleUnpair(HttpRequest req) async {
    final fp = _peerFingerprint(req);
    final paired = fp == null ? null : _pairingStore.byFingerprint(fp);
    // Flush the response before restarting the server (which closes active
    // sockets) so the peer receives confirmation cleanly.
    await _respond(req, HttpStatus.ok, {
      'status': 'ok',
    }, version: dionSyncProtocolVersion);
    if (paired == null) return;
    if (onRemoteUnpaired != null) {
      await onRemoteUnpaired!(paired.deviceId);
    } else {
      await _pairingStore.remove(paired.deviceId);
    }
    await onPairingChanged?.call();
  }

  Future<void> _handleExtensionList(HttpRequest req) async {
    final lister = extensionLister;
    if (lister == null) {
      await _respond(req, HttpStatus.notImplemented, {
        'error': 'extension sync not available',
      }, version: dionSyncProtocolVersion);
      return;
    }
    final List<ExtensionSyncInfo> list;
    try {
      list = await lister();
    } catch (e) {
      await _respond(req, HttpStatus.serviceUnavailable, {
        'error': 'extensions unavailable: $e',
      }, version: dionSyncProtocolVersion);
      return;
    }
    req.response
      ..statusCode = HttpStatus.ok
      ..headers.contentType = ContentType.json
      ..headers.set(protocolVersionHeader, '$dionSyncProtocolVersion')
      ..headers.set(deviceNameHeader, encodeDeviceNameHeader(_identity.name))
      ..write(jsonEncode(list.map((e) => e.toJson()).toList()));
    await req.response.close();
  }

  Future<void> _handleExtensionInstall(HttpRequest req) async {
    final batchInstaller = extensionBatchInstaller;
    final installer = extensionInstaller;
    final body = await _readJson(req);
    if ((batchInstaller == null && installer == null) || body == null) {
      await _respond(req, HttpStatus.notImplemented, {
        'error': 'extension sync not available',
      }, version: dionSyncProtocolVersion);
      return;
    }
    final info = ExtensionSyncInfo.fromJson(body);
    if (!info.hasRemoteLocation) {
      await _respond(req, HttpStatus.badRequest, {
        'error': 'extension location must be an https url',
      }, version: dionSyncProtocolVersion);
      return;
    }
    final peerFp = _peerFingerprint(req)!;
    if (batchInstaller != null) {
      await _respond(req, HttpStatus.ok, {
        'status': 'ok',
      }, version: dionSyncProtocolVersion);
      unawaited(
        batchInstaller([info], peerFp).catchError((Object e, StackTrace st) {
          logger.w(
            'LAN sync: failed to handle shared extension ${info.id}',
            error: e,
            stackTrace: st,
          );
        }),
      );
      return;
    }
    try {
      await installer!(info, peerFp);
    } catch (e) {
      logger.w(
        'LAN sync: failed to install extension ${info.id} from ${info.url}',
        error: e,
      );
      await _respond(req, HttpStatus.internalServerError, {
        'error': 'install failed: $e',
      }, version: dionSyncProtocolVersion);
      return;
    }
    await _respond(req, HttpStatus.ok, {
      'status': 'ok',
    }, version: dionSyncProtocolVersion);
  }

  Future<void> _handleExtensionInstallBatch(HttpRequest req) async {
    final batchInstaller = extensionBatchInstaller;
    final installer = extensionInstaller;
    final body = await _readJson(req);
    if ((batchInstaller == null && installer == null) || body == null) {
      await _respond(req, HttpStatus.notImplemented, {
        'error': 'extension sync not available',
      }, version: dionSyncProtocolVersion);
      return;
    }
    final raw = body['extensions'];
    if (raw is! List) {
      await _respond(req, HttpStatus.badRequest, {
        'error': 'invalid extensions list',
      }, version: dionSyncProtocolVersion);
      return;
    }
    final valid = <ExtensionSyncInfo>[];
    for (final item in raw) {
      if (item is! Map<String, dynamic>) continue;
      final info = ExtensionSyncInfo.fromJson(item);
      if (info.hasRemoteLocation) valid.add(info);
    }
    final peerFp = _peerFingerprint(req)!;
    await _respond(req, HttpStatus.ok, {
      'status': 'ok',
    }, version: dionSyncProtocolVersion);
    if (valid.isEmpty) return;
    if (batchInstaller != null) {
      unawaited(
        batchInstaller(valid, peerFp).catchError((Object e, StackTrace st) {
          logger.w(
            'LAN sync: failed to handle shared extensions batch',
            error: e,
            stackTrace: st,
          );
        }),
      );
    } else {
      unawaited(() async {
        for (final info in valid) {
          try {
            await installer!(info, peerFp);
          } catch (e, st) {
            logger.w(
              'LAN sync: failed to install extension ${info.id}',
              error: e,
              stackTrace: st,
            );
          }
        }
      }());
    }
  }

  /// Authorize an mTLS request: the peer must present a certificate whose
  /// fingerprint is in the paired set.
  bool _authorize(HttpRequest req) {
    final fp = _peerFingerprint(req);
    if (fp == null) return false;
    return _pairingStore.containsFingerprint(fp);
  }

  /// Fingerprint of the TLS-presented client certificate, computed identically
  /// to [DeviceIdentity.fingerprint] (SHA-256 of the DER bytes).
  String? _peerFingerprint(HttpRequest req) {
    final cert = req.certificate;
    if (cert == null) return null;
    return fingerprintOf(cert.pem);
  }

  Future<void> _handlePairInit(HttpRequest req) async {
    final body = await _readJson(req);
    if (body == null) {
      await _respond(req, HttpStatus.badRequest, {
        'error': 'invalid body',
      }, version: dionSyncProtocolVersion);
      return;
    }
    final msg = PairInitMessage.fromJson(body);
    final peerInfo = msg.info;
    final commitment = msg.commitment;
    if (commitment == null) {
      await _respond(req, HttpStatus.badRequest, {
        'error': 'pairing requires a newer version of dion',
      }, version: dionSyncProtocolVersion);
      return;
    }
    // Identity comes from the request body, not a TLS client cert (the pairing
    // client presents none). Require a valid signature over the canonical
    // encoding of the initiator's info, made with the private key matching the
    // cert in the body — this proves the sender holds that key.
    final tbs = canonicalPairingTbs(peerInfo, commitment);
    if (msg.signature == null ||
        !verifyPayload(peerInfo.certPem, tbs, msg.signature!)) {
      await _respond(req, HttpStatus.forbidden, {
        'error': 'invalid signature',
      }, version: dionSyncProtocolVersion);
      return;
    }
    // The fingerprint must match the cert in the body, not a stale value.
    final peerFp = fingerprintOf(peerInfo.certPem);
    if (peerFp != peerInfo.fingerprint) {
      await _respond(req, HttpStatus.forbidden, {
        'error': 'cert fingerprint mismatch',
      }, version: dionSyncProtocolVersion);
      return;
    }
    // Re-pairing an already-known cert is allowed through the normal SAS
    // confirmation flow: if the other device unpaired while this one was
    // offline, refusing with 409 would leave it unable to pair again.

    if (_promptOpen || DateTime.now().isBefore(_promptBlockedUntil)) {
      await _respond(req, HttpStatus.tooManyRequests, {
        'error': 'another pairing request is pending',
      }, version: dionSyncProtocolVersion);
      return;
    }

    final sessionId = const Uuid().v4();
    final session = _PairSession(
      sessionId: sessionId,
      peerInfo: peerInfo,
      peerFingerprint: peerFp,
      commitment: commitment,
      responderNonce: pairingNonce(),
      expires: DateTime.now().add(_kSessionTtl),
    );
    _sessions[sessionId] = session;

    await _respond(
      req,
      HttpStatus.ok,
      PairInitMessage(
        info: _identity.toInfo(),
        sessionId: sessionId,
        nonce: base64.encode(session.responderNonce),
      ).toJson(),
      version: dionSyncProtocolVersion,
    );
  }

  Future<void> _handlePairReveal(HttpRequest req) async {
    final body = await _readJson(req);
    final PairRevealMessage msg;
    final Uint8List nonce;
    try {
      if (body == null) throw const FormatException('invalid body');
      msg = PairRevealMessage.fromJson(body);
      nonce = base64.decode(msg.nonce);
    } catch (_) {
      await _respond(req, HttpStatus.badRequest, {
        'error': 'invalid body',
      }, version: dionSyncProtocolVersion);
      return;
    }
    final session = _sessions[msg.sessionId];
    if (session == null || session.isExpired) {
      await _respond(req, HttpStatus.notFound, {
        'error': 'session not found',
      }, version: dionSyncProtocolVersion);
      return;
    }
    if (session.initiatorNonce != null) {
      await _respond(req, HttpStatus.conflict, {
        'error': 'session already revealed',
      }, version: dionSyncProtocolVersion);
      return;
    }
    if (!isValidPairingNonce(nonce) ||
        pairingCommitment(nonce) != session.commitment) {
      _sessions.remove(msg.sessionId);
      await _respond(req, HttpStatus.forbidden, {
        'error': 'nonce does not match the commitment',
      }, version: dionSyncProtocolVersion);
      return;
    }
    if (_promptOpen || DateTime.now().isBefore(_promptBlockedUntil)) {
      _sessions.remove(msg.sessionId);
      await _respond(req, HttpStatus.tooManyRequests, {
        'error': 'another pairing request is pending',
      }, version: dionSyncProtocolVersion);
      return;
    }
    session.initiatorNonce = nonce;
    _promptOpen = true;

    await _respond(req, HttpStatus.ok, {
      'status': 'ok',
    }, version: dionSyncProtocolVersion);

    final sas = sasCodeString(
      initiatorFingerprint: session.peerFingerprint,
      responderFingerprint: _identity.fingerprint,
      initiatorNonce: nonce,
      responderNonce: session.responderNonce,
    );
    bool accepted = false;
    try {
      accepted = await _onPairingRequest(
        session.peerInfo,
        session.peerFingerprint,
        sas,
        session.dismissed,
      );
    } catch (e) {
      logger.w('LAN sync: pairing prompt failed', error: e);
    }
    _promptOpen = false;
    if (!accepted) {
      _promptBlockedUntil = DateTime.now().add(_kDeniedCooldown);
    }
    session.decision.complete(accepted);
  }

  Future<void> _handlePairConfirm(HttpRequest req) async {
    final body = await _readJson(req);
    if (body == null) {
      await _respond(req, HttpStatus.badRequest, {
        'error': 'invalid body',
      }, version: dionSyncProtocolVersion);
      return;
    }
    final msg = PairConfirmMessage.fromJson(body);
    final session = _sessions.remove(msg.sessionId);
    if (session == null ||
        session.isExpired ||
        session.initiatorNonce == null) {
      await _respond(
        req,
        HttpStatus.notFound,
        const PairConfirmResult(
          paired: false,
          error: 'session not found',
        ).toJson(),
        version: dionSyncProtocolVersion,
      );
      return;
    }
    if (!msg.accept) {
      // Declined by the initiator: the local prompt is moot.
      session.dismiss();
      await _respond(
        req,
        HttpStatus.ok,
        const PairConfirmResult(paired: false, error: 'declined').toJson(),
        version: dionSyncProtocolVersion,
      );
      return;
    }
    // The confirmer must prove continued possession of the private key for the
    // cert bound to this session, by signing its acceptance of this session.
    final tbs = canonicalPairingConfirmTbs(
      sessionId: msg.sessionId,
      initiatorFingerprint: session.peerFingerprint,
      responderFingerprint: _identity.fingerprint,
      initiatorNonce: session.initiatorNonce!,
      responderNonce: session.responderNonce,
    );
    if (msg.signature == null ||
        !verifyPayload(session.peerInfo.certPem, tbs, msg.signature!)) {
      session.dismiss();
      await _respond(
        req,
        HttpStatus.forbidden,
        const PairConfirmResult(paired: false, error: 'cert mismatch').toJson(),
        version: dionSyncProtocolVersion,
      );
      return;
    }
    final accepted = await session.decision.future.timeout(
      session.expires.difference(DateTime.now()),
      onTimeout: () => false,
    );
    // Timed out: the local prompt is moot.
    session.dismiss();
    if (!accepted) {
      await _respond(
        req,
        HttpStatus.ok,
        const PairConfirmResult(paired: false, error: 'declined').toJson(),
        version: dionSyncProtocolVersion,
      );
      return;
    }

    // Both sides accepted — persist the pairing.
    await _pairingStore.add(
      PairedDevice(
        deviceId: session.peerInfo.deviceId,
        name: session.peerInfo.name,
        certPem: session.peerInfo.certPem,
        fingerprint: session.peerFingerprint,
      ),
    );
    // Await the response flush *before* restarting the server: restart() calls
    // stop() which force-closes in-flight connections, so closing here first
    // ensures the client receives the full 200 response.
    await _respond(
      req,
      HttpStatus.ok,
      const PairConfirmResult(paired: true).toJson(),
      version: dionSyncProtocolVersion,
    );
    // Rebuild the trust store so the newly paired peer's cert is accepted on
    // subsequent mTLS sync requests.
    await onPairingChanged?.call();
  }

  Future<Map<String, dynamic>?> _readJson(HttpRequest req) async {
    try {
      final bytes = BytesBuilder(copy: false);
      // Sync routes share one queue, so a peer that stops sending mid-body
      // must not hold it until the connection times out.
      await for (final chunk in req.timeout(_kBodyIdleTimeout)) {
        bytes.add(chunk);
        if (bytes.length > _kMaxJsonBytes) return null;
      }
      if (bytes.isEmpty) return null;
      final decoded = jsonDecode(utf8.decode(bytes.takeBytes()));
      if (decoded is Map<String, dynamic>) return decoded;
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _respond(
    HttpRequest req,
    int status,
    Map<String, dynamic> body, {
    int? version,
  }) {
    req.response
      ..statusCode = status
      ..headers.contentType = ContentType.json
      ..headers.set(deviceNameHeader, encodeDeviceNameHeader(_identity.name));
    if (version != null) {
      req.response.headers.set(protocolVersionHeader, '$version');
    }
    req.response.write(jsonEncode(body));
    return req.response.close();
  }

  void _sweepSessions() {
    final now = DateTime.now();
    _sessions.removeWhere((_, s) {
      if (!now.isAfter(s.expires)) return false;
      s.dismiss();
      return true;
    });
  }
}
