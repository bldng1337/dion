import 'package:awesome_extensions/awesome_extensions.dart' hide NavigatorExt;
import 'package:dionysos/data/settings/appsettings.dart';
import 'package:dionysos/service/lansync/discovery.dart';
import 'package:dionysos/service/lansync/lansync_service.dart';
import 'package:dionysos/service/lansync/pairing_store.dart';
import 'package:dionysos/service/lansync/sync_task.dart';
import 'package:dionysos/service/task.dart';
import 'package:dionysos/utils/design_tokens.dart';
import 'package:dionysos/utils/log.dart';
import 'package:dionysos/utils/safe_set_state.dart';
import 'package:dionysos/utils/service.dart';
import 'package:dionysos/utils/time.dart';
import 'package:dionysos/widgets/buttons/iconbutton.dart';
import 'package:dionysos/widgets/buttons/textbutton.dart';
import 'package:dionysos/widgets/buttons/togglebutton.dart';
import 'package:dionysos/widgets/container/listtile.dart';
import 'package:dionysos/widgets/dialog.dart';
import 'package:dionysos/widgets/dion_textbox.dart';
import 'package:dionysos/widgets/errordisplay.dart';
import 'package:dionysos/widgets/progress.dart';
import 'package:dionysos/widgets/scaffold.dart';
import 'package:dionysos/widgets/settings/setting_title.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

class DevicesSettings extends StatelessWidget {
  const DevicesSettings({super.key});

  @override
  Widget build(BuildContext context) {
    if (has<LanSyncService>()) return const _Devices();
    return NavScaff(
      title: const Text('Devices'),
      child: ErrorDisplay(
        e: LanSyncService.initError ?? 'LAN sync is not running',
        message: 'LAN sync failed to start',
        logError: false,
      ),
    );
  }
}

class _Devices extends StatefulWidget {
  const _Devices();

  @override
  State<_Devices> createState() => _DevicesSettingsState();
}

class _DevicesSettingsState extends State<_Devices> {
  late final LanSyncService _service;
  TaskManager? _taskManager;
  // In-flight pairing attempts, keyed by deviceId.
  final Set<String> _pairing = {};
  final Set<String> _unpairing = {};

  @override
  void initState() {
    super.initState();
    _service = locate<LanSyncService>();
    if (has<TaskManager>()) {
      _taskManager = locate<TaskManager>();
    }
  }

