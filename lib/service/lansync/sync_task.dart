import 'package:dionysos/service/lansync/protocol.dart';
import 'package:dionysos/service/task.dart';
import 'package:dionysos/utils/log.dart';

class SyncCancelToken {
  bool _cancelled = false;
  final List<void Function()> _listeners = [];

  bool get isCancelled => _cancelled;

  void onCancel(void Function() listener) {
    if (_cancelled) {
      listener();
      return;
    }
    _listeners.add(listener);
  }

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    final listeners = _listeners.toList();
    _listeners.clear();
    for (final listener in listeners) {
      try {
        listener();
      } catch (e, stack) {
        logger.w(
          'LAN sync: cancel listener failed',
          error: e,
          stackTrace: stack,
        );
      }
    }
  }
}

class SyncCancelledException implements Exception {
  const SyncCancelledException();

  @override
  String toString() => 'Sync cancelled';
}

class SyncTask extends Task {
  final String deviceId;
  final String peerName;
  final bool automatic;
  final Future<void> Function(SyncTask task, SyncCancelToken cancelToken)
  runner;

  SyncCancelToken _cancelToken = SyncCancelToken();

  SyncTask({
    required this.deviceId,
    required this.peerName,
    required this.runner,
    this.automatic = false,
  }) : super('Syncing with $peerName');

  @override
  Future<void> onRun() async {
    _cancelToken = SyncCancelToken();
    try {
      await runner(this, _cancelToken);
    } on SyncCancelledException {
      rethrow;
    } catch (e, stack) {
      if (_cancelToken.isCancelled) rethrow;
      // Routine automatic sync failures should not leave a persistent red failure badge across the whole app.
      if (automatic) {
        logger.w(
          'LAN sync: automatic sync with $peerName failed',
          error: e,
          stackTrace: stack,
        );
        return;
      }
      rethrow;
    }
  }

  @override
  Future<void> onCancel() async {
    _cancelToken.cancel();
  }
}

class SharedExtensionsInstallTask extends Task {
  final String peerName;
  final List<ExtensionSyncInfo> extensions;
  final Future<void> Function(ExtensionSyncInfo info) install;

  bool _cancelled = false;

  SharedExtensionsInstallTask({
    required this.peerName,
    required this.extensions,
    required this.install,
  }) : super(
         extensions.length == 1
             ? 'Installing ${extensions.first.name.isEmpty ? extensions.first.id : extensions.first.name}'
             : 'Installing ${extensions.length} extensions from $peerName',
       );

  @override
  Future<void> onRun() async {
    _cancelled = false;
    final total = extensions.length;
    for (var i = 0; i < total; i++) {
      if (_cancelled) throw const SyncCancelledException();
      final info = extensions[i];
      final label = info.name.isEmpty ? info.id : info.name;
      status = total == 1
          ? 'Installing $label…'
          : 'Installing $label (${i + 1}/$total)';
      progress = i / total;
      try {
        await install(info);
      } catch (e, stack) {
        logger.w(
          'LAN sync: installing extension ${info.id} from $peerName failed',
          error: e,
          stackTrace: stack,
        );
      }
    }
    progress = 1;
  }

  @override
  Future<void> onCancel() async {
    _cancelled = true;
  }
}
