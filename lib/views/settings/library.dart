import 'package:awesome_extensions/awesome_extensions.dart';
import 'package:dionysos/data/category.dart';
import 'package:dionysos/data/settings/appsettings.dart';
import 'package:dionysos/data/settings/settings.dart';
import 'package:dionysos/service/database.dart';
import 'package:dionysos/utils/design_tokens.dart';
import 'package:dionysos/utils/observer.dart';
import 'package:dionysos/utils/safe_set_state.dart';
import 'package:dionysos/utils/service.dart';
import 'package:dionysos/utils/track_status.dart';
import 'package:dionysos/widgets/buttons/iconbutton.dart';
import 'package:dionysos/widgets/buttons/textbutton.dart';
import 'package:dionysos/widgets/dialog.dart';
import 'package:dionysos/widgets/dion_textbox.dart';
import 'package:dionysos/widgets/dropdown/single_dropdown.dart';
import 'package:dionysos/widgets/progress.dart';
import 'package:dionysos/widgets/scaffold.dart';
import 'package:dionysos/widgets/settings/setting_dropdown.dart';
import 'package:dionysos/widgets/settings/setting_numberbox.dart';
import 'package:dionysos/widgets/settings/setting_slider.dart';
import 'package:dionysos/widgets/settings/setting_title.dart';
import 'package:dionysos/widgets/settings/setting_toggle.dart';
import 'package:flutter/material.dart'
    show
        Colors,
        Icons,
        InkWell,
        Material,
        ReorderableListView,
        showAdaptiveDialog,
        showDialog;
import 'package:flutter/widgets.dart';
import 'package:flutter_dispose_scope/flutter_dispose_scope.dart';
import 'package:rdion_runtime/rdion_runtime.dart' show TrackStatus;

class LibrarySettings extends StatelessWidget {
  const LibrarySettings({super.key});

  @override
  Widget build(BuildContext context) {
    return NavScaff(
      child: ListView(
        padding: const EdgeInsets.only(bottom: DionSpacing.xxxl),
        children: [
          const CategorySettings(),

          SettingTitle(
            title: 'Display',
            subtitle: 'Library tab options',
            children: [
              SettingToggle(
                title: 'Show All Tab',
                description: 'Display tab showing all entries',
                setting: settings.library.showAllTab,
              ),
              SettingToggle(
                title: 'Show None Tab',
                description: 'Display tab for uncategorized entries',
                setting: settings.library.showNoneTab,
              ),
            ],
          ),
          SettingTitle(
            title: 'Ratings',
            subtitle: 'How you rate entries and group them into tiers',
            children: [
              SettingDropdown(
                title: 'Rating Step',
                description: 'Precision of the star rating on an entry',
                setting: settings.library.rating.step,
              ),
              SettingSlider<double>(
                title: 'Tier Gap',
                description:
                    'A gap of at least this size between two ratings starts '
                    'a new tier on the rating beam and the tier list',
                setting: settings.library.rating.tierGap,
                min: 0.1,
                max: 1,
                step: 0.05,
              ),
            ],
          ),
          SettingTitle(
            title: 'Auto-Refresh',
            subtitle: 'Check for new episodes in ongoing entries',
            children: [
              SettingToggle(
                title: 'Enable Auto-Refresh',
                description: 'Periodically check for new episodes',
                setting: settings.library.autoRefresh.enabled,
              ),
              SettingNumberbox<int>(
                title: 'Refresh Interval',
                description: 'Hours between checks',
                setting: settings.library.autoRefresh.interval,
                min: 1,
              ).conditional(settings.library.autoRefresh.enabled),
              SettingToggle(
                title: 'Notifications',
                description: 'Show notification when new episodes are found',
                setting: settings.library.autoRefresh.notify,
              ).conditional(settings.library.autoRefresh.enabled),
            ],
          ),
        ],
      ),
    );
  }
}

void showUpdateDialog(BuildContext context, Category category) {
  showDialog<void>(
    context: context,
    builder: (context) => _UpdateCategoryDialog(category: category),
  );
}

/// Owns its text controller so it is disposed with the dialog's widgets,
/// after the exit animation that still renders the text field.
class _UpdateCategoryDialog extends StatefulWidget {
  final Category category;
  const _UpdateCategoryDialog({required this.category});

  @override
  State<_UpdateCategoryDialog> createState() => _UpdateCategoryDialogState();
}

class _UpdateCategoryDialogState extends State<_UpdateCategoryDialog>
    with StateDisposeScopeMixin {
  late final TextEditingController controller = TextEditingController(
    text: widget.category.name,
  )..disposedBy(scope);
  late TrackStatus? trackStatus = widget.category.trackStatus;

  @override
  Widget build(BuildContext context) {
    final category = widget.category;
    return DionDialog(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('Update Category'),
          DionTextbox(controller: controller),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Tracker status',
                  style: DionTypography.bodyMedium(context.textSecondary),
                ),
              ),
              DionDropdown<TrackStatus?>(
                value: trackStatus,
                items: [
                  const DionDropdownItem(value: null, label: 'None'),
                  for (final status in TrackStatus.values)
                    DionDropdownItem(value: status, label: status.label),
                ],
                onChanged: (value) => setState(() => trackStatus = value),
              ),
            ],
          ).paddingOnly(top: DionSpacing.md),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              DionTextbutton(
                type: ButtonType.ghost,
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel'),
              ).paddingOnly(right: DionSpacing.sm),
              DionTextbutton(
                onPressed: () async {
                  final name = controller.text.trim();
                  if (name.isEmpty) return;
                  if (name != category.name ||
                      trackStatus != category.trackStatus) {
                    await locate<Database>().updateCategory(
                      category.copyWith(
                        name: name,
                        trackStatus: trackStatus,
                        clearTrackStatus: trackStatus == null,
                      ),
                    );
                  }
                  if (!context.mounted) {
                    return;
                  }
                  Navigator.pop(context);
                },
                child: const Text('Update'),
              ),
            ],
          ).paddingOnly(top: DionSpacing.md),
        ],
      ).paddingAll(15),
    );
  }
}

