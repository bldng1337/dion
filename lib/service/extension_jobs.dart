import 'package:dionysos/data/settings/extension_setting.dart';
import 'package:dionysos/data/settings/settings.dart';
import 'package:dionysos/service/extension.dart';
import 'package:dionysos/service/periodic_service.dart';
import 'package:dionysos/utils/service.dart';
import 'package:flutter/foundation.dart';
import 'package:rdion_runtime/rdion_runtime.dart' as rust;

typedef ExtensionJobSetting =
    Setting<dynamic, ExtensionSettingMetaData<dynamic>>;

class ExtensionJob extends PeriodicJob {
  final String extensionId;
  final String trigger;
  rust.CancelToken? _token;

  ExtensionJob(this.extensionId, this.trigger);

  static String taskNameFor(String extensionId, String trigger) =>
      'ext:$extensionId:$trigger';

  Map<String, Object> get inputData => {
    'extension': extensionId,
    'trigger': trigger,
  };

  static ExtensionJob? fromInputData(Map<String, dynamic>? data) {
    final extension = data?['extension'];
    final trigger = data?['trigger'];
    if (extension is! String || trigger is! String) return null;
    return ExtensionJob(extension, trigger);
  }

  static Iterable<(String trigger, ExtensionJobSetting setting)> declaredBy(
    Extension extension,
  ) sync* {
    for (final setting
        in extension.settings[rust.SettingKind.extension_] ?? const []) {
      if (setting.metadata.ui case final rust.SettingsUI_Job job) {
        yield (job.trigger, setting);
      }
    }
  }

  @override
  String get taskName => taskNameFor(extensionId, trigger);

  Extension? get extension =>
      locate<ExtensionService>().tryGetExtension(extensionId);

  ExtensionJobSetting? get setting {
    final extension = this.extension;
    if (extension == null) return null;
    for (final (declared, setting) in declaredBy(extension)) {
      if (declared == trigger) return setting;
    }
    return null;
  }

  String get label => setting?.metadata.label ?? trigger;

  String? get description => switch (setting?.metadata.ui) {
    final rust.SettingsUI_Job job => job.description,
    _ => null,
  };

  @override
  String get displayName {
    final extension = this.extension;
    return extension == null ? label : '${extension.name}: $label';
  }

  double get intervalHours => switch (setting?.value) {
    final num hours when hours > 0 => hours.toDouble(),
    _ => 0,
  };

  set intervalHours(double hours) => setting?.value = hours;

  @override
  Duration get interval => Duration(minutes: (intervalHours * 60).round());

  @override
  bool get enabled =>
      (extension?.isenabled ?? false) && interval > Duration.zero;

  @override
  Listenable get schedule =>
      Listenable.merge([locate<ExtensionService>(), ?extension, ?setting]);

  @override
  Future<void> run(PeriodicJobContext ctx) async {
    final extension = this.extension;
    if (extension == null) {
      throw StateError('Extension $extensionId is not installed');
    }
    if (!extension.isenabled) {
      throw StateError('${extension.name} is disabled');
    }
    final token = _token = rust.CancelToken();
    void report(String status, double? progress) =>
        ctx.update(status, progress: progress);
    extension.jobProgress[trigger] = report;
    try {
      await extension.event(
        event: rust.EventData.invoke(handler: trigger, payload: ''),
        token: token,
      );
    } finally {
      if (extension.jobProgress[trigger] == report) {
        extension.jobProgress.remove(trigger);
      }
      _token = null;
    }
  }

  Future<void> cancel() async => _token?.cancel();
}
