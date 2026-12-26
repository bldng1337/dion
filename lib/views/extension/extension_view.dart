import 'package:awesome_extensions/awesome_extensions.dart' hide NavigatorExt;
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
import 'package:dionysos/utils/autoadd.dart';
import 'package:dionysos/utils/design_tokens.dart';
import 'package:dionysos/utils/log.dart';
import 'package:dionysos/utils/service.dart';
import 'package:dionysos/utils/storage.dart';
import 'package:dionysos/utils/toast.dart';
import 'package:dionysos/views/extension/account_view.dart';
import 'package:dionysos/views/extension/extension_meta.dart';
import 'package:dionysos/views/extension/permission_view.dart';
import 'package:dionysos/widgets/buttons/iconbutton.dart';
import 'package:dionysos/widgets/buttons/textbutton.dart';
import 'package:dionysos/widgets/container/badge.dart';
import 'package:dionysos/widgets/dialog.dart';
import 'package:dionysos/widgets/dropdown/multi_dropdown.dart';
import 'package:dionysos/widgets/errordisplay.dart';
import 'package:dionysos/widgets/foldabletext.dart';
import 'package:dionysos/widgets/image.dart';
import 'package:dionysos/widgets/progress.dart';
import 'package:dionysos/widgets/scaffold.dart';
import 'package:dionysos/widgets/settings/dion_runtime.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dispose_scope/flutter_dispose_scope.dart';
import 'package:go_router/go_router.dart';
import 'package:rdion_runtime/rdion_runtime.dart' as rust;

class ExtensionView extends StatefulWidget {
  const ExtensionView({super.key});

  @override
  _ExtensionViewState createState() => _ExtensionViewState();
}

