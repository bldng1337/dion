import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:dionysos/service/notification.dart';
import 'package:dionysos/utils/log.dart';
import 'package:dionysos/utils/service.dart';
import 'package:dionysos/utils/tree.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';

// Distinct from the episode ids (0 and title hashCodes) in the
// NotificationService so task progress never overwrites episode updates.
const _taskNotificationId = 900001;
const _foregroundServiceNotificationId = 900002;

enum TaskStatus { idle, running, error }

class TaskCategory extends TreeNode<TaskCategory> {
  final String name;
  final String id;
  final TaskCategory? parent;

  int? concurrency;

  int _runningTasks = 0;
  final List<TaskCategory> _children = [];
  final List<Task> _tasks = [];

  TaskCategory(this.name, this.id, this.parent, {this.concurrency = 1});

  @override
  Iterable<TaskCategory> get children =>
      Iterable.withIterator(() => _children.iterator);
  Iterable<Task> get tasks => Iterable.withIterator(() => _tasks.iterator);

  TaskCategory createOrGetCategory(
    String id,
    String name, {
    int? concurrency = 1,
  }) {
    final cat = getCategory(id);
    if (cat != null) return cat;
    final newcat = TaskCategory(name, id, this);
    newcat.concurrency = concurrency;
    _children.add(newcat);
    return newcat;
  }

  TaskCategory? getCategory(String id) =>
      children.where((e) => e.id == id).firstOrNull;

  void enqueue(Task task) {
    if (task.category != null) {
      throw StateError('Cannot enqueue an already enqueued task');
    }
    if (task.finished) {
      throw StateError('Cannot enqueue a finished task');
    }
    if (task.running) {
      throw StateError('Task is already running');
    }
    _tasks.add(task);
    task.category = this;
    final mngr = locate<TaskManager>();
    mngr._onEnqueue();
  }

  void _dequeue(Task task) {
    if (!_tasks.remove(task)) return; // already gone, nothing to prune
    var cat = this;
    while (cat.parent != null && cat.tasks.isEmpty && cat.children.isEmpty) {
      cat.parent!._children.remove(cat);
      cat = cat.parent!;
    }
    final mngr = locate<TaskManager>();
    mngr._onDequeue();
  }
}

abstract class Task extends ChangeNotifier {
  final String name;
  TaskCategory? category;
  DateTime created = DateTime.now();

  bool finished = false;
  bool running = false;
  bool _cancelRequested = false;
  Future<void>? _cancellation;
  Object? error;
  Future<void>? task;

  String _status = 'Pending';
  String get status => _status;
  set status(String value) {
    _status = value;
    notifyListeners();
    locate<TaskManager>().notifyListeners();
  }

  double? _progress;
  double? get progress => _progress;

  set progress(double? value) {
    _progress = value;
    notifyListeners();
    locate<TaskManager>().notifyListeners();
  }

  TaskStatus get taskstatus {
    if (error != null) {
      return TaskStatus.error;
    }
    if (running) {
      return TaskStatus.running;
    }
    return TaskStatus.idle;
  }

  Task(this.name);

  void clearError() {
    error = null;
  }

  /// Queues a failed task again. It starts when its queue has a free slot,
  /// like any other queued task, instead of running past the limit.
  void retry() {
    if (running || error == null) return;
    error = null;
    notifyListeners();
    final mngr = locate<TaskManager>();
    if (category == null) {
      run();
      return;
    }
    mngr
      ..update()
      ..notifyListeners();
  }

  void run() {
    if (running) return;
    _cancelRequested = false;
    _cancellation = null;
    status = 'Starting';
    finished = false;
    running = true;
    error = null;
    notifyListeners();
    task = onRun();
    task!
        .then((value) {
          finished = true;
          running = false;
          notifyListeners();
          category?._dequeue(this);
        })
        .catchError((e, stack) {
          running = false;
          if (_cancelRequested) {
            // The failure is just the cancellation surfacing through onRun.
            finished = true;
            logger.d('Task "$name" was cancelled');
            return null;
          }
          error = e;
          finished = false;
          onFailed(e);
          logger.e(e, stackTrace: stack is StackTrace ? stack : null);
          final mngr = locate<TaskManager>();
          mngr.update();
          mngr.notifyListeners();
          notifyListeners();
        });
  }

  Future<void> cancel() {
    if (_cancellation == null && running) _cancellation = _cancel();
    return _cancellation ?? Future.value();
  }

