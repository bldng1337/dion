import 'dart:convert';

import 'package:awesome_extensions/awesome_extensions_dart.dart';
import 'package:dionysos/data/entry/entry.dart';
import 'package:dionysos/data/entry/entry_saved.dart';
import 'package:dionysos/data/source.dart';
import 'package:dionysos/main.dart';
import 'package:dionysos/views/activity.dart';
import 'package:dionysos/views/browse/browse.dart';
import 'package:dionysos/views/browse/library.dart';
import 'package:dionysos/views/browse/search.dart';
import 'package:dionysos/views/calendar.dart';
import 'package:dionysos/views/detail/detail.dart';
import 'package:dionysos/views/detail/saved_quotes.dart';
import 'package:dionysos/views/dialog/migrate.dart';
import 'package:dionysos/views/extension/extension_manager.dart';
import 'package:dionysos/views/extension/extension_view.dart';
import 'package:dionysos/views/loading.dart';
import 'package:dionysos/views/note/note_editor.dart';
import 'package:dionysos/views/settings/about.dart';
import 'package:dionysos/views/settings/appearance.dart';
import 'package:dionysos/views/settings/audio_listener.dart';
import 'package:dionysos/views/settings/developer.dart';
import 'package:dionysos/views/settings/developer/log.dart';
import 'package:dionysos/views/settings/developer/query.dart';
import 'package:dionysos/views/settings/devices.dart';
import 'package:dionysos/views/settings/downloads.dart';
import 'package:dionysos/views/settings/extension.dart';
import 'package:dionysos/views/settings/imagelist_reader.dart';
import 'package:dionysos/views/settings/library.dart';
import 'package:dionysos/views/settings/paragraph_reader.dart';
import 'package:dionysos/views/settings/periodic_jobs.dart';
import 'package:dionysos/views/settings/reader_dock.dart';
import 'package:dionysos/views/settings/settings.dart';
import 'package:dionysos/views/settings/storage.dart';
import 'package:dionysos/views/settings/sync.dart';
import 'package:dionysos/views/settings/tasks.dart';
import 'package:dionysos/views/settings/update_settings.dart';
import 'package:dionysos/views/settings/videoplayer.dart';
import 'package:dionysos/views/settings/widget_playground.dart';
import 'package:dionysos/views/stats/rating_beam.dart';
import 'package:dionysos/views/stats/stats.dart';
import 'package:dionysos/views/stats/tier_list.dart';
import 'package:dionysos/views/view/view.dart';
import 'package:dionysos/widgets/errordisplay.dart';
import 'package:dionysos/widgets/scaffold.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

final homedestinations = [
  Destination(ico: Icons.bookmark, name: 'Library', path: '/library'),
  Destination(ico: Icons.insights, name: 'Stats', path: '/stats'),
  Destination(
    ico: Icons.search,
    name: 'Browse',
    path: '/browse',
    relatedPaths: const ['/search'],
  ),
  Destination(ico: Icons.extension, name: 'Extensions', path: '/manage'),
  Destination(ico: Icons.settings, name: 'Settings', path: '/settings'),
];

