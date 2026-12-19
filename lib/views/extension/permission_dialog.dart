import 'dart:async';

import 'package:awesome_extensions/awesome_extensions.dart';
import 'package:dionysos/main.dart';
import 'package:dionysos/service/extension.dart'
    hide
        Alignment,
        ButtonType,
        ContainerType,
        CrossAxisAlignment,
        EdgeInsets,
        MainAxisAlignment,
        MainAxisSize,
        StackFit,
        TextStyle,
        WrapAlignment;
import 'package:dionysos/utils/design_tokens.dart';
import 'package:dionysos/widgets/buttons/textbutton.dart';
import 'package:dionysos/widgets/container/container.dart';
import 'package:dionysos/widgets/dialog.dart';
import 'package:dionysos/widgets/image.dart';
import 'package:flutter/material.dart';

/// Dialog for requesting permission from the user for an extension
class PermissionRequestDialog extends StatelessWidget {
  final ExtensionData extensionData;
  final Permission permission;
  final String? message;

  const PermissionRequestDialog({
    super.key,
    required this.extensionData,
    required this.permission,
    this.message,
  });

  String _getPermissionTitle() {
    return switch (permission) {
      Permission_Storage() => 'Storage Access',
      Permission_Network() => 'Network Access',
      Permission_ActionPopup() => 'Action Popup',
      Permission_ArbitraryNetwork() => 'Unrestricted Network Access',
      Permission_Library(:final write) =>
        write ? 'Library Changes' : 'Library Access',
      Permission_LibraryImport() => 'Add to Library',
    };
  }

  IconData _getPermissionIcon() {
    return switch (permission) {
      Permission_Storage() => Icons.folder,
      Permission_Network() => Icons.wifi,
      Permission_ActionPopup() => Icons.web_asset,
      Permission_ArbitraryNetwork() => Icons.public,
      Permission_Library() => Icons.collections_bookmark,
      Permission_LibraryImport() => Icons.library_add,
    };
  }

