import 'package:dionysos/data/settings/appsettings.dart';
import 'package:media_kit/media_kit.dart';

Future<void> applyTlsVerification(Player player) async {
  final platform = player.platform;
  if (platform is! NativePlayer) return;
  await platform.setProperty(
    'tls-verify',
    settings.network.allowInsecureHttps.value ? 'no' : 'yes',
  );
}

bool isTlsFailure(PlayerLog log) {
  if (log.level != 'error') return false;
  final message = '${log.prefix} ${log.text}'.toLowerCase();
  return message.contains('tls') ||
      message.contains('ssl') ||
      message.contains('certificate');
}

Exception tlsFailureException(PlayerLog log) {
  if (settings.network.allowInsecureHttps.value) {
    return Exception('TLS connection to the stream failed: ${log.text}');
  }
  return Exception(
    "The stream's server has an invalid or expired HTTPS certificate. "
    'Enable "Allow insecure HTTPS" in the player settings to play it anyway.',
  );
}