  Future<void> _renameThisDevice() async {
    final controller = TextEditingController(text: _service.identity.name);
    final updated = await showDialog<String>(
      context: context,
      builder: (context) => DionAlertDialog(
        title: const Text('Device Name'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: DionTextbox(
            controller: controller,
            autofocus: true,
            maxLines: 1,
            hintText: 'Enter device name',
            onSubmitted: (value) => Navigator.of(context).pop(value),
          ),
        ),
        actions: [
          DionTextbutton(
            type: ButtonType.ghost,
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          DionTextbutton(
            onPressed: () => Navigator.of(context).pop(controller.text),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (updated == null) return;
    settings.sync.lan.deviceName.value = updated.trim();
  }

  Future<void> _pair(DiscoveredPeer peer) async {
    if (_pairing.contains(peer.deviceId)) return;
    setState(() => _pairing.add(peer.deviceId));
    try {
      final ok = await _service.pairWith(peer);
      if (mounted) {
        _showSnack(
          ok ? 'Paired with ${peer.name}' : 'Pairing declined or failed',
        );
      }
    } catch (e) {
      if (mounted) _showSnack('Pairing failed: $e');
    } finally {
      safeSetState(() => _pairing.remove(peer.deviceId));
    }
  }

  void _startSync(PairedDevice device) {
    try {
      if (_taskManager != null) {
        _service.enqueueSync(device.deviceId);
        _showSnack(
          'Syncing with ${device.name} in background',
          action: SnackBarAction(
            label: 'Tasks',
            onPressed: () {
              if (mounted) context.push('/settings/tasks');
            },
          ),
        );
      } else {
        _service
            .syncNow(device.deviceId)
            .then(
              (_) {
                if (mounted) _showSnack('Synced with ${device.name}');
              },
              onError: (Object e, StackTrace st) {
                logger.e(
                  'Sync failed for ${device.deviceId}',
                  error: e,
                  stackTrace: st,
                );
                if (mounted) _showSnack('Sync failed: $e');
              },
            );
      }
    } catch (e, stackTrace) {
      logger.e(
        'Sync failed for ${device.deviceId}',
        error: e,
        stackTrace: stackTrace,
      );
      if (mounted) _showSnack('Sync failed: $e');
    }
  }

  Future<void> _unpair(PairedDevice device) async {
    if (_unpairing.contains(device.deviceId)) return;
    final online = _service.isOnline(device.deviceId);
    final confirmed = await showConfirmDialog(
      context,
      title: 'Unpair Device',
      message: online
          ? 'Unpair "${device.name}"? Both devices will be unpaired.'
          : 'Remove "${device.name}" from paired devices? It is currently '
                'offline, so you may also need to unpair on the other device.',
      confirmLabel: 'Unpair',
      destructive: true,
    );
    if (!confirmed) return;
    safeSetState(() => _unpairing.add(device.deviceId));
    try {
      await _service.unpair(device.deviceId);
      if (mounted) _showSnack('Unpaired ${device.name}');
    } catch (e, stackTrace) {
      logger.e(
        'Unpair failed for ${device.deviceId}',
        error: e,
        stackTrace: stackTrace,
      );
      if (mounted) _showSnack('Unpair failed: $e');
    } finally {
      safeSetState(() => _unpairing.remove(device.deviceId));
    }
  }

  void _showSnack(String message, {SnackBarAction? action}) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(SnackBar(content: Text(message), action: action));
  }

  bool _hasActiveSyncTasks() {
    final manager = _taskManager;
    if (manager == null) return false;
    return manager.root
        .traverseBreathFirst()
        .expand((cat) => cat.tasks)
        .any(
          (t) =>
              !t.finished &&
              (t is SyncTask || t is SharedExtensionsInstallTask),
        );
  }

  @override
  Widget build(BuildContext context) {
    final listenables = <Listenable>[
      _service,
      _service.pairingStore,
      _service.peers,
      if (_taskManager != null) _taskManager!,
    ];

    return ListenableBuilder(
      listenable: Listenable.merge(listenables),
      builder: (context, _) {
        final hasSyncTasks = _hasActiveSyncTasks();
        return NavScaff(
          title: const Text('Devices'),
          actions: [
            if (hasSyncTasks)
              DionIconbutton(
                icon: const Icon(Icons.playlist_play_rounded),
                tooltip: 'View active sync tasks',
                onPressed: () => context.push('/settings/tasks'),
              ),
          ],
          child: !_service.isRunning
              ? ListView(
                  children: const [
                    SettingTitle(
                      title: 'LAN Sync Is Off',
                      subtitle:
                          'Choose LAN Sync as the sync mode under '
                          'Synchronisation to pair and sync with devices on '
                          'your network',
                    ),
                  ],
                )
              : SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _identitySection(context),
                      _pairedSection(context),
                      _discoveredSection(context),
                      const SizedBox(height: DionSpacing.xxxl),
                    ],
                  ),
                ),
        );
      },
    );
  }

  Widget _identitySection(BuildContext context) {
    return SettingTitle(
      title: 'This Device',
      subtitle: 'Visible to other devices on your local network',
      children: [
        _materialTile(
          DionListTile(
            leading: const Icon(Icons.smartphone, size: 40),
            title: Text(_service.identity.name, style: context.titleMedium),
            subtitle: Text(
              _service.identity.deviceId,
              style: context.bodySmall?.copyWith(
                fontFamily: 'monospace',
                color: context.theme.disabledColor,
              ),
            ),
            trailing: DionIconbutton(
              icon: const Icon(Icons.edit_outlined),
              tooltip: 'Rename device',
              onPressed: _renameThisDevice,
            ),
          ),
        ),
      ],
    );
  }

  Widget _discoveredSection(BuildContext context) {
    final peers = _service.peers.value.where((p) {
      if (p.deviceId == _service.identity.deviceId) return false;
      final paired = _service.pairingStore.byId(p.deviceId);
      if (paired != null && paired.fingerprint == p.fingerprint) return false;
      return true;
    }).toList();

    return SettingTitle(
      title: 'Discovered Devices',
      subtitle: peers.isEmpty
          ? 'No unpaired devices found on the network or tailnet'
          : null,
      children: peers.isEmpty
          ? null
          : [
              for (final peer in peers)
                _materialTile(
                  DionListTile(
                    leading: const Icon(Icons.devices, size: 40),
                    title: Text(peer.name, style: context.titleMedium),
                    subtitle: Text(
                      [
                        peer.address.address,
                        if (peer.transport == PeerTransport.tailnet)
                          'Tailscale',
                        'v${peer.protocolVersion}',
                      ].join(' • '),
                      style: context.bodySmall,
                    ),
                    trailing: _pairing.contains(peer.deviceId)
                        ? const DionProgressBar(size: 18)
                        : DionIconbutton(
                            icon: const Icon(Icons.link),
                            tooltip: 'Pair',
                            onPressed: () => _pair(peer),
                          ),
                  ),
                ),
            ],
    );
  }

  Widget _pairedSection(BuildContext context) {
    final devices = _service.pairingStore.devices;
    return SettingTitle(
      title: 'Paired Devices',
      subtitle: devices.isEmpty ? 'No paired devices yet' : null,
      children: devices.isEmpty
          ? null
          : [for (final device in devices) _pairedCard(context, device)],
    );
  }

  Widget _pairedCard(BuildContext context, PairedDevice device) {
    final via = _service.onlineVia(device.deviceId);
    final online = via != null;
    final syncTask = _service.syncTaskFor(device.deviceId);
    final isSyncActive =
        syncTask != null &&
        (syncTask.running || syncTask.taskstatus == TaskStatus.idle);
    final isSyncFailed = syncTask != null && syncTask.error != null;
    final isUnpairing = _unpairing.contains(device.deviceId);

    final statusLine = switch (via) {
      PeerTransport.lan => 'Online',
      PeerTransport.tailnet => 'Online via Tailscale',
      null => 'Offline',
    };

    final subtitleText = isSyncActive
        ? _syncStatusLine(syncTask)
        : isSyncFailed
        ? 'Sync failed: ${syncTask.error}'
        : [
            statusLine,
            if (device.lastSyncedAt != null)
              'Synced ${device.lastSyncedAt!.formatrelative()}',
          ].join(' • ');

    final subtitleColor = isSyncFailed
        ? DionColors.error
        : isSyncActive
        ? (context.isDarkMode ? DionColors.primary : DionColors.primaryDark)
        : null;

    return Material(
      color: Colors.transparent,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DionListTile(
            leading: _pairedLeading(context, online, isSyncActive, syncTask),
            title: Text(device.name, style: context.titleMedium),
            subtitle: Text(
              subtitleText,
              style: context.bodySmall?.copyWith(color: subtitleColor),
              maxLines: isSyncFailed ? 2 : 1,
              overflow: TextOverflow.ellipsis,
            ),
            onTap: isSyncActive || isSyncFailed
                ? () => context.push('/settings/tasks')
                : null,
            trailing: isUnpairing
                ? const Padding(
                    padding: EdgeInsets.all(DionSpacing.sm),
                    child: DionProgressBar(size: 18),
                  )
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (isSyncActive)
                        DionIconbutton(
                          icon: const Icon(Icons.close),
                          tooltip: 'Cancel sync',
                          onPressed: syncTask.running
                              ? syncTask.cancel
                              : syncTask.dismiss,
                        )
                      else if (isSyncFailed) ...[
                        DionIconbutton(
                          icon: const Icon(Icons.refresh),
                          tooltip: 'Retry sync',
                          onPressed: online ? syncTask.retry : null,
                        ),
                        DionIconbutton(
                          icon: const Icon(Icons.close),
                          tooltip: 'Dismiss error',
                          onPressed: syncTask.dismiss,
                        ),
                      ] else
                        DionIconbutton(
                          icon: const Icon(Icons.sync),
                          tooltip: online ? 'Sync now' : 'Device is offline',
                          onPressed: online ? () => _startSync(device) : null,
                        ),
                      DionIconbutton(
                        icon: const Icon(Icons.link_off),
                        tooltip: 'Unpair',
                        onPressed: () => _unpair(device),
                      ),
                    ],
                  ),
          ),
          if (isSyncActive)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                DionSpacing.lg,
                0,
                DionSpacing.lg,
                DionSpacing.sm,
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(DionRadius.xs),
                child: LinearProgressIndicator(
                  value: syncTask.progress,
                  minHeight: 3,
                ),
              ),
            ),
          InkWell(
            onTap: () => _service.setTrustExtensions(
              device.deviceId,
              !device.trustExtensions,
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                DionSpacing.lg,
                DionSpacing.xs,
                DionSpacing.md,
                DionSpacing.sm,
              ),
              child: Row(
                children: [
                  Icon(
                    device.trustExtensions
                        ? Icons.verified_user_outlined
                        : Icons.shield_outlined,
                    size: 18,
                    color: device.trustExtensions
                        ? DionColors.success
                        : context.textTertiary,
                  ),
                  const SizedBox(width: DionSpacing.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Trust for extensions',
                          style: DionTypography.labelLarge(context.textPrimary),
                        ),
                        Text(
                          'Auto-install shared extensions without asking',
                          style: DionTypography.bodySmall(context.textTertiary),
                        ),
                      ],
                    ),
                  ),
                  Togglebutton(
                    selected: device.trustExtensions,
                    tooltip: 'Trust for extensions',
                    onPressed: () => _service.setTrustExtensions(
                      device.deviceId,
                      !device.trustExtensions,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _pairedLeading(
    BuildContext context,
    bool online,
    bool isSyncActive,
    SyncTask? syncTask,
  ) {
    if (isSyncActive && syncTask != null) {
      final accent = context.isDarkMode
          ? DionColors.primary
          : DionColors.primaryDark;
      final progress = syncTask.progress;
      return SizedBox(
        width: 40,
        height: 40,
        child: Stack(
          alignment: Alignment.center,
          children: [
            SizedBox(
              width: 34,
              height: 34,
              child: CircularProgressIndicator(
                value: progress,
                strokeWidth: 2.5,
                strokeCap: StrokeCap.round,
                color: accent,
                backgroundColor: accent.withValues(alpha: 0.15),
              ),
            ),
            if (progress != null)
              Padding(
                padding: const EdgeInsets.all(DionSpacing.sm),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    '${(progress * 100).round()}%',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: context.textPrimary,
                    ),
                  ),
                ),
              )
            else
              Icon(Icons.sync, size: 16, color: accent),
          ],
        ),
      );
    }
    return Icon(
      Icons.check_circle,
      color: online ? DionColors.success : context.theme.disabledColor,
      size: 40,
    );
  }

  String _syncStatusLine(SyncTask task) {
    final progress = task.progress;
    final pct = progress == null ? '' : ' · ${(progress * 100).round()}%';
    return '${task.status}$pct';
  }

  Widget _materialTile(DionListTile tile) =>
      Material(color: Colors.transparent, child: tile);
}
