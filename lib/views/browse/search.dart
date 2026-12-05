import 'package:awesome_extensions/awesome_extensions.dart';
import 'package:dionysos/data/entry/entry.dart';
import 'package:dionysos/routes.dart';
import 'package:dionysos/service/extension.dart' hide TextStyle;
import 'package:dionysos/utils/design_tokens.dart';
import 'package:dionysos/utils/dispose_after_frame.dart';
import 'package:dionysos/utils/service.dart';
import 'package:dionysos/views/browse/browse.dart';
import 'package:dionysos/views/settings/search_settings.dart';
import 'package:dionysos/widgets/buttons/iconbutton.dart';
import 'package:dionysos/widgets/dynamic_grid.dart';
import 'package:dionysos/widgets/scaffold.dart';
import 'package:dionysos/widgets/searchbar.dart';
import 'package:flutter/material.dart' show Icons;
import 'package:flutter/widgets.dart';
import 'package:flutter_dispose_scope/flutter_dispose_scope.dart';
import 'package:go_router/go_router.dart';

class Search extends StatefulWidget {
  const Search({super.key});

  @override
  _SearchState createState() => _SearchState();
}

class _SearchState extends State<Search>
    with StateDisposeScopeMixin
    implements BrowseInterface {
  late final TextEditingController controller;
  DataSourceController<Entry>? datacontroller;
  @override
  late List<Extension> extensions;
  String? lastquery;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final query = (GoRouterState.of(context).pathParameters['query'] ?? '')
        .trim();
    if (query == (lastquery ?? '')) return;
    lastquery = query;
    // Runs while building: no setState (a build follows anyway)
    _replaceController(query);
    datacontroller!.requestMore();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) controller.text = query;
    });
  }

  @override
  Future<void> refresh() async {
    if (!mounted || lastquery == null) return;
    await search(lastquery!);
  }

  void _replaceController(String query) {
    disposeAfterFrame(datacontroller);
    datacontroller = DataSourceController<Entry>(
      extensions.map((e) => e.search(query)).toList(),
    );
  }

  Future<void> search(String query) async {
    setState(() => _replaceController(query));
    datacontroller!.requestMore();
  }

  @override
  void dispose() {
    unregisterBrowseFeed(this);
    datacontroller?.dispose();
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
    registerBrowseFeed(this);
    super.initState();
  }

  @override
  Widget build(BuildContext context) {
    return NavScaff(
      title: const Text('Search'),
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
              final query = s.trim();
              if (query.isEmpty) {
                context.go('/browse');
                return;
              }
              context.go('/search/${Uri.encodeComponent(query)}');
            },
          ).paddingAll(5),
          if (datacontroller == null)
            // No active query (e.g. /search/ opened without a term); the
            // grid below would otherwise crash on the null controller.
            const Center(child: Text('Type something to search')).expanded()
          else
            DynamicGrid<Entry>(
              itemBuilder: (BuildContext context, item) =>
                  EntryDisplay(entry: item),
              controller: datacontroller!,
            ).expanded(),
        ],
      ),
    );
  }
}