GoRouter getRoutes({String initialLocation = '/'}) => GoRouter(
  navigatorKey: navigatorKey,
  extraCodec: const MyExtraCodec(),
  debugLogDiagnostics: kDebugMode,
  initialLocation: initialLocation,
  errorBuilder: (context, state) => NavScaff(
    title: const Text('Page Not Found'),
    child: ErrorDisplay(
      e: 'No page at ${state.uri}',
      logError: false,
      actions: [
        ErrorAction(
          label: 'Go to Library',
          onTap: () => context.go('/library'),
        ),
      ],
    ),
  ),
  routes: [
    GoRoute(
      path: '/',
      pageBuilder: (context, state) =>
          getTransition(context, state, const LoadingView(), title: 'Loading'),
    ),
    GoRoute(
      path: '/browse',
      pageBuilder: (context, state) =>
          getTransition(context, state, const Browse(), title: 'Browse'),
    ),
    GoRoute(
      path: '/stats',
      pageBuilder: (context, state) =>
          getTransition(context, state, const StatsView(), title: 'Stats'),
      routes: [
        GoRoute(
          path: '/activity',
          pageBuilder: (context, state) => getTransition(
            context,
            state,
            const ActivityView(),
            title: 'Activity',
          ),
        ),
        GoRoute(
          path: '/calendar',
          pageBuilder: (context, state) => getTransition(
            context,
            state,
            const ReleaseCalendarView(),
            title: 'Calendar',
          ),
        ),
        GoRoute(
          path: '/beam',
          pageBuilder: (context, state) => getTransition(
            context,
            state,
            const RatingBeamView(),
            title: 'Rating beam',
          ),
        ),
        GoRoute(
          path: '/tiers',
          pageBuilder: (context, state) => getTransition(
            context,
            state,
            const TierListView(),
            title: 'Tier list',
          ),
        ),
      ],
    ),
    // Former top-level destinations, kept for deep links.
    GoRoute(path: '/activity', redirect: (_, _) => '/stats/activity'),
    GoRoute(path: '/calendar', redirect: (_, _) => '/stats/calendar'),
    GoRoute(
      path: '/manage',
      pageBuilder: (context, state) => getTransition(
        context,
        state,
        const ExtensionManager(),
        title: 'Extensions',
      ),
    ),
    GoRoute(
      path: '/search/:query',
      pageBuilder: (context, state) => getTransition(
        context,
        state,
        const Search(),
        title: 'Search ${state.pathParameters['query'] ?? ''}'.trim(),
      ),
    ),
    GoRoute(
      path: '/extension/:id',
      pageBuilder: (context, state) => getTransition(
        context,
        state,
        const ExtensionView(),
        title: 'Extension',
      ),
    ),
    GoRoute(
      path: '/view',
      pageBuilder: (context, state) {
        // Announce the episode/chapter name to screen readers instead of a
        // generic page label. The reader is opened with [EpisodePath] extra.
        final extra = state.extra;
        final episodePath =
            extra is List<Object?> && extra.firstOrNull is EpisodePath
            ? extra.first! as EpisodePath
            : null;
        return getTransition(
          context,
          state,
          const ViewSource(),
          transition: Transition.fade,
          title: episodePath?.name ?? 'Viewer',
        );
      },
    ),
    GoRoute(
      path: '/detail',
      redirect: (context, state) {
        final extra = state.extra;
        return extra is List<Object?> && extra.firstOrNull is Entry
            ? null
            : '/library';
      },
      pageBuilder: (context, state) => getTransition(
        context,
        state,
        const Detail(),
        transition: Transition.fade,
        title: 'Details',
      ),
    ),
    GoRoute(
      path: '/quotes',
      redirect: _requireEntryExtra,
      pageBuilder: (context, state) => getTransition(
        context,
        state,
        SavedQuotesView(entry: _entryExtra(state)!),
        transition: Transition.fade,
        title: 'Saved Quotes',
      ),
    ),
    GoRoute(
      path: '/note',
      redirect: _requireEntryExtra,
      pageBuilder: (context, state) {
        final extra = state.extra! as List<Object?>;
        return getTransition(
          context,
          state,
          NoteEditorPage(
            entry: _entryExtra(state)!,
            episodeIndex: extra.length > 1 && extra[1] is int
                ? extra[1]! as int
                : null,
          ),
          transition: Transition.fade,
          title: 'Note',
        );
      },
    ),
    GoRoute(
      path: '/migrate',
      redirect: _requireEntryExtra,
      pageBuilder: (context, state) => getTransition(
        context,
        state,
        const MigrateEntryPage(),
        transition: Transition.fade,
        title: 'Migrate',
      ),
    ),
    GoRoute(
      path: '/library',
      pageBuilder: (context, state) =>
          getTransition(context, state, const Library(), title: 'Library'),
    ),
    GoRoute(
      path: '/dev',
      pageBuilder: (context, state) => getTransition(
        context,
        state,
        const DeveloperSettings(),
        title: 'Developer',
      ),
      routes: [
        GoRoute(
          path: '/logs',
          pageBuilder: (context, state) =>
              getTransition(context, state, const LogView(), title: 'Logs'),
        ),
        GoRoute(
          path: '/query',
          pageBuilder: (context, state) => getTransition(
            context,
            state,
            const QueryDebugger(),
            title: 'Query Debugger',
          ),
        ),
        GoRoute(
          path: '/widgets',
          pageBuilder: (context, state) => getTransition(
            context,
            state,
            const WidgetPlayground(),
            title: 'Widget Playground',
          ),
        ),
      ],
    ),
    GoRoute(
      path: '/settings',
      pageBuilder: (context, state) =>
          getTransition(context, state, const Settings(), title: 'Settings'),
      routes: [
        GoRoute(
          path: '/theme',
          pageBuilder: (context, state) => getTransition(
            context,
            state,
            const AppearanceSettings(),
            title: 'Theme',
          ),
        ),
        GoRoute(
          path: '/update',
          pageBuilder: (context, state) => getTransition(
            context,
            state,
            const UpdateSettings(),
            title: 'App Updates',
          ),
        ),
        GoRoute(
          path: '/paragraphreader',
          pageBuilder: (context, state) => getTransition(
            context,
            state,
            const ParagraphReaderSettings(),
            title: 'Paragraph Reader Settings',
          ),
        ),
        GoRoute(
          path: '/readerdock',
          pageBuilder: (context, state) => getTransition(
            context,
            state,
            const ReaderDockSettingsPage(),
            title: 'Reader Dock Settings',
          ),
        ),
        GoRoute(
          path: '/audiolistener',
          pageBuilder: (context, state) => getTransition(
            context,
            state,
            const AudioListenerSettings(),
            title: 'Audio Listener Settings',
          ),
        ),
        GoRoute(
          path: '/storage',
          pageBuilder: (context, state) =>
              getTransition(context, state, const Storage(), title: 'Storage'),
        ),
        GoRoute(
          path: '/downloads',
          pageBuilder: (context, state) => getTransition(
            context,
            state,
            const ManageDownloads(),
            title: 'Manage Downloads',
          ),
        ),
        GoRoute(
          path: '/imagelistreader',
          pageBuilder: (context, state) => getTransition(
            context,
            state,
            const ImageListReaderSettings(),
            title: 'Image List Reader Settings',
          ),
        ),
        GoRoute(
          path: '/videoplayer',
          pageBuilder: (context, state) => getTransition(
            context,
            state,
            const VideoPlayerSettings(),
            title: 'Video Player Settings',
          ),
        ),
        GoRoute(
          path: '/sync',
          pageBuilder: (context, state) => getTransition(
            context,
            state,
            const SyncSettings(),
            title: 'Synchronisation',
          ),
        ),
        GoRoute(
          path: '/devices',
          pageBuilder: (context, state) => getTransition(
            context,
            state,
            const DevicesSettings(),
            title: 'Devices',
          ),
        ),
        GoRoute(
          path: '/library',
          pageBuilder: (context, state) => getTransition(
            context,
            state,
            const LibrarySettings(),
            title: 'Library',
          ),
        ),
        GoRoute(
          path: '/tasks',
          pageBuilder: (context, state) => getTransition(
            context,
            state,
            const ActiveTasksSettings(),
            title: 'Active Tasks',
          ),
        ),
        GoRoute(
          path: '/periodicjobs',
          pageBuilder: (context, state) => getTransition(
            context,
            state,
            const PeriodicJobsSettings(),
            title: 'Periodic Jobs',
          ),
        ),
        GoRoute(
          path: '/extension',
          pageBuilder: (context, state) => getTransition(
            context,
            state,
            const ExtensionSettings(),
            title: 'Extension Settings',
          ),
        ),
        GoRoute(
          path: '/about',
          pageBuilder: (context, state) => getTransition(
            context,
            state,
            const AboutSettings(),
            title: 'About',
          ),
        ),
      ],
    ),
  ],
);

