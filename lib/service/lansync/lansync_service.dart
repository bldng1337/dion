import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dionysos/data/settings/appsettings.dart';
import 'package:dionysos/service/database.dart';
import 'package:dionysos/service/extension.dart';
import 'package:dionysos/service/lansync/discovery.dart';
import 'package:dionysos/service/lansync/identity.dart';
import 'package:dionysos/service/lansync/live_sync.dart';
import 'package:dionysos/service/lansync/pairing_store.dart';
import 'package:dionysos/service/lansync/protocol.dart';
import 'package:dionysos/service/lansync/sync_client.dart';
import 'package:dionysos/service/lansync/sync_server.dart';
import 'package:dionysos/service/lansync/tailnet.dart';
import 'package:dionysos/service/mock_extension.dart';
import 'package:dionysos/service/mock_tracker_extension.dart';
import 'package:dionysos/service/preference.dart';
import 'package:dionysos/utils/debounce.dart';
import 'package:dionysos/utils/log.dart';
import 'package:dionysos/utils/observer.dart';
import 'package:dionysos/utils/service.dart';
import 'package:flutter/foundation.dart';
import 'package:metis/metis.dart';

class LanSyncService extends ChangeNotifier {
  late final DeviceIdentity identity;
  late final PairingStore pairingStore;
  late final LanDiscovery discovery;
  late final LanSyncServer server;
  late final LanSyncClient client;
  late final LiveSync liveSync;
  late final TailnetTransport tailnet;

  final ValueNotifier<List<DiscoveredPeer>> peers =
      ValueNotifier<List<DiscoveredPeer>>(const []);

  bool _running = false;
  final SyncLock _syncLock = SyncLock();
  final SyncLock _bringUpLock = SyncLock();
  final SyncLock _lifecycleLock = SyncLock();
  Debouncer? _autoSyncDebouncer;
  late final Debouncer _tailnetRestartDebouncer;
  late final Debouncer _renameDebouncer;

  LanSyncService();

  /// Why the service failed to start, if it did. LAN sync is optional, so a
  /// failure must not keep the app from opening.
  static Object? initError;

  static Future<void> ensureInitialized() async {
    final svc = LanSyncService();
    await svc._init();
    register<LanSyncService>(svc);
    logger.i('LAN sync service initialised');
  }

  Future<void> _init() async {
    await locateAsync<PreferenceService>();
    await locateAsync<Database>();

    identity = await DeviceIdentity.loadOrCreate(name: _configuredName());
    pairingStore = PairingStore();
    await pairingStore.load();

    // The sync repo comes from the CRDT adapter installed in Database.
    final db = locate<Database>();
    final crdt = db.db.getAdapter<CrdtAdapter>();
    final syncRepo = crdt.syncRepo;

    server = LanSyncServer(
      identity: identity,
      pairingStore: pairingStore,
      onPairingRequest: _onIncomingPairingRequest,
      syncRepo: syncRepo,
    );
    // When a pairing is added/removed on this side, rebuild the trust store so mTLS accepts the peer.
    server.onPairingChanged = server.restart;
    server.onPortChanged = (port) {
      discovery.port = port;
      unawaited(_readvertise());
    };
    server.extensionLister = listInstalledExtensions;
    server.extensionInstaller = _installRequestedByPeer;
    client = LanSyncClient(identity);
    discovery = LanDiscovery(identity: identity, port: 0);
    tailnet = TailnetTransport(
      identity: identity,
      client: client,
      localPort: () => server.port,
    );

    liveSync = LiveSync(
      changes: crdt.watchChanges(),
      debounce: const Duration(milliseconds: 500),
      onlinePeers: onlinePeers,
      syncPeer: _syncRecordsToPeer,
      withLock: _syncLock.run,
    );

    // Callers of the settings toggles expect an immediate effect; no post
    // frame hop and no initial fire (enable() below applies the startup state).
    Observer(
      _updateLiveSync,
      settings.sync.lan.livesync,
      callOnInit: false,
      callIndirectly: false,
    );
    Observer(
      () {
        _autoSyncDebouncer?.cancel();
        _scheduleAutoSync();
      },
      settings.sync.lan.autoSync,
      callOnInit: false,
      callIndirectly: false,
    );
    Observer(
      () => unawaited(_applyBringUp()),
      settings.sync.lan.discoverable,
      callOnInit: false,
      callIndirectly: false,
    );
    Observer(
      _mergePeers,
      Listenable.merge([discovery.peers, tailnet.peers]),
      callOnInit: false,
      callIndirectly: false,
    );
    Observer(_onPeersChanged, peers, callOnInit: false, callIndirectly: false);
    Observer(
      () => unawaited(_applyTailnet()),
      settings.sync.lan.tailscale.enabled,
      callOnInit: false,
      callIndirectly: false,
    );
    // The control server is fixed for a running node, so a new one needs a
    // fresh start; debounced since the setting is typed in.
    _tailnetRestartDebouncer = Debouncer(
      duration: const Duration(seconds: 2),
      action: () => unawaited(_restartTailnet()),
    );
    Observer(
      _tailnetRestartDebouncer.run,
      settings.sync.lan.tailscale.controlUrl,
      callOnInit: false,
      callIndirectly: false,
    );

    _renameDebouncer = Debouncer(
      duration: const Duration(seconds: 2),
      action: () => unawaited(_applyDeviceName()),
    );
    Observer(
      _renameDebouncer.run,
      settings.sync.lan.deviceName,
      callOnInit: false,
      callIndirectly: false,
    );

    Connectivity().onConnectivityChanged.listen(_onConnectivityChanged);

    Observer(_applySyncMode, settings.sync.mode, callIndirectly: false);
    pairingStore.addListener(_onPairingChanged);
  }