class _ExtensionViewState extends State<ExtensionView>
    with StateDisposeScopeMixin {
  Extension? extension;
  Object? error;

  @override
  void initState() {
    scope.addDispose(() async {
      await extension?.save();
    });
    super.initState();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    try {
      final ext = locate<ExtensionService>().getExtension(
        GoRouterState.of(context).pathParameters['id']!,
      );
      setState(() {
        extension = ext;
      });
    } catch (e) {
      error = e;
    }
  }

  Future<void> _uninstall() async {
    final installed = extension!;
    final confirmed = await showConfirmDialog(
      context,
      title: 'Uninstall Extension',
      message:
          'Uninstall ${installed.name}? Its downloaded episodes are deleted '
          'as well.',
      confirmLabel: 'Uninstall',
      destructive: true,
    );
    if (!confirmed) return;
    try {
      await locate<ExtensionService>().uninstall(installed);
    } catch (e, stack) {
      logger.e(
        'Failed to uninstall ${installed.id}',
        error: e,
        stackTrace: stack,
      );
      showToast('Could not uninstall ${installed.name}: $e', ToastKind.error);
      return;
    }
    extension = null;
    if (mounted) context.pop();
  }

  @override
  Widget build(BuildContext context) {
    if (error != null) {
      return NavScaff(
        title: Text('Error Loading ${extension?.name ?? ''}'),
        child: Center(child: ErrorDisplay(e: error)),
      );
    }
    if (extension == null) {
      return const NavScaff(
        title: Text('Loading ...'),
        child: Center(child: DionProgressBar()),
      );
    }
    return NavScaff(
      actions: [
        DionIconbutton(
          tooltip: 'Uninstall',
          onPressed: _uninstall,
          icon: const Icon(Icons.delete_outline, color: DionColors.error),
        ),
      ],
      child: Column(
        children: [
          Row(
            children: [
              DionImage(
                imageUrl: extension!.data.icon,
                width: 100,
                height: 100,
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Flexible(
                          child: Text(
                            extension!.name,
                            style: context.titleLarge,
                          ),
                        ),
                        if (extension!.data.nsfw)
                          DionBadge(
                            color: context.theme.colorScheme.errorContainer,
                            child: Text(
                              '18+',
                              style: context.bodyMedium?.copyWith(
                                color:
                                    context.theme.colorScheme.onErrorContainer,
                              ),
                            ),
                          ).paddingAll(5),
                      ],
                    ),
                    Row(
                      children: [
                        if (extension!.data.author.isNotEmpty)
                          Flexible(
                            child: Text(
                              'by ${extension!.data.author.join(', ')}',
                              style: context.bodyMedium,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        Text(
                          'v${extension!.data.version}',
                          style: context.bodySmall?.copyWith(
                            color: context.theme.colorScheme.onSurfaceVariant,
                          ),
                        ).paddingOnly(left: DionSpacing.sm),
                      ],
                    ),
                    ExtensionMetaChips(
                      purposes: extensionPurposes(
                        extension!.extensionKinds,
                        extension!.data.mediaType,
                      ),
                      languages: extension!.data.lang,
                    ).paddingSymmetric(vertical: DionSpacing.xs),
                    Text(
                      [
                        if (extension!.data.license.isNotEmpty)
                          'License: ${extension!.data.license}',
                      ].join(' • '),
                      style: context.bodySmall,
                    ),
                  ],
                ).paddingAll(10),
              ),
            ],
          ).paddingAll(30),
          const Divider(),
          Expanded(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (extension!.data.desc != null &&
                      extension!.data.desc!.isNotEmpty) ...[
                    Foldabletext(
                      extension!.data.desc ?? '',
                      style: context.bodyMedium,
                    ).paddingSymmetric(horizontal: DionSpacing.lg),
                    const Divider(),
                  ],
                  // Permissions section
                  PermissionView(extension: extension!),
                  const Divider(),
                  // Accounts section
                  AccountsView(extension: extension!),
                  const Divider(),
                  // Storage section: what the extension discloses to the
                  // runtime, with a cache-clearing action.
                  ExtensionStorageSection(extension: extension!),
                  const Divider(),
                  // Auto-add rules section (EntryProcessor extensions only)
                  if (extension!
                          .getExtensionTypeOrNull<
                            rust.ExtensionType_EntryProcessor
                          >() !=
                      null) ...[
                    AutoAddSection(extension: extension!),
                    const Divider(),
                  ],
                  // Settings section
                  for (final e in extension!.settings[SettingKind.extension_]!)
                    if (e.metadata.visible) DionRuntimeSettingView(setting: e),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class ExtensionStorageSection extends StatefulWidget {
  final Extension extension;
  const ExtensionStorageSection({super.key, required this.extension});

  @override
  State<ExtensionStorageSection> createState() =>
      _ExtensionStorageSectionState();
}

class _ExtensionStorageSectionState extends State<ExtensionStorageSection>
    with StateDisposeScopeMixin {
  rust.StorageUsage? usage;
  bool clearing = false;

  @override
  void initState() {
    super.initState();
    _loadUsage();
  }

  Future<void> _loadUsage() async {
    try {
      final u = await widget.extension.storageUsage();
      if (mounted) {
        setState(() => usage = u);
      }
    } catch (e) {
      logger.w(
        'Failed to load storage usage of ${widget.extension.id}',
        error: e,
      );
    }
  }

  Future<void> _clearCache() async {
    setState(() => clearing = true);
    try {
      await widget.extension.clearCache();
      showToast('Cache cleared', ToastKind.success);
    } catch (e) {
      logger.w('Failed to clear cache of ${widget.extension.id}', error: e);
      showToast('Failed to clear cache', ToastKind.error);
    } finally {
      if (mounted) {
        setState(() => clearing = false);
      }
    }
    await _loadUsage();
  }

  @override
  Widget build(BuildContext context) {
    final usage = this.usage;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Storage',
          style: context.titleMedium?.copyWith(
            color: context.theme.colorScheme.primary,
          ),
        ).paddingSymmetric(
          horizontal: DionSpacing.lg,
          vertical: DionSpacing.sm,
        ),
        if (usage == null)
          Text(
                'Storage usage unavailable',
                style: context.bodySmall?.copyWith(
                  color: context.theme.colorScheme.onSurfaceVariant,
                ),
              )
              .paddingSymmetric(horizontal: DionSpacing.lg)
              .paddingOnly(bottom: DionSpacing.sm)
        else ...[
          _StorageRow(
            label: 'Cache',
            description: 'Downloaded and cached data',
            bytes: usage.cache,
          ).paddingSymmetric(horizontal: DionSpacing.lg),
          _StorageRow(
            label: 'Extension',
            description: 'The installed extension itself',
            bytes: usage.extensionBytes,
          ).paddingSymmetric(horizontal: DionSpacing.lg),
          _StorageRow(
            label: 'Data',
            description: 'Settings, cookies and extension files',
            bytes: usage.data,
          ).paddingSymmetric(horizontal: DionSpacing.lg),
          DionTextbutton(
                type: ButtonType.elevated,
                onPressed: clearing || usage.cache <= 0 ? null : _clearCache,
                child: clearing
                    ? const SizedBox(
                        width: DionSpacing.lg,
                        height: DionSpacing.lg,
                        child: DionProgressBar(size: 14),
                      )
                    : const Text('Clear Cache'),
              )
              .paddingSymmetric(horizontal: DionSpacing.lg)
              .paddingOnly(top: DionSpacing.xs, bottom: DionSpacing.sm),
        ],
      ],
    );
  }
}

class _StorageRow extends StatelessWidget {
  final String label;
  final String description;
  final double bytes;

  const _StorageRow({
    required this.label,
    required this.description,
    required this.bytes,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: DionSpacing.xs),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: context.bodyMedium),
                Text(
                  description,
                  style: context.bodySmall?.copyWith(
                    color: context.theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          Text(
            formatBytes(bytes),
            style: context.bodyMedium?.copyWith(
              color: context.theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class AutoAddSection extends StatefulWidget {
  final Extension extension;
  const AutoAddSection({super.key, required this.extension});

  @override
  State<AutoAddSection> createState() => _AutoAddSectionState();
}

class _AutoAddSectionState extends State<AutoAddSection>
    with StateDisposeScopeMixin {
  late final MultiDropdownController<String> _controller;

  static const _mediaTypeItems = [
    (rust.MediaType.book, 'Books'),
    (rust.MediaType.comic, 'Comics'),
    (rust.MediaType.video, 'Video'),
    (rust.MediaType.audio, 'Audio'),
  ];

  @override
  void initState() {
    super.initState();
    _controller = MultiDropdownController<String>()..disposedBy(scope);
    _controller.setItems([
      MultiDropdownItem<String>(value: autoAddTokenAll, label: 'All sources'),
      for (final (type, label) in _mediaTypeItems)
        MultiDropdownItem<String>(
          value: autoAddTokenForMediaType(type),
          label: label,
        ),
      ...locate<ExtensionService>()
          .getExtensions()
          .where(
            (ext) =>
                ext.id != widget.extension.id &&
                ext
                        .getExtensionTypeOrNull<
                          rust.ExtensionType_EntryProvider
                        >() !=
                    null,
          )
          .map(
            (ext) => MultiDropdownItem<String>(
              value: autoAddTokenForExtension(ext),
              label: ext.name,
            ),
          ),
    ]);
    _controller.selectWhere(
      (item) => widget.extension.meta.autoAddRules.contains(item.value),
    );
  }

  List<String> _enforceExclusivity(List<String> selection) {
    if (selection.length < 2) return selection;
    final hasAll = selection.contains(autoAddTokenAll);
    final hadAll = widget.extension.meta.autoAddRules.contains(autoAddTokenAll);
    if (hasAll && !hadAll) return [autoAddTokenAll];
    if (hasAll && hadAll) {
      return selection.where((e) => e != autoAddTokenAll).toList();
    }
    return selection;
  }

  Future<void> _onSelectionChange(List<String> selection) async {
    final rules = _enforceExclusivity(selection);
    // Reflect exclusivity back into the dropdown state.
    _controller.deselectWhere((item) => !rules.contains(item.value));

    final oldRules = widget.extension.meta.autoAddRules;
    final unchanged =
        oldRules.length == rules.length && oldRules.toSet().containsAll(rules);
    if (unchanged) return;
    widget.extension.meta = widget.extension.meta.copyWith(autoAddRules: rules);

    final delta = await newlyMatchingEntries(widget.extension, oldRules);
    if (!mounted || delta.isEmpty) return;
    final apply = await showDialog<bool>(
      context: context,
      builder: (context) => DionAlertDialog(
        title: const Text('Add to existing entries?'),
        content: Text(
          "${widget.extension.name}'s auto-add rule now matches "
          '${delta.length} library ${delta.length == 1 ? 'entry' : 'entries'} '
          'it is not attached to yet. Add it to them?',
        ),
        actions: [
          DionTextbutton(
            type: ButtonType.ghost,
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Not now'),
          ),
          DionTextbutton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Add'),
          ),
        ],
      ),
    );
    if (apply != true) return;
    final count = await backfillAutoAdd(widget.extension);
    logger.i(
      'Backfilled ${widget.extension.id} into $count entries after rule change',
    );
    showToast(
      'Added ${widget.extension.name} to $count '
      '${count == 1 ? 'entry' : 'entries'}',
      ToastKind.success,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Auto-Add',
          style: context.titleMedium?.copyWith(
            color: context.theme.colorScheme.primary,
          ),
        ).paddingSymmetric(
          horizontal: DionSpacing.lg,
          vertical: DionSpacing.sm,
        ),
        Text(
              'Automatically add ${widget.extension.name} when saving entries '
              'from the selected sources. Leave empty to never add it '
              'automatically.',
              style: context.bodySmall?.copyWith(
                color: context.theme.colorScheme.onSurfaceVariant,
              ),
            )
            .paddingSymmetric(horizontal: DionSpacing.lg)
            .paddingOnly(bottom: DionSpacing.sm),
        DionMultiDropdown<String>(
          controller: _controller,
          buttonType: ButtonType.elevated,
          trailing: Icon(
            Icons.arrow_drop_down,
            color: context.theme.colorScheme.onSurfaceVariant,
          ),
          defaultItem: Text(
            'Never add automatically',
            style: context.bodyMedium?.copyWith(
              color: context.theme.colorScheme.onSurfaceVariant,
            ),
          ),
          onSelectionChange: _onSelectionChange,
        ).paddingSymmetric(
          horizontal: DionSpacing.lg,
          vertical: DionSpacing.xs,
        ),
      ],
    );
  }
}
