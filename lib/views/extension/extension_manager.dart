import 'dart:async';
import 'dart:io';

import 'package:awesome_extensions/awesome_extensions.dart' hide NavigatorExt;
import 'package:dionysos/data/settings/appsettings.dart';
import 'package:dionysos/routes.dart';
import 'package:dionysos/service/extension.dart' as src;
import 'package:dionysos/service/extension_catalog.dart';
import 'package:dionysos/utils/design_tokens.dart';
import 'package:dionysos/utils/file_utils.dart';
import 'package:dionysos/utils/log.dart';
import 'package:dionysos/utils/safe_set_state.dart';
import 'package:dionysos/utils/service.dart';
import 'package:dionysos/utils/time.dart';
import 'package:dionysos/utils/toast.dart';
import 'package:dionysos/views/extension/extension_filter_bar.dart';
import 'package:dionysos/views/extension/extension_meta.dart';
import 'package:dionysos/views/extension/permission_dialog.dart';
import 'package:dionysos/widgets/buttons/iconbutton.dart';
import 'package:dionysos/widgets/buttons/switch.dart';
import 'package:dionysos/widgets/buttons/textbutton.dart';
import 'package:dionysos/widgets/container/listtile.dart';
import 'package:dionysos/widgets/dialog.dart';
import 'package:dionysos/widgets/dion_textbox.dart';
import 'package:dionysos/widgets/drawer.dart';
import 'package:dionysos/widgets/errordisplay.dart';
import 'package:dionysos/widgets/image.dart';
import 'package:dionysos/widgets/popupmenu.dart';
import 'package:dionysos/widgets/progress.dart';
import 'package:dionysos/widgets/scaffold.dart';
import 'package:dionysos/widgets/text_scroll.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart' show Icons, Tooltip, showDialog;
import 'package:flutter/widgets.dart';
import 'package:flutter_dispose_scope/flutter_dispose_scope.dart';
import 'package:go_router/go_router.dart';

class ExtensionManager extends StatefulWidget {
  const ExtensionManager({super.key});

  @override
  _ExtensionManagerState createState() => _ExtensionManagerState();
}

