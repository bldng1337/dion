import 'dart:convert';

import 'package:dionysos/utils/log.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

const _kPairedKey = 'lan.paired';

abstract class PairingKeyValueStore {
  Future<String?> read({required String key});
  Future<void> write({required String key, required String value});
  Future<void> delete({required String key});
}

/// Adapts [FlutterSecureStorage] to [PairingKeyValueStore].
class _SecureStorageAdapter implements PairingKeyValueStore {
  final FlutterSecureStorage _storage;
  const _SecureStorageAdapter(this._storage);

  @override
  Future<String?> read({required String key}) => _storage.read(key: key);

  @override
  Future<void> write({required String key, required String value}) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete({required String key}) => _storage.delete(key: key);
}

class PairedDevice {
  final String deviceId;
  final String name;
  final String certPem;
  final String fingerprint;
  final DateTime? lastSyncedAt;
  final bool trustExtensions;

  const PairedDevice({
    required this.deviceId,
    required this.name,
    required this.certPem,
    required this.fingerprint,
    this.lastSyncedAt,
    this.trustExtensions = false,
  });

  PairedDevice copyWith({
    String? name,
    DateTime? lastSyncedAt,
    bool? trustExtensions,
  }) => PairedDevice(
    deviceId: deviceId,
    name: name ?? this.name,
    certPem: certPem,
    fingerprint: fingerprint,
    lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
    trustExtensions: trustExtensions ?? this.trustExtensions,
  );

  Map<String, dynamic> toJson() => {
    'deviceId': deviceId,
    'name': name,
    'certPem': certPem,
    'fingerprint': fingerprint,
    if (lastSyncedAt != null) 'lastSyncedAt': lastSyncedAt!.toIso8601String(),
    if (trustExtensions) 'trustExtensions': true,
  };

  factory PairedDevice.fromJson(Map<String, dynamic> json) => PairedDevice(
    deviceId: json['deviceId'] as String,
    name: json['name'] as String,
    certPem: json['certPem'] as String,
    fingerprint: json['fingerprint'] as String,
    lastSyncedAt: json['lastSyncedAt'] == null
        ? null
        : DateTime.parse(json['lastSyncedAt'] as String),
    trustExtensions: json['trustExtensions'] as bool? ?? false,
  );
}

class PairingStore extends ChangeNotifier {
  final PairingKeyValueStore _storage;
  List<PairedDevice> _devices = const [];

  PairingStore({PairingKeyValueStore? storage})
    : _storage = storage ?? const _SecureStorageAdapter(FlutterSecureStorage());

  List<PairedDevice> get devices => List.unmodifiable(_devices);

  Iterable<String> get trustedCertPems => _devices.map((d) => d.certPem);

  bool containsFingerprint(String fingerprint) =>
      _devices.any((d) => d.fingerprint == fingerprint);

  PairedDevice? byId(String deviceId) {
    for (final d in _devices) {
      if (d.deviceId == deviceId) return d;
    }
    return null;
  }

  PairedDevice? byFingerprint(String fingerprint) {
    for (final d in _devices) {
      if (d.fingerprint == fingerprint) return d;
    }
    return null;
  }

  Future<void> load() async {
    final raw = await _storage.read(key: _kPairedKey);
    if (raw == null) {
      _devices = const [];
      return;
    }
    List<dynamic> list;
    try {
      list = jsonDecode(raw) as List<dynamic>;
    } catch (e) {
      logger.w('Stored pairings are unreadable', error: e);
      list = const [];
    }
    // One by one: a malformed entry must not unpair every other device.
    final devices = <PairedDevice>[];
    for (final item in list) {
      try {
        devices.add(PairedDevice.fromJson(item as Map<String, dynamic>));
      } catch (e) {
        logger.w('Skipping an unreadable paired device', error: e);
      }
    }
    _devices = List.unmodifiable(devices);
    notifyListeners();
  }

  Future<void> add(PairedDevice device) async {
    _devices = [
      ..._devices.where((d) => d.deviceId != device.deviceId),
      device,
    ];
    await _persist();
  }

  Future<void> remove(String deviceId) async {
    _devices = _devices.where((d) => d.deviceId != deviceId).toList();
    await _persist();
  }

  Future<void> markSynced(String deviceId) async {
    var changed = false;
    _devices = _devices.map((d) {
      if (d.deviceId == deviceId) {
        changed = true;
        return d.copyWith(lastSyncedAt: DateTime.now());
      }
      return d;
    }).toList();
    if (changed) await _persist();
  }

  Future<void> updateName(String deviceId, String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return;
    var changed = false;
    _devices = _devices.map((d) {
      if (d.deviceId == deviceId && d.name != trimmed) {
        changed = true;
        return d.copyWith(name: trimmed);
      }
      return d;
    }).toList();
    if (changed) await _persist();
  }

  Future<void> setTrustExtensions(String deviceId, bool trust) async {
    var changed = false;
    _devices = _devices.map((d) {
      if (d.deviceId == deviceId && d.trustExtensions != trust) {
        changed = true;
        return d.copyWith(trustExtensions: trust);
      }
      return d;
    }).toList();
    if (changed) await _persist();
  }

  Future<void> _persist() async {
    await _storage.write(
      key: _kPairedKey,
      value: jsonEncode(_devices.map((d) => d.toJson()).toList()),
    );
    notifyListeners();
  }
}
