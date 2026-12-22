import 'package:dionysos/data/entry/entry_detailed.dart';
import 'package:dionysos/data/entry/entry_saved.dart';
import 'package:dionysos/utils/log.dart';
import 'package:dionysos/utils/toast.dart';
import 'package:dionysos/widgets/dialog.dart';
import 'package:flutter/widgets.dart';
import 'package:rdion_runtime/rdion_runtime.dart' show ToastKind;

Future<EntryDetailed?> confirmRemoveFromLibrary(
  BuildContext context,
  EntrySaved saved,
) async {
  final confirmed = await showConfirmDialog(
    context,
    title: 'Remove from Library',
    message:
        'Remove "${saved.title}" from your library? Its progress, notes, '
        'categories and downloads are deleted.',
    confirmLabel: 'Remove',
    destructive: true,
  );
  if (!confirmed) return null;
  try {
    final detailed = await saved.toDetailed();
    await saved.delete();
    return detailed;
  } catch (e, stack) {
    logger.e(
      'Failed to remove entry from library',
      error: e,
      stackTrace: stack,
    );
    showToast('Could not remove "${saved.title}": $e', ToastKind.error);
    return null;
  }
}
