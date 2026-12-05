import 'package:media_kit/media_kit.dart';

/// How close to the end a finished episode's saved position must be for it
/// to start over instead of resuming: that is where it ended, not a place to
/// return to.
const _endSlack = Duration(seconds: 10);

bool _isAtEnd(Duration position, Duration total) =>
    total > Duration.zero && total - position <= _endSlack + total * 0.02;

/// Rewinds [player], which opened a finished episode at [start], when [start]
/// turns out to be its end. The length is only known once the stream loaded;
/// [isCurrent] reports whether the same stream is still open by then.
Future<void> restartIfAtEnd(
  Player player,
  Duration start, {
  required bool Function() isCurrent,
}) async {
  if (start == Duration.zero) return;
  var total = player.state.duration;
  if (total == Duration.zero) {
    total = await player.stream.duration
        .firstWhere((duration) => duration > Duration.zero)
        .timeout(const Duration(seconds: 30), onTimeout: () => Duration.zero);
  }
  if (isCurrent() && _isAtEnd(start, total)) {
    await player.seek(Duration.zero);
  }
}