  String? _configuredName() {
    final name = settings.sync.lan.deviceName.value.trim();
    return name.isEmpty ? null : name;
  }

  Future<void> _applyDeviceName() async {
    final name = _configuredName();
    if (name == null || name == identity.name) return;
    identity.name = name;
    await DeviceIdentity.saveName(name);
    notifyListeners();
    // The name is part of the mDNS registration, so it has to be redone.
    await _readvertise();
  }

  Future<void> _readvertise() => _bringUpLock.run(() async {
    if (!discovery.isAdvertising) return;
    await discovery.stopAdvertising();
    await discovery.startAdvertising();
  });

  void _applySyncMode() {
    unawaited(settings.sync.mode.value == SyncMode.lan ? enable() : disable());
  }

  bool get isRunning => _running;

  Future<void> enable() => _lifecycleLock.run(() async {
    if (_running) return;
    _running = true;
    try {
      discovery.port = await server.start();
    } catch (e) {
      logger.e('LAN sync: failed to start server', error: e);
      _running = false;
      notifyListeners();
      return;
    }
    await _applyBringUp();
    _updateLiveSync();
    notifyListeners();
    unawaited(_applyTailnet());
  });

  Future<void> disable() => _lifecycleLock.run(() async {
    if (!_running) return;
    _running = false;
    liveSync.stop();
    _autoSyncDebouncer?.cancel();
    await discovery.stopAdvertising();
    await discovery.stopScanning();
    // Queued behind a connect in progress, which can take up to a minute;
    // the tailnet lock already orders a later start after this stop.
    unawaited(tailnet.stop());
    await server.stop();
    notifyListeners();
  });

  Future<bool> shutdown({
    Duration timeout = const Duration(seconds: 2),
  }) async {
    _running = false;
    liveSync.stop();
    _autoSyncDebouncer?.cancel();
    _tailnetRestartDebouncer.cancel();
    _renameDebouncer.cancel();

    var completed = true;
    try {
      final results = await Future.wait<bool>([
        tailnet.shutdown(timeout: timeout),
        discovery.stopAdvertising().then((_) => true, onError: (_) => true),
        discovery.stopScanning().then((_) => true, onError: (_) => true),
        server.stop().then((_) => true, onError: (_) => true),
      ]).timeout(timeout);
      completed = results.every((ok) => ok);
    } on TimeoutException {
      completed = false;
    } catch (e) {
      logger.w('LAN sync: shutdown failed', error: e);
    }
    return completed;
  }

  Future<void> _applyTailnet() {
    if (_running && settings.sync.lan.tailscale.enabled.value) {
      return connectTailnet();
    }
    return tailnet.stop();
  }

  Future<void> connectTailnet({String? authKey}) {
    final controlUrl = settings.sync.lan.tailscale.controlUrl.value.trim();
    return tailnet.start(
      authKey: authKey,
      controlUrl: controlUrl.isEmpty ? null : Uri.tryParse(controlUrl),
    );
  }

  Future<void> _restartTailnet() async {
    if (!tailnet.isActive) return;
    await tailnet.stop();
    await _applyTailnet();
  }

