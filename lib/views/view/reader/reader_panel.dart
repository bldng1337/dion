import 'package:dionysos/data/settings/appsettings.dart';
import 'package:dionysos/utils/design_tokens.dart';
import 'package:dionysos/utils/open_url.dart';
import 'package:dionysos/widgets/buttons/iconbutton.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

typedef ReaderPanelPageBuilder = Widget Function(
  BuildContext context,
  VoidCallback? close,
);

const _tabNames = {
  ReaderPanelTab.contents: 'Contents',
  ReaderPanelTab.notes: 'Notes',
  ReaderPanelTab.display: 'Display',
  ReaderPanelTab.sound: 'Sound',
};

class ReaderPanel extends StatelessWidget {
  final Map<ReaderPanelTab, ReaderPanelPageBuilder> pages;
  final String url;
  final String? settingsPath;
  final VoidCallback? close;

  const ReaderPanel({
    super.key,
    required this.pages,
    required this.url,
    this.settingsPath,
    this.close,
  });

  @override
  Widget build(BuildContext context) {
    final selectedTab = settings.readerSettings.panel.tab;
    return ListenableBuilder(
      listenable: selectedTab,
      builder: (context, _) {
        final tab = pages.containsKey(selectedTab.value)
            ? selectedTab.value
            : pages.keys.first;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                for (final page in pages.keys)
                  Expanded(
                    child: _PanelTab(
                      label: _tabNames[page]!,
                      selected: page == tab,
                      onTap: () => selectedTab.value = page,
                    ),
                  ),
              ],
            ),
            Divider(height: 1, color: context.borderColor),
            Expanded(
              child: KeyedSubtree(
                key: ValueKey(tab),
                child: pages[tab]!(context, close),
              ),
            ),
            Divider(height: 1, color: context.borderColor),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                DionIconbutton(
                  tooltip: 'Open in Browser',
                  icon: const Icon(Icons.open_in_browser, size: 20),
                  onPressed: () => openExternalUrl(url),
                ),
                if (settingsPath case final path?)
                  DionIconbutton(
                    tooltip: 'All reader settings',
                    icon: const Icon(Icons.settings, size: 20),
                    onPressed: () => context.push(path),
                  ),
              ],
            ),
          ],
        );
      },
    );
  }
}

class _PanelTab extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _PanelTab({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      selected: selected,
      button: true,
      child: InkWell(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 44),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: selected ? DionColors.primary : Colors.transparent,
                width: 2,
              ),
            ),
          ),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: DionTypography.labelLarge(
              selected ? context.textPrimary : context.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}