class _ExtensionManagerState extends State<ExtensionManager>
    with StateDisposeScopeMixin {
  final _extensions = locate<src.ExtensionService>();
  final _catalog = locate<ExtensionCatalogService>();
  late final _searchController = TextEditingController()..disposedBy(scope);
  late final _filters = ValueNotifier(
    ExtensionFilters(showNsfw: settings.extension.showNsfw.value),
  )..disposedBy(scope);
  late final Listenable _changes = Listenable.merge([
    _extensions,
    _catalog,
    _filters,
  ]);
  bool _busy = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_catalog.ensureFresh());
  }

  void _setFilters(ExtensionFilters next) {
    _filters.value = next;
    settings.extension.showNsfw.value = next.showNsfw;
  }

  void _clearFilters() {
    _searchController.clear();
    _setFilters(_filters.value.cleared());
  }

  List<ExtensionListing> _buildListings() => buildExtensionListings(
    installed: _extensions.getExtensions(),
    repos: _catalog.repos,
    preferredRepoUrls: _filters.value.repoUrls,
  );

  ExtensionFilterOptions _buildOptions(List<ExtensionListing> listings) =>
      ExtensionFilterOptions(
        filters: _filters.value,
        listings: listings,
        repos: _catalog.repos,
        onChanged: _setFilters,
      );

  void _openFilterSheet() {
    showDionDrawer<void>(
      context: context,
      title: const Text('Filters'),
      trailing: DionTextbutton(
        type: ButtonType.ghost,
        onPressed: _clearFilters,
        child: const Text('Clear'),
      ),
      builder: (context) => ListenableBuilder(
        listenable: _changes,
        builder: (context, _) {
          final listings = _buildListings();
          return ExtensionFilterSheet(
            options: _buildOptions(listings),
            resultCount: listings.where(_filters.value.matches).length,
          );
        },
      ),
    );
  }

  Future<void> _reloadInstalled() async {
    try {
      await _extensions.reload();
    } catch (e, stack) {
      logger.e(
        'Failed to reload installed extensions',
        error: e,
        stackTrace: stack,
      );
      safeSetState(() => _error = e);
    }
  }

  Future<void> _installFromFiles() async {
    final List<XFile> files;
    try {
      files = await openFiles(
        acceptedTypeGroups: const [
          XTypeGroup(label: 'Extensions', extensions: ['js', 'apk']),
        ],
      );
    } catch (e, stack) {
      logger.e(
        'Failed to open extension file picker',
        error: e,
        stackTrace: stack,
      );
      return;
    }
    if (files.isEmpty) return;
    safeSetState(() => _busy = true);
    var installedCount = 0;
    var updatedCount = 0;
    final failedFiles = <String>[];
    for (final file in files) {
      final knownExtensions = _extensions.getExtensions().toSet();
      final knownIds = {for (final known in knownExtensions) known.id};
      try {
        await _extensions.install(File(file.path).fileURL);
        final added = _extensions
            .getExtensions()
            .where((extension) => !knownExtensions.contains(extension))
            .firstOrNull;
        if (added != null && knownIds.contains(added.id)) {
          updatedCount++;
        } else {
          installedCount++;
        }
      } catch (e, stack) {
        logger.e(
          'Failed to install extension from ${file.path}',
          error: e,
          stackTrace: stack,
        );
        failedFiles.add(file.name);
      }
    }
    safeSetState(() => _busy = false);
    _showFileInstallToast(
      fileNames: files.map((file) => file.name).toList(),
      installedCount: installedCount,
      updatedCount: updatedCount,
      failedFiles: failedFiles,
    );
  }

  @override
  Widget build(BuildContext context) {
    final error = _error;
    return NavScaff(
      title: const DionTextScroll('Extensions'),
      actions: [
        const _CatalogStatus(),
        DionPopupMenu(
          items: [
            DionPopupMenuItem(
              label: const Text('Add repository'),
              icon: Icons.add_link,
              onTap: () => showAddRepositoryDialog(context),
            ),
            DionPopupMenuItem(
              label: const Text('Install from file'),
              icon: Icons.install_desktop,
              onTap: _installFromFiles,
            ),
            DionPopupMenuItem(
              label: const Text('Reload installed'),
              icon: Icons.refresh,
              onTap: _reloadInstalled,
            ),
          ],
          child: const _AddButtonLabel(),
        ),
      ],
      destination: homedestinations,
      child: error != null
          ? Center(
              child: ErrorDisplay(
                e: error,
                actions: [
                  ErrorAction(
                    label: 'Reload',
                    onTap: () {
                      setState(() => _error = null);
                      _reloadInstalled();
                    },
                  ),
                ],
              ),
            )
          : Stack(
              children: [
                ListenableBuilder(
                  listenable: _changes,
                  builder: (context, _) => _buildContent(),
                ),
                if (_busy)
                  const Positioned.fill(
                    child: AbsorbPointer(
                      child: Center(child: DionProgressBar()),
                    ),
                  ),
              ],
            ),
    );
  }

  Widget _buildContent() {
    if (_extensions.loading) {
      return const Center(child: DionProgressBar());
    }
    final filters = _filters.value;
    final listings = _buildListings();
    final visible = listings.where(filters.matches).toList(growable: false);
    final updates = <(src.Extension, src.RemoteExtension)>[];
    final installed = <src.Extension>[];
    final available = <ExtensionListing>[];
    for (final listing in visible) {
      final extension = listing.installed;
      if (extension == null) {
        available.add(listing);
        continue;
      }
      final update = _catalog.updateFor(extension);
      if (update == null) {
        installed.add(extension);
      } else {
        updates.add((extension, update));
      }
    }
    return Column(
      children: [
        ExtensionFilterBar(
          searchController: _searchController,
          filters: filters,
          options: _buildOptions(listings),
          onChanged: _setFilters,
          onOpenSheet: _openFilterSheet,
        ).paddingSymmetric(
          horizontal: DionSpacing.lg,
          vertical: DionSpacing.sm,
        ),
        Expanded(
          child: CustomScrollView(
            slivers: [
              if (updates.isNotEmpty) ...[
                _SectionHeader(
                  title: 'Updates',
                  count: updates.length,
                  action: updates.length < 2
                      ? null
                      : DionTextbutton(
                          type: ButtonType.elevated,
                          onPressed: () => _updateAll(updates),
                          child: const Text('Update all'),
                        ),
                ),
                SliverList.builder(
                  itemCount: updates.length,
                  itemBuilder: (context, index) {
                    final (extension, update) = updates[index];
                    return InstalledExtensionTile(
                      key: ValueKey(extension.id),
                      extension: extension,
                      update: update,
                    );
                  },
                ),
              ],
              if (installed.isNotEmpty) ...[
                _SectionHeader(title: 'Installed', count: installed.length),
                SliverList.builder(
                  itemCount: installed.length,
                  itemBuilder: (context, index) => InstalledExtensionTile(
                    key: ValueKey(installed[index].id),
                    extension: installed[index],
                  ),
                ),
              ],
              if (available.isNotEmpty) ...[
                _SectionHeader(title: 'Available', count: available.length),
                SliverList.builder(
                  itemCount: available.length,
                  itemBuilder: (context, index) => AvailableExtensionTile(
                    key: ValueKey(available[index].id),
                    listing: available[index],
                  ),
                ),
              ],
              SliverToBoxAdapter(
                child: _CatalogFooter(
                  catalog: _catalog,
                  hasAvailable: available.isNotEmpty,
                  hasResults: visible.isNotEmpty,
                  onClearFilters:
                      filters.selectionCount > 0 || filters.query.isNotEmpty
                      ? _clearFilters
                      : null,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _AddButtonLabel extends StatelessWidget {
  const _AddButtonLabel();

  @override
  Widget build(BuildContext context) {
    final color = context.theme.colorScheme.primary;
    return Semantics(
      button: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: DionSpacing.xs,
        children: [
          Icon(Icons.add, size: 20, color: color),
          Text('Add', style: DionTypography.labelLarge(color)),
        ],
      ).paddingSymmetric(horizontal: DionSpacing.lg, vertical: DionSpacing.md),
    );
  }
}

class _CatalogStatus extends StatefulWidget {
  const _CatalogStatus();

  @override
  State<_CatalogStatus> createState() => _CatalogStatusState();
}

class _CatalogStatusState extends State<_CatalogStatus>
    with StateDisposeScopeMixin {
  @override
  void initState() {
    super.initState();
    Timer.periodic(
      const Duration(minutes: 1),
      (_) => safeSetState(),
    ).disposedBy(scope);
  }

  @override
  Widget build(BuildContext context) {
    final catalog = locate<ExtensionCatalogService>();
    return ListenableBuilder(
      listenable: catalog,
      builder: (context, _) {
        final lastChecked = catalog.lastChecked;
        final status = catalog.loading
            ? 'Checking…'
            : lastChecked == null
            ? null
            : 'Checked ${lastChecked.formatrelative()}';
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (status != null && !context.isCompactWindow)
              Text(
                status,
                style: DionTypography.bodySmall(context.textSecondary),
              ),
            DionIconbutton(
              tooltip: context.isCompactWindow && status != null
                  ? 'Check for updates ($status)'
                  : 'Check for updates',
              onPressed: catalog.loading ? null : catalog.refresh,
              icon: catalog.loading
                  ? const DionProgressBar(size: 18)
                  : const Icon(Icons.refresh),
            ),
          ],
        );
      },
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String title;
  final int count;
  final Widget? action;

  const _SectionHeader({required this.title, required this.count, this.action});

  @override
  Widget build(BuildContext context) {
    return SliverToBoxAdapter(
      child:
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 40),
            child: Row(
              spacing: DionSpacing.sm,
              children: [
                Text(
                  title,
                  style: DionTypography.titleSmall(context.textPrimary),
                ),
                Text(
                  '$count',
                  style: DionTypography.bodySmall(context.textTertiary),
                ),
                const Spacer(),
                ?action,
              ],
            ),
          ).paddingOnly(
            left: DionSpacing.lg,
            right: DionSpacing.lg,
            top: DionSpacing.md,
          ),
    );
  }
}

class _CatalogFooter extends StatelessWidget {
  final ExtensionCatalogService catalog;
  final bool hasAvailable;
  final bool hasResults;
  final VoidCallback? onClearFilters;

  const _CatalogFooter({
    required this.catalog,
    required this.hasAvailable,
    required this.hasResults,
    required this.onClearFilters,
  });

  @override
  Widget build(BuildContext context) {
    final onClearFilters = this.onClearFilters;
    return Column(
      spacing: DionSpacing.md,
      children: [
        for (final repo in catalog.repos)
          if (repo.error != null)
            _FailedRepoNotice(repo: repo, onRetry: catalog.retry),
        if (catalog.repos.isEmpty) ...[
          const Text('Add a repository to find more extensions'),
          DionTextbutton(
            onPressed: () => showAddRepositoryDialog(context),
            child: const Text('Add repository'),
          ),
        ] else if (catalog.loading && !hasAvailable)
          const DionProgressBar()
        else if (!hasResults && onClearFilters != null) ...[
          const Text('No extensions match these filters'),
          DionTextbutton(
            type: ButtonType.elevated,
            onPressed: onClearFilters,
            child: const Text('Clear filters'),
          ),
        ],
      ],
    ).paddingSymmetric(horizontal: DionSpacing.lg, vertical: DionSpacing.xl);
  }
}

class _FailedRepoNotice extends StatelessWidget {
  final CatalogRepo repo;
  final Future<void> Function(String url) onRetry;

  const _FailedRepoNotice({required this.repo, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Row(
      spacing: DionSpacing.sm,
      children: [
        Icon(
          Icons.error_outline,
          size: 20,
          color: context.theme.colorScheme.error,
        ),
        Expanded(child: Text("Couldn't load ${repo.label}")),
        DionTextbutton(
          type: ButtonType.ghost,
          onPressed: () => showErrorPopup(context, e: repo.error!),
          child: const Text('Details'),
        ),
        DionTextbutton(
          type: ButtonType.elevated,
          onPressed: () => onRetry(repo.url),
          child: const Text('Retry'),
        ),
      ],
    );
  }
}

class _ExtensionTitle extends StatelessWidget {
  final String name;
  final String version;
  final bool enabled;

  const _ExtensionTitle({
    required this.name,
    required this.version,
    this.enabled = true,
  });

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: DionSpacing.sm,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          name,
          style: DionTypography.titleSmall(
            enabled ? context.textPrimary : context.textTertiary,
          ),
        ),
        Text(
          'v$version',
          style: DionTypography.bodySmall(context.textTertiary),
        ),
      ],
    );
  }
}

class _ExtensionDetails extends StatelessWidget {
  final ExtensionListing listing;
  final String? repoLabel;
  final String? notice;
  final Color? noticeColor;
  final Widget? action;

  const _ExtensionDetails({
    required this.listing,
    this.repoLabel,
    this.notice,
    this.noticeColor,
    this.action,
  });

  @override
  Widget build(BuildContext context) {
    final style = DionTypography.bodySmall(context.textSecondary);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: DionSpacing.md,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (listing.purposes.isNotEmpty)
              Row(
                mainAxisSize: MainAxisSize.min,
                spacing: DionSpacing.xs,
                children: [
                  for (final purpose in listing.purposes)
                    Tooltip(
                      message: purpose.label,
                      child: Icon(
                        purpose.icon,
                        size: 16,
                        color: context.textSecondary,
                      ),
                    ),
                ],
              ),
            if (listing.nsfw)
              Text(
                '18+',
                style: DionTypography.bodySmall(
                  context.theme.colorScheme.error,
                ),
              ),
            if (listing.languageSummary.isNotEmpty)
              Text(listing.languageSummary, style: style),
            if (repoLabel != null) Text(repoLabel!, style: style),
          ],
        ),
        if (notice != null)
          Text(
            notice!,
            style: DionTypography.bodySmall(
              noticeColor ?? context.textSecondary,
            ),
          ),
        if (action != null) action!.paddingOnly(top: DionSpacing.xs),
      ],
    );
  }
}