  Widget _buildPermissionDetails(BuildContext context) {
    return switch (permission) {
      Permission_Storage(:final path, :final write) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Path: $path', style: context.bodyMedium),
          Text(
            'Access: ${write ? 'Read & Write' : 'Read Only'}',
            style: context.bodyMedium,
          ),
        ],
      ),
      Permission_Network(:final domains) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Domains:', style: context.bodyMedium),
          // The list comes from the extension, so it is capped.
          ...domains
              .take(_maxShownDomains)
              .map((domain) => Text('  • $domain', style: context.bodySmall)),
          if (domains.length > _maxShownDomains)
            Text(
              '  and ${domains.length - _maxShownDomains} more',
              style: context.bodySmall,
            ),
        ],
      ),
      Permission_ActionPopup() => Text(
        'This extension wants to display action popups.',
        style: context.bodyMedium,
      ),
      Permission_ArbitraryNetwork() => Text(
        'This extension wants unrestricted network access to any domain.',
        style: context.bodyMedium?.copyWith(color: DionColors.warning),
      ),
      Permission_Library(:final write) => Text(
        write
            ? 'This extension wants to change the rating and status of the '
                  'library entries it is attached to.'
            : 'This extension wants to read the rating, note and status of '
                  'the library entries it is attached to.',
        style: context.bodyMedium,
      ),
      Permission_LibraryImport() => Text(
        'This extension wants to add its own entries to your library and '
        'remove them again.',
        style: context.bodyMedium,
      ),
    };
  }

  String _getExtensionName() {
    return extensionData.name.replaceAll('-', ' ').capitalize;
  }

  @override
  Widget build(BuildContext context) {
    return DionAlertDialog(
      title: Row(
        children: [
          Icon(_getPermissionIcon(), size: 24),
          const SizedBox(width: DionSpacing.sm),
          Flexible(
            child: Text('Permission Request', style: context.titleLarge),
          ),
        ],
      ),
      // Scrolls on short screens (landscape phones, large text).
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Extension info
              DionContainer(
                type: ContainerType.outlined,
                child: Row(
                  children: [
                    DionImage(
                      imageUrl: extensionData.icon,
                      width: 48,
                      height: 48,
                    ),
                    const SizedBox(width: DionSpacing.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _getExtensionName(),
                            style: context.titleMedium,
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            'v${extensionData.version}',
                            style: context.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  ],
                ).paddingAll(DionSpacing.md),
              ),
              const SizedBox(height: DionSpacing.lg),

              // Permission type
              Text(
                _getPermissionTitle(),
                style: context.titleMedium?.copyWith(
                  color: context.theme.colorScheme.primary,
                ),
              ),
              const SizedBox(height: DionSpacing.sm),

              // Permission details
              _buildPermissionDetails(context),

              // Optional message from extension
              if (message != null && message!.isNotEmpty) ...[
                const SizedBox(height: DionSpacing.lg),
                DionContainer(
                  type: ContainerType.filled,
                  color: context.theme.colorScheme.surfaceContainerHighest,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.info_outline,
                        size: 18,
                        color: context.theme.colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: DionSpacing.sm),
                      Expanded(
                        child: Text(
                          message!,
                          style: context.bodyMedium?.copyWith(
                            color: context.theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ).paddingAll(DionSpacing.md),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        DionTextbutton(
          type: ButtonType.ghost,
          onPressed: () {
            Navigator.of(context).pop(false);
          },
          child: const Text('Deny'),
        ),
        DionTextbutton(
          onPressed: () {
            Navigator.of(context).pop(true);
          },
          child: const Text('Allow'),
        ),
      ],
    );
  }
}

const _maxShownDomains = 10;

final Map<(String, Permission), _PromptRoute> _pendingRequests = {};

Future<bool> requestPermissionFromUser({
  required ExtensionData extensionData,
  required Permission permission,
  String? message,
}) {
  final key = (extensionData.id, permission);
  final existing = _pendingRequests[key];
  if (existing != null) {
    return existing.answer.future;
  }
  final context = navigatorKey.currentContext;
  if (context == null) {
    return Future.value(false);
  }

  final navigator = Navigator.of(context, rootNavigator: true);
  final route = _PromptRoute(
    key: key,
    context: context,
    themes: InheritedTheme.capture(from: context, to: navigator.context),
    builder: (context) => PermissionRequestDialog(
      extensionData: extensionData,
      permission: permission,
      message: message,
    ),
  );
  _pendingRequests[key] = route;
  navigator.push<bool>(route);
  return route.answer.future;
}

class _PromptRoute extends DialogRoute<bool> {
  _PromptRoute({
    required this.key,
    required super.context,
    required super.themes,
    required super.builder,
  }) : super(barrierDismissible: false);

  final (String, Permission) key;
  final Completer<bool> answer = Completer<bool>();

  void _removePending() {
    if (identical(_pendingRequests[key], this)) {
      _pendingRequests.remove(key);
    }
  }

  @override
  void didComplete(bool? result) {
    _removePending();
    if (!answer.isCompleted) {
      answer.complete(result ?? false);
    }
    super.didComplete(result);
  }

  @override
  void dispose() {
    _removePending();
    if (!answer.isCompleted) {
      answer.complete(false);
    }
    super.dispose();
  }
}

class ExtensionInstallConsentDialog extends StatelessWidget {
  final RemoteExtension extension;

  const ExtensionInstallConsentDialog({super.key, required this.extension});

  String _getPermissionTitle(Permission permission) {
    return switch (permission) {
      Permission_Storage() => 'Storage Access',
      Permission_Network() => 'Network Access',
      Permission_ActionPopup() => 'Action Popup',
      Permission_ArbitraryNetwork() => 'Unrestricted Network Access',
      Permission_Library(:final write) =>
        write ? 'Library Changes' : 'Library Access',
      Permission_LibraryImport() => 'Add to Library',
    };
  }

  IconData _getPermissionIcon(Permission permission) {
    return switch (permission) {
      Permission_Storage() => Icons.folder,
      Permission_Network() => Icons.wifi,
      Permission_ActionPopup() => Icons.web_asset,
      Permission_ArbitraryNetwork() => Icons.public,
      Permission_Library() => Icons.collections_bookmark,
      Permission_LibraryImport() => Icons.library_add,
    };
  }

  Widget _getPermissionDetails(BuildContext context, Permission permission) {
    return switch (permission) {
      Permission_Storage(:final path, :final write) => Text(
        'Path: $path (${write ? 'Read & Write' : 'Read Only'})',
        style: context.bodySmall,
      ),
      Permission_Network(:final domains) => Text(
        'Domains: ${domains.join(', ')}',
        style: context.bodySmall,
      ),
      Permission_ActionPopup() => Text(
        'Can display action popups',
        style: context.bodySmall,
      ),
      Permission_ArbitraryNetwork() => Text(
        'Can access any network domain',
        style: context.bodySmall?.copyWith(color: DionColors.warning),
      ),
      Permission_Library(:final write) => Text(
        write
            ? 'Can change the rating and status of library entries it is attached to'
            : 'Can read the rating, note and status of library entries it is attached to',
        style: context.bodySmall,
      ),
      Permission_LibraryImport() => Text(
        'Can add its own entries to your library and remove them',
        style: context.bodySmall,
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    return DionAlertDialog(
      title: Row(
        children: [
          const Icon(Icons.security, size: 24),
          const SizedBox(width: DionSpacing.sm),
          Text('Permissions Requested', style: context.titleLarge),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            DionContainer(
              type: ContainerType.outlined,
              child: Row(
                children: [
                  SizedBox(
                    width: DionSpacing.xxxl,
                    height: DionSpacing.xxxl,
                    child: DionImage.fromLink(
                      link: extension.cover,
                      errorWidget: const Icon(Icons.extension),
                    ),
                  ),
                  const SizedBox(width: DionSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          extension.name,
                          style: context.titleMedium,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text('v${extension.version}', style: context.bodySmall),
                      ],
                    ),
                  ),
                ],
              ).paddingAll(DionSpacing.md),
            ),
            const SizedBox(height: DionSpacing.lg),
            Text(
              'This extension declares the following permissions. '
              'They are granted on install and can be revoked later '
              "in the extension's permission settings.",
              style: context.bodyMedium,
            ),
            const SizedBox(height: DionSpacing.md),
            ...extension.permissions!.map(
              (permission) => DionContainer(
                type: ContainerType.outlined,
                child: Row(
                  children: [
                    Icon(
                      _getPermissionIcon(permission),
                      size: 20,
                      color: context.theme.colorScheme.primary,
                    ),
                    const SizedBox(width: DionSpacing.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _getPermissionTitle(permission),
                            style: context.bodyMedium,
                          ),
                          _getPermissionDetails(context, permission),
                        ],
                      ),
                    ),
                  ],
                ).paddingAll(DionSpacing.md),
              ).paddingSymmetric(vertical: DionSpacing.xs),
            ),
          ],
        ),
      ),
      actions: [
        DionTextbutton(
          type: ButtonType.ghost,
          onPressed: () {
            Navigator.of(context).pop(false);
          },
          child: const Text('Cancel'),
        ),
        DionTextbutton(
          onPressed: () {
            Navigator.of(context).pop(true);
          },
          child: const Text('Install'),
        ),
      ],
    );
  }
}

