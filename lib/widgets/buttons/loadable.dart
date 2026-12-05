import 'dart:async';

import 'package:awesome_extensions/awesome_extensions.dart';
import 'package:dionysos/utils/log.dart';
import 'package:flutter/material.dart';

class Loadable extends StatefulWidget {
  final Widget Function(
    BuildContext context,
    Widget child,
    Function(FutureOr<void> future), // ignore: avoid_futureor_void
  )
  builder;
  final Widget? loading;
  final Widget? child;
  const Loadable({super.key, this.child, this.loading, required this.builder});

  @override
  State<Loadable> createState() => _LoadableState();
}

class _LoadableState extends State<Loadable> {
  bool _busy = false;
  bool _loading = false;
  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return widget.loading ?? const Center(child: CircularProgressIndicator());
    }
    final child = widget.builder(context, widget.child ?? nil, (future) {
      if (future is! Future) {
        return;
      }
      // The action has already started by the time it gets here, so further
      // taps are blocked right away; the loading widget only shows later.
      setState(() => _busy = true);
      Future.delayed(100.milliseconds).then((_) {
        //Delay rerendering to prevent flickering on short loading times
        if (!mounted || !_busy) return;
        setState(() => _loading = true);
      });
      future
          .catchError((e, stackTrace) {
            logger.e(
              'Error loading future',
              error: e,
              stackTrace: stackTrace as StackTrace,
            );
            return null;
          })
          .then((_) {
            if (!mounted) return;
            setState(() {
              _busy = false;
              _loading = false;
            });
          });
    });
    return IgnorePointer(ignoring: _busy, child: child);
  }
}
