import 'package:dionysos/service/extension.dart';
import 'package:flutter_dispose_scope/flutter_dispose_scope.dart';
import 'package:rhttp/rhttp.dart' as rhttp;

extension ChangeNotifierDisposed on CancelToken {
  void disposedBy(DisposeScope scope) {
    scope.addDispose(() async {
      if (isDisposed) return;
      try {
        await cancel();
      } finally {
        if (!isDisposed) dispose();
      }
    });
  }
}

extension RChangeNotifierDisposed on rhttp.CancelToken {
  void disposedBy(DisposeScope scope) {
    scope.addDispose(() async {
      await cancel();
    });
  }
}
