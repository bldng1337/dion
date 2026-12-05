import 'package:dionysos/data/settings/settings.dart';
import 'package:dionysos/utils/design_tokens.dart';
import 'package:dionysos/widgets/dropdown/single_dropdown.dart';
import 'package:dionysos/widgets/settings/setting_tile_wrapper.dart';
import 'package:flutter/material.dart';

/// A dropdown setting with a clean, minimal design.
///
/// Shows the title with a dropdown selector on the right.
class SettingDropdown<T> extends StatelessWidget {
  final String title;
  final String? description;
  final IconData? icon;
  final Setting<T, EnumMetaData<T>> setting;

  const SettingDropdown({
    super.key,
    required this.setting,
    required this.title,
    this.description,
    this.icon,
  });

  @override
  Widget build(BuildContext context) {
    final items = setting.metadata.values
        .map((e) => DionDropdownItem<T>(label: e.name, value: e.value))
        .toList();

    return ListenableBuilder(
      listenable: setting,
      builder: (context, child) {
        // A value the options do not know (e.g. from a newer version) is
        // shown as no selection; viewing the setting must not overwrite it.
        final value = setting.value;
        final tile = _SettingDropdownTile<T>(
          title: title,
          description: description,
          icon: icon,
          items: items,
          value: items.any((item) => item.value == value) ? value : null,
          onChanged: (value) {
            if (value == null) {
              try {
                setting.value = setting.intialValue;
              } catch (_) {}
            } else {
              setting.value = value;
            }
          },
        );

        if (description != null) {
          return Tooltip(message: description, child: tile);
        }
        return tile;
      },
    );
  }
}

class _SettingDropdownTile<T> extends StatelessWidget {
  final String title;
  final String? description;
  final IconData? icon;
  final List<DionDropdownItem<T>> items;
  final T? value;
  final ValueChanged<T?> onChanged;

  const _SettingDropdownTile({
    required this.title,
    this.description,
    this.icon,
    required this.items,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    // Merge the row into one semantics node so the dropdown is announced
    // together with its name (e.g. "Reader Mode, paginated") instead of
    // the texts floating up into the surrounding section.
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: DionSpacing.lg,
          vertical: DionSpacing.md,
        ),
        child: SettingRow(
          icon: icon,
          title: title,
          subtitle: description,
          control: DionDropdown<T>(
            items: items,
            value: value,
            isExpanded: true,
            onChanged: onChanged,
          ),
        ),
      ),
    );
  }
}