Page getTransition(
  BuildContext context,
  GoRouterState state,
  Widget child, {
  Transition transition = Transition.none,
  String? title,
}) {
  // Announce the page name to screen readers when the route is shown.
  final effectiveChild = title == null
      ? child
      : Semantics(
          scopesRoute: true,
          namesRoute: true,
          explicitChildNodes: true,
          label: title,
          child: child,
        );
  return switch (transition) {
    Transition.fade => CustomTransitionPage(
      key: state.pageKey,
      transitionDuration: 250.milliseconds,
      child: effectiveChild,
      transitionsBuilder: (context, animation, secondaryAnimation, child) {
        return FadeTransition(
          opacity: CurveTween(curve: Curves.easeInOutCirc).animate(animation),
          child: child,
        );
      },
    ),
    Transition.none => NoTransitionPage<void>(
      key: state.pageKey,
      child: effectiveChild,
    ),
  };
}

EntrySaved? _entryExtra(GoRouterState state) {
  final extra = state.extra;
  if (extra is! List<Object?>) return null;
  final first = extra.firstOrNull;
  return first is EntrySaved ? first : null;
}

String? _requireEntryExtra(BuildContext context, GoRouterState state) =>
    _entryExtra(state) == null ? '/library' : null;

class MyExtraCodec extends Codec<Object?, Object?> {
  /// Create a codec.
  const MyExtraCodec();
  @override
  Converter<Object?, Object?> get decoder => const _MyExtraDecoder();

  @override
  Converter<Object?, Object?> get encoder => const _MyExtraEncoder();
}

enum Transition { fade, none }

class _MyExtraDecoder extends Converter<Object?, Object?> {
  const _MyExtraDecoder();
  @override
  Object? convert(Object? input) {
    return null;
  }
}

class _MyExtraEncoder extends Converter<Object?, Object?> {
  const _MyExtraEncoder();
  @override
  Object? convert(Object? input) {
    return null;
  }
}
