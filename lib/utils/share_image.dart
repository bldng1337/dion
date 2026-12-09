import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dionysos/utils/log.dart';
import 'package:dionysos/utils/platform.dart';
import 'package:dionysos/utils/share.dart';
import 'package:dionysos/utils/toast.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:rdion_runtime/rdion_runtime.dart' show ToastKind;

const _maxImageSide = 8192.0;

Future<void> shareBoundaryAsImage(
  GlobalKey key, {
  required String name,
  double pixelRatio = 2,
}) async {
  try {
    await WidgetsBinding.instance.endOfFrame;
    final boundary = key.currentContext?.findRenderObject();
    if (boundary is! RenderRepaintBoundary || !boundary.attached) return;
    final size = boundary.size;
    final ratio = math.min(
      pixelRatio,
      _maxImageSide / math.max(size.width, size.height),
    );
    final image = await boundary.toImage(pixelRatio: ratio);
    final ByteData? data;
    try {
      data = await image.toByteData(format: ui.ImageByteFormat.png);
    } finally {
      image.dispose();
    }
    if (data == null) throw StateError('PNG encoding produced no data');
    final bytes = data.buffer.asUint8List(
      data.offsetInBytes,
      data.lengthInBytes,
    );
    final stamp = DateTime.now()
        .toIso8601String()
        .split('.')
        .first
        .replaceAll(':', '-');
    final fileName = '$name-$stamp.png';

    if (getPlatform() == CPlatform.android || getPlatform() == CPlatform.ios) {
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/$fileName');
      await file.writeAsBytes(bytes);
      await file.share();
      return;
    }
    final location = await getSaveLocation(
      suggestedName: fileName,
      acceptedTypeGroups: const [
        XTypeGroup(label: 'PNG image', extensions: ['png']),
      ],
    );
    if (location == null) return;
    final path = location.path.toLowerCase().endsWith('.png')
        ? location.path
        : '${location.path}.png';
    await File(path).writeAsBytes(bytes);
    showToast('Saved to $path', ToastKind.success);
  } catch (e, stack) {
    logger.e('Failed to export $name as an image', error: e, stackTrace: stack);
    showToast('Could not create the image', ToastKind.error);
  }
}
