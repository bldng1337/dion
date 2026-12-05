import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:basic_utils/basic_utils.dart';
import 'package:dionysos/service/lansync/protocol.dart';
import 'package:dionysos/utils/log.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:uuid/uuid.dart';

const _kIdKey = 'lan.identity.id';
const _kNameKey = 'lan.identity.name';
const _kCertKey = 'lan.identity.cert';
const _kPrivKeyKey = 'lan.identity.privkey';

class DeviceIdentity {
  final String deviceId;
  String name;
  final String certPem;
  final String privateKeyPem;
  final String fingerprint;

  DeviceIdentity({
    required this.deviceId,
    required this.name,
    required this.certPem,
    required this.privateKeyPem,
    required this.fingerprint,
  });

  DeviceInfo toInfo() => DeviceInfo(
    deviceId: deviceId,
    name: name,
    protocolVersion: dionSyncProtocolVersion,
    certPem: certPem,
    fingerprint: fingerprint,
  );

  SecurityContext buildContext({Iterable<String> trustedCertPems = const []}) {
    // withTrustedRoots: false so only paired peer certs (added below) are
    // trusted for mTLS the system root store must not be consulted.
    // ignore: avoid_redundant_argument_values
    final context = SecurityContext(withTrustedRoots: false);
    context.useCertificateChainBytes(utf8.encode(certPem));
    context.usePrivateKeyBytes(utf8.encode(privateKeyPem), password: '');
    for (final pem in trustedCertPems) {
      context.setTrustedCertificatesBytes(utf8.encode(pem));
    }
    return context;
  }

  /// [name] is the name the user configured; it replaces a stored one.
  static Future<DeviceIdentity> loadOrCreate({
    FlutterSecureStorage? storage,
    String? name,
  }) async {
    final s = storage ?? const FlutterSecureStorage();
    final existing = await _load(s, name);
    if (existing != null) {
      if (name != null && existing.name != name) {
        existing.name = name;
        await saveName(name, storage: s);
      }
      return existing;
    }

    // First run, or a stored identity that is incomplete or unreadable:
    // generate a fresh self-signed one. Paired devices have to pair again.
    final id = const Uuid().v4();
    name ??= _defaultName();
    // Key generation takes long enough to stall frames on the UI isolate.
    final (certPem, privPem) = await Isolate.run(() => _generateKeys(id));

    // The certificate marks an identity as present, so it is written last.
    await s.write(key: _kIdKey, value: id);
    await s.write(key: _kNameKey, value: name);
    await s.write(key: _kPrivKeyKey, value: privPem);
    await s.write(key: _kCertKey, value: certPem);

    return DeviceIdentity(
      deviceId: id,
      name: name,
      certPem: certPem,
      privateKeyPem: privPem,
      fingerprint: fingerprintOf(certPem),
    );
  }

  static Future<DeviceIdentity?> _load(
    FlutterSecureStorage s,
    String? defaultName,
  ) async {
    try {
      final cert = await s.read(key: _kCertKey);
      final priv = await s.read(key: _kPrivKeyKey);
      if (cert == null || priv == null) return null;
      await Isolate.run(() {
        CryptoUtils.rsaPrivateKeyFromPem(priv);
      });
      final id = await s.read(key: _kIdKey) ?? const Uuid().v4();
      final name =
          await s.read(key: _kNameKey) ?? defaultName ?? _defaultName();
      return DeviceIdentity(
        deviceId: id,
        name: name,
        certPem: cert,
        privateKeyPem: priv,
        fingerprint: fingerprintOf(cert),
      );
    } catch (e, stack) {
      logger.w(
        'Stored device identity is unreadable, creating a new one',
        error: e,
        stackTrace: stack,
      );
      return null;
    }
  }

  static Future<void> saveName(
    String name, {
    FlutterSecureStorage? storage,
  }) async {
    final s = storage ?? const FlutterSecureStorage();
    await s.write(key: _kNameKey, value: name);
  }
}

(String certPem, String privPem) _generateKeys(String id) {
  final pair = CryptoUtils.generateRSAKeyPair();
  final priv = pair.privateKey as RSAPrivateKey;
  final pub = pair.publicKey as RSAPublicKey;
  final csr = X509Utils.generateRsaCsrPem({'CN': id}, priv, pub);
  // 10 years — identity is long-lived; pairing can be revoked anytime.
  final certPem = X509Utils.generateSelfSignedCertificate(priv, csr, 3650);
  return (certPem, CryptoUtils.encodeRSAPrivateKeyToPem(priv));
}

String fingerprintOf(String certPem) {
  final der = CryptoUtils.getBytesFromPEMString(certPem);
  return CryptoUtils.getHash(der);
}

String _defaultName() => Platform.localHostname;