class InstalledExtensionTile extends StatefulWidget {
  final src.Extension extension;
  final src.RemoteExtension? update;

  const InstalledExtensionTile({
    super.key,
    required this.extension,
    this.update,
  });

  @override
  State<InstalledExtensionTile> createState() => _InstalledExtensionTileState();
}

class _InstalledExtensionTileState extends State<InstalledExtensionTile> {
  List<src.Permission> _newPermissions = const [];

  @override
  void initState() {
    super.initState();
    _loadNewPermissions();
  }

  @override
  void didUpdateWidget(InstalledExtensionTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.update != widget.update ||
        oldWidget.extension != widget.extension) {
      _newPermissions = const [];
      _loadNewPermissions();
    }
  }

  Future<void> _loadNewPermissions() async {
    final update = widget.update;
    if (update == null) return;
    try {
      final permissions = await src.newlyDeclaredPermissions(
        update,
        widget.extension,
      );
      if (update != widget.update) return;
      safeSetState(() => _newPermissions = permissions);
    } catch (e, stack) {
      logger.w(
        'Failed to compare permissions of ${update.id}',
        error: e,
        stackTrace: stack,
      );
    }
  }

  String? get _permissionNotice {
    if (_newPermissions.isEmpty) return null;
    final titles = _newPermissions.map((permission) => permission.title);
    return 'New permission${titles.length == 1 ? '' : 's'}: ${titles.join(', ')}';
  }

  void _openSettings() => context.push('/extension/${widget.extension.id}');

  @override
  Widget build(BuildContext context) {
    final extension = widget.extension;
    final update = widget.update;
    final updateButton = update == null
        ? null
        : DionTextbutton(
            onPressed: () => _installReportingFailure(
              context,
              extension: update,
              installed: extension,
            ),
            child: Text('Update to v${update.version}'),
          );
    final stacksUpdateButton = context.isCompactWindow;
    return ListenableBuilder(
      listenable: extension,
      builder: (context, _) => DionListTile(
        onTap: extension.loading ? null : extension.toggle,
        leading: Opacity(
          opacity: extension.isenabled ? 1 : 0.4,
          child: SizedBox.square(
            dimension: 36,
            child: DionImage(
              imageUrl: extension.data.icon,
              width: 36,
              height: 36,
              errorWidget: const Icon(Icons.extension, size: 28),
            ),
          ),
        ),
        title: _ExtensionTitle(
          name: extension.name,
          version: extension.data.version,
          enabled: extension.isenabled,
        ),
        subtitle: _ExtensionDetails(
          listing: ExtensionListing.installed(extension),
          notice: _permissionNotice,
          noticeColor: DionColors.warning,
          action: stacksUpdateButton ? updateButton : null,
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!stacksUpdateButton) ?updateButton,
            DionIconbutton(
              tooltip: 'Settings for ${extension.name}',
              onPressed: _openSettings,
              icon: const Icon(Icons.settings, size: 20),
            ),
            DionSwitch(
              tooltip: extension.isenabled
                  ? 'Disable ${extension.name}'
                  : 'Enable ${extension.name}',
              value: extension.isenabled,
              onChanged: extension.loading ? null : (_) => extension.toggle(),
            ),
          ],
        ),
      ),
    );
  }
}

