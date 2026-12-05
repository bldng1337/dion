import 'dart:async';

import 'package:awesome_extensions/awesome_extensions.dart';
import 'package:dionysos/main.dart';
import 'package:dionysos/service/lansync/lansync_service.dart';
import 'package:dionysos/utils/design_tokens.dart';
import 'package:dionysos/widgets/buttons/textbutton.dart';
import 'package:dionysos/widgets/dialog.dart';
import 'package:flutter/material.dart';

/// Names here come from the other device unchecked; keep them to one short
/// line so they cannot pass for the dialog's own text.
String _peerText(String text) {
  final line = text.replaceAll(RegExp('[\x00-\x1f\x7f]'), ' ').trim();
  return line.length <= 64 ? line : '${line.substring(0, 63)}…';
}

class PairingConfirmDialog extends StatelessWidget {
  final String peerName;
  final String peerFingerprint;
  final String sasCode;

  const PairingConfirmDialog({
    super.key,
    required this.peerName,
    required this.peerFingerprint,
    required this.sasCode,
  });

  @override
  Widget build(BuildContext context) {
    return DionAlertDialog(
      title: Row(
        children: [
          Icon(Icons.devices, color: context.theme.colorScheme.primary),
          const SizedBox(width: DionSpacing.sm),
          Text('Pair Device', style: context.titleLarge),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '"${_peerText(peerName)}" wants to pair with this device for library sync.',
              style: context.bodyMedium,
            ),
            const SizedBox(height: DionSpacing.lg),
            Text(
              'Verify the code matches on both devices:',
              style: context.bodySmall,
            ),
            const SizedBox(height: DionSpacing.sm),
            Center(
              child: Text(
                _formatSas(sasCode),
                style: context.displaySmall?.copyWith(
                  fontWeight: FontWeight.w600,
                  letterSpacing: 6,
                  color: context.theme.colorScheme.primary,
                ),
              ),
            ),
            const SizedBox(height: DionSpacing.lg),
            Text('Device fingerprint:', style: context.bodySmall),
            const SizedBox(height: DionSpacing.xs),
            Container(
              padding: const EdgeInsets.all(DionSpacing.sm),
              decoration: BoxDecoration(
                color: context.surfaceMuted,
                borderRadius: DionRadius.small,
                border: Border.all(color: context.borderColor),
              ),
              child: SelectableText(
                _formatFingerprint(peerFingerprint),
                style: context.bodySmall?.copyWith(
                  fontFamily: 'monospace',
                  color: context.textSecondary,
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        DionTextbutton(
          type: ButtonType.ghost,
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Deny'),
        ),
        DionTextbutton(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Accept'),
        ),
      ],
    );
  }

  static String _formatSas(String code) {
    if (code.length != 6) return code;
    return '${code.substring(0, 3)} ${code.substring(3)}';
  }

  static String _formatFingerprint(String fp) {
    final groups = <String>[];
    for (var i = 0; i + 1 < fp.length; i += 2) {
      groups.add(fp.substring(i, i + 2));
    }
    return groups.join(':');
  }
}

class SharedExtensionInstallDialog extends StatelessWidget {
  final String peerName;
  final String extensionName;
  final String url;

  const SharedExtensionInstallDialog({
    super.key,
    required this.peerName,
    required this.extensionName,
    required this.url,
  });

  @override
  Widget build(BuildContext context) {
    return DionAlertDialog(
      title: Row(
        children: [
          Icon(Icons.extension, color: context.theme.colorScheme.primary),
          const SizedBox(width: DionSpacing.sm),
          Text('Install Extension', style: context.titleLarge),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '"${_peerText(peerName)}" shared the extension '
              '"${_peerText(extensionName)}". Extensions '
              'run code on this device, so only install it if you trust its '
              'source.',
              style: context.bodyMedium,
            ),
            const SizedBox(height: DionSpacing.lg),
            Text('Source:', style: context.bodySmall),
            const SizedBox(height: DionSpacing.xs),
            SelectableText(
              url,
              style: context.bodySmall?.copyWith(color: context.textSecondary),
            ),
          ],
        ),
      ),
      actions: [
        DionTextbutton(
          type: ButtonType.ghost,
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Skip'),
        ),
        DionTextbutton(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Install'),
        ),
      ],
    );
  }
}

void registerPairingDialog() {
  LanSyncService.confirmSharedExtensionInstall =
      ({
        required String peerName,
        required String extensionName,
        required String url,
      }) async {
        final context = navigatorKey.currentContext;
        if (context == null) return false;
        final result = await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (context) => SharedExtensionInstallDialog(
            peerName: peerName,
            extensionName: extensionName,
            url: url,
          ),
        );
        return result ?? false;
      };
  LanSyncService.showPairingConfirm =
      ({
        required String peerName,
        required String peerFingerprint,
        required String sasCode,
        required Future<void> dismissed,
      }) async {
        final context = navigatorKey.currentContext;
        if (context == null) return false;
        Route<dynamic>? route;
        var open = true;
        unawaited(
          dismissed.then((_) {
            final r = route;
            // removeRoute rather than pop: another route may sit on top.
            if (open && r != null && r.navigator != null) {
              r.navigator!.removeRoute(r);
            }
          }),
        );
        final result = await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (context) {
            route = ModalRoute.of(context);
            return PairingConfirmDialog(
              peerName: peerName,
              peerFingerprint: peerFingerprint,
              sasCode: sasCode,
            );
          },
        );
        open = false;
        return result ?? false;
      };
}
