import 'dart:async';

import 'package:awesome_extensions/awesome_extensions.dart';
import 'package:dionysos/main.dart';
import 'package:dionysos/service/lansync/lansync_service.dart';
import 'package:dionysos/service/lansync/protocol.dart';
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

class SharedExtensionsInstallDialog extends StatefulWidget {
  final String peerName;
  final List<ExtensionSyncInfo> extensions;

  const SharedExtensionsInstallDialog({
    super.key,
    required this.peerName,
    required this.extensions,
  });

  @override
  State<SharedExtensionsInstallDialog> createState() =>
      _SharedExtensionsInstallDialogState();
}

class _SharedExtensionsInstallDialogState
    extends State<SharedExtensionsInstallDialog> {
  late final Set<String> _selectedIds = {
    for (final ext in widget.extensions) ext.id,
  };
  bool _trustPeer = false;

  bool get _isSingle => widget.extensions.length == 1;
  bool get _allSelected => _selectedIds.length == widget.extensions.length;

  void _toggleAll() {
    setState(() {
      if (_allSelected) {
        _selectedIds.clear();
      } else {
        _selectedIds
          ..clear()
          ..addAll(widget.extensions.map((e) => e.id));
      }
    });
  }

  void _toggleOne(String id) {
    setState(() {
      if (!_selectedIds.remove(id)) {
        _selectedIds.add(id);
      }
    });
  }

  void _confirm() {
    Navigator.of(context).pop(
      ExtensionInstallDecision(
        accepted: [
          for (final ext in widget.extensions)
            if (_selectedIds.contains(ext.id)) ext,
        ],
        trustPeer: _trustPeer,
      ),
    );
  }

  Widget _buildExtensionRow(BuildContext context, ExtensionSyncInfo ext) {
    final label = _peerText(ext.name.isEmpty ? ext.id : ext.name);
    final version = ext.version.trim().isEmpty ? null : _peerText(ext.version);
    final selected = _selectedIds.contains(ext.id);
    return InkWell(
      onTap: _isSingle ? null : () => _toggleOne(ext.id),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: DionSpacing.sm,
          vertical: DionSpacing.sm,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!_isSingle) ...[
              Checkbox(
                value: selected,
                onChanged: (_) => _toggleOne(ext.id),
                visualDensity: VisualDensity.compact,
              ),
              const SizedBox(width: DionSpacing.xs),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          label,
                          style: context.titleSmall,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (version != null) ...[
                        const SizedBox(width: DionSpacing.xs),
                        Text(
                          'v$version',
                          style: context.bodySmall?.copyWith(
                            color: context.textTertiary,
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    ext.url,
                    style: context.bodySmall?.copyWith(
                      color: context.textSecondary,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final safePeer = _peerText(widget.peerName);
    final selectedCount = _selectedIds.length;
    final installLabel = _isSingle
        ? 'Install'
        : _allSelected
        ? 'Install All (${widget.extensions.length})'
        : 'Install ($selectedCount)';

    return DionAlertDialog(
      title: Row(
        children: [
          Icon(Icons.extension, color: context.theme.colorScheme.primary),
          const SizedBox(width: DionSpacing.sm),
          Expanded(
            child: Text(
              _isSingle
                  ? 'Install Extension'
                  : 'Install ${widget.extensions.length} Extensions',
              style: context.titleLarge,
            ),
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440, maxHeight: 460),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _isSingle
                  ? '"$safePeer" shared an extension. Extensions run code on '
                        'this device, so only install it if you trust its '
                        'source.'
                  : '"$safePeer" shared ${widget.extensions.length} '
                        'extensions. Extensions run code on this device, so '
                        'only install ones you trust.',
              style: context.bodyMedium,
            ),
            const SizedBox(height: DionSpacing.md),
            if (!_isSingle)
              InkWell(
                onTap: _toggleAll,
                borderRadius: DionRadius.small,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: DionSpacing.xs,
                    horizontal: DionSpacing.xs,
                  ),
                  child: Row(
                    children: [
                      Checkbox(
                        value: _allSelected
                            ? true
                            : _selectedIds.isEmpty
                            ? false
                            : null,
                        tristate: true,
                        onChanged: (_) => _toggleAll(),
                        visualDensity: VisualDensity.compact,
                      ),
                      const SizedBox(width: DionSpacing.xs),
                      Text(
                        _allSelected ? 'Deselect all' : 'Select all',
                        style: context.labelLarge,
                      ),
                    ],
                  ),
                ),
              ),
            Flexible(
              child: Container(
                decoration: BoxDecoration(
                  color: context.surfaceMuted.withValues(alpha: 0.4),
                  borderRadius: DionRadius.small,
                  border: Border.all(
                    color: context.borderColor.withValues(alpha: 0.5),
                    width: 0.5,
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (
                        var index = 0;
                        index < widget.extensions.length;
                        index++
                      ) ...[
                        if (index > 0)
                          Divider(
                            height: 1,
                            thickness: 0.5,
                            color: context.dionDivider,
                          ),
                        _buildExtensionRow(context, widget.extensions[index]),
                      ],
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: DionSpacing.md),
            InkWell(
              onTap: () => setState(() => _trustPeer = !_trustPeer),
              borderRadius: DionRadius.small,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: DionSpacing.xs),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Checkbox(
                      value: _trustPeer,
                      onChanged: (v) => setState(() => _trustPeer = v ?? false),
                      visualDensity: VisualDensity.compact,
                    ),
                    const SizedBox(width: DionSpacing.xs),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'Always trust "$safePeer"',
                            style: context.bodyMedium,
                          ),
                          Text(
                            'Install future shared extensions from this device '
                            'without asking',
                            style: context.bodySmall?.copyWith(
                              color: context.textTertiary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        DionTextbutton(
          type: ButtonType.ghost,
          onPressed: () =>
              Navigator.of(context).pop(ExtensionInstallDecision.skipAll),
          child: Text(_isSingle ? 'Skip' : 'Skip All'),
        ),
        DionTextbutton(
          onPressed: selectedCount == 0 ? null : _confirm,
          child: Text(installLabel),
        ),
      ],
    );
  }
}

void registerPairingDialog() {
  LanSyncService.confirmSharedExtensionsInstall =
      ({
        required String peerName,
        required List<ExtensionSyncInfo> extensions,
      }) async {
        final context = navigatorKey.currentContext;
        if (context == null) return ExtensionInstallDecision.skipAll;
        final result = await showDialog<ExtensionInstallDecision>(
          context: context,
          barrierDismissible: false,
          builder: (context) => SharedExtensionsInstallDialog(
            peerName: peerName,
            extensions: extensions,
          ),
        );
        return result ?? ExtensionInstallDecision.skipAll;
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
