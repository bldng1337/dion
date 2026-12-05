import 'package:awesome_extensions/awesome_extensions.dart';
import 'package:dionysos/data/settings/settings.dart';
import 'package:dionysos/utils/design_tokens.dart';
import 'package:dionysos/utils/observer.dart';
import 'package:dionysos/widgets/dropdown/multi_dropdown.dart';
import 'package:dionysos/widgets/settings/setting_tile_wrapper.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dispose_scope/flutter_dispose_scope.dart';

class SettingsMultiDropdown<T extends Object> extends StatefulWidget {
  final String title;
  final String? description;
  final IconData? icon;
  final Setting<List<T>, dynamic> setting;
  const SettingsMultiDropdown({
    super.key,
    required this.setting,
    required this.title,
    this.description,
    this.icon,
  });

  @override
  State<SettingsMultiDropdown<T>> createState() =>
      _SettingsMultiDropdownState<T>();
}

class _SettingsMultiDropdownState<T extends Object>
    extends State<SettingsMultiDropdown<T>>
    with StateDisposeScopeMixin {
  late final MultiDropdownController<T> controller =
      MultiDropdownController<T>()..disposedBy(scope);
  late final Observer _settingObserver;

  @override
  void initState() {
    super.initState();
    _initializeController();
    // Keeps the check marks in sync when the setting changes elsewhere.
    _settingObserver = Observer(
      _initializeController,
      widget.setting,
      callOnInit: false,
    )..disposedBy(scope);
  }

  void _initializeController() {
    final metadata = widget.setting.metadata as EnumMetaData<T>;
    final items = metadata.values
        .map((e) => MultiDropdownItem<T>(label: e.name, value: e.value))
        .toList();
    controller.setItems(
      items.map((item) {
        item.selected = widget.setting.value.contains(item.value);
        return item;
      }),
    );
  }

  @override
  void didUpdateWidget(SettingsMultiDropdown<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.setting != widget.setting) {
      _settingObserver.swapListener(widget.setting);
      _initializeController();
    }
  }

  @override
  Widget build(BuildContext context) {
    final tile = ListenableBuilder(
      listenable: widget.setting,
      builder: (context, child) => Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: DionSpacing.lg,
          vertical: DionSpacing.md,
        ),
        child: SettingRow(
          icon: widget.icon,
          title: widget.title,
          titleStyle: context.titleMedium,
          control: DionMultiDropdown<T>(
            defaultItem: const Text('Select'),
            onSelectionChange: (values) {
              widget.setting.value = values;
            },
            controller: controller,
          ),
        ),
      ),
    );

    if (widget.description != null) {
      return tile.withTooltip(widget.description!);
    }
    return tile;
  }
}
