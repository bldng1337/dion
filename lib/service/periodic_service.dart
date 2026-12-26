// This service is wired up from widget build methods and their closures
// (loading.dart's init task list and the periodic jobs settings view), which
// `unreachable_from_main` does not traverse, so it reports every member here
// as unreachable even though all of them are used.
// ignore_for_file: unreachable_from_main
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dionysos/data/settings/appsettings.dart';
import 'package:dionysos/data/settings/settings.dart';
import 'package:dionysos/service/auto_refresh.dart';
import 'package:dionysos/service/backup.dart';
import 'package:dionysos/service/database.dart';
import 'package:dionysos/service/directoryprovider.dart';
import 'package:dionysos/service/extension.dart';
import 'package:dionysos/service/extension_catalog.dart';
import 'package:dionysos/service/extension_jobs.dart';
import 'package:dionysos/service/extension_updates.dart';
import 'package:dionysos/service/notification.dart';
import 'package:dionysos/service/preference.dart';
import 'package:dionysos/utils/background_policy.dart';
import 'package:dionysos/utils/log.dart';
import 'package:dionysos/utils/service.dart';
import 'package:dionysos/utils/string.dart';
import 'package:flutter/foundation.dart';
import 'package:workmanager/workmanager.dart';

String lastRunKey(String taskName) => '$taskName.lastrun';
String lastErrorKey(String taskName) => '$taskName.lasterror';
String lastStatusKey(String taskName) => '$taskName.laststatus';

class JobProgress {
  final String status;

  final double? progress;

  const JobProgress(this.status, [this.progress]);
}

class PeriodicJobContext {
  static const _minInterval = Duration(milliseconds: 500);

  final int _notificationId;
  final String displayName;

  /// Whether the user started this run explicitly rather than a scheduler.
  final bool manual;
  final void Function(JobProgress progress)? onProgress;
  DateTime _lastSent = DateTime.fromMillisecondsSinceEpoch(0);
  String? _lastStatus;

  PeriodicJobContext({
    required String taskName,
    String? displayName,
    this.manual = false,
    this.onProgress,
  }) : _notificationId = taskName.hashCode,
       displayName = displayName ?? taskName.humanized;

  String? get lastStatus => _lastStatus;

  bool get _notifies => !manual || Platform.isAndroid;

  void update(String status, {double? progress}) {
    _lastStatus = status;
    onProgress?.call(JobProgress(status, progress));
    if (!_notifies) return;
    final now = DateTime.now();
    if (now.difference(_lastSent) < _minInterval) return;
    _lastSent = now;
    unawaited(_show(status, progress));
  }

  Future<void> _show(String status, double? progress) async {
    try {
      await locate<NotificationService>().showProgressNotification(
        id: _notificationId,
        channelId: jobChannelId,
        channelName: jobChannelName,
        channelDescription: jobChannelDescription,
        title: displayName,
        body: status,
        progress: progress,
      );
    } catch (e, stack) {
      logger.w('Job progress notification failed', error: e, stackTrace: stack);
    }
  }

  Future<void> close() async {
    if (!_notifies || !has<NotificationService>()) return;
    try {
      await locate<NotificationService>().cancelNotification(_notificationId);
    } catch (e, stack) {
      logger.w(
        'Cancelling job progress notification failed',
        error: e,
        stackTrace: stack,
      );
    }
  }
}

/// Outcome of the last failed run of a [PeriodicJob], persisted so failures
/// from the background isolate surface in the running app.
class JobError {
  final DateTime time;
  final String message;

  const JobError({required this.time, required this.message});

  factory JobError.fromJson(Map<String, dynamic> json) => JobError(
    time: DateTime.parse(json['time'] as String),
    message: json['message'] as String? ?? '',
  );

  Map<String, dynamic> toJson() => {
    'time': time.toIso8601String(),
    'message': message,
  };
}

abstract class PeriodicJob {
  String get taskName;

  String get displayName => taskName.humanized;

  bool get enabled;
  Duration get interval;

  /// Notifies when [enabled] or [interval] may have changed.
  Listenable get schedule;

  bool get requiresNetwork => true;

  Future<bool> isDue(DateTime? lastAttempt) async =>
      lastAttempt == null || DateTime.now().difference(lastAttempt) >= interval;

  final ValueNotifier<JobProgress?> progress = ValueNotifier(null);

  bool get running => progress.value != null;

  Future<void> run(PeriodicJobContext ctx);

