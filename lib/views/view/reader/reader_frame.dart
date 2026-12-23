import 'dart:async';

import 'package:dionysos/data/entry/entry_saved.dart';
import 'package:dionysos/data/settings/appsettings.dart';
import 'package:dionysos/data/source.dart';
import 'package:dionysos/utils/design_tokens.dart';
import 'package:dionysos/views/settings/reader_dock.dart';
import 'package:dionysos/views/view/reader/reader_dock.dart';
import 'package:dionysos/views/view/reader/reader_notes.dart';
import 'package:dionysos/views/view/reader/reader_panel.dart';
import 'package:dionysos/views/view/reader/reader_position.dart';
import 'package:dionysos/widgets/buttons/iconbutton.dart';
import 'package:dionysos/widgets/drawer.dart';
import 'package:dionysos/widgets/scaffold.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dispose_scope/flutter_dispose_scope.dart';
import 'package:go_router/go_router.dart';

class ReaderEndInset extends StatelessWidget {
  const ReaderEndInset({super.key});

  @override
  Widget build(BuildContext context) => SliverToBoxAdapter(
    child: SizedBox(height: MediaQuery.paddingOf(context).bottom),
  );
}

class ReaderFrame extends StatefulWidget {
  static const double panelWidth = 320;

  final EpisodePath episode;
  final ValueListenable<ReaderPosition> position;
  final ReaderPanelPageBuilder contents;
  final List<Widget> display;
  final List<Widget>? sound;

  final Widget Function(VoidCallback openSound)? soundIndicator;
  final String? settingsPath;
  final Future<void> Function() onToggleBookmark;
  final Future<void> Function() onOpenNote;
  final Widget? dockHeader;
  final ValueListenable<bool>? dockHeaderVisible;

  final ValueNotifier<bool>? topBarVisible;
  final Widget child;

  const ReaderFrame({
    super.key,
    required this.episode,
    required this.position,
    required this.contents,
    required this.onToggleBookmark,
    required this.onOpenNote,
    required this.child,
    this.display = const [],
    this.sound,
    this.soundIndicator,
    this.settingsPath,
    this.dockHeader,
    this.dockHeaderVisible,
    this.topBarVisible,
  });

  @override
  State<ReaderFrame> createState() => _ReaderFrameState();
}

class _ReaderFrameState extends State<ReaderFrame> with StateDisposeScopeMixin {
  final _panel = settings.readerSettings.panel;
  late final ValueNotifier<bool> _topBarVisible =
      widget.topBarVisible ?? (ValueNotifier(true)..disposedBy(scope));

  bool _onScroll(ScrollUpdateNotification notification) {
    final metrics = notification.metrics;
    final delta = notification.scrollDelta ?? 0;
    if (notification.depth != 0 || metrics.axis != Axis.vertical) return false;
    if (delta == 0) return false;
    _topBarVisible.value = delta < 0 || metrics.extentBefore <= kToolbarHeight;
    return false;
  }

  Map<ReaderPanelTab, ReaderPanelPageBuilder> get _pages {
    final episode = widget.episode;
    final onOpenNote = widget.onOpenNote;
    final display = widget.display;
    final sound = widget.sound;
    return {
      ReaderPanelTab.contents: widget.contents,
      if (episode.entry is EntrySaved)
        ReaderPanelTab.notes: (context, _) =>
            ReaderNotes(episode: episode, onEdit: onOpenNote),
      ReaderPanelTab.display: (context, _) =>
          _settingsPage([...display, const ReaderDockSettings()]),
      if (sound != null)
        ReaderPanelTab.sound: (context, _) => _settingsPage(sound),
    };
  }

  static Widget _settingsPage(List<Widget> children) => ListView(
    padding: const EdgeInsets.only(bottom: DionSpacing.lg),
    children: children,
  );

  ReaderPanel _buildPanel({VoidCallback? close}) => ReaderPanel(
    pages: _pages,
    url: widget.episode.episode.url,
    settingsPath: widget.settingsPath,
    close: close,
  );

  void _togglePanel() {
    if (context.isExpandedWindow) {
      _panel.open.value = !_panel.open.value;
    } else {
      _openSheet();
    }
  }

  void _openSound() {
    _panel.tab.value = ReaderPanelTab.sound;
    if (context.isExpandedWindow) {
      _panel.open.value = true;
    } else {
      _openSheet();
    }
  }

