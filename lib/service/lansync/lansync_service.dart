import 'dart:async';
import 'dart:io';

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
import 'package:dionysos/service/lansync/sync_task.dart';
import 'package:dionysos/service/lansync/tailnet.dart';
import 'package:dionysos/service/mock_extension.dart';
import 'package:dionysos/service/mock_tracker_extension.dart';
import 'package:dionysos/service/preference.dart';
import 'package:dionysos/service/task.dart';
import 'package:dionysos/utils/debounce.dart';
import 'package:dionysos/utils/log.dart';
import 'package:dionysos/utils/observer.dart';
import 'package:dionysos/utils/service.dart';
import 'package:flutter/foundation.dart';
import 'package:metis/metis.dart';

/// User decision returned by [LanSyncService.confirmSharedExtensionsInstall].
class ExtensionInstallDecision {
  final List<ExtensionSyncInfo> accepted;
  final bool trustPeer;

  const ExtensionInstallDecision({
    required this.accepted,
    this.trustPeer = false,
  });

  static const skipAll = ExtensionInstallDecision(accepted: []);
}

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
  final SyncLock _extensionPromptLock = SyncLock();
  final Set<String> _refreshingPeerNames = {};
  final Map<String, List<ExtensionSyncInfo>> _incomingExtensionBuffers = {};
  final Map<String, Timer> _incomingExtensionTimers = {};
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
    await locateAsync<TaskManager>();

    identity = await DeviceIdentity.loadOrCreate(name: _effectiveDeviceName());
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
    server.onRemoteUnpaired = _onRemoteUnpaired;
    server.onPortChanged = (port) {
      discovery.port = port;
      unawaited(_readvertise());
    };
    server.extensionLister = listInstalledExtensions;
    server.extensionBatchInstaller = _bufferIncomingSharedExtensions;
    client = LanSyncClient(identity, onPeerName: _onAuthenticatedPeerName);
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
      action: () => unawaited(_propagateDeviceName()),
    );
    Observer(
      _onDeviceNameChanged,
      settings.sync.lan.deviceName,
      callOnInit: false,
      callIndirectly: false,
    );

    Connectivity().onConnectivityChanged.listen(_onConnectivityChanged);

    Observer(_applySyncMode, settings.sync.mode, callIndirectly: false);
    pairingStore.addListener(_onPairingChanged);
  }

  String _effectiveDeviceName() {
    final name = settings.sync.lan.deviceName.value.trim();
    return name.isEmpty ? Platform.localHostname : name;
  }

  void _onDeviceNameChanged() {
    final name = _effectiveDeviceName();
    if (name == identity.name) return;
    identity.name = name;
    unawaited(DeviceIdentity.saveName(name));
    notifyListeners();
    // Network re-advertisement (mDNS and tailnet hostname) is debounced so
    // rapid edits do not thrash sockets or registrations.
    _renameDebouncer.run();
  }

  Future<void> _propagateDeviceName() async {
    await _readvertise();
    if (tailnet.needsHostnameRestart) {
      await _restartTailnet();
    }
  }

  void _onAuthenticatedPeerName(
    String deviceId,
    String fingerprint,
    String name,
  ) {
    final paired = pairingStore.byId(deviceId);
    if (paired == null || paired.fingerprint != fingerprint) return;
    if (paired.name == name.trim()) return;
    unawaited(pairingStore.updateName(deviceId, name));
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
    _clearIncomingExtensionBuffers();
    await discovery.stopAdvertising();
    await discovery.stopScanning();
    // Queued behind a connect in progress, which can take up to a minute;
    // the tailnet lock already orders a later start after this stop.
    unawaited(tailnet.stop());
    await server.stop();
    notifyListeners();
  });

  Future<bool> shutdown({Duration timeout = const Duration(seconds: 2)}) async {
    _running = false;
    liveSync.stop();
    _autoSyncDebouncer?.cancel();
    _tailnetRestartDebouncer.cancel();
    _renameDebouncer.cancel();
    _clearIncomingExtensionBuffers();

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
    for (final peer in peers.value) {
      final paired = pairingStore.byId(peer.deviceId);
      if (paired == null || paired.fingerprint != peer.fingerprint) continue;
      final advertised = peer.name.trim();
      if (advertised.isEmpty || advertised == paired.name) continue;
      // mDNS TXT is unauthenticated; verify the rename over TLS via /info
      // before updating the stored name.
      if (_refreshingPeerNames.add(peer.deviceId)) {
        unawaited(_verifyPeerName(peer, paired));
      }
    }
  }

  Future<void> _verifyPeerName(DiscoveredPeer peer, PairedDevice paired) async {
    try {
      final info = await client.fetchInfo(
        DiscoveredPeerOrAddress.fromPeer(peer),
      );
      if (info.fingerprint == paired.fingerprint &&
          info.deviceId == paired.deviceId) {
        await pairingStore.updateName(paired.deviceId, info.name);
      }
    } catch (e) {
      logger.d('LAN sync: could not verify peer rename for ${paired.name}: $e');
    } finally {
      _refreshingPeerNames.remove(peer.deviceId);
    }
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

  /// Remove a paired device, notify it if currently online so it unpairs this
  /// device too, cancel any active sync with it, and rebuild the trust store.
  Future<void> unpair(String deviceId) async {
    _cancelSyncTask(deviceId);
    final paired = pairingStore.byId(deviceId);
    if (paired != null) {
      final peer = peers.value
          .where(
            (p) =>
                p.deviceId == deviceId && p.fingerprint == paired.fingerprint,
          )
          .firstOrNull;
      if (peer != null) {
        try {
          await client.notifyUnpair(
            pairedDevice: paired,
            baseUrl: peer.httpUrl,
          );
        } catch (e) {
          logger.w(
            'LAN sync: could not notify ${paired.name} of unpair',
            error: e,
          );
        }
      }
    }
    _declinedSharedExtensions.remove(deviceId);
    await pairingStore.remove(deviceId);
    if (server.isRunning) await server.restart();
  }

  Future<void> _onRemoteUnpaired(String deviceId) async {
    _cancelSyncTask(deviceId);
    _declinedSharedExtensions.remove(deviceId);
    await pairingStore.remove(deviceId);
  }

  /// Update whether extensions shared by [deviceId] are installed without
  /// prompting.
  Future<void> setTrustExtensions(String deviceId, bool trust) async {
    if (trust) _declinedSharedExtensions.remove(deviceId);
    await pairingStore.setTrustExtensions(deviceId, trust);
  }

  /// Returns the active (running, queued, or failed) [SyncTask] for [deviceId],
  /// if [TaskManager] is tracking one.
  SyncTask? syncTaskFor(String deviceId) {
    if (!has<TaskManager>()) return null;
    final task = locate<TaskManager>().getTask(
      (t) => t is SyncTask && t.deviceId == deviceId && !t.finished,
      categoryids: const ['sync'],
    );
    return task is SyncTask ? task : null;
  }

  void _cancelSyncTask(String deviceId) {
    final task = syncTaskFor(deviceId);
    if (task == null) return;
    if (task.running) {
      task.cancel();
    } else {
      task.dismiss();
    }
  }

  /// Enqueue a background [SyncTask] for [deviceId] on [TaskManager] so
  /// progress is visible globally and kept alive in the background. Returns
  /// the existing active task if one is already running or queued.
  SyncTask enqueueSync(
    String deviceId, {
    bool automatic = false,
    void Function(int, int)? onProgress,
  }) {
    final paired = pairingStore.byId(deviceId);
    if (paired == null) {
      throw LanSyncException('not paired with $deviceId');
    }
    final existing = syncTaskFor(deviceId);
    if (existing != null) {
      if (existing.error == null) return existing;
      existing.dismiss();
    }
    final task = SyncTask(
      deviceId: deviceId,
      peerName: paired.name,
      automatic: automatic,
      runner: (syncTask, cancelToken) async {
        final current = pairingStore.byId(deviceId);
        if (current == null) {
          throw LanSyncException('not paired with $deviceId');
        }
        final peer = peers.value
            .where(
              (p) =>
                  p.deviceId == deviceId &&
                  p.fingerprint == current.fingerprint,
            )
            .firstOrNull;
        if (peer == null) {
          throw LanSyncException('${current.name} is not reachable');
        }
        await _syncDeviceNow(
          OnlinePeer(device: current, httpUrl: peer.httpUrl),
          task: syncTask,
          cancelToken: cancelToken,
          onProgress: onProgress,
        );
      },
    );
    locate<TaskManager>().root
        .createOrGetCategory('sync', 'Sync')
        .enqueue(task);
    return task;
  }

  /// Sync with a paired device by id. Runs inside a [TaskManager] background
  /// task when available so progress and notifications stay visible even if
  /// the user navigates away.
  Future<void> syncNow(
    String deviceId, {
    void Function(int, int)? onProgress,
  }) async {
    if (has<TaskManager>()) {
      final task = enqueueSync(deviceId, onProgress: onProgress);
      await _waitForTask(task);
      return;
    }
    final paired = pairingStore.byId(deviceId);
    if (paired == null) {
      throw LanSyncException('not paired with $deviceId');
    }
    final peer = peers.value
        .where(
          (p) => p.deviceId == deviceId && p.fingerprint == paired.fingerprint,
        )
        .firstOrNull;
    if (peer == null) {
      throw LanSyncException('device $deviceId is not reachable');
    }
    await _syncDeviceNow(
      OnlinePeer(device: paired, httpUrl: peer.httpUrl),
      onProgress: onProgress,
    );
    notifyListeners();
  }

  Future<void> _waitForTask(Task task) async {
    if (task.finished || task.error != null) {
      if (task.error != null) throw task.error!;
      return;
    }
    final completer = Completer<void>();
    void listener() {
      if (completer.isCompleted) return;
      if (task.error != null) {
        completer.completeError(task.error!);
      } else if (task.finished) {
        completer.complete();
      }
    }

    task.addListener(listener);
    try {
      await completer.future;
    } finally {
      task.removeListener(listener);
    }
  }

  /// Batch sync (database) followed by an extension exchange, serialized
  /// against other syncs and live flushes.
  Future<void> _syncDeviceNow(
    OnlinePeer peer, {
    SyncTask? task,
    SyncCancelToken? cancelToken,
    void Function(int, int)? onProgress,
  }) async {
    final db = locate<Database>();
    final crdt = db.db.getAdapter<CrdtAdapter>();
    task?.status = 'Waiting for lock…';
    await _syncLock.run(() async {
      if (cancelToken?.isCancelled ?? false) {
        throw const SyncCancelledException();
      }
      task?.status = 'Connecting…';
      task?.progress = null;
      await client.syncWith(
        pairedDevice: peer.device,
        baseUrl: peer.httpUrl,
        syncRepo: crdt.syncRepo,
        cancelToken: cancelToken,
        onProgress: (done, total) {
          if (task != null) {
            if (total > 0) {
              task.progress = (done / total).clamp(0.0, 1.0);
              task.status = 'Syncing library ($done/$total)';
            } else {
              task.progress = null;
              task.status = 'Syncing library…';
            }
          }
          onProgress?.call(done, total);
        },
      );
      if (cancelToken?.isCancelled ?? false) {
        throw const SyncCancelledException();
      }
      await pairingStore.markSynced(peer.deviceId);
      task?.progress = null;
      task?.status = 'Checking extensions…';
      await _syncExtensions(peer, task: task, cancelToken: cancelToken);
      task?.progress = 1;
      task?.status = 'Finishing…';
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
  /// this device what the peer has that we don't (in one batched prompt, or
  /// automatically if the peer is trusted), and sends our missing extensions to
  /// the peer in a single batch. Best-effort — a peer without extension sync
  /// support or with an unusable location must not fail the database sync this
  /// runs after.
  Future<void> _syncExtensions(
    OnlinePeer peer, {
    SyncTask? task,
    SyncCancelToken? cancelToken,
  }) async {
    if (!has<ExtensionService>()) return;
    if (cancelToken?.isCancelled ?? false) throw const SyncCancelledException();
    final ours = await listInstalledExtensions();
    try {
      final removed = await _removedExtensionIds();
      final theirs = await client.fetchPeerExtensions(
        pairedDevice: peer.device,
        baseUrl: peer.httpUrl,
        cancelToken: cancelToken,
      );
      final oursById = {for (final e in ours) e.id: e};
      final missingLocally = <ExtensionSyncInfo>[];
      for (final info in theirs) {
        if (!info.hasRemoteLocation) {
          logger.w(
            'LAN sync: ignoring extension ${info.id} from ${peer.device.name}: '
            'location is not an https url',
          );
          continue;
        }
        if (!removed.contains(info.id) && !oursById.containsKey(info.id)) {
          missingLocally.add(info);
        }
      }
      if (missingLocally.isNotEmpty) {
        final toInstall = await _resolveSharedExtensionsToInstall(
          missingLocally,
          deviceId: peer.deviceId,
          task: task,
        );
        if (toInstall.isNotEmpty) {
          await _installExtensionList(
            toInstall,
            peerName:
                pairingStore.byId(peer.deviceId)?.name ?? peer.device.name,
            task: task,
            cancelToken: cancelToken,
          );
        }
      }
      if (cancelToken?.isCancelled ?? false) {
        throw const SyncCancelledException();
      }
      final theirsById = {for (final e in theirs) e.id: e};
      final missingOnPeer = [
        for (final info in ours)
          if (!removed.contains(info.id) &&
              info.hasRemoteLocation &&
              !theirsById.containsKey(info.id))
            info,
      ];
      if (missingOnPeer.isNotEmpty) {
        final currentPeer = pairingStore.byId(peer.deviceId);
        if (currentPeer == null) return;
        task?.progress = null;
        task?.status = 'Sharing extensions with ${currentPeer.name}…';
        await client.installPeerExtensions(
          pairedDevice: currentPeer,
          baseUrl: peer.httpUrl,
          extensions: missingOnPeer,
          cancelToken: cancelToken,
        );
      }
    } on SyncCancelledException {
      rethrow;
    } catch (e, st) {
      logger.w(
        'LAN sync: extension exchange with ${peer.device.name} failed',
        error: e,
        stackTrace: st,
      );
    }
  }

  Future<void> _installExtensionList(
    List<ExtensionSyncInfo> extensions, {
    required String peerName,
    SyncTask? task,
    SyncCancelToken? cancelToken,
  }) async {
    final total = extensions.length;
    for (var i = 0; i < total; i++) {
      if (cancelToken?.isCancelled ?? false) {
        throw const SyncCancelledException();
      }
      final info = extensions[i];
      final label = info.name.isEmpty ? info.id : info.name;
      task?.status = total == 1
          ? 'Installing $label…'
          : 'Installing $label (${i + 1}/$total)';
      task?.progress = i / total;
      try {
        logger.i(
          'LAN sync: installing extension ${info.id} shared by $peerName',
        );
        await installExtensionFromLocation(info.url);
      } catch (e, st) {
        logger.w(
          'LAN sync: installing extension ${info.id} with $peerName failed',
          error: e,
          stackTrace: st,
        );
      }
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

  /// Coalesces incoming extension offers from a peer briefly so legacy peers
  /// sending one `/extensions/install` per extension still produce a single
  /// approval dialog on this device.
  Future<void> _bufferIncomingSharedExtensions(
    List<ExtensionSyncInfo> infos,
    String peerFingerprint,
  ) async {
    final buffer = _incomingExtensionBuffers.putIfAbsent(
      peerFingerprint,
      () => [],
    );
    final seenIds = {for (final e in buffer) e.id};
    for (final info in infos) {
      if (seenIds.add(info.id)) buffer.add(info);
    }
    _incomingExtensionTimers[peerFingerprint]?.cancel();
    _incomingExtensionTimers[peerFingerprint] = Timer(
      const Duration(milliseconds: 250),
      () => unawaited(_flushIncomingSharedExtensions(peerFingerprint)),
    );
  }

  Future<void> _flushIncomingSharedExtensions(String peerFingerprint) async {
    _incomingExtensionTimers.remove(peerFingerprint);
    final batch = _incomingExtensionBuffers.remove(peerFingerprint);
    if (batch == null || batch.isEmpty) return;
    if (!has<ExtensionService>()) return;
    final paired = pairingStore.byFingerprint(peerFingerprint);
    if (paired == null) return;
    final toInstall = await _resolveSharedExtensionsToInstall(
      batch,
      deviceId: paired.deviceId,
    );
    if (toInstall.isEmpty) return;
    final peerName = pairingStore.byId(paired.deviceId)?.name ?? paired.name;
    if (has<TaskManager>()) {
      locate<TaskManager>().root
          .createOrGetCategory('sync_extensions', 'Extension Sync')
          .enqueue(
            SharedExtensionsInstallTask(
              peerName: peerName,
              extensions: toInstall,
              install: (info) => installExtensionFromLocation(info.url),
            ),
          );
    } else {
      await _installExtensionList(toInstall, peerName: peerName);
    }
  }

  /// Extension ids the user declined to install from each peer during this run,
  /// so repeated syncs do not ask again.
  final Map<String, Set<String>> _declinedSharedExtensions = {};

  /// Filters [candidates] to installable, uninstalled extensions and either
  /// approves them immediately (when the peer is trusted) or presents one
  /// batched approval prompt. Never overwrites an installed extension.
  Future<List<ExtensionSyncInfo>> _resolveSharedExtensionsToInstall(
    List<ExtensionSyncInfo> candidates, {
    required String deviceId,
    SyncTask? task,
  }) async {
    if (!has<ExtensionService>()) return const [];
    return _extensionPromptLock.run(() async {
      final paired = pairingStore.byId(deviceId);
      if (paired == null) return const [];
      final removed = await _removedExtensionIds();
      final installedIds = {
        for (final ext in locate<ExtensionService>().getExtensions()) ext.id,
      };
      final declined = _declinedSharedExtensions[deviceId] ?? const <String>{};
      final seen = <String>{};
      final pending = <ExtensionSyncInfo>[];
      for (final info in candidates) {
        if (!info.hasRemoteLocation) continue;
        if (!seen.add(info.id)) continue;
        if (removed.contains(info.id) || installedIds.contains(info.id)) {
          continue;
        }
        if (!paired.trustExtensions && declined.contains(info.id)) continue;
        pending.add(info);
      }
      if (pending.isEmpty) return const [];
      if (paired.trustExtensions) return pending;

      task?.progress = null;
      task?.status = 'Waiting for extension approval…';
      final decision = await confirmSharedExtensionsInstall(
        peerName: paired.name,
        extensions: pending,
      );
      if (decision.trustPeer) {
        await pairingStore.setTrustExtensions(deviceId, true);
      }
      final acceptedIds = {for (final e in decision.accepted) e.id};
      final skipped = [
        for (final info in pending)
          if (!acceptedIds.contains(info.id)) info.id,
      ];
      if (skipped.isNotEmpty) {
        _declinedSharedExtensions
            .putIfAbsent(deviceId, () => {})
            .addAll(skipped);
      }
      return [
        for (final info in pending)
          if (acceptedIds.contains(info.id)) info,
      ];
    });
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
      if (has<TaskManager>()) {
        try {
          enqueueSync(peer.deviceId, automatic: true);
        } catch (e, st) {
          logger.w(
            'LAN sync: could not enqueue automatic sync with ${peer.device.name}',
            error: e,
            stackTrace: st,
          );
        }
      } else {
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

  void _clearIncomingExtensionBuffers() {
    for (final timer in _incomingExtensionTimers.values) {
      timer.cancel();
    }
    _incomingExtensionTimers.clear();
    _incomingExtensionBuffers.clear();
  }

  @override
  void dispose() {
    pairingStore.removeListener(_onPairingChanged);
    liveSync.stop();
    _autoSyncDebouncer?.dispose();
    _clearIncomingExtensionBuffers();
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

  /// Set by the UI layer (see [registerPairingDialog]) to ask the user which
  /// shared extensions from a paired device to install (and whether to trust
  /// the device for future extension syncs). Until registered, shared
  /// extensions are skipped.
  static Future<ExtensionInstallDecision> Function({
    required String peerName,
    required List<ExtensionSyncInfo> extensions,
  })
  confirmSharedExtensionsInstall = _defaultConfirmSharedExtensionsInstall;

  static Future<ExtensionInstallDecision>
  _defaultConfirmSharedExtensionsInstall({
    required String peerName,
    required List<ExtensionSyncInfo> extensions,
  }) async => ExtensionInstallDecision.skipAll;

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
