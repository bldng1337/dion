import 'dart:async';
import 'dart:convert';

import 'package:awesome_extensions/awesome_extensions.dart' hide NavigatorExt;
import 'package:dionysos/data/entry/entry.dart';
import 'package:dionysos/data/settings/extension_setting.dart';
import 'package:dionysos/data/settings/settings.dart';
import 'package:dionysos/service/customui_store.dart';
import 'package:dionysos/service/database.dart';
import 'package:dionysos/service/extension.dart'
    hide Alignment, ButtonType, EdgeInsets, StackFit, WrapAlignment;
import 'package:dionysos/utils/custom_ui_tokens.dart';
import 'package:dionysos/utils/debounce.dart';
import 'package:dionysos/utils/design_tokens.dart';
import 'package:dionysos/utils/dispose_after_frame.dart';
import 'package:dionysos/utils/log.dart';
import 'package:dionysos/utils/observer.dart';
import 'package:dionysos/utils/open_url.dart';
import 'package:dionysos/utils/service.dart';
import 'package:dionysos/utils/time.dart';
import 'package:dionysos/widgets/buttons/clickable.dart';
import 'package:dionysos/widgets/buttons/textbutton.dart';
import 'package:dionysos/widgets/container/badge.dart';
import 'package:dionysos/widgets/container/card.dart';
import 'package:dionysos/widgets/container/container.dart';
import 'package:dionysos/widgets/container/listtile.dart';
import 'package:dionysos/widgets/dion_textbox.dart';
import 'package:dionysos/widgets/dropdown/single_dropdown.dart';
import 'package:dionysos/widgets/dynamic_grid.dart';
import 'package:dionysos/widgets/errordisplay.dart';
import 'package:dionysos/widgets/foldabletext.dart';
import 'package:dionysos/widgets/image.dart';
import 'package:dionysos/widgets/progress.dart';
import 'package:dionysos/widgets/settings/dion_runtime.dart';
import 'package:dionysos/widgets/stardisplay.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart'
    show Colors, Divider, Material, TextEditingController;
import 'package:flutter/widgets.dart' hide Page;
import 'package:flutter_dispose_scope/flutter_dispose_scope.dart';
import 'package:rdion_runtime/rdion_runtime.dart' as rust;

class CustomUIElement {
  final String path;
  final Extension extension;
  const CustomUIElement({required this.path, required this.extension});

  factory CustomUIElement.init({required Extension extension}) =>
      CustomUIElement(path: '', extension: extension);

  CustomUIElement child(String childPath) =>
      CustomUIElement(extension: extension, path: '$path/$childPath');

  CustomUIStore get uiStore => extension.uiStore;

  Future<void> runInteraction(rust.Interaction? interaction) async {
    if (interaction == null) return;
    switch (interaction) {
      case final rust.Interaction_WriteKey write:
        await uiStore.set(write.key, write.value);
      case final rust.Interaction_Invoke invoke:
        try {
          await extension.event(
            event: rust.EventData.invoke(
              handler: invoke.handler,
              payload: invoke.payload,
            ),
          );
        } catch (e, st) {
          logger.e(
            'Trigger "${invoke.handler}" failed at $path',
            error: e,
            stackTrace: st,
          );
        }
    }
  }
}

/// Makes [CustomUI_Image]s below it open in a fullscreen viewer, with
/// [actions] added to the viewer's buttons.
class CustomUIImageViewer extends InheritedWidget {
  final List<Widget> Function(BuildContext context, rust.Link image)? actions;

  const CustomUIImageViewer({super.key, this.actions, required super.child});

  static CustomUIImageViewer? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<CustomUIImageViewer>();

  @override
  bool updateShouldNotify(CustomUIImageViewer oldWidget) =>
      actions != oldWidget.actions;
}

class CustomUIWidget extends StatelessWidget {
  final CustomUIElement element;
  final CustomUI? ui;

  /// Whether this is a direct child of a Row or Column. `Expanded` and
  /// `Spacer` only work there; elsewhere they throw, in release builds too.
  final bool inFlex;

  const CustomUIWidget({
    super.key,
    this.ui,
    required this.element,
    this.inFlex = false,
  });
  factory CustomUIWidget.fromUI({
    required CustomUI ui,
    required Extension extension,
  }) {
    return CustomUIWidget(
      ui: ui,
      element: CustomUIElement.init(extension: extension),
    );
  }

