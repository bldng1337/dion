import 'package:flutter/widgets.dart';

typedef ReaderPosition = ({double? fraction, String label});

const ReaderPosition unknownReaderPosition = (fraction: null, label: '');

double? scrollFraction(ScrollController controller) {
  if (!controller.hasClients) return null;
  final position = controller.position;
  if (!position.hasContentDimensions) return null;
  if (position.maxScrollExtent <= 0) return 1;
  return (position.pixels / position.maxScrollExtent).clamp(0.0, 1.0);
}

ReaderPosition percentPosition(double? fraction) => fraction == null
    ? unknownReaderPosition
    : (fraction: fraction, label: '${(fraction * 100).round()}%');
