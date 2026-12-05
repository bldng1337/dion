import 'package:dionysos/main.dart';
import 'package:dionysos/utils/log.dart';
import 'package:dionysos/widgets/dialog.dart';
import 'package:url_launcher/url_launcher.dart';

/// Opens [url] outside the app.
///
/// Links often come from extensions, books or notes. http(s) opens directly;
/// any other scheme (`file:`, `search-ms:`, an installed app's protocol, ...)
/// can run local programs, so it opens only after the user confirms.
Future<bool> openExternalUrl(
  String url, {
  LaunchMode mode = LaunchMode.platformDefault,
}) async {
  final uri = Uri.tryParse(url.trim());
  if (uri == null || !uri.hasScheme) {
    logger.w('Not opening $url: not an absolute url');
    return false;
  }
  final scheme = uri.scheme.toLowerCase();
  if (scheme != 'http' && scheme != 'https') {
    final context = navigatorKey.currentContext;
    if (context == null || !context.mounted) return false;
    final confirmed = await showConfirmDialog(
      context,
      title: 'Open Link',
      message:
          'This link is handled by whichever program opens "$scheme:" links:'
          '\n\n$url\n\nOnly open it if you trust where it came from.',
      confirmLabel: 'Open',
    );
    if (!confirmed) return false;
  }
  try {
    return await launchUrl(uri, mode: mode);
  } catch (e) {
    logger.w('Failed to open $url', error: e);
    return false;
  }
}