  Widget _image(BuildContext context, CustomUI_Image img) {
    final viewer = CustomUIImageViewer.maybeOf(context);
    final actions = viewer?.actions;
    return DionImage(
      imageUrl: img.image.url,
      httpHeaders: img.image.header,
      height: img.height?.toDouble(),
      width: img.width?.toDouble(),
      hasPopup: viewer != null,
      popupActions: actions == null
          ? null
          : (context) => actions(context, img.image),
    );
  }

  /// Flex children (Expanded/Spacer) need bounded main-axis constraints,
  /// which a scroll view cannot give, so such flexes are laid out unscrolled,
  /// as are flexes the extension marked non-scrollable.
  static Widget _flexOrScroll(
    Axis axis,
    List<CustomUI> children,
    Widget flex, {
    required bool scrollable,
  }) {
    final hasFlexChild = children.any(
      (c) => c is CustomUI_Expanded || c is CustomUI_Spacer,
    );
    if (!scrollable || hasFlexChild) return flex;
    return SingleChildScrollView(scrollDirection: axis, child: flex);
  }

  @override
  Widget build(BuildContext context) {
    return switch (ui) {
      null => nil,
      final CustomUI_Text text => Text(text.text),
      final CustomUI_Image img => _image(context, img),
      final CustomUI_Link link => Text(
        link.label ?? link.link,
        style: context.bodyMedium?.copyWith(
          color: Colors.blue,
          decoration: TextDecoration.underline,
        ),
      ).onTap(() => openExternalUrl(link.link)),
      final CustomUI_Timestamp timestamp => switch (timestamp.display) {
        TimestampType.relative => Text(timestamp.timestamp.formatrelative()),
        TimestampType.absolute => Text(timestamp.timestamp.toString()),
      },
      final CustomUI_EntryCard entryCard => EntryCard(
        entry: EntryImpl(entryCard.entry, element.extension.id),
      ),
      final CustomUI_Column column => _flexOrScroll(
        Axis.vertical,
        column.children,
        Column(
          children: column.children.indexed
              .map(
                (data) => CustomUIWidget(
                  ui: data.$2,
                  element: element.child('column/${data.$1}'),
                  inFlex: true,
                ),
              )
              .toList(),
        ),
        scrollable: column.scrollable,
      ),
      final CustomUI_Row row => _flexOrScroll(
        Axis.horizontal,
        row.children,
        Row(
          children: row.children.indexed
              .map(
                (data) => CustomUIWidget(
                  ui: data.$2,
                  element: element.child('row/${data.$1}'),
                  inFlex: true,
                ),
              )
              .toList(),
        ),
        scrollable: row.scrollable,
      ),
      final CustomUI_Card card => Card(
        imageUrl: card.image.url,
        httpHeaders: card.image.header,
        bottom: ClipRect(
          child: CustomUIWidget(
            ui: card.bottom,
            element: element.child('card/bottom'),
          ).paddingAll(DionSpacing.sm),
        ),
        leadingBadges: [
          CustomUIWidget(ui: card.top, element: element.child('card/top')),
        ],
        onTap: card.onClick == null
            ? null
            : () => element.runInteraction(card.onClick),
      ),
      final CustomUI_Feed feed => CustomFeed(
        feed: feed,
        element: element.child('feed'),
      ),
      final CustomUI_Button button => DionTextbutton(
        type: button.buttonType?.toFlutter ?? ButtonType.filled,
        color: button.color.resolve(context),
        onPressed: () async {
          await element.runInteraction(button.onClick);
        },
        child: Text(button.label),
      ),
      final CustomUI_TextInput textInput => _CustomUITextInput(
        data: textInput,
        element: element.child('text'),
      ),
      final CustomUI_InlineSetting inlineSetting => CustomUISettingsView(
        data: inlineSetting,
        element: element.child('setting'),
      ),
      final CustomUI_Slot slot => CustomUISlot(
        data: slot,
        element: element.child('slot'),
      ),
      CustomUI_Spinner() => const Center(child: DionProgressBar()),
      final CustomUI_Padding padding => Padding(
        padding: padding.padding.toFlutter,
        child: CustomUIWidget(
          ui: padding.child,
          element: element.child('padding'),
        ),
      ),
      final CustomUI_Container container => DionContainer(
        type: container.containerType.toFlutter,
        color: container.color.resolve(context),
        borderColor: container.borderColor.resolve(context),
        width: container.width,
        height: container.height,
        alignment: container.alignment.toFlutter ?? Alignment.center,
        emphasized: container.emphasized ?? false,
        child: Padding(
          padding: container.padding.toFlutter ?? EdgeInsets.zero,
          child: CustomUIWidget(
            ui: container.child,
            element: element.child('container'),
          ),
        ),
      ),
      final CustomUI_Clickable clickable => Clickable(
        onTap: clickable.onClick == null
            ? null
            : () => element.runInteraction(clickable.onClick),
        onLongTap: clickable.onLongClick == null
            ? null
            : () => element.runInteraction(clickable.onLongClick),
        child: CustomUIWidget(
          ui: clickable.child,
          element: element.child('clickable'),
        ),
      ),
      final CustomUI_Expanded expanded when inFlex => Expanded(
        flex: expanded.flex,
        child: CustomUIWidget(
          ui: expanded.child,
          element: element.child('expanded'),
        ),
      ),
      final CustomUI_Expanded expanded => CustomUIWidget(
        ui: expanded.child,
        element: element.child('expanded'),
      ),
      final CustomUI_SizedBox sizedBox => SizedBox(
        width: sizedBox.width,
        height: sizedBox.height,
        child: sizedBox.child == null
            ? null
            : CustomUIWidget(
                ui: sizedBox.child,
                element: element.child('sizedbox'),
              ),
      ),
      final CustomUI_Spacer spacer when inFlex => Spacer(flex: spacer.flex),
      CustomUI_Spacer() => nil,
      final CustomUI_Wrap wrap => Wrap(
        spacing: wrap.spacing ?? 0,
        runSpacing: wrap.runSpacing ?? 0,
        alignment: wrap.alignment.toFlutter ?? WrapAlignment.start,
        children: wrap.children.indexed
            .map(
              (data) => CustomUIWidget(
                ui: data.$2,
                element: element.child('wrap/${data.$1}'),
              ),
            )
            .toList(),
      ),
      final CustomUI_Center center => Center(
        child: CustomUIWidget(
          ui: center.child,
          element: element.child('center'),
        ),
      ),
      final CustomUI_Align align => Align(
        alignment: align.alignment.toFlutter,
        child: CustomUIWidget(ui: align.child, element: element.child('align')),
      ),
      final CustomUI_Stack stack => Stack(
        alignment: stack.alignment.toFlutter ?? AlignmentDirectional.center,
        fit: stack.fit.toFlutter ?? StackFit.loose,
        children: stack.children.indexed
            .map(
              (data) => CustomUIWidget(
                ui: data.$2,
                element: element.child('stack/${data.$1}'),
              ),
            )
            .toList(),
      ),
      CustomUI_Divider() => const Divider(),
      final CustomUI_ListTile listTile => DionListTile(
        onTap: listTile.onClick == null
            ? null
            : () => element.runInteraction(listTile.onClick),
        onLongTap: listTile.onLongClick == null
            ? null
            : () => element.runInteraction(listTile.onLongClick),
        leading: listTile.leading == null
            ? null
            : CustomUIWidget(
                ui: listTile.leading,
                element: element.child('listtile/leading'),
              ),
        title: listTile.title == null
            ? null
            : CustomUIWidget(
                ui: listTile.title,
                element: element.child('listtile/title'),
              ),
        subtitle: listTile.subtitle == null
            ? null
            : CustomUIWidget(
                ui: listTile.subtitle,
                element: element.child('listtile/subtitle'),
              ),
        trailing: listTile.trailing == null
            ? null
            : CustomUIWidget(
                ui: listTile.trailing,
                element: element.child('listtile/trailing'),
              ),
      ),
      final CustomUI_Badge badge => DionBadge(
        color: badge.color.resolve(context),
        child: CustomUIWidget(ui: badge.child, element: element.child('badge')),
      ),
      final CustomUI_FoldableText foldable => Foldabletext(
        foldable.text,
        maxLines: foldable.maxLines,
        style: foldable.style.toFlutter(),
        animate: foldable.animate,
      ),
      final CustomUI_StarDisplay starDisplay => Stardisplay(
        width: 14,
        height: 14,
        fill: starDisplay.fill,
        maxstars: starDisplay.maxStars,
      ),
      final CustomUI_Dropdown dropdown => _CustomUIDropdown(
        dropdown: dropdown,
        element: element.child('dropdown'),
      ),
    };
  }
}