Future<bool> showExtensionLinkInstallDialog(
  BuildContext context,
  String url,
) async {
  final confirmed = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (context) => DionAlertDialog(
      title: const Text('Install extension?'),
      content: Text('dion will download and install an extension from:\n$url'),
      actions: [
        DionTextbutton(
          type: ButtonType.ghost,
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        DionTextbutton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Install'),
        ),
      ],
    ),
  );
  return confirmed == true;
}

Future<bool> showRepositoryLinkAddDialog(
  BuildContext context,
  String url,
) async {
  final confirmed = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (context) => DionAlertDialog(
      title: const Text('Add repository?'),
      content: Text('Extensions from this repository will be offered:\n$url'),
      actions: [
        DionTextbutton(
          type: ButtonType.ghost,
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        DionTextbutton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Add'),
        ),
      ],
    ),
  );
  return confirmed == true;
}

Future<bool> installExtensionWithConsent(
  BuildContext context, {
  required RemoteExtension extension,
  Extension? installed,
}) async {
  final permissions = extension.permissions;
  if (permissions == null || permissions.isEmpty) {
    await extension.install();
    return true;
  }
  if (installed != null &&
      !await declaresNewPermissions(extension, installed)) {
    await extension.install();
    return true;
  }
  if (!context.mounted) {
    return false;
  }
  final granted = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (context) => ExtensionInstallConsentDialog(extension: extension),
  );
  if (granted != true) {
    return false;
  }
  await extension.install(grantDeclaredPermissions: true);
  return true;
}