  Future<void> _cancel() async {
    _cancelRequested = true;
    final runFuture = task;
    try {
      await onCancel();
    } catch (e, stack) {
      logger.w('Cancelling task "$name" failed', error: e, stackTrace: stack);
    }
    // The concurrency slot stays taken until onRun has actually stopped releasing it earlier lets the next task overlap the cancelled one.
    try {
      await runFuture;
    } catch (_) {
      // Already reported by run().
    }
    finished = true;
    running = false;
    notifyListeners();
    category?._dequeue(this);
  }

  /// Removes a queued or failed task from its queue without running it.
  void dismiss() {
    if (running) return;
    _cancelRequested = true; // ignore stragglers of a previous run
    finished = true;
    notifyListeners();
    category?._dequeue(this);
  }

  Future<void> onRun();
  Future<void> onCancel();
  void onFailed(Object? error) {}
}

class TaskManager extends ChangeNotifier {
  // The root must not cap concurrency: it would globally serialize every
  // queue, since any single running task immediately saturates the root
  // and stops the scheduler from starting anything else.
  final TaskCategory _root = TaskCategory(
    'Tasks',
    'root',
    null,
    concurrency: null,
  );

  static const _syncDelay = Duration(milliseconds: 500);

  Timer? _syncDebounce;
  bool _foregroundServiceRunning = false;
  bool _foregroundServiceTransition = false;
  bool _resyncForegroundService = false;
  String _foregroundServiceText = '';

  TaskManager() {
    // Services live for the whole runtime, so the self-listener never needs
    // detaching; it funnels every enqueue/run/progress/finish/error
    // transition into one throttled background-UI sync.
    addListener(_scheduleBackgroundSync);
  }

  TaskCategory get root => _root;

  void _scheduleBackgroundSync() {
    _syncDebounce ??= Timer(_syncDelay, () {
      _syncDebounce = null;
      unawaited(_runBackgroundSync());
    });
  }

  bool _syncing = false;
  bool _syncAgain = false;

  /// Serializes [_syncBackgroundUi]: overlapping passes would publish their
  /// notifications out of order, leaving a stale state on screen.
  Future<void> _runBackgroundSync() async {
    if (_syncing) {
      _syncAgain = true;
      return;
    }
    _syncing = true;
    try {
      do {
        _syncAgain = false;
        await _syncBackgroundUi();
      } while (_syncAgain);
    } catch (e, stack) {
      logger.w('Task notification sync failed', error: e, stackTrace: stack);
    } finally {
      _syncing = false;
    }
  }

  Future<void> _syncBackgroundUi() async {
    final tasks = _root
        .traverseBreathFirst()
        .expand((cat) => cat.tasks)
        .where((task) => !task.finished)
        .toList();
    final running = tasks.where((task) => task.running).toList();
    final errorCount = tasks.where((task) => task.error != null).length;

    if (!has<NotificationService>()) {
      await _syncForegroundService(running.length, '');
      return;
    }
    final notifications = locate<NotificationService>();
    if (tasks.isEmpty) {
      await _syncForegroundService(0, '');
      await notifications.cancelNotification(_taskNotificationId);
      return;
    }

    // Same aggregate as the in-app task indicator: mean of the determinate
    // progresses of running tasks; null renders as an indeterminate bar.
    final measured = running
        .where((task) => task.progress != null)
        .map((task) => task.progress!)
        .toList();
    final progress = measured.isEmpty
        ? null
        : measured.fold<double>(0, (a, b) => a + b) / measured.length;

    String body;
    if (running.isEmpty) {
      body = errorCount > 0
          ? '$errorCount failed · ${tasks.length} pending'
          : '${tasks.length} task${tasks.length == 1 ? '' : 's'} queued';
    } else {
      final first = running.first;
      body = '${first.name} · ${first.status}';
      if (running.length > 1) {
        body += ' (+${running.length - 1} more)';
      }
      if (progress != null) {
        body += ' · ${(progress * 100).round()}%';
      }
    }

    await _syncForegroundService(running.length, body);
    if (Platform.isAndroid && running.isNotEmpty) {
      await notifications.cancelNotification(_taskNotificationId);
      return;
    }

    await notifications.showProgressNotification(
      id: _taskNotificationId,
      channelId: taskChannelId,
      channelName: taskChannelName,
      channelDescription: taskChannelDescription,
      title: 'dion',
      body: body,
      progress: progress,
      ongoing: running.isNotEmpty,
    );
  }