  void _mergePeers() {
    // Advertised ids are not authenticated: another device can claim a
    // paired one's id, so it must not shadow the one holding its key.
    final byId = <String, DiscoveredPeer>{};
    for (final peer in [...tailnet.peers.value, ...discovery.peers.value]) {
      final current = byId[peer.deviceId];
      if (current == null ||
          !_matchesPairing(current) ||
          _matchesPairing(peer)) {
        byId[peer.deviceId] = peer;
      }
    }
    peers.value = byId.values.toList(growable: false);
  }

  bool _matchesPairing(DiscoveredPeer peer) =>
      pairingStore.byId(peer.deviceId)?.fingerprint == peer.fingerprint;

  PeerTransport? onlineVia(String deviceId) => peers.value
      .where((p) => p.deviceId == deviceId && _matchesPairing(p))
      .firstOrNull
      ?.transport;

  bool isOnline(String deviceId) => onlineVia(deviceId) != null;

  List<OnlinePeer> onlinePeers() => [
    for (final p in peers.value)
      if (pairingStore.byId(p.deviceId) case final PairedDevice paired
          when paired.fingerprint == p.fingerprint)
        OnlinePeer(device: paired, httpUrl: p.httpUrl),
  ];

  Future<void> _applyBringUp() => _bringUpLock.run(() async {
    if (!_running) return;
    if (settings.sync.lan.discoverable.value && !discovery.isAdvertising) {
      await discovery.startAdvertising();
    } else if (!settings.sync.lan.discoverable.value &&
        discovery.isAdvertising) {
      await discovery.stopAdvertising();
    }
    if (!discovery.isScanning) {
      await discovery.startScanning();
    }
  });

  void _onConnectivityChanged(List<ConnectivityResult> results) {
    if (!results.hasConnectivity) return;
    unawaited(_applyBringUp());
    if (tailnet.state.value.phase == TailnetPhase.failed) {
      unawaited(_applyTailnet());
    }
  }

  /// Initiate pairing with a discovered peer (we act as A, the initiator).
  Future<bool> pairWith(DiscoveredPeer peer) async {
    try {
      final paired = await client.pairWith(
        DiscoveredPeerOrAddress.fromPeer(peer),
        _onInitiatorPrompt,
      );
      if (paired != null) {
        await pairingStore.add(paired);
        if (server.isRunning) await server.restart();
        // The freshly paired device is usually still online; converge now.
        _scheduleAutoSync();
        return true;
      }
      return false;
    } catch (e) {
      logger.e('LAN sync: pairing failed', error: e);
      return false;
    }
  }

  /// Remove a paired device and rebuild the trust store.
  Future<void> unpair(String deviceId) async {
    await pairingStore.remove(deviceId);
    if (server.isRunning) await server.restart();
  }

  /// Sync with a paired device by id. Resolves the peer address from the
  /// current discovery results (LAN or tailnet); if the peer isn't currently
  /// visible, the sync fails fast.
  Future<void> syncNow(
    String deviceId, {
    void Function(int, int)? onProgress,
  }) async {
    final paired = pairingStore.byId(deviceId);
    if (paired == null) {
      throw LanSyncException('not paired with $deviceId');
    }
    final peer = peers.value.where((p) => p.deviceId == deviceId).firstOrNull;
    if (peer == null) {
      throw LanSyncException('device $deviceId is not reachable');
    }
    await _syncDeviceNow(
      OnlinePeer(device: paired, httpUrl: peer.httpUrl),
      onProgress: onProgress,
    );
    notifyListeners();
  }

  /// Batch sync (database) followed by an extension exchange, serialized
  /// against other syncs and live flushes.
  Future<void> _syncDeviceNow(
    OnlinePeer peer, {
    void Function(int, int)? onProgress,
  }) async {
    final db = locate<Database>();
    final crdt = db.db.getAdapter<CrdtAdapter>();
    await _syncLock.run(() async {
      await client.syncWith(
        pairedDevice: peer.device,
        baseUrl: peer.httpUrl,
        syncRepo: crdt.syncRepo,
        onProgress: onProgress,
      );
      await pairingStore.markSynced(peer.deviceId);
      await _syncExtensions(peer);
    });
    notifyListeners();
  }

  /// Live path: push the given records to [peer] with per-record
  /// last-write-wins comparison.
  Future<void> _syncRecordsToPeer(
    OnlinePeer peer,
    List<DBRecord> records,
  ) async {
    final db = locate<Database>();
    final crdt = db.db.getAdapter<CrdtAdapter>();
    final remote = client.remoteRepoFor(
      pairedDevice: peer.device,
      baseUrl: peer.httpUrl,
    );
    try {
      Object? firstError;
      for (final record in records) {
        // One record that fails must not hold back the rest.
        try {
          await crdt.syncRepo.syncRecord(remote, record);
        } catch (e) {
          firstError ??= e;
        }
      }
      if (firstError != null) throw firstError;
    } finally {
      remote.dispose();
    }
  }