void showAddCategoryDialog(BuildContext context) {
  final db = locate<Database>();
  showAdaptiveDialog(
    context: context,
    builder: (context) {
      var categoryname = '';
      return DionDialog(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Add Category'),
            DionTextbox(onChanged: (value) => categoryname = value),
            DionTextbutton(
              onPressed: () async {
                await db.addCategory(categoryname);
                if (!context.mounted) {
                  return;
                }
                Navigator.pop(context);
              },
              child: const Text('Add'),
            ),
          ],
        ).paddingAll(15),
      );
    },
  );
}

class CategorySettings extends StatefulWidget {
  const CategorySettings({super.key});

  @override
  State<CategorySettings> createState() => _CategorySettingsState();
}

class _CategorySettingsState extends State<CategorySettings>
    with StateDisposeScopeMixin {
  List<Category>? categories;

  @override
  void initState() {
    super.initState();
    final db = locate<Database>();
    Observer(() async {
      final categories = await db.getCategories();
      categories.sort((a, b) => a.index.compareTo(b.index));
      safeSetState(() {
        this.categories = categories;
      });
    }, db.getListenable(DBEvent.categoryUpdated)).disposedBy(scope);
  }

  @override
  Widget build(BuildContext context) {
    final categories = this.categories;
    if (categories == null) {
      return const Padding(
        padding: EdgeInsets.all(DionSpacing.xl),
        child: Center(child: DionProgressBar()),
      );
    }

    return SettingTitle(
      title: 'Categories',
      subtitle: 'Organize your library',
      children: [
        if (categories.isEmpty)
          Padding(
            padding: const EdgeInsets.all(DionSpacing.lg),
            child: Center(
              child: Text(
                'No categories yet',
                style: DionTypography.bodySmall(context.textTertiary),
              ),
            ),
          )
        else
          _ReorderableCategoryList(
            categories: categories,
            onReorder: (oldIndex, newIndex) {
              setState(() {
                final cat = categories.removeAt(oldIndex);
                categories.insert(newIndex, cat);
                var i = 0;
                this.categories = categories
                    .map((e) => e.copyWith(index: i++))
                    .toList();
              });
              locate<Database>().updateCategories(this.categories!);
            },
            itemBuilder: (context, index) {
              final category = categories[index];
              return _CategoryTile(
                key: ValueKey(category.id),
                category: category,
                onEdit: () => showUpdateDialog(context, category),
                onDelete: () async {
                  final confirmed = await showConfirmDialog(
                    context,
                    title: 'Delete Category',
                    message:
                        'Delete "${category.name}"? Its entries stay in your '
                        'library.',
                    confirmLabel: 'Delete',
                    destructive: true,
                  );
                  if (confirmed) {
                    await locate<Database>().removeCategory(category);
                  }
                },
              );
            },
          ),
        _AddCategoryButton(onTap: () => showAddCategoryDialog(context)),
      ],
    );
  }
}

class _ReorderableCategoryList extends StatelessWidget {
  final List<Category> categories;
  final void Function(int oldIndex, int newIndex) onReorder;
  final Widget Function(BuildContext context, int index) itemBuilder;

  const _ReorderableCategoryList({
    required this.categories,
    required this.onReorder,
    required this.itemBuilder,
  });

  @override
  Widget build(BuildContext context) {
    return ReorderableListView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      buildDefaultDragHandles: false,
      onReorderItem: onReorder,
      padding: EdgeInsets.zero,
      itemCount: categories.length,
      proxyDecorator: (child, _, animation) => Material(
        color: Colors.transparent,
        elevation: 1,
        borderRadius: DionRadius.medium,
        child: child,
      ),
      itemBuilder: (context, index) => ReorderableDragStartListener(
        key: ValueKey(categories[index].id),
        index: index,
        child: itemBuilder(context, index),
      ),
    );
  }
}

class _CategoryTile extends StatelessWidget {
  final Category category;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  const _CategoryTile({
    super.key,
    required this.category,
    required this.onEdit,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: DionSpacing.lg,
        vertical: DionSpacing.sm,
      ),
      child: Row(
        children: [
          Icon(Icons.drag_indicator, size: 18, color: context.textTertiary),
          const SizedBox(width: DionSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  category.name,
                  style: DionTypography.titleSmall(context.textPrimary),
                ),
                if (category.trackStatus case final status?)
                  Text(
                    'Tracker status: ${status.label}',
                    style: DionTypography.bodySmall(context.textTertiary),
                  ),
              ],
            ),
          ),
          DionIconbutton(
            tooltip: 'Edit Category',
            onPressed: onEdit,
            icon: Icon(
              Icons.edit_outlined,
              size: 18,
              color: context.textSecondary,
            ),
          ),
          DionIconbutton(
            tooltip: 'Delete Category',
            onPressed: onDelete,
            icon: const Icon(
              Icons.delete_outline,
              size: 18,
              color: DionColors.error,
            ),
          ),
        ],
      ),
    );
  }
}

class _AddCategoryButton extends StatelessWidget {
  final VoidCallback onTap;

  const _AddCategoryButton({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: DionSpacing.lg,
            vertical: DionSpacing.md,
          ),
          child: Row(
            children: [
              const Icon(Icons.add, size: 18, color: DionColors.primary),
              const SizedBox(width: DionSpacing.md),
              Text(
                'Add Category',
                style: DionTypography.titleSmall(DionColors.primary),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