  Future<void> _syncForegroundService(int runningCount, String text) async {
    if (!Platform.isAndroid) return;
    if (_foregroundServiceTransition) {
      // A start/stop is still settling; run another pass afterwards so the
      // service state ends up matching the task tree.
      _resyncForegroundService = true;
      return;
    }
    final wantService = runningCount > 0;
    if (wantService == _foregroundServiceRunning) {
      if (wantService && text != _foregroundServiceText) {
        await FlutterForegroundTask.updateService(
          notificationTitle: 'dion',
          notificationText: text,
        );
        _foregroundServiceText = text;
      }
      return;
    }
    _foregroundServiceText = text;
    _foregroundServiceTransition = true;
    try {
      if (wantService) {
        final result = await FlutterForegroundTask.startService(
          serviceId: _foregroundServiceNotificationId,
          serviceTypes: const [ForegroundServiceTypes.dataSync],
          notificationTitle: 'dion',
          notificationText: text,
        );
        if (result is ServiceRequestFailure) {
          logger.w('Foreground service failed to start', error: result.error);
          return;
        }
        _foregroundServiceRunning = true;
      } else {
        final result = await FlutterForegroundTask.stopService();
        if (result is ServiceRequestFailure) {
          logger.w('Foreground service failed to stop', error: result.error);
          return;
        }
        _foregroundServiceRunning = false;
      }
    } finally {
      _foregroundServiceTransition = false;
      if (_resyncForegroundService) {
        _resyncForegroundService = false;
        unawaited(_runBackgroundSync());
      }
    }
  }

  void _onDequeue() {
    update();
    notifyListeners();
  }

  void _onEnqueue() {
    update();
    notifyListeners();
  }

  Stream<Task?> onTaskChange(
    bool Function(Task) filter, {
    List<String>? categoryids,
  }) {
    final controller = StreamController<Task?>();

    Task? last;
    void callback() {
      final current = getTask(filter, categoryids: categoryids);
      if (current == last) return;
      last = current;
      controller.add(current);
    }

    controller.onListen = () {
      last = getTask(filter, categoryids: categoryids);
      controller.add(last);
      addListener(callback);
      controller.onCancel = () {
        removeListener(callback);
      };
    };
    return controller.stream;
  }

  void update() {
    for (final cat in root.traverseDepthFirst()) {
      cat._runningTasks =
          cat.tasks.where((e) => e.running).length +
          cat.children.map((e) => e._runningTasks).fold(0, (a, b) => a + b);
    }
    bool hasFreeSlot(TaskCategory cat) {
      for (TaskCategory? c = cat; c != null; c = c.parent) {
        if (c.concurrency != null && c._runningTasks >= c.concurrency!) {
          return false;
        }
      }
      return true;
    }

    root.traverseWhere((cat) {
      if (!hasFreeSlot(cat)) {
        return false;
      }
      while (hasFreeSlot(cat)) {
        final task = cat.tasks
            .where((e) => e.taskstatus == TaskStatus.idle)
            .firstOrNull;
        if (task == null) break;
        task.run();
        TaskCategory? c = cat;
        while (c != null) {
          c._runningTasks++;
          c = c.parent;
        }
      }
      return true;
    });
  }

  static Future<void> ensureInitialized() async {
    register<TaskManager>(TaskManager());
    if (Platform.isAndroid) {
      // init only configures the service; the service itself is started and
      // stopped by _syncForegroundService while tasks are running.
      FlutterForegroundTask.init(
        androidNotificationOptions: AndroidNotificationOptions(
          channelId: 'task_service',
          channelName: 'Active tasks',
          channelDescription:
              'Keeps dion running while tasks work in the background',
          onlyAlertOnce: true,
        ),
        iosNotificationOptions: const IOSNotificationOptions(),
        foregroundTaskOptions: ForegroundTaskOptions(
          eventAction: ForegroundTaskEventAction.nothing(),
          // Restarting would only bring back an empty service notification;
          // the task state lives in this isolate and dies with it.
          allowAutoRestart: false,
        ),
      );
    }
  }

  Task? getTask(bool Function(Task) filter, {List<String>? categoryids}) {
    if (categoryids != null) {
      TaskCategory? cat = root;
      for (final id in categoryids) {
        cat = cat!.getCategory(id);
        if (cat == null) return null;
      }
      return cat!
          .traverseBreathFirst()
          .expand((cat) => cat.tasks)
          .where(filter)
          .firstOrNull;
    }
    return root
        .traverseBreathFirst()
        .expand((cat) => cat.tasks)
        .where(filter)
        .firstOrNull;
  }
}
