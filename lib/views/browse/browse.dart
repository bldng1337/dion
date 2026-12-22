import 'package:awesome_extensions/awesome_extensions.dart';
import 'package:dionysos/data/entry/entry.dart';
import 'package:dionysos/data/entry/entry_detailed.dart';
import 'package:dionysos/data/entry/entry_saved.dart';
import 'package:dionysos/routes.dart';
import 'package:dionysos/service/database.dart';
import 'package:dionysos/service/extension.dart'
    hide
        ContainerType,
        CrossAxisAlignment,
        EdgeInsets,
        MainAxisAlignment,
        MainAxisSize,
        TextStyle,
        WrapAlignment;
import 'package:dionysos/utils/design_tokens.dart';
import 'package:dionysos/utils/dispose_after_frame.dart';
import 'package:dionysos/utils/observer.dart';
import 'package:dionysos/utils/open_url.dart';
import 'package:dionysos/utils/safe_set_state.dart';
import 'package:dionysos/utils/service.dart';
import 'package:dionysos/views/dialog/edit_categories.dart';
import 'package:dionysos/views/dialog/migrate.dart';
import 'package:dionysos/views/dialog/remove_from_library.dart';
import 'package:dionysos/views/settings/search_settings.dart';
import 'package:dionysos/widgets/buttons/iconbutton.dart';
import 'package:dionysos/widgets/container/card.dart';
import 'package:dionysos/widgets/context_menu.dart';
import 'package:dionysos/widgets/dynamic_grid.dart';
import 'package:dionysos/widgets/scaffold.dart';
import 'package:dionysos/widgets/searchbar.dart';
import 'package:flutter/material.dart' show Icons;
import 'package:flutter/widgets.dart';
import 'package:flutter_dispose_scope/flutter_dispose_scope.dart';
import 'package:go_router/go_router.dart';

class Browse extends StatefulWidget {
  const Browse({super.key});

  @override
  _BrowseState createState() => _BrowseState();
}

class _BrowseState extends State<Browse>
    with StateDisposeScopeMixin
    implements BrowseInterface {
  late final TextEditingController controller;
  late DataSourceController<Entry> datacontroller;
  @override
  late List<Extension> extensions;

  @override
  Future<void> refresh() async {
    if (!mounted) return;
    disposeAfterFrame(datacontroller);
    setState(() {
      datacontroller = DataSourceController<Entry>(
        extensions.map((e) => e.browse()).toList(),
      );
      datacontroller.requestMore();
    });
  }

  @override
  void dispose() {
    unregisterBrowseFeed(this);
    datacontroller.dispose();
    super.dispose();
  }

  @override
  void initState() {
    controller = TextEditingController()..disposedBy(scope);
    extensions = locate<ExtensionService>()
        .getExtensions(
          extfilter: (e) =>
              e.isenabled &&
              e.searchEnabled &&
              (e.getExtensionTypeOrNull<ExtensionType_EntryProvider>() !=
                      null ||
                  e.data.extensionType.isEmpty),
        )
        .toList(growable: false);
    datacontroller = DataSourceController<Entry>(
      extensions.map((e) => e.browse()).toList(),
    );
    registerBrowseFeed(this);
    super.initState();
  }

  @override
  Widget build(BuildContext context) {
    return NavScaff(
      title: const Text('Browse'),
      destination: homedestinations,
      actions: [
        DionIconbutton(
          tooltip: 'Search Settings',
          icon: const Icon(Icons.settings),
          onPressed: () {
            showSettingPopup(context);
          },
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DionSearchbar(
            controller: controller,
            hintText: 'Search',
            style: const WidgetStatePropertyAll(TextStyle(fontSize: 20)),
            keyboardType: TextInputType.text,
            hintStyle: WidgetStatePropertyAll(
              TextStyle(color: context.textTertiary),
            ),
            onSubmitted: (s) {
              if (s.trim().isEmpty) return;
              context.go('/search/${Uri.encodeComponent(s)}');
            },
          ).paddingAll(5),
          DynamicGrid<Entry>(
            itemBuilder: (BuildContext context, item) =>
                EntryDisplay(entry: item),
            controller: datacontroller,
          ).expanded(),
        ],
      ),
    );
  }
}

class EntryDisplay extends StatefulWidget {
  final Entry entry;
  final bool showSaved;
  const EntryDisplay({super.key, required this.entry, this.showSaved = true});

  @override
  State<EntryDisplay> createState() => _EntryDisplayState();
}

class _EntryDisplayState extends State<EntryDisplay>
    with StateDisposeScopeMixin {
  late Entry item;
  late final GlobalKey _cardKey = GlobalKey();
  @override
  void initState() {
    item = widget.entry;
    Observer(
      () {
        if (mounted) setState(() {});
      },
      locate<Database>().getListenable(DBEvent.entryUpdated),
      callOnInit: false,
    ).disposedBy(scope);
    super.initState();
  }

  @override
  void didUpdateWidget(covariant EntryDisplay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.entry, oldWidget.entry)) item = widget.entry;
  }

  @override
  Widget build(BuildContext context) {
    return ContextMenu(
      contextItems: [
        if (item is! EntryDetailed)
          ContextMenuItem(
            label: 'Load Details',
            onTap: () async {
              item = await item.toDetailed();
              safeSetState();
            },
          ),
        ContextMenuItem(
          label: 'Open in Browser',
          onTap: () async {
            await openExternalUrl(item.url);
          },
        ),
        if (item is! EntrySaved)
          ContextMenuItem(
            label: 'Add to Library',
            onTap: () async {
              item = await (await item.toDetailed()).toSaved();
              safeSetState();
            },
          ),
        if (item is EntrySaved)
          ContextMenuItem(
            label: 'Remove from Library',
            onTap: () async {
              final removed = await confirmRemoveFromLibrary(
                context,
                item as EntrySaved,
              );
              if (removed == null) return;
              // Otherwise the card keeps offering saved-entry actions.
              item = removed;
              safeSetState();
            },
          ),
        if (item is EntrySaved)
          ContextMenuItem(
            label: 'Edit Categories',
            onTap: () => showEditCategories(
              context,
              anchor: _cardAnchor(),
              entry: item as EntrySaved,
            ),
          ),
        if (item is EntrySaved)
          ContextMenuItem(
            label: 'Migrate',
            onTap: () async {
              final migrated = await showMigrateEntryPage(
                context,
                item as EntrySaved,
              );
              if (migrated != null && context.mounted) {
                item = migrated;
                setState(() {});
              }
            },
          ),
      ],
      child: EntryCard(key: _cardKey, entry: item, showSaved: widget.showSaved),
    );
  }

  /// Measure the card's rect relative to the root overlay; the categories
  /// panel positions itself statically from it (same pattern as the library
  /// picker on the detail page).
  Rect _cardAnchor() {
    final overlay = Overlay.of(context, rootOverlay: true);
    final cardBox = _cardKey.currentContext?.findRenderObject() as RenderBox?;
    final overlayBox = overlay.context.findRenderObject()! as RenderBox;
    return cardBox == null
        ? Rect.zero
        : Rect.fromPoints(
            cardBox.localToGlobal(Offset.zero, ancestor: overlayBox),
            cardBox.localToGlobal(
              cardBox.size.bottomRight(Offset.zero),
              ancestor: overlayBox,
            ),
          );
  }
}