class AvailableExtensionTile extends StatelessWidget {
  final ExtensionListing listing;

  const AvailableExtensionTile({super.key, required this.listing});

  String? get _repoLabel {
    final repos = locate<ExtensionCatalogService>().repos;
    if (repos.length < 2) return null;
    return repos
        .where((repo) => repo.extensions.contains(listing.remote))
        .firstOrNull
        ?.label;
  }

  @override
  Widget build(BuildContext context) {
    final extension = listing.remote!;
    return DionListTile(
      leading: SizedBox.square(
        dimension: 36,
        child: DionImage.fromLink(
          link: extension.cover,
          width: 36,
          height: 36,
          errorWidget: const Icon(Icons.extension, size: 28),
        ),
      ),
      title: _ExtensionTitle(name: listing.name, version: listing.version),
      subtitle: _ExtensionDetails(
        listing: listing,
        repoLabel: _repoLabel,
        notice: extension.compatible ? null : 'Not compatible with this app',
        noticeColor: context.theme.colorScheme.error,
      ),
      trailing: extension.compatible
          ? DionTextbutton(
              type: ButtonType.elevated,
              onPressed: () =>
                  _installReportingFailure(context, extension: extension),
              child: const Text('Install'),
            )
          : null,
    );
  }
}

Future<void> _updateAll(
  List<(src.Extension, src.RemoteExtension)> updates,
) async {
  var skipped = 0;
  var failed = 0;
  for (final (extension, update) in updates) {
    try {
      final permissions = await src.newlyDeclaredPermissions(update, extension);
      if (permissions.isNotEmpty) {
        skipped++;
        continue;
      }
      await update.install();
    } catch (e, stack) {
      logger.e(
        'Failed to update extension ${update.id}',
        error: e,
        stackTrace: stack,
      );
      failed++;
    }
  }
  final updated = updates.length - skipped - failed;
  final summary = [
    if (updated > 0) '$updated updated',
    if (skipped > 0) '$skipped skipped because of new permissions',
    if (failed > 0) '$failed failed',
  ].join(', ');
  showToast(
    summary,
    failed > 0
        ? src.ToastKind.error
        : skipped > 0
        ? src.ToastKind.warning
        : src.ToastKind.success,
  );
}