  Future<bool> runAndRecord({bool manual = false}) async {
    if (running) {
      logger.i('PeriodicJob $taskName is already running');
      return false;
    }
    progress.value = const JobProgress('Starting');
    final ctx = PeriodicJobContext(
      taskName: taskName,
      displayName: displayName,
      manual: manual,
      onProgress: (p) => progress.value = p,
    );
    try {
      await run(ctx);
      final preferences = locate<PreferenceService>();
      await preferences.setString(
        lastRunKey(taskName),
        DateTime.now().toIso8601String(),
      );
      await preferences.remove(lastErrorKey(taskName));
      final status = ctx.lastStatus;
      if (status == null) {
        await preferences.remove(lastStatusKey(taskName));
      } else {
        await preferences.setString(lastStatusKey(taskName), status);
      }
      return true;
    } catch (e, stack) {
      logger.e('PeriodicJob $taskName failed', error: e, stackTrace: stack);
      await locate<PreferenceService>().setString(
        lastErrorKey(taskName),
        jsonEncode(
          JobError(time: DateTime.now(), message: e.toString()).toJson(),
        ),
      );
      return false;
    } finally {
      progress.value = null;
      await ctx.close();
    }
  }
}

abstract class SettingsPeriodicJob extends PeriodicJob {
  Setting<bool, dynamic> get enabledSetting;
  Setting<int, dynamic> get intervalSetting;

  @override
  bool get enabled => enabledSetting.value;

  @override
  Duration get interval => Duration(hours: intervalSetting.value);

  @override
  Listenable get schedule =>
      Listenable.merge([enabledSetting, intervalSetting]);
}

final Map<String, PeriodicJob> _jobs = {
  AutoRefreshJob().taskName: AutoRefreshJob(),
  ExtensionUpdateJob().taskName: ExtensionUpdateJob(),
  AutoBackupJob().taskName: AutoBackupJob(),
};

class PeriodicService with ChangeNotifier {
  static const _desktopStartDelay = Duration(minutes: 1);
  static const _desktopCheckInterval = Duration(minutes: 15);

  final Map<String, ExtensionJob> _extensionJobs = {};
  final Map<String, (Listenable, VoidCallback)> _extensionJobListeners = {};

  /// Last schedule handed to WorkManager per extension job, so the frequent
  /// ExtensionService notifications re-register only what changed.
  final Map<String, (bool, Duration)> _scheduled = {};
  bool _checkingDue = false;

  static Future<void> ensureInitialized() async {
    final service = PeriodicService();
    await service.init();
    register<PeriodicService>(service);
    logger.i('Initialised PeriodicService!');
  }

  Future<void> init() async {
    await locateAsync<PreferenceService>();
    for (final job in _jobs.values) {
      job.schedule.addListener(_onSettingsChanged);
      _reschedule(job);
    }
    // Constraints are baked into the WorkManager registration, so changing
    // one must re-register the affected jobs.
    settings.background.unmeteredOnly.addListener(_onSettingsChanged);
    settings.background.chargingOnly.addListener(_onSettingsChanged);
    settings.background.batteryNotLow.addListener(_onSettingsChanged);
    unawaited(_watchExtensions());
    // WorkManager does not run on Windows instead jobs run while the app is open instead.
    if (Platform.isWindows) {
      Timer(_desktopStartDelay, _runDueJobs);
      Timer.periodic(_desktopCheckInterval, (_) => _runDueJobs());
    }
  }

  Future<void> _watchExtensions() async {
    final extensions = await locateAsync<ExtensionService>();
    extensions.addListener(_syncExtensionJobs);
    _syncExtensionJobs();
  }

  void _syncExtensionJobs() {
    final found = <String, ExtensionJob>{};
    for (final extension in locate<ExtensionService>().getExtensions()) {
      for (final (trigger, _) in ExtensionJob.declaredBy(extension)) {
        final name = ExtensionJob.taskNameFor(extension.id, trigger);
        found[name] =
            _extensionJobs[name] ?? ExtensionJob(extension.id, trigger);
      }
    }
    final changed =
        found.length != _extensionJobs.length ||
        found.keys.any((name) => !_extensionJobs.containsKey(name));
    for (final MapEntry(key: name, value: job) in _extensionJobs.entries) {
      if (found.containsKey(name)) continue;
      _unwatch(name);
      _scheduled.remove(name);
      unawaited(_cancel(job));
    }
    _extensionJobs
      ..clear()
      ..addAll(found);
    for (final MapEntry(key: name, value: job) in found.entries) {
      _unwatch(name);
      final ownSchedule = Listenable.merge([?job.extension, ?job.setting]);
      void listener() => _rescheduleIfChanged(job);
      ownSchedule.addListener(listener);
      _extensionJobListeners[name] = (ownSchedule, listener);
      _rescheduleIfChanged(job);
    }
    if (changed) notifyListeners();
  }

  void _unwatch(String name) {
    if (_extensionJobListeners.remove(name) case (
      final schedule,
      final listener,
    )) {
      schedule.removeListener(listener);
    }
  }

  void _rescheduleIfChanged(ExtensionJob job) {
    final schedule = (job.enabled, job.interval);
    if (_scheduled[job.taskName] == schedule) return;
    _scheduled[job.taskName] = schedule;
    _reschedule(job);
  }