  /// Mirrors extension installations with a paired peer: offers to install on
  /// this device what the peer has that we don't, and asks the peer to do the
  /// same for ours. Updates go through the extension repositories instead. Best-effort — a peer without
  /// extension sync support or with an unusable location must not fail the
  /// database sync this runs after.
  Future<void> _syncExtensions(OnlinePeer peer) async {
    if (!has<ExtensionService>()) return;
    final ours = await listInstalledExtensions();
    try {
      final removed = await _removedExtensionIds();
      final theirs = await client.fetchPeerExtensions(
        pairedDevice: peer.device,
        baseUrl: peer.httpUrl,
      );
      final oursById = {for (final e in ours) e.id: e};
      for (final info in theirs) {
        if (!info.hasRemoteLocation) {
          logger.w(
            'LAN sync: ignoring extension ${info.id} from ${peer.device.name}: '
            'location is not an https url',
          );
          continue;
        }
        if (!removed.contains(info.id) && !oursById.containsKey(info.id)) {
          await _exchangeOne(
            info,
            peer,
            () => _installSharedExtension(info, peer.device.name),
          );
        }
      }
      final theirsById = {for (final e in theirs) e.id: e};
      for (final info in ours) {
        if (!removed.contains(info.id) &&
            info.hasRemoteLocation &&
            !theirsById.containsKey(info.id)) {
          await _exchangeOne(
            info,
            peer,
            () => client.installPeerExtension(
              pairedDevice: peer.device,
              baseUrl: peer.httpUrl,
              info: info,
            ),
          );
        }
      }
    } catch (e, st) {
      logger.w(
        'LAN sync: extension exchange with ${peer.device.name} failed',
        error: e,
        stackTrace: st,
      );
    }
  }

  /// Runs one extension's install; one that fails (e.g. a dead location)
  /// must not stop the others.
  Future<void> _exchangeOne(
    ExtensionSyncInfo info,
    OnlinePeer peer,
    Future<void> Function() install,
  ) async {
    try {
      await install();
    } catch (e, st) {
      logger.w(
        'LAN sync: installing extension ${info.id} with ${peer.device.name} '
        'failed',
        error: e,
        stackTrace: st,
      );
    }
  }

  Future<Set<String>> _removedExtensionIds() async {
    final metadata = await locate<Database>().getExtensionsMetadata();
    return {
      for (final meta in metadata)
        if (meta.removed) meta.id,
    };
  }

  /// Listed for the local `/extensions/list` sync route.
  /// Throws while extensions are still loading: an empty list would make a
  /// peer think every extension is missing here.
  Future<List<ExtensionSyncInfo>> listInstalledExtensions() async {
    if (!has<ExtensionService>()) {
      throw StateError('Extensions are still loading');
    }
    final debugMocks = {MockExtension.mockId, MockTrackerExtension.mockId};
    return [
      for (final ext in locate<ExtensionService>().getExtensions())
        if (!debugMocks.contains(ext.id) && ext.data.url.isNotEmpty)
          ExtensionSyncInfo(
            id: ext.id,
            name: ext.data.name,
            version: ext.data.version,
            url: ext.data.url,
            repo: ext.data.repo,
          ),
    ];
  }

  Future<void> installExtensionFromLocation(String location) {
    return locate<ExtensionService>().install(location);
  }

  Future<void> _installRequestedByPeer(
    ExtensionSyncInfo info,
    String peerFingerprint,
  ) async {
    if (!has<ExtensionService>()) {
      throw StateError('Extensions are still loading');
    }
    if ((await _removedExtensionIds()).contains(info.id)) return;
    final peerName =
        pairingStore.devices
            .where((device) => device.fingerprint == peerFingerprint)
            .firstOrNull
            ?.name ??
        'A paired device';
    await _installSharedExtension(info, peerName);
  }

  /// Extension ids the user declined to install from a peer during this run,
  /// so every sync does not ask again.
  final Set<String> _declinedSharedExtensions = {};