class _AddRepositoryDialog extends StatefulWidget {
  const _AddRepositoryDialog();

  @override
  State<_AddRepositoryDialog> createState() => _AddRepositoryDialogState();
}

class _AddRepositoryDialogState extends State<_AddRepositoryDialog>
    with StateDisposeScopeMixin {
  late final TextEditingController _controller = TextEditingController()
    ..disposedBy(scope);

  void _submit() {
    Navigator.pop(context, _controller.text.trim());
  }

  @override
  Widget build(BuildContext context) {
    return DionAlertDialog(
      title: const Text('Add Repository'),
      content: DionTextbox(
        controller: _controller,
        autofocus: true,
        hintText: 'https://...',
        onChanged: (_) => setState(() {}),
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        DionTextbutton(
          type: ButtonType.ghost,
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        DionTextbutton(
          onPressed: _controller.text.trim().isEmpty ? null : _submit,
          child: const Text('Add'),
        ),
      ],
    );
  }
}

Future<bool> _installReportingFailure(
  BuildContext context, {
  required src.RemoteExtension extension,
  src.Extension? installed,
}) async {
  try {
    return await installExtensionWithConsent(
      context,
      extension: extension,
      installed: installed,
    );
  } catch (e, stack) {
    logger.e(
      'Failed to install extension ${extension.id}',
      error: e,
      stackTrace: stack,
    );
    showToast(
      "Failed to ${installed == null ? 'install' : 'update'} "
      "'${extension.name}'",
      src.ToastKind.error,
    );
    return false;
  }
}

void _showFileInstallToast({
  required List<String> fileNames,
  required int installedCount,
  required int updatedCount,
  required List<String> failedFiles,
}) {
  final fileCount = fileNames.length;
  if (failedFiles.isEmpty) {
    if (fileCount == 1) {
      showToast(
        updatedCount > 0
            ? "Updated extension from '${fileNames.single}'"
            : "Installed extension from '${fileNames.single}'",
        src.ToastKind.success,
      );
      return;
    }
    final parts = <String>[
      if (installedCount > 0)
        'installed $installedCount extension${installedCount == 1 ? '' : 's'}',
      if (updatedCount > 0)
        'updated $updatedCount extension${updatedCount == 1 ? '' : 's'}',
    ];
    showToast('Successfully ${parts.join(' and ')}', src.ToastKind.success);
    return;
  }
  final failureMessage = failedFiles.length == 1
      ? "Failed to install '${failedFiles.single}'"
      : 'Failed to install ${failedFiles.length} extensions';
  if (installedCount + updatedCount == 0) {
    showToast(failureMessage, src.ToastKind.error);
    return;
  }
  final parts = <String>[
    if (installedCount > 0)
      'Installed $installedCount extension${installedCount == 1 ? '' : 's'}',
    if (updatedCount > 0)
      'updated $updatedCount extension${updatedCount == 1 ? '' : 's'}',
  ];
  showToast(
    '${parts.join(' and ')}, but ${failureMessage.replaceFirst('Failed', 'failed')}',
    src.ToastKind.warning,
  );
}

Future<void> showAddRepositoryDialog(BuildContext context) async {
  final res = await showDialog<String>(
    context: context,
    builder: (context) => const _AddRepositoryDialog(),
  );
  if (res == null || res.isEmpty) {
    return;
  }
  final repos = settings.extension.repositories.value;
  if (repos.contains(res)) {
    showToast('Repository already added', src.ToastKind.warning);
    return;
  }
  settings.extension.repositories.value = [...repos, res];
}