  void _openSheet() {
    final panel = _buildPanel(close: Navigator.of(context).pop);
    unawaited(
      showDionDrawer<void>(
        context: context,
        barrierColor: Colors.black26,
        builder: (sheetContext) => SizedBox(
          height: MediaQuery.sizeOf(sheetContext).height * 0.55,
          child: panel,
        ),
      ),
    );
  }

  Widget _buildTopBar(BuildContext context) {
    final bookmarked = widget.episode.data.bookmark;
    return SafeArea(
      bottom: false,
      child: AppBar(
        primary: false,
        automaticallyImplyLeading: false,
        titleSpacing: 0,
        leading: DionIconbutton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.pop(),
        ),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              widget.episode.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: DionTypography.titleMedium(context.textPrimary),
            ),
            Text(
              widget.episode.entry.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: DionTypography.bodySmall(context.textSecondary),
            ),
          ],
        ),
        actions: [
          ?widget.soundIndicator?.call(_openSound),
          DionIconbutton(
            tooltip: bookmarked ? 'Remove Bookmark' : 'Add Bookmark',
            icon: Icon(bookmarked ? Icons.bookmark : Icons.bookmark_border),
            onPressed: widget.onToggleBookmark,
          ),
          DionIconbutton(
            tooltip: 'Reader Panel',
            icon: const Icon(Icons.tune),
            onPressed: _togglePanel,
          ),
        ],
      ),
    );
  }

  Widget _buildCollapsingTopBar() {
    return ValueListenableBuilder(
      valueListenable: _topBarVisible,
      builder: (context, visible, topBar) => ClipRect(
        child: AnimatedAlign(
          alignment: Alignment.bottomCenter,
          heightFactor: visible ? 1 : 0,
          duration: DionDuration.normal,
          curve: Curves.easeOut,
          child: ExcludeSemantics(
            excluding: !visible,
            child: ExcludeFocus(excluding: !visible, child: topBar!),
          ),
        ),
      ),
      child: Builder(builder: _buildTopBar),
    );
  }

  Widget _buildContent(BuildContext context, double width) {
    final dock = settings.readerSettings.dock;
    final media = MediaQuery.of(context);
    final infoDock = ReaderDock(
      episode: widget.episode,
      position: widget.position,
      header: widget.dockHeader,
      headerVisible: widget.dockHeaderVisible,
    );
    return ListenableBuilder(
      listenable: Listenable.merge([dock.enabled, dock.style]),
      child: NotificationListener<ScrollUpdateNotification>(
        onNotification: _onScroll,
        child: widget.child,
      ),
      builder: (context, child) {
        final floating = dock.style.value == ReaderDockStyle.floating;
        final double bottomPadding = !dock.enabled.value
            ? media.padding.bottom
            : floating
            ? media.padding.bottom + ReaderDock.floatingInset
            : 0;
        final page = MediaQuery(
          data: media.copyWith(
            size: Size(width, media.size.height),
            padding: media.padding.copyWith(top: 0, bottom: bottomPadding),
          ),
          child: child!,
        );
        return Stack(
          children: [
            Positioned.fill(
              child: Column(
                children: [
                  Expanded(child: page),
                  if (!floating) infoDock,
                ],
              ),
            ),
            if (floating)
              Positioned(left: 0, right: 0, bottom: 0, child: infoDock),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return NavScaff(
      showNavbar: false,
      child: ListenableBuilder(
        listenable: _panel.open,
        builder: (context, _) {
          final showPanel = context.isExpandedWindow && _panel.open.value;
          return LayoutBuilder(
            builder: (context, constraints) => Column(
              children: [
                _buildCollapsingTopBar(),
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: _buildContent(
                          context,
                          constraints.maxWidth -
                              (showPanel ? ReaderFrame.panelWidth : 0),
                        ),
                      ),
                      if (showPanel)
                        Container(
                          width: ReaderFrame.panelWidth,
                          decoration: BoxDecoration(
                            border: Border(
                              left: BorderSide(color: context.borderColor),
                            ),
                          ),
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () {},
                            onLongPress: () {},
                            onHorizontalDragUpdate: (_) {},
                            onVerticalDragUpdate: (_) {},
                            child: Material(
                              color: context.surfaceMuted,
                              child: SafeArea(top: false, child: _buildPanel()),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
