import 'package:dionysos/utils/log.dart';
import 'package:dionysos/utils/toast.dart';
import 'package:rdion_runtime/rdion_runtime.dart' show ToastKind;

void reportExtensionFailure(String message, Object error, StackTrace stack) {
  logger.w(message, error: error, stackTrace: stack);
  showToast('$message: $error', ToastKind.error);
}
