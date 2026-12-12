import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dionysos/service/lansync/identity.dart';
import 'package:dionysos/service/lansync/live_sync.dart';
import 'package:dionysos/service/lansync/protocol.dart';
import 'package:dionysos/utils/log.dart';
import 'package:flutter/foundation.dart';
import 'package:nsd/nsd.dart';

/// Build an `https://host:port` URL, bracketing IPv6 hosts so the colons in
/// the address are not mistaken for the host/port separator (RFC 3986 §3.2.2).
String lanSyncHttpUrl(InternetAddress address, int port) {
  final host = address.type == InternetAddressType.IPv6
      ? '[${address.address}]'
      : address.address;
  return 'https://$host:$port';
}

enum PeerTransport { lan, tailnet }

class DiscoveredPeer {
  final String deviceId;
  final String name;
  final int protocolVersion;
  final String fingerprint;
  final InternetAddress address;
  final int port;
  final PeerTransport transport;

  /// Where this device's sync server is reached. For tailnet peers this is a
  /// local forwarder, not [address].
  final String httpUrl;

  DiscoveredPeer({
    required this.deviceId,
    required this.name,
    required this.protocolVersion,
    required this.fingerprint,
    required this.address,
    required this.port,
    this.transport = PeerTransport.lan,
    String? httpUrl,
  }) : httpUrl = httpUrl ?? lanSyncHttpUrl(address, port);

  @override
  bool operator ==(Object other) =>
      other is DiscoveredPeer && other.deviceId == deviceId;

  @override
  int get hashCode => deviceId.hashCode;
}

const _mdnsTimeout = Duration(seconds: 5);

class LanDiscovery {
  final DeviceIdentity _identity;

  int port;

  Registration? _registration;
  bool _advertising = false;

  Discovery? _discovery;
  bool _scanning = false;

  final SyncLock _lock = SyncLock();

  final ValueNotifier<List<DiscoveredPeer>> peers =
      ValueNotifier<List<DiscoveredPeer>>(const []);

  LanDiscovery({required this._identity, required this.port});

  bool get isAdvertising => _advertising;
  bool get isScanning => _scanning;

  /// Begin advertising the dion sync service on the LAN.
  Future<void> startAdvertising() => _lock.run(_startAdvertising);

  Future<void> _startAdvertising() async {
    if (_advertising) return;
    final txt = <String, Uint8List?>{
      MdnsTxt.id: utf8.encode(_identity.deviceId),
      MdnsTxt.name: utf8.encode(_identity.name),
      MdnsTxt.pv: utf8.encode('$dionSyncProtocolVersion'),
      MdnsTxt.fp: utf8.encode(_identity.fingerprint),
    };
    final pending = register(
      Service(
        name: _identity.name,
        type: dionSyncMdnsService,
        port: port,
        txt: txt,
      ),
    );
    try {
      _registration = await pending.timeout(_mdnsTimeout);
      _advertising = true;
      logger.i('LAN sync: advertising ${_identity.name} on port $port');
    } on TimeoutException catch (e) {
      // The registration can still complete later; nothing would hold it to
      // unregister then, so it is undone as soon as it arrives.
      unawaited(pending.then(unregister).catchError((Object _) {}));
      logger.e('LAN sync: failed to start advertising', error: e);
      _registration = null;
      _advertising = false;
    } catch (e) {
      logger.e('LAN sync: failed to start advertising', error: e);
      _registration = null;
      _advertising = false;
    }
  }

  Future<void> stopAdvertising() => _lock.run(_stopAdvertising);

  Future<void> _stopAdvertising() async {
    if (!_advertising) return;
    _advertising = false;
    final registration = _registration;
    _registration = null;
    if (registration == null) return;
    try {
      await unregister(registration).timeout(_mdnsTimeout);
    } catch (e) {
      logger.w('LAN sync: error stopping registration', error: e);
    }
  }

  /// Start continuous (event-driven) discovery. Discovered services are mirrored
  /// into [peers] as the platform reports them; no polling timer is needed.
  Future<void> startScanning() => _lock.run(_startScanning);

  Future<void> _startScanning() async {
    if (_scanning) return;
    _scanning = true;
    final pending = startDiscovery(
      dionSyncMdnsService,
      ipLookupType: IpLookupType.any,
    );
    try {
      _discovery = await pending.timeout(_mdnsTimeout);
      _discovery!.addListener(_onDiscoveryChanged);
      // Seed from any services already collected.
      _onDiscoveryChanged();
    } on TimeoutException catch (e) {
      unawaited(pending.then(stopDiscovery).catchError((Object _) {}));
      logger.w('LAN sync: failed to start discovery', error: e);
      _scanning = false;
      _discovery = null;
    } catch (e) {
      logger.w('LAN sync: failed to start discovery', error: e);
      _scanning = false;
      _discovery = null;
    }
  }

  Future<void> stopScanning() => _lock.run(_stopScanning);

  Future<void> _stopScanning() async {
    if (!_scanning) return;
    _scanning = false;
    final discovery = _discovery;
    _discovery = null;
    if (discovery == null) return;
    discovery.removeListener(_onDiscoveryChanged);
    try {
      await stopDiscovery(discovery).timeout(_mdnsTimeout);
    } catch (e) {
      logger.w('LAN sync: error stopping discovery', error: e);
    }
    peers.value = const [];
  }

  void _onDiscoveryChanged() {
    final discovery = _discovery;
    if (discovery == null) return;
    final byId = <String, DiscoveredPeer>{};
    for (final service in discovery.services) {
      final peer = _parseService(service);
      if (peer == null) continue;
      if (peer.deviceId == _identity.deviceId) continue; // ignore self
      byId[peer.deviceId] = peer;
    }
    peers.value = byId.values.toList(growable: false);
  }

  DiscoveredPeer? _parseService(Service service) {
    final txt = service.txt;
    if (txt == null) return null;
    final id = _txtString(txt, MdnsTxt.id);
    final name = _txtString(txt, MdnsTxt.name) ?? service.name;
    final pv = int.tryParse(_txtString(txt, MdnsTxt.pv) ?? '') ?? 0;
    final fp = _txtString(txt, MdnsTxt.fp) ?? '';
    // Prefer IPv4 over IPv6
    final addresses = [...?service.addresses]
      ..sort((a, b) {
        if (a.type == b.type) return 0;
        if (a.type == InternetAddressType.IPv4) return -1;
        return 1;
      });
    final addr = addresses.firstOrNull;
    final port = service.port;
    if (id == null || addr == null || port == null || port == 0) return null;
    return DiscoveredPeer(
      deviceId: id,
      name: name ?? 'unknown',
      protocolVersion: pv,
      fingerprint: fp,
      address: addr,
      port: port,
    );
  }

  String? _txtString(Map<String, Uint8List?> txt, String key) {
    final value = txt[key];
    if (value == null) return null;
    try {
      return utf8.decode(value);
    } on FormatException {
      return null;
    }
  }

  Future<void> dispose() async {
    await stopScanning();
    await stopAdvertising();
    peers.dispose();
  }
}