class CustomUISettingsView extends StatefulWidget {
  final CustomUIElement element;
  final CustomUI_InlineSetting data;
  const CustomUISettingsView({
    super.key,
    required this.data,
    required this.element,
  });

  @override
  State<CustomUISettingsView> createState() => _CustomUISettingsViewState();
}

class _CustomUISettingsViewState extends State<CustomUISettingsView> {
  Setting<dynamic, DionRuntimeSettingMetaData<dynamic>>? setting;

  @override
  void initState() {
    super.initState();
    setting = widget.element.extension.settings[widget.data.settingKind]!
        .where((e) => e.metadata.id == widget.data.settingId)
        .firstOrNull;
  }

  @override
  Widget build(BuildContext context) {
    final s = setting;
    if (s == null) {
      return Text('Setting ${widget.data.settingId} not found');
    }
    return Material(child: DionRuntimeSettingView(setting: s));
  }
}

class CustomUISlot extends StatefulWidget {
  final CustomUIElement element;
  final CustomUI_Slot data;
  const CustomUISlot({super.key, required this.data, required this.element});

  @override
  State<CustomUISlot> createState() => _CustomUISlotState();
}

class _CustomUISlotState extends State<CustomUISlot> {
  late CustomUI _content;
  _SlotError? _error;

  final List<(String, Object)> _storeTokens = [];
  final List<void Function()> _settingDisposers = [];