  /// Installs an extension a peer shared, only with the user's consent and
  /// never over an installed extension: replacing one would keep its stored
  /// permissions and logins for code the peer chose.
  Future<void> _installSharedExtension(
    ExtensionSyncInfo info,
    String peerName,
  ) async {
    if (_declinedSharedExtensions.contains(info.id)) return;
    final installed = locate<ExtensionService>().getExtensions().any(
      (ext) => ext.id == info.id,
    );
    if (installed) return;
    final accepted = await confirmSharedExtensionInstall(
      peerName: peerName,
      extensionName: info.name.isEmpty ? info.id : info.name,
      url: info.url,
    );
    if (!accepted) {
      _declinedSharedExtensions.add(info.id);
      return;
    }
    logger.i('LAN sync: installing extension ${info.id} shared by $peerName');
    await installExtensionFromLocation(info.url);
  }

  void _onPeersChanged() {
    // Online indicators in the devices view react to discovery churn.
    notifyListeners();
    _scheduleAutoSync();
  }

  /// Runs one batch sync covering every currently online paired device,
  /// debounced so mDNS churn does not trigger a sync storm.
  void _scheduleAutoSync() {
    if (!_running || !settings.sync.lan.autoSync.value) return;
    if (onlinePeers().isEmpty) return;
    _autoSyncDebouncer ??= Debouncer(
      duration: const Duration(seconds: 2),
      action: () => unawaited(_autoSyncOnlinePeers()),
    );
    _autoSyncDebouncer!.run();
  }

  Future<void> _autoSyncOnlinePeers() async {
    if (!_running || !settings.sync.lan.autoSync.value) return;
    for (final peer in onlinePeers()) {
      try {
        await _syncDeviceNow(peer);
      } catch (e, st) {
        logger.w(
          'LAN sync: automatic sync with ${peer.device.name} failed',
          error: e,
          stackTrace: st,
        );
      }
    }
  }

  void _updateLiveSync() {
    if (_running && settings.sync.lan.livesync.value) {
      liveSync.start();
    } else {
      liveSync.stop();
    }
  }

  /// Prompt shown on the *initiator* (A) after B has responded to /pair/init.
  Future<bool> _onInitiatorPrompt(
    DeviceInfo peerInfo,
    String peerFingerprint,
    String sas,
  ) => showPairingConfirm(
    peerName: peerInfo.name,
    peerFingerprint: peerFingerprint,
    sasCode: sas,
    // The initiator's own prompt has nothing that could make it moot.
    dismissed: Completer<void>().future,
  );

  /// Prompt shown on the *responder* (B) when /pair/init arrives.
  Future<bool> _onIncomingPairingRequest(
    DeviceInfo peerInfo,
    String peerFingerprint,
    String sas,
    Future<void> dismissed,
  ) => showPairingConfirm(
    peerName: peerInfo.name,
    peerFingerprint: peerFingerprint,
    sasCode: sas,
    dismissed: dismissed,
  );

  void _onPairingChanged() {
    notifyListeners();
  }

  @override
  void dispose() {
    pairingStore.removeListener(_onPairingChanged);
    liveSync.stop();
    _autoSyncDebouncer?.dispose();
    discovery.dispose();
    server.stop();
    super.dispose();
  }

  /// Set by the UI layer (see [registerPairingDialog]) to a function that shows
  /// the [PairingConfirmDialog] via the global navigatorKey. This indirection
  /// keeps the service free of `flutter/widgets.dart` UI imports at the call
  /// site. Until registered, incoming pairing requests are declined.
  /// [dismissed] completes when the request became moot; the prompt should
  /// then close itself.
  static Future<bool> Function({
    required String peerName,
    required String peerFingerprint,
    required String sasCode,
    required Future<void> dismissed,
  })
  showPairingConfirm = _defaultShowPairingConfirm;

  /// Set by the UI layer (see [registerPairingDialog]) to ask the user whether
  /// to install an extension a paired device shared. Until registered, shared
  /// extensions are not installed.
  static Future<bool> Function({
    required String peerName,
    required String extensionName,
    required String url,
  })
  confirmSharedExtensionInstall = _defaultConfirmSharedExtensionInstall;

  static Future<bool> _defaultConfirmSharedExtensionInstall({
    required String peerName,
    required String extensionName,
    required String url,
  }) async => false;

  static Future<bool> _defaultShowPairingConfirm({
    required String peerName,
    required String peerFingerprint,
    required String sasCode,
    required Future<void> dismissed,
  }) async {
    logger.w(
      'LAN sync: pairing prompt arrived but no UI handler is registered '
      '(peer=$peerName). Declining.',
    );
    return false;
  }
}