  Future<void> _runDueJobs() async {
    if (_checkingDue) return;
    _checkingDue = true;
    try {
      final due = <PeriodicJob>[];
      for (final job in jobs.values) {
        if (!job.enabled || job.running) continue;
        if (await job.isDue(_lastAttempt(job))) due.add(job);
      }
      if (due.isEmpty) return;
      final policy = await BackgroundPolicy.evaluate();
      for (final job in due) {
        if (!policy.allows(requiresNetwork: job.requiresNetwork)) continue;
        await job.runAndRecord();
      }
    } catch (e, stack) {
      logger.e('Running due jobs failed', error: e, stackTrace: stack);
    } finally {
      _checkingDue = false;
    }
  }

  DateTime? _lastAttempt(PeriodicJob job) => [
    lastRun(job),
    lastError(job)?.time,
  ].nonNulls.fold(null, (a, b) => a == null || b.isAfter(a) ? b : a);

  void _onSettingsChanged() {
    for (final job in _jobs.values) {
      _reschedule(job);
    }
    _scheduled.clear();
    _extensionJobs.values.forEach(_rescheduleIfChanged);
  }

  Future<void> _cancel(PeriodicJob job) async {
    if (Platform.isWindows) return;
    try {
      await Workmanager().cancelByUniqueName(job.taskName);
      logger.i('Cancelled periodic task ${job.taskName}');
    } catch (e, stack) {
      logger.e(
        'Failed to cancel periodic task ${job.taskName}',
        error: e,
        stackTrace: stack,
      );
    }
  }

  Future<void> _reschedule(PeriodicJob job) async {
    if (Platform.isWindows) return;
    try {
      if (!job.enabled) {
        await _cancel(job);
        return;
      }
      final interval = job.interval;
      await Workmanager().registerPeriodicTask(
        job.taskName,
        job.taskName,
        frequency: interval,
        constraints: _constraints(job),
        inputData: job is ExtensionJob ? job.inputData : null,
        existingWorkPolicy: ExistingPeriodicWorkPolicy.update,
      );
      logger.i(
        'Scheduled periodic task ${job.taskName} every ${interval.inMinutes} minutes',
      );
    } catch (e, stack) {
      logger.e(
        'Failed to reschedule periodic task ${job.taskName}',
        error: e,
        stackTrace: stack,
      );
    }
  }

  // Unlike BackgroundPolicy, WorkManager sees the OS metered flag natively
  // (including user-marked metered Wi-Fi), so this is the authority for
  // deferred Android jobs.
  Constraints _constraints(PeriodicJob job) => Constraints(
    networkType: !job.requiresNetwork
        ? NetworkType.notRequired
        : settings.background.unmeteredOnly.value
        ? NetworkType.unmetered
        : NetworkType.connected,
    requiresCharging: settings.background.chargingOnly.value,
    requiresBatteryNotLow: settings.background.batteryNotLow.value,
  );

  Map<String, PeriodicJob> get jobs =>
      Map.unmodifiable({..._jobs, ..._extensionJobs});

  ExtensionJob extensionJob(String extensionId, String trigger) =>
      _extensionJobs[ExtensionJob.taskNameFor(extensionId, trigger)] ??=
          ExtensionJob(extensionId, trigger);

  String? lastStatus(PeriodicJob job) =>
      locate<PreferenceService>().getString(lastStatusKey(job.taskName));

  DateTime? lastRun(PeriodicJob job) {
    final raw = locate<PreferenceService>().getString(lastRunKey(job.taskName));
    if (raw == null) return null;
    return DateTime.tryParse(raw);
  }

  JobError? lastError(PeriodicJob job) {
    final raw = locate<PreferenceService>().getString(
      lastErrorKey(job.taskName),
    );
    if (raw == null) return null;
    try {
      return JobError.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }
}

Future<bool> seedBackgroundDependencies() async {
  try {
    await PreferenceService.ensureInitialized();
    await DirectoryProvider.ensureInitialized(clearTemp: false);
    await Database.ensureInitialized();
    await ExtensionService.ensureInitialized();
    await NotificationService.ensureInitialized();
    await ExtensionCatalogService.ensureInitialized();
    return true;
  } catch (e, stack) {
    logger.w(
      'Background dependency seeding failed; dismissing this run',
      error: e,
      stackTrace: stack,
    );
    return false;
  }
}

@pragma('vm:entry-point')
void backgroundTaskDispatcher() {
  // Tag everything logged from here on as background-origin so the log view
  // can distinguish periodic job output from main-isolate logs.
  LogStore.instance.source = kLogSourceBackground;
  Workmanager().executeTask((task, inputData) async {
    logger.i('Background task dispatched: $task');

    if (!await seedBackgroundDependencies()) {
      return true;
    }

    final job = _jobs[task] ?? ExtensionJob.fromInputData(inputData);
    if (job == null) {
      logger.w('No PeriodicJob registered for task $task');
      return false;
    }
    if (job is ExtensionJob && job.setting == null) {
      logger.w('Extension job $task no longer exists');
      return true;
    }
    // runAndRecord runs the job and persists the last successful run time;
    // returns false (so Workmanager retries) if the job threw.
    final ok = await job.runAndRecord();
    logger.i('Background task $task ${ok ? 'complete' : 'failed'}');
    return ok;
  });
}