  bool _reloadScheduled = false;
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    _content = widget.data.child;
    _bindSubscriptions();
    // Scheduled rather than fired: a store key that already has a value
    // calls back on subscribe, and both coalesce into one load.
    _scheduleReload();
  }

  @override
  void didUpdateWidget(covariant CustomUISlot oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Compared by value: every parent rebuild carries a new list.
    if (!listEquals(oldWidget.data.subscriptions, widget.data.subscriptions) ||
        oldWidget.data.staticData != widget.data.staticData ||
        oldWidget.data.handler != widget.data.handler) {
      _unbindSubscriptions();
      _error = null;
      _content = widget.data.child;
      _bindSubscriptions();
      _scheduleReload();
    }
  }

  @override
  void dispose() {
    _unbindSubscriptions();
    super.dispose();
  }

  void _bindSubscriptions() {
    final ext = widget.element.extension;
    for (final sub in widget.data.subscriptions) {
      switch (sub.source) {
        case rust.SubscriptionSource_Store():
          _storeTokens.add((
            sub.key,
            ext.uiStore.subscribe(sub.key, _scheduleReload),
          ));
        case final rust.SubscriptionSource_Setting s:
          final setting = ext.settings[s.kind]
              ?.where((e) => e.metadata.id == sub.key)
              .firstOrNull;
          if (setting != null) {
            final observer = Observer(
              _scheduleReload,
              setting,
              callOnInit: false,
              callIndirectly: false,
            );
            _settingDisposers.add(observer.dispose);
          } else {
            // Fall back to the change bus so a Slot subscribed to a setting id
            // that has no live Setting object still rebuilds when it changes.
            final token = ext.settingChanges.subscribe(
              sub.key,
              _scheduleReload,
            );
            _settingDisposers.add(
              () => ext.settingChanges.unsubscribe(sub.key, token),
            );
          }
        case rust.SubscriptionSource_EntrySetting():
          final token = ext.settingChanges.subscribe(sub.key, _scheduleReload);
          _settingDisposers.add(
            () => ext.settingChanges.unsubscribe(sub.key, token),
          );
      }
    }
  }

  void _unbindSubscriptions() {
    final ext = widget.element.extension;
    for (final (key, token) in _storeTokens) {
      ext.uiStore.unsubscribe(key, token);
    }
    _storeTokens.clear();
    for (final disposer in _settingDisposers) {
      disposer();
    }
    _settingDisposers.clear();
    _reloadScheduled = false;
  }

  void _scheduleReload() {
    if (_reloadScheduled) return;
    _reloadScheduled = true;
    // Defer to the next microtask so two keys changing in the same tick produce
    // a single LoadSlot call with both updates visible.
    scheduleMicrotask(() {
      _reloadScheduled = false;
      if (!mounted) return;
      _fireLoadSlot();
    });
  }

  Future<Map<String, SlotValue>> _collectValues() async {
    final ext = widget.element.extension;
    final values = <String, SlotValue>{};
    for (final sub in widget.data.subscriptions) {
      switch (sub.source) {
        case rust.SubscriptionSource_Store():
          final v = ext.uiStore.get(sub.key);
          if (v != null) {
            values[sub.stateKey] = SlotValue.store(key: sub.key, value: v);
          }
        case final rust.SubscriptionSource_Setting s:
          final setting = ext.settings[s.kind]
              ?.where((e) => e.metadata.id == sub.key)
              .firstOrNull;
          if (setting != null) {
            final sv = switch (setting.value) {
              final String s => rust.SettingValue_String(data: s),
              final num n => rust.SettingValue_Number(data: n.toDouble()),
              final bool b => rust.SettingValue_Boolean(data: b),
              final List<String> l => rust.SettingValue_StringList(data: l),
              _ => throw UnimplementedError(
                'Unsupported setting value type: ${setting.value.runtimeType}',
              ),
            };
            values[sub.stateKey] = SlotValue.setting(value: sv);
          }
        case rust.SubscriptionSource_EntrySetting():
          final parsed = _parseEntrySettingKey(sub.key);

          if (parsed != null) {
            final entry = await locate<Database>().getSavedForExtension(
              parsed.$1,
              ext.data.id,
            );
            if (ext.data.id == entry?.boundExtensionId) {
              final sv = entry?.extensionSettings[parsed.$2]?.value;
              if (sv != null) {
                values[sub.stateKey] = SlotValue.setting(value: sv);
              }
              continue;
            }
            final extid = ext.data.id;
            final entryExts = entry?.entryExtensions
                .where((ext) => ext.extensionId == extid)
                .firstOrNull
                ?.extensionSettings;
            if (entryExts != null) {
              final sv = entryExts[parsed.$2]?.value;
              if (sv != null) {
                values[sub.stateKey] = SlotValue.setting(value: sv);
              }
              continue;
            }
            final sourceExts = entry?.sourceExtensions
                .where((ext) => ext.extensionId == extid)
                .firstOrNull
                ?.extensionSettings;
            if (sourceExts != null) {
              final sv = sourceExts[parsed.$2]?.value;
              if (sv != null) {
                values[sub.stateKey] = SlotValue.setting(value: sv);
              }
              continue;
            }
          }
      }
    }
    return values;
  }

  Future<void> _fireLoadSlot() async {
    // Only the latest load may apply; an older one can finish after it.
    final generation = ++_loadGeneration;
    bool isCurrent() => mounted && generation == _loadGeneration;
    try {
      final values = await _collectValues();
      if (!isCurrent()) return;
      final res = await widget.element.extension.event(
        event: rust.EventData.loadSlot(
          handler: widget.data.handler,
          staticData: widget.data.staticData,
          values: values,
        ),
      );
      if (!isCurrent()) return;
      if (res is! rust.EventResult_SlotContent) {
        throw Exception(
          'Slot handler "${widget.data.handler}" returned '
          '${res?.runtimeType ?? "null"}; expected SlotContent',
        );
      }
      setState(() {
        _content = res.customui;
        _error = null;
      });
    } catch (e, st) {
      logger.e(
        'LoadSlot "${widget.data.handler}" failed at ${widget.element.path}',
        error: e,
        stackTrace: st,
      );
      if (!isCurrent()) return;
      setState(() {
        _error = _SlotError(e, st);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final err = _error;
    if (err != null) {
      return ErrorDisplay(e: err.error, s: err.stackTrace);
    }
    return CustomUIWidget(ui: _content, element: widget.element.child('inner'));
  }
}

class _SlotError {
  final Object error;
  final StackTrace stackTrace;
  _SlotError(this.error, this.stackTrace);
}

class CustomFeed extends StatefulWidget {
  final CustomUIElement element;
  final CustomUI_Feed feed;
  const CustomFeed({super.key, required this.feed, required this.element});

  @override
  State<CustomFeed> createState() => _CustomFeedState();
}

class _CustomFeedState extends State<CustomFeed> {
  late DataSourceController<(CustomUI, int)> controller;

  void initController() {
    controller = DataSourceController([
      PageAsyncSource((index) async {
        final res = await widget.element.extension.event(
          event: rust.EventData.loadPage(
            handler: widget.feed.handler,
            data: widget.feed.data,
            page: index,
          ),
        );
        if (res is! rust.EventResult_FeedPage) {
          throw Exception(
            'Feed handler "${widget.feed.handler}" returned '
            '${res?.runtimeType ?? "null"}; expected FeedPage',
          );
        }
        final items = res.items.map((e) => (e, index)).toList();
        return res.hasMore ? Page.more(items) : Page.last(items);
      }),
    ]);
    controller.requestMore();
  }

  @override
  void initState() {
    super.initState();
    initController();
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant CustomFeed oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.feed.data != widget.feed.data ||
        oldWidget.feed.handler != widget.feed.handler) {
      disposeAfterFrame(controller);
      initController();
    }
  }

  @override
  Widget build(BuildContext context) {
    return DynamicGrid(
      controller: controller,
      itemBuilder: (context, item) => CustomUIWidget(
        element: widget.element.child('${item.$2}'),
        ui: item.$1,
      ),
    );
  }
}

class _CustomUITextInput extends StatefulWidget {
  final CustomUI_TextInput data;
  final CustomUIElement element;
  const _CustomUITextInput({required this.data, required this.element});

  @override
  State<_CustomUITextInput> createState() => _CustomUITextInputState();
}

class _CustomUITextInputState extends State<_CustomUITextInput>
    with StateDisposeScopeMixin {
  late final TextEditingController _controller = TextEditingController(
    text: widget.data.initial,
  )..disposedBy(scope);
  late String _lastCommitted = widget.data.initial ?? '';
  late final Debouncer _debounce = Debouncer(
    duration: Duration(milliseconds: widget.data.debounceMs ?? 0),
    action: _fireChange,
  )..disposedBy(scope);

  void _fireChange() {
    final interaction = widget.data.onChange;
    if (interaction == null) return;
    widget.element.runInteraction(_withValue(interaction, _controller.text));
  }

  void _fireCommit() {
    _debounce.cancel();
    _lastCommitted = _controller.text;
    final interaction = widget.data.onCommit;
    if (interaction == null) return;
    widget.element.runInteraction(_withValue(interaction, _controller.text));
  }

  rust.Interaction _withValue(rust.Interaction interaction, String text) =>
      interactionWithValue(interaction, text);

  void _onChange() {
    if ((widget.data.debounceMs ?? 0) <= 0) {
      _fireChange();
      return;
    }
    _debounce.run();
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      child: DionTextbox(
        controller: _controller,
        onChanged: (_) => _onChange(),
        onSubmitted: (_) => _fireCommit(),
        // Replaces the default unfocus on an outside tap; without it the field
        // stays focused and every later outside tap commits again.
        onTapOutside: (_) {
          FocusManager.instance.primaryFocus?.unfocus();
          if (_controller.text != _lastCommitted) _fireCommit();
        },
      ),
    );
  }
}

