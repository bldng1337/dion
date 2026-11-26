import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_dispose_scope/flutter_dispose_scope.dart';

class Observer implements Disposable {
  final Function() callback;
  final bool callIndirectly;
  Listenable listener;
  bool _disposed = false;
  Observer(
    this.callback,
    this.listener, {
    bool callOnInit = true,
    this.callIndirectly = true,
  }) {
    if (callOnInit) {
      _call();
    }
    listener.addListener(_call);
  }

  void _call() {
    if (_disposed) return;
    if (callIndirectly) {
      final binding = WidgetsBinding.instance;
      binding.addPostFrameCallback((_) {
        if (_disposed) return;
        callback();
      });
      binding.ensureVisualUpdate();
    } else {
      callback();
    }
  }

  void swapListener(Listenable newListener) {
    if (_disposed || listener == newListener) return;
    listener.removeListener(_call);
    listener = newListener;
    listener.addListener(_call);
  }

  @override
  void disposedBy(DisposeScope disposeScope) {
    disposeScope.addDispose(dispose);
  }

  @override
  Future<void> dispose() {
    _disposed = true;
    listener.removeListener(_call);
    return Future.value();
  }
}

class KeyObserver implements Disposable {
  final bool Function(KeyEvent event) callback;
  KeyObserver(this.callback) {
    HardwareKeyboard.instance.addHandler(callback);
  }

  @override
  void disposedBy(DisposeScope disposeScope) {
    disposeScope.addDispose(dispose);
  }

  @override
  Future<void> dispose() {
    HardwareKeyboard.instance.removeHandler(callback);
    return Future.value();
  }
}
