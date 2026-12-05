import 'dart:async';

import 'package:dionysos/widgets/errordisplay.dart';
import 'package:flutter/material.dart';

extension FutureExtension<T> on Future<T> {
  Completable<T> get asCompletable {
    return Completable()..complete(this);
  }
}

extension FutureOrExtension<T> on FutureOr<T> {
  Completable<T> get asCompletable {
    return Completable()..complete(this);
  }
}

class Completable<T> implements Completer<T> {
  final Completer<T> _completer = Completer<T>();
  T? _value;
  Object? _error;
  StackTrace? _stackTrace;
  bool _complete = false;
  bool _resolved = false;

  Completable();

  @override
  void complete([FutureOr<T>? value]) {
    if (_complete) {
      throw StateError('Future already completed');
    }
    _complete = true;
    if (value is Future<T>) {
      // Registered before the completer listens, so the state is already
      // set when awaiters of [future] resume.
      value.then(
        (v) {
          _value = v;
          _resolved = true;
        },
        onError: (Object e, StackTrace s) {
          _error = e;
          _stackTrace = s;
          _resolved = true;
        },
      );
      _completer.complete(value);
      return;
    }
    _value = value;
    _resolved = true;
    _completer.complete(value);
  }

  @override
  void completeError(Object error, [StackTrace? stackTrace]) {
    if (_complete) {
      throw StateError('Future already completed');
    }
    _complete = true;
    _resolved = true;
    _error = error;
    _stackTrace = stackTrace;
    _value = null;
    _completer.completeError(error, stackTrace);
  }

  /// The resolved value, if completed successfully with a synchronous value.
  /// Returns null if not yet completed, completed with an error, or
  /// completed with a Future that has not yet resolved.
  T? get value => _value;

  /// The error this completer was completed with, if any.
  Object? get error => _error;
  StackTrace? get stackTrace => _stackTrace;

  @override
  Future<T> get future => _completer.future;

  @override
  bool get isCompleted => _complete;
  bool get isResolved => _resolved;
}

class LoadingBuilder<T> extends StatelessWidget {
  final Future<T>? future;
  final Widget Function(BuildContext context, T value) builder;
  final Widget Function(BuildContext context)? loading;
  final Widget Function(
    BuildContext context,
    Object error,
    StackTrace? stackTrace,
  )?
  error;
  const LoadingBuilder({
    required this.future,
    required this.builder,
    this.loading,
    this.error,
  });

  @override
  Widget build(BuildContext context) {
    final error =
        this.error ??
        (context, error, stackTrace) => ErrorDisplay(e: error, s: stackTrace);
    final loading =
        this.loading ??
        (context) => const Center(child: CircularProgressIndicator());
    return FutureBuilder(
      future: future,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return error(context, snapshot.error ?? Error(), snapshot.stackTrace);
        }
        if (snapshot.connectionState == ConnectionState.waiting ||
            !snapshot.hasData ||
            snapshot.data == null) {
          return loading(context);
        }
        return builder(context, snapshot.data as T);
      },
    );
  }
}