(EntryId, String)? _parseEntrySettingKey(String key) {
  final idx = key.indexOf(':');
  if (idx <= 0 || idx >= key.length - 1) return null;
  return (EntryId(uid: key.substring(0, idx)), key.substring(idx + 1));
}

rust.Interaction interactionWithValue(
  rust.Interaction interaction,
  String value,
) {
  final encoded = jsonEncode(value);
  return switch (interaction) {
    final rust.Interaction_WriteKey w => rust.Interaction.writeKey(
      key: w.key,
      value: encoded,
    ),
    final rust.Interaction_Invoke i => rust.Interaction.invoke(
      handler: i.handler,
      payload: encoded,
    ),
  };
}

class _CustomUIDropdown extends StatefulWidget {
  final CustomUI_Dropdown dropdown;
  final CustomUIElement element;

  const _CustomUIDropdown({required this.dropdown, required this.element});

  @override
  State<_CustomUIDropdown> createState() => _CustomUIDropdownState();
}

class _CustomUIDropdownState extends State<_CustomUIDropdown> {
  late String? _value;

  @override
  void initState() {
    super.initState();
    _value = widget.dropdown.initialValue;
  }

  @override
  void didUpdateWidget(covariant _CustomUIDropdown oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.dropdown.initialValue != widget.dropdown.initialValue) {
      _value = widget.dropdown.initialValue;
    }
  }

  Future<void> _onChanged(String? value) async {
    if (value == null) return;
    setState(() => _value = value);
    final interaction = widget.dropdown.onChange;
    if (interaction == null) return;
    await widget.element.runInteraction(
      interactionWithValue(interaction, value),
    );
  }

  @override
  Widget build(BuildContext context) {
    final items = widget.dropdown.items;
    return DionDropdown<String>(
      value: (_value == null || items.any((e) => e.value == _value))
          ? _value
          : null,
      items: items
          .map((e) => DionDropdownItem<String>(value: e.value, label: e.label))
          .toList(),
      onChanged: _onChanged,
    );
  }
}
