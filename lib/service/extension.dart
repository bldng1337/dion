import 'dart:async';

import 'package:awesome_extensions/awesome_extensions.dart';
import 'package:dionysos/data/entry/entry.dart';
import 'package:dionysos/data/entry/entry_detailed.dart';
import 'package:dionysos/data/entry/entry_saved.dart';
import 'package:dionysos/data/extension.dart';
import 'package:dionysos/data/search_settings.dart';
import 'package:dionysos/data/settings/extension_setting.dart';
import 'package:dionysos/data/settings/settings.dart';
import 'package:dionysos/data/source.dart';
import 'package:dionysos/main.dart';
import 'package:dionysos/service/customui_store.dart';
import 'package:dionysos/service/database.dart';
import 'package:dionysos/service/directoryprovider.dart';
import 'package:dionysos/service/downloads.dart';
import 'package:dionysos/service/extension.dart';
import 'package:dionysos/service/extension_library.dart';
import 'package:dionysos/service/image_store.dart';
import 'package:dionysos/service/mock_extension.dart';
import 'package:dionysos/service/mock_tracker_extension.dart';
import 'package:dionysos/utils/file_utils.dart';
import 'package:dionysos/utils/json_patch.dart';
import 'package:dionysos/utils/keyed_mutex.dart';
import 'package:dionysos/utils/log.dart';
import 'package:dionysos/utils/open_url.dart';
import 'package:dionysos/utils/service.dart';
import 'package:dionysos/utils/toast.dart';
import 'package:dionysos/utils/version.dart';
import 'package:dionysos/views/action_dialog.dart';
import 'package:dionysos/views/custom_view.dart';
import 'package:dionysos/views/dialog/auth.dart';
import 'package:dionysos/views/extension/permission_dialog.dart';
import 'package:dionysos/widgets/dynamic_grid.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart' show DialogRoute, showDialog;
import 'package:flutter/widgets.dart'
    show
        BuildContext,
        ChangeNotifier,
        CurveTween,
        Curves,
        FadeTransition,
        Navigator,
        NavigatorState,
        PageRouteBuilder,
        Route;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:go_router/go_router.dart';
import 'package:logger/logger.dart' show Level;
import 'package:pub_semver/pub_semver.dart';
import 'package:rdion_runtime/rdion_runtime.dart' as rust;

export 'package:rdion_runtime/rdion_runtime.dart'
    hide Account, Entry, EntryDetailed, Row, RustLib, Setting, resolveProxyUrl;

extension on rust.Source {
  rust.SourceType get type {
    return switch (this) {
      rust.Source_Epub() => rust.SourceType.epub,
      rust.Source_Pdf() => rust.SourceType.pdf,
      rust.Source_Imagelist() => rust.SourceType.imagelist,
      rust.Source_Video() => rust.SourceType.video,
      rust.Source_Audio() => rust.SourceType.audio,
      rust.Source_Paragraphlist() => rust.SourceType.paragraphlist,
    };
  }
}

class Account extends ChangeNotifier {
  final rust.ProxyExtension _proxy;
  final String extensionid;
  rust.Account data;
  Account(this._proxy, this.extensionid, this.data);

  String get domain => data.domain;
  String? get userName => data.userName;
  String? get cover => data.cover;
  rust.AuthData get authData => data.auth;
  rust.AuthCreds? get authCreds => data.creds;
  bool get isLoggedIn => data.creds != null;

  Extension get extension {
    return locate<ExtensionService>().getExtension(extensionid);
  }

  Future<void> logout() async {
    data = rust.Account(
      auth: data.auth,
      domain: data.domain,
      cover: data.cover,
      userName: data.userName,
    );
    await _proxy.invalidate(domain: data.domain);
    notifyListeners();
    // Persisted right away like a login, not only when the view closes.
    await extension.save();
  }

  /// Validates [creds] against a candidate account, so a failed validation
  /// does not clobber the previously working credentials in memory.
  Future<rust.Account?> validate(rust.AuthCreds creds) {
    final candidate = rust.Account(
      auth: data.auth,
      domain: data.domain,
      cover: data.cover,
      creds: creds,
      userName: data.userName,
    );
    return _proxy.validate(account: candidate);
  }

  Future<void> auth() async {
    final result = await showDialog<rust.AuthCreds?>(
      context: navigatorKey.currentContext!,
      builder: (context) => AuthDialog(account: this),
    );
    if (result == null) {
      throw Exception('Authentication cancelled');
    }
    final res = await validate(result);
    if (res == null) {
      throw Exception('Invalid credentials');
    }
    data = res;
    extension.save();
    notifyListeners();
  }
}

/// A handle to a view (popup or nav) opened by an [Extension], used to dismiss
/// it precisely via [NavigatorState.removeRoute] without affecting unrelated
/// views on the navigator stack (e.g. those owned by the app or other
/// extensions).
class _ExtensionViewHandle {
  _ExtensionViewHandle({required this.route, required this.navigator});

  final Route<dynamic> route;
  final NavigatorState navigator;
  bool _dismissed = false;

  /// Whether the view is still showing on the navigator and has not been
  /// dismissed.
  bool get isActive => !_dismissed && route.isActive;

  /// Removes the view from the navigator. Safe to call multiple times.
  void dismiss() {
    if (_dismissed) return;
    _dismissed = true;
    if (route.isActive) {
      navigator.removeRoute(route);
    }
  }
}

extension ExtensionSources on Extension {
  bool get providesSources =>
      getExtensionTypeOrNull<rust.ExtensionType_EntryProvider>()?.hasSources ??
      true;
}

class Extension extends ChangeNotifier {
  final rust.ExtensionData data;
  final rust.ProxyExtension _proxy;
  final Map<
    rust.SettingKind,
    List<Setting<dynamic, ExtensionSettingMetaData<dynamic>>>
  >
  settings;
  final List<Account> accounts;
  ExtensionMetaData _meta;
  bool isenabled;
  bool loading = false;

  /// Views (popups and navs) currently opened by this extension, in the order
  /// they were opened. Tracked so [Action_PopView] can dismiss only this
  /// extension's views, never those owned by the app or other extensions.
  final List<_ExtensionViewHandle> _activeViews = [];

  final CustomUIStore uiStore = CustomUIStore();

  final CustomUIChangeBus settingChanges = CustomUIChangeBus();

  final Map<String, void Function(String status, double? progress)>
  jobProgress = {};

  Extension(
    this.data,
    this._proxy,
    this.isenabled,
    this.settings,
    this._meta,
    this.accounts,
  );

  @override
  int get hashCode => _proxy.hashCode;

  String get id => data.id;

  ExtensionMetaData get meta => _meta;

  set meta(ExtensionMetaData value) {
    _meta = value;
    locate<Database>()
        .setExtensionMetaData(value)
        .then((_) => notifyListeners());
  }

  String get name {
    return data.name.replaceAll('-', ' ').capitalize;
  }

  bool get searchEnabled => _meta.searchEnabled;

  set searchEnabled(bool value) {
    if (_meta.searchEnabled != value) {
      meta = _meta.copyWith(searchEnabled: value);
    }
  }

  Version get version => parseVersion(data.version);

  @override
  bool operator ==(Object other) {
    // The runtimeType guard keeps alternative implementations (the debug
    // mock implements this class from another library, without the private
    // handle) out of the field access below.
    return other is Extension &&
        other.runtimeType == runtimeType &&
        other._proxy == _proxy;
  }

  T getExtensionType<T extends rust.ExtensionType>() {
    final extType = getExtensionTypeOrNull<T>();
    if (extType == null) {
      throw Exception('Extension type $T not found for extension $id');
    }
    return extType;
  }

  T? getExtensionTypeOrNull<T extends rust.ExtensionType>() {
    return data.extensionType.whereType<T>().firstOrNull;
  }

  Map<String, rust.Setting> get searchSettings => activeSearchSettings(id);

  set searchSettings(Map<String, rust.Setting> value) =>
      setActiveSearchSettings(id, value);

  DataSource<Entry> browse({rust.CancelToken? token}) {
    final db = locate<Database>();
    var fetched = 0;
    return PageAsyncSource((page) async {
        final sent = searchSettings;
        final result = await _proxy.browse(
          page: page,
          settings: sent,
          token: token,
        );
        storeReturnedSearchSettings(id, sent, result.settings);
        final res = result.entries;
        final entries = await Future.wait(
          res.content.map((entry) => EntryImpl(entry, id)).map((entry) async {
            final saved = await db.isSaved(entry);
            if (saved != null) {
              return saved;
            }
            return entry;
          }).toList(),
        );
        fetched += entries.length;
        if (res.hasnext != null && !res.hasnext!) {
          return Page.last(entries);
        }
        if (res.length != null && fetched >= res.length!) {
          return Page.last(entries);
        }
        return Page.more(entries);
      })
      ..name = name
      ..iconUrl = data.icon;
  }

  Future<void> runAction(rust.Action action, {rust.CancelToken? token}) async {
    switch (action) {
      case final rust.Action_OpenBrowser browse:
        logger.i('Opening browser for extension ${data.id}');
        await openExternalUrl(browse.url);
      case final rust.Action_Popup popup:
        final navContext = _navigatorContextOrNull();
        if (navContext == null) return;
        _trackView(
          DialogRoute<void>(
            context: navContext,
            builder: (context) => ActionDialog(popup: popup, extension: this),
          ),
        );
      case rust.Action_PopView():
        _popMostRecentView();
      case final rust.Action_Nav nav:
        final navContext = _navigatorContextOrNull();
        if (navContext == null) return;
        _trackView(
          PageRouteBuilder<void>(
            transitionDuration: const Duration(milliseconds: 250),
            reverseTransitionDuration: const Duration(milliseconds: 250),
            pageBuilder: (context, animation, secondaryAnimation) =>
                CustomUiView(
                  data: CustomUIViewData(
                    title: nav.title,
                    ui: nav.content,
                    extension: this,
                  ),
                ),
            transitionsBuilder:
                (context, animation, secondaryAnimation, child) {
                  return FadeTransition(
                    opacity: CurveTween(curve: Curves.easeInOutCirc)
                        .animate(animation),
                    child: child,
                  );
                },
          ),
        );
      case final rust.Action_NavEntry navEntry:
        final navContext = _navigatorContextOrNull();
        if (navContext == null) return;
        final detailed = navEntry.entry;
        final entry = EntryImpl(
          rust.Entry(
            id: detailed.id,
            url: detailed.url,
            title: detailed.titles.firstOrNull ?? '',
            mediaType: detailed.mediaType,
            cover: detailed.cover,
            author: detailed.author,
            rating: detailed.rating,
            views: detailed.views,
            length: detailed.length,
          ),
          id,
        );
        GoRouter.of(navContext).push('/detail', extra: [entry]);
      case final rust.Action_ShowToast toast:
        showToast(toast.message, toast.kind);
      case final rust.Action_JobProgress job:
        final report = jobProgress[job.job];
        if (report == null) {
          logger.d(
            'Extension $id reported progress for ${job.job}, which runs outside a job',
          );
          return;
        }
        report(job.status, job.progress?.clamp(0, 1).toDouble());
    }
  }

  BuildContext? _navigatorContextOrNull() {
    final context = navigatorKey.currentContext;
    if (context == null) {
      logger.w(
        'Extension action ignored: no navigator context (app not ready or '
        'running in the background)',
      );
    }
    return context;
  }

  /// Pushes [route] (a popup or nav owned by this extension) onto the navigator
  /// and tracks it so it can later be dismissed by [Action_PopView].
  void _trackView(Route<dynamic> route) {
    final navContext = _navigatorContextOrNull();
    if (navContext == null) return;
    final navigator = Navigator.of(navContext);
    final handle = _ExtensionViewHandle(route: route, navigator: navigator);
    _activeViews.add(handle);
    navigator.push<void>(route).then((_) => _activeViews.remove(handle));
  }

  /// Pops the most recently opened view created by this extension, if any.
  ///
  /// Only views created by this extension are ever considered, so views owned
  /// by the app or other extensions are never affected.
  void _popMostRecentView() {
    _activeViews.removeWhere((handle) => !handle.isActive);
    if (_activeViews.isEmpty) {
      logger.w(
        'Action_PopView requested but extension $id has no open views; ignoring.',
      );
      return;
    }
    _activeViews.removeLast().dismiss();
  }

  Future<EntryDetailed> detail(
    Entry e, {
    rust.CancelToken? token,
    bool full = false,
  }) async {
    if (e.boundExtensionId != id) {
      throw Exception(
        'Extension mismatch: expected $id, got ${e.boundExtensionId}',
      );
    }
    switch (e) {
      // Saved entries refresh from the source entry the bound extension itself
      // produced, not from the extension-mapped one, then re-fold the entry
      // extension chain over the fresh original.
      case final EntrySaved saved:
        await locate<ExtensionService>().withEntryLock(saved, () async {
          final refreshRes = full
              ? await _proxy.detail(
                  entryid: saved.original.id,
                  settings: saved.extensionSettings,
                  token: token,
                )
              : await _proxy.refresh(
                  entry: saved.original,
                  settings: saved.extensionSettings,
                  token: token,
                );
          // Other holders share this instance; a failed fold must not leave
          // it with a fresh original under the old mapped entry.
          final (previousOriginal, previousGeneration, previousSettings) = (
            saved.original,
            saved.generation,
            saved.extensionSettings,
          );
          saved.original = refreshRes.entry;
          saved.generation++;
          saved.extensionSettings = refreshRes.settings;
          try {
            await remapEntry(saved, token: token);
          } catch (_) {
            saved
              ..original = previousOriginal
              ..generation = previousGeneration
              ..extensionSettings = previousSettings;
            rethrow;
          }
        });
        return saved;
      case final EntryDetailed detail:
        final res = await _proxy.detail(
          entryid: detail.id,
          token: token,
          settings: detail.extensionSettings,
        );
        return EntryDetailedImpl(res.entry, id, res.settings);
      default:
        final res = await _proxy.detail(
          entryid: e.id,
          token: token,
          settings: {},
        );
        return EntryDetailedImpl(res.entry, id, res.settings);
    }
  }

  Future<rust.EntryDetailedResult> mapEntry(
    rust.EntryDetailed entry,
    Map<String, rust.Setting> settings, {
    rust.CancelToken? token,
  }) {
    return _proxy.mapEntry(entry: entry, settings: settings, token: token);
  }

  Future<void> remapEntry(
    EntrySaved e, {
    String? only,
    bool runMissing = true,
    rust.CancelToken? token,
  }) => remapSavedEntry(e, only: only, runMissing: runMissing, token: token);

  Future<void> recomposeEntry(EntrySaved e) {
    return locate<ExtensionService>().withEntryLock(
      e,
      () => remapSavedEntry(e, runMissing: false),
    );
  }

  Future<EntrySaved> refreshEntryExtension(
    EntrySaved e,
    Extension extension, {
    rust.CancelToken? token,
  }) async {
    final processor = extension
        .getExtensionTypeOrNull<rust.ExtensionType_EntryProcessor>();
    if (!(extension.isenabled && processor != null)) {
      logger.w(
        'Extension ${extension.id} is not enabled or does not have an EntryProcessor',
      );
      return e;
    }
    if (!processor.triggerMapEntry) {
      logger.w(
        'EntryProcessor for extension ${extension.id} is not set to trigger on mapEntry',
      );
      return e;
    }
    final ext = e.entryExtensions
        .where((ext) => ext.extensionId == extension.id)
        .firstOrNull;
    if (ext == null) {
      logger.w(
        'Entry ${e.id} does not have an extension ${extension.id} in its entryExtensions',
      );
      return e;
    }
    await locate<ExtensionService>().withEntryLock(
      e,
      () => remapEntry(e, only: extension.id, token: token),
    );
    return e;
  }

  Future<void> disable() async {
    if (!isenabled || loading) return;
    if (meta.enabled) {
      meta = meta.copyWith(enabled: false);
    }
    loading = true;
    notifyListeners();
    try {
      await _proxy.setEnabled(enabled: false);
      isenabled = false;
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    for (final handle in _activeViews) {
      handle.dismiss();
    }
    _activeViews.clear();
    uiStore.dispose();
    settingChanges.dispose();
    _proxy.dispose();
    super.dispose();
  }

  Future<void> enable() async {
    if (isenabled || loading) return;
    if (!meta.enabled) {
      meta = meta.copyWith(enabled: true);
    }
    loading = true;
    notifyListeners();
    try {
      await _proxy.setEnabled(enabled: true);
      isenabled = true;
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  Future<rust.EventResult?> event({
    required rust.EventData event,
    rust.CancelToken? token,
  }) async {
    return await _proxy.event(event: event, token: token);
  }

  Future<bool> handleUrl(String url, {rust.CancelToken? token}) async {
    return await _proxy.handleUrl(url: url, token: token);
  }

  Future<void> save() async {
    await _proxy.saveSettings();
    await _proxy.savePermissions();
    await _proxy.saveAuthState();
  }

  Future<List<rust.Permission>> getPermissions() async {
    return await _proxy.getPermissions();
  }

  Future<bool> hasPermission(rust.Permission permission) async {
    return await _proxy.hasPermission(permission: permission);
  }

  Future<void> grantPermission(rust.Permission permission) async {
    await _proxy.grantPermissions(permissions: [permission]);
    await _proxy.savePermissions();
  }

  Future<void> removePermission(rust.Permission permission) async {
    await _proxy.removePermission(permission: permission);
  }

  /// Storage the extension reports for itself, split into cache / extension
  /// bundle / data buckets.
  Future<rust.StorageUsage> storageUsage() {
    return _proxy.storageUsage();
  }

  /// Drops the runtime-managed caches (extension cache module and HTTP
  /// cache); settings, cookies and extension-written files are kept.
  Future<void> clearCache() {
    return _proxy.clearCache();
  }

  DataSource<Entry> search(String filter, {rust.CancelToken? token}) {
    final db = locate<Database>();
    var fetched = 0;
    return PageAsyncSource((page) async {
        final sent = searchSettings;
        final result = await _proxy.search(
          page: page,
          filter: filter,
          settings: sent,
          token: token,
        );
        storeReturnedSearchSettings(id, sent, result.settings);
        final res = result.entries;
        final entries = await Future.wait(
          res.content.map((entry) => EntryImpl(entry, id)).map((entry) async {
            final saved = await db.isSaved(entry);
            if (saved != null) {
              return saved;
            }
            return entry;
          }).toList(),
        );
        fetched += entries.length;
        // See browse(): res.length is the total item count, not a page count.
        if (res.hasnext != null && !res.hasnext!) {
          return Page.last(entries);
        }
        if (res.length != null && fetched >= res.length!) {
          return Page.last(entries);
        }
        return Page.more(entries);
      })
      ..name = name
      ..iconUrl = data.icon;
  }

  Future<void> onEntryActivity(
    rust.EntryActivity activity,
    EntryDetailed entry,
    Map<String, rust.Setting> settings, {
    rust.CancelToken? token,
  }) async {
    await _proxy.onEntryActivity(
      activity: activity,
      entry: entry.toRust,
      settings: settings,
      token: token,
    );
  }

  Future<SourcePath> source(EpisodePath ep, {rust.CancelToken? token}) async {
    final entry = ep.entry;
    final res = await _proxy.source(
      epid: ep.episode.id,
      token: token,
      settings: entry.extensionSettings,
    );
    if (entry is EntrySaved) {
      entry.extensionSettings =
          res.settings; //TODO: Think about possible race conditions here
      var resSource = res.source;
      for (final entryExtension in entry.sourceExtensions) {
        final extension = entryExtension.extension;
        if (extension == null) {
          continue;
        }
        final processor = extension
            .getExtensionTypeOrNull<rust.ExtensionType_SourceProcessor>();
        if (!(extension.isenabled && processor != null)) {
          continue;
        }
        if (!processor.sourcetypes.contains(resSource.type)) {
          continue;
        }
        final mapRes = await AttachedExtensionException.guard(
          extension,
          () => extension._proxy.mapSource(
            source: resSource,
            epid: ep.episode.id,
            entry: entry.toRust,
            settings: entryExtension.extensionSettings,
            token: token,
          ),
        );
        resSource = mapRes.source;
        entryExtension.extensionSettings =
            mapRes.settings; //TODO: Think about possible
      }
      return SourcePath(ep, resSource);
    }
    return SourcePath(ep, res.source);
  }

  Future<void> toggle() async {
    if (isenabled) {
      await disable();
    } else {
      await enable();
    }
  }

  static Future<Extension> fromProxy(
    rust.ProxyExtension proxy,
    Database db,
  ) async {
    rust.ExtensionData? extdata;
    try {
      extdata = await proxy.getExtensionData();
      return await _fromProxy(proxy, extdata, db);
    } catch (e, stack) {
      // Nothing owns the proxy yet, so it has to be shut down here or its
      // runtime keeps running.
      try {
        await proxy.setEnabled(enabled: false);
      } catch (e) {
        logger.w(
          'Failed to disable an extension that failed to load',
          error: e,
        );
      }
      proxy.dispose();
      Error.throwWithStackTrace(ExtensionLoadException(extdata, e), stack);
    }
  }

  static Future<Extension> _fromProxy(
    rust.ProxyExtension proxy,
    rust.ExtensionData extdata,
    Database db,
  ) async {
    // Settings init
    final Map<
      rust.SettingKind,
      List<Setting<dynamic, ExtensionSettingMetaData<dynamic>>>
    >
    settingsmap = {};
    // Kind of stopgap solution until we persist settings
    await proxy.setEnabled(enabled: true);
    for (final kind in rust.SettingKind.values) {
      final settingids = await proxy.getSettingIds(kind: kind);
      final settings = await Future.wait(
        settingids.map((id) async {
          final set = await proxy.getSetting(id: id, kind: kind);
          final setting =
              Setting<dynamic, ExtensionSettingMetaData<dynamic>>.fromValue(
                set.default_.data,
                set.value.data,
                ExtensionSettingMetaData(
                  kind,
                  proxy,
                  id,
                  set.label,
                  set.visible,
                  set.ui,
                  extdata.id,
                ),
              );
          return setting;
        }),
      );
      settingsmap[kind] = settings;
    }

    final accountsData = await proxy.getAccounts();

    final accounts = accountsData
        .map((data) => Account(proxy, extdata.id, data))
        .toList();

    final extmeta = await db.getExtensionMetaData(extdata);
    await proxy.setEnabled(enabled: extmeta.enabled);
    return Extension(
      extdata,
      proxy,
      await proxy.isEnabled(),
      settingsmap,
      extmeta,
      accounts,
    );
  }
}

class ExtensionLoadException implements Exception {
  final rust.ExtensionData? data;
  final Object cause;

  const ExtensionLoadException(this.data, this.cause);

  String get label => switch (data) {
    final data? => '"${data.name}" (${data.id}, v${data.version})',
    null => 'of unknown id',
  };

  @override
  String toString() => 'Extension $label failed to load: $cause';
}

class ExtensionNotFoundException implements Exception {
  final String id;
  const ExtensionNotFoundException(this.id);

  @override
  String toString() {
    return 'Extension $id not found';
  }
}

class AttachedExtensionException implements Exception {
  final Extension extension;
  final Object cause;
  const AttachedExtensionException(this.extension, this.cause);

  static Future<T> guard<T>(
    Extension extension,
    Future<T> Function() run,
  ) async {
    try {
      return await run();
    } catch (e, stack) {
      Error.throwWithStackTrace(
        AttachedExtensionException(extension, e),
        stack,
      );
    }
  }

  @override
  String toString() => 'Attached extension "${extension.name}" failed: $cause';
}

Future<void> remapSavedEntry(
  EntrySaved e, {
  String? only,
  bool runMissing = true,
  rust.CancelToken? token,
}) async {
  // The fold carries no ui: the source ui lives in original, each
  // extension's ui is stored on its EntryExtension.
  var doc = e.original.toJson() as Map<String, dynamic>..remove('ui');
  for (final entryExtension in e.entryExtensions) {
    final extension = entryExtension.extension;
    final processor = extension
        ?.getExtensionTypeOrNull<rust.ExtensionType_EntryProcessor>();
    if (!(extension != null && extension.isenabled && processor != null)) {
      entryExtension
        ..patch = null
        ..ui = null;
      continue;
    }
    if (!processor.triggerMapEntry) {
      entryExtension
        ..patch = null
        ..ui = null;
      continue;
    }
    var applied = false;
    if (entryExtension.extensionId != only &&
        entryExtension.patch != null &&
        entryExtension.patchGeneration == e.generation) {
      try {
        doc = applyJsonPatch(doc, entryExtension.patch!);
        applied = true;
      } catch (err, stack) {
        // Positional patch no longer fits the document (e.g. an extension
        // earlier in the chain changed): drop it and re-run below.
        logger.w(
          'Cached patch of ${entryExtension.extensionId} no longer applies '
          'to ${e.id.uid}; re-running the extension',
          error: err,
          stackTrace: stack,
        );
        entryExtension.patch = null;
      }
    }
    if (applied) {
      continue;
    }
    if (!runMissing) {
      continue;
    }
    // The map input always arrives with the ui cleared, so whatever the
    // extension returns as ui is attributable to it alone.
    final input = rust.JsonEntryDetailed.fromJson(
      Map<String, dynamic>.from(doc),
    );
    final mapRes = await AttachedExtensionException.guard(
      extension,
      () => extension.mapEntry(
        input,
        entryExtension.extensionSettings,
        token: token,
      ),
    );
    entryExtension.extensionSettings = mapRes.settings;
    entryExtension.ui = mapRes.entry.ui;
    final resultDoc = mapRes.entry.toJson() as Map<String, dynamic>
      ..remove('ui');
    entryExtension.patch = diffJson(doc, resultDoc);
    entryExtension.patchGeneration = e.generation;
    doc = resultDoc;
  }
  e.entry = rust.JsonEntryDetailed.fromJson(doc);
}

class ExtensionAdapter with ChangeNotifier {
  final _extensions = <Extension>[];
  final rust.ProxyAdapter adapter;
  final String name;

  final _ops = KeyedMutex();
  Future<void>? _pendingReload;
  ExtensionAdapter(this.name, this.adapter);

  void storeIcon(Extension ext) {
    final icon = ext.data.icon;
    unawaited(() async {
      try {
        final store = await locateAsync<ImageStoreService>();
        await store.store(ImageStoreKind.extensionIcon, icon);
      } catch (e, stack) {
        logger.w(
          'Failed to store icon of extension ${ext.id}',
          error: e,
          stackTrace: stack,
        );
      }
    }());
  }

  Future<void> reload() {
    return _pendingReload ??= _ops
        .run('ops', _reload)
        .whenComplete(() => _pendingReload = null);
  }

  Future<void> _reload() async {
    {
      final exts = await adapter.getExtensions();
      final db = await locateAsync<Database>();
      // Build the full new list before swapping so one broken extension
      // neither wipes the currently working ones nor aborts startup.
      final loaded = <Extension>[];
      for (final e in exts) {
        try {
          final extension = await Extension.fromProxy(e, db);
          loaded.add(extension);
          storeIcon(extension);
        } catch (err, stack) {
          final label = err is ExtensionLoadException
              ? err.label
              : 'of unknown id';
          logger.e(
            'Failed to load $name extension $label; skipping it',
            error: err is ExtensionLoadException ? err.cause : err,
            stackTrace: stack,
          );
        }
      }
      final old = List<Extension>.of(_extensions);
      _extensions
        ..clear()
        ..addAll(loaded);
      // Replaced instances are abandoned proxies; dispose them so their ui
      // store watchdogs, change buses and native handles do not leak.
      for (final ext in old) {
        if (!loaded.contains(ext)) {
          ext.dispose();
        }
      }
    }
  }

  DataSource<RemoteExtension> getRepoDataSource(rust.ExtensionRepo repo) {
    var fetched = 0;
    return PageAsyncSource((page) async {
      final res = await adapter.browseRepo(repo: repo, page: page);
      final data = res.content.map((e) => RemoteExtension(this, e)).toList();
      fetched += data.length;
      // See Extension.browse(): res.length is the total item count.
      if (res.hasnext != null && !res.hasnext!) {
        return Page.last(data);
      }
      if (res.length != null && fetched >= res.length!) {
        return Page.last(data);
      }
      return Page.more(data);
    });
  }

  Future<RemoteExtensionRepo> getRepo(String url) async {
    return RemoteExtensionRepo(this, await adapter.getRepo(url: url));
  }

  Future<void> install(
    String location, {
    List<rust.Permission>? grantPermissions,
  }) => _ops.run(
    'ops',
    () => _install(location, grantPermissions: grantPermissions),
  );

  Future<void> _install(
    String location, {
    List<rust.Permission>? grantPermissions,
  }) async {
    final ext = await adapter.install(location: location);
    if (grantPermissions != null && grantPermissions.isNotEmpty) {
      await ext.grantPermissions(permissions: grantPermissions);
    }
    final db = await locateAsync<Database>();
    final newext = await Extension.fromProxy(ext, db);
    if (newext.meta.removed) {
      newext.meta = newext.meta.copyWith(removed: false);
    }
    final old = _extensions
        .where((e) => e.data.id == newext.data.id)
        .firstOrNull;
    _extensions.remove(old);
    _extensions.add(newext);
    old?.dispose();
    // A multi-source Mihon package installs all of its sources, but the adapter reports only the first.
    if (name == 'mihon') await _reload();
    notifyListeners();
    storeIcon(newext);
    // An update replaced the previous icon url; collect its stored file.
    if (has<ImageStoreService>()) {
      locate<ImageStoreService>().schedulePrune();
    }
  }

  Future<void> uninstall(Extension ext) =>
      _ops.run('ops', () => _uninstall(ext));

  Future<void> _uninstall(Extension ext) async {
    await adapter.uninstall(ext: ext._proxy);
    // The runtime has forgotten the extension; whatever fails below, it must
    // not stay listed with a handle that no longer works.
    try {
      await locate<Database>().setExtensionMetaData(
        ext.meta.copyWith(removed: true),
      );
      if (has<DownloadService>()) {
        await locate<DownloadService>().deleteExtension(ext);
      }
    } finally {
      _extensions.remove(ext);
      ext.dispose();
      // Uninstalling one source of a multi-source Mihon package removes the shared APK and with it every sibling source.
      if (name == 'mihon') await _reload();
      notifyListeners();
      if (has<ImageStoreService>()) {
        locate<ImageStoreService>().schedulePrune();
      }
    }
  }
}

class RemoteExtension {
  final ExtensionAdapter adapter;
  final rust.RemoteExtension data;

  String get remoteId => data.remoteId;
  String get id => data.id;
  String get name => data.name;
  String get url => data.url;
  rust.Link? get cover => data.cover;
  String get version => data.version;
  bool get compatible => data.compatible;
  List<rust.Permission>? get permissions => data.permissions;
  List<String> get authors => data.authors;
  List<String> get lang => data.lang;
  List<String> get tags => data.tags;
  bool get nsfw => data.nsfw;
  Set<rust.MediaType> get mediaType => data.mediaType;
  List<rust.ExtensionKind> get extensionKinds => data.extensionKinds;

  RemoteExtension(this.adapter, this.data);

  Future<void> install({bool grantDeclaredPermissions = false}) async {
    await adapter.install(
      data.remoteId,
      grantPermissions: grantDeclaredPermissions ? data.permissions : null,
    );
  }
}

Future<bool> declaresNewPermissions(
  RemoteExtension remote,
  Extension inst,
) async {
  final declared = remote.permissions;
  if (declared == null || declared.isEmpty) return false;
  for (final permission in declared) {
    if (!await inst.hasPermission(permission)) return true;
  }
  return false;
}

class RemoteExtensionRepo {
  final ExtensionAdapter adapter;
  final rust.ExtensionRepo data;
  RemoteExtensionRepo(this.adapter, this.data);

  Future<void> install() async {
    await adapter.install(data.remoteId);
  }

  Future<List<RemoteExtension>> browse({int page = 1}) async {
    final res = await adapter.adapter.browseRepo(repo: data, page: page);
    return res.content.map((e) => RemoteExtension(adapter, e)).toList();
  }
}

const storage = FlutterSecureStorage(); //We just make it static as i dont want to init it multiple times or pass a ref around i dont think it really matters as we would mock ExtensionService and not this impl. If that changes the refactor should be trivial

class ExtensionService with ChangeNotifier {
  final Map<String, ExtensionAdapter> _adapters = {};
  // Inbuilt debug/test mock extensions. Present only in debug builds (see
  // [init]); survives [reload] so it is never wiped by adapter refreshes.
  final List<Extension> _mockExtensions = [];
  final KeyedMutex _entryLocks = KeyedMutex();
  bool loading = false;

  Future<T> withEntryLock<T>(EntrySaved entry, Future<T> Function() action) {
    return _entryLocks.run(entry.dbId.toString(), action);
  }

  static String _secureKey(String extensionId, String key) =>
      'ext:${extensionId.length}:$extensionId:$key';

  Future<String?> _readSecure(String extensionId, String key) async {
    final value = await storage.read(key: _secureKey(extensionId, key));
    if (value != null) {
      return value;
    }
    final legacyKey = '${extensionId}_$key';
    final ambiguous = getExtensions().any(
      (ext) => ext.id != extensionId && legacyKey.startsWith('${ext.id}_'),
    );
    if (ambiguous) {
      return null;
    }
    final legacy = await storage.read(key: legacyKey);
    if (legacy != null) {
      await storage.write(key: _secureKey(extensionId, key), value: legacy);
      await storage.delete(key: legacyKey);
    }
    return legacy;
  }

  Future<rust.ManagerClient> getClient(String adapter) async {
    final dir = await locateAsync<DirectoryProvider>();
    final managerpath = dir.extensionpath.sub('${adapter}_extensions');
    await managerpath.create(recursive: true);
    return await rust.ManagerClient.init(
      getClient: (data) async {
        final extensionPath = managerpath
            .sub('data')
            .sub(sanitizePathSegment(data.id));
        await extensionPath.create(recursive: true);
        return rust.ExtensionClient.init(
          setEntrySetting: (entryId, key, value) async {
            final db = locate<Database>();
            final entry = await db.getSavedForExtension(entryId, data.id);
            if (entry == null) {
              return;
            }
            final busKey = '${entryId.uid}:$key';
            // 1. The bound extension's per-entry settings map.
            if (entry.boundExtensionId == data.id &&
                entry.extensionSettings.containsKey(key)) {
              entry.extensionSettings[key] = entry.extensionSettings[key]!
                  .copyWith(value: value);
              await entry.save();
              _notifySettingChange(data.id, busKey);
              return;
            }
            // 2. An attached EntryProcessor extension's settings.
            final entryExt = entry.entryExtensions
                .where((ext) => ext.extensionId == data.id)
                .firstOrNull;
            final entryExts = entryExt?.extensionSettings;
            if (entryExts != null && entryExts.containsKey(key)) {
              entryExts[key] = entryExts[key]!.copyWith(value: value);
              await entry.save();
              _notifySettingChange(data.id, busKey);
              unawaited(() async {
                try {
                  await entry.extension?.refreshEntryExtension(
                    entry,
                    entryExt!.extension!,
                  );
                  await entry.save();
                } catch (e, stack) {
                  logger.e(
                    'Failed to refresh entry extension after setting change',
                    error: e,
                    stackTrace: stack,
                  );
                }
              }());
              return;
            }
            // 3. An attached SourceProcessor extension's settings.
            final sourceExts = entry.sourceExtensions
                .where((ext) => ext.extensionId == data.id)
                .firstOrNull
                ?.extensionSettings;
            if (sourceExts != null && sourceExts.containsKey(key)) {
              sourceExts[key] = sourceExts[key]!.copyWith(value: value);
              await entry.save();
              _notifySettingChange(data.id, busKey);
              return;
            }
          },
          storeSet: (key, value) {
            final ext = tryGetExtension(data.id);
            if (ext == null) {
              logger.w(
                'Extension ${data.id} not found; dropping store set for $key',
              );
              return Future.value();
            }
            return ext.uiStore.set(key, value);
          },
          loadDataSecure: (key) async {
            try {
              return await _readSecure(data.id, key) ?? '';
            } catch (e) {
              logger.e(
                'Failed to read secure data $key for extension $data',
                error: e,
              );
              return '';
            }
          },
          storeDataSecure: (String key, String value) async {
            try {
              await storage.write(key: _secureKey(data.id, key), value: value);
            } catch (e) {
              logger.e(
                'Failed to store secure data $key for extension $data',
                error: e,
              );
            }
          },
          loadData: (key) async {
            try {
              final file = containedFile(extensionPath.sub('store'), key);
              if (file == null) {
                logger.w(
                  'Extension ${data.id} tried to read outside its store: $key',
                );
                return '';
              }
              if (!await file.exists()) {
                return '';
              }
              return await file.readAsString();
            } catch (e) {
              logger.e(
                'Failed to read data $key for extension $data',
                error: e,
              );
              return '';
            }
          },
          storeData: (String key, String value) async {
            try {
              final file = containedFile(extensionPath.sub('store'), key);
              if (file == null) {
                logger.w(
                  'Extension ${data.id} tried to write outside its store: $key',
                );
                return;
              }
              await file.parent.create(recursive: true);
              await file.writeAsString(value);
            } catch (e) {
              logger.e(
                'Failed to store data $key for extension $data',
                error: e,
              );
            }
          },
          doAction: (rust.Action action) async {
            final ext = tryGetExtension(data.id);
            if (ext == null) {
              logger.w(
                'Extension ${data.id} not found; dropping action $action',
              );
              return;
            }
            await ext.runAction(action);
          },
          requestPermission:
              (rust.Permission permission, String? message) async {
                logger.i(
                  'Requesting permission $permission for extension $data',
                );
                return await requestPermissionFromUser(
                  extensionData: data,
                  permission: permission,
                  message: message,
                );
              },
          getPath: () async {
            final nativePath = extensionPath.sub('native');
            await nativePath.create(recursive: true);
            return nativePath.absolute.path;
          },
          getLibraryEntries: () => _libraryCall(
            data.id,
            'read the library',
            () => locate<ExtensionLibraryService>().entries(data.id),
          ),
          setEntryRating: (entry, rating, changedAt) => _libraryCall(
            data.id,
            'set the rating of ${entry.uid}',
            () => locate<ExtensionLibraryService>().setRating(
              data.id,
              entry,
              rating,
              changedAt,
            ),
          ),
          setEntryStatus: (entry, status, changedAt) => _libraryCall(
            data.id,
            'set the status of ${entry.uid}',
            () => locate<ExtensionLibraryService>().setStatus(
              data.id,
              entry,
              status,
              changedAt,
            ),
          ),
          importEntries: (entries) => _libraryCall(
            data.id,
            'import ${entries.length} entries',
            () => locate<ExtensionLibraryService>().import(data.id, entries),
          ),
          removeEntry: (entry) => _libraryCall(
            data.id,
            'remove ${entry.uid}',
            () => locate<ExtensionLibraryService>().remove(data.id, entry),
          ),
        );
      },
      getPath: () async {
        final nativePath = managerpath.sub('native');
        await nativePath.create(recursive: true);
        return nativePath.absolute.path;
      },
    );
  }

  static Future<T?> _libraryCall<T>(
    String extensionId,
    String what,
    Future<T> Function() call,
  ) async {
    try {
      return await call();
    } catch (e, stack) {
      logger.e(
        'Failed to $what for extension $extensionId',
        error: e,
        stackTrace: stack,
      );
      return null;
    }
  }

  Future<ExtensionService> init() async {
    await rust.RustLib.init();
    rust.runtimeLogStream().listen(_logRuntimeRecord);
    await _registerAdapter(
      'dion',
      () async => rust.ProxyAdapter.initDion(client: await getClient('dion')),
    );
    await _registerAdapter(
      'mihon',
      () async => rust.ProxyAdapter.initMihon(client: await getClient('mihon')),
    );
    await _registerAdapter(
      'lnreader',
      () async =>
          rust.ProxyAdapter.initLnreader(client: await getClient('lnreader')),
    );
    for (final adapter in _adapters.values) {
      adapter.addListener(() {
        notifyListeners();
      });
    }
    if (kDebugMode) {
      // Register an inbuilt placeholder extension so Browse/Search/the
      // Extension Manager and every reader can be exercised end-to-end
      // without a real extension installed. Tree-shaken out of release builds.
      _registerMockExtension();
    }
    await reload();
    return this;
  }

  static void _logRuntimeRecord(rust.RuntimeLogRecord record) {
    final level = switch (record.level) {
      'error' => Level.error,
      'warn' => Level.warning,
      'info' => Level.info,
      'debug' => Level.debug,
      _ => Level.trace,
    };
    logger.log(level, '[runtime ${record.target}] ${record.message}');
  }

  void _registerMockExtension() {
    if (_mockExtensions.any((e) => e.id == MockExtension.mockId)) return;
    final mock = MockExtension();
    mock.addListener(notifyListeners);
    _mockExtensions.add(mock);
    if (_mockExtensions.any((e) => e.id == MockTrackerExtension.mockId)) return;
    final tracker = MockTrackerExtension();
    tracker.addListener(notifyListeners);
    _mockExtensions.add(tracker);
  }

  Future<void> _registerAdapter(
    String name,
    Future<rust.ProxyAdapter> Function() factory,
  ) async {
    try {
      _adapters[name] = ExtensionAdapter(name, await factory());
    } catch (e, stack) {
      logger.e(
        'Failed to initialize "$name" adapter; it will be unavailable',
        error: e,
        stackTrace: stack,
      );
    }
  }

  Future<EntryDetailed> detail(
    Entry e, {
    rust.CancelToken? token,
    bool full = false,
  }) async {
    final ext = e.extension;
    if (ext == null) {
      throw Exception('Extension not found for id ${e.boundExtensionId}');
    }
    return await ext.detail(e, token: token, full: full);
  }

  Extension getExtension(String id) {
    final ext = tryGetExtension(id);
    if (ext == null) {
      throw ExtensionNotFoundException(id);
    }
    return ext;
  }

  void _notifySettingChange(String extensionId, String busKey) {
    final ext = tryGetExtension(extensionId);
    if (ext == null) {
      logger.w(
        'Extension $extensionId not found; dropping setting change for $busKey',
      );
      return;
    }
    ext.settingChanges.notify(busKey);
  }

  Iterable<Extension> getExtensions({bool Function(Extension e)? extfilter}) {
    return _adapters.values
        .expand((e) => e._extensions)
        .followedBy(_mockExtensions)
        .where((e) => extfilter == null || extfilter(e));
  }

  Future<bool> handleUrl(String url, {rust.CancelToken? token}) async {
    for (final e in getExtensions()) {
      if (!e.isenabled) continue;
      final extUrlType = e
          .getExtensionTypeOrNull<rust.ExtensionType_URLHandler>();
      if (extUrlType == null) {
        continue;
      }
      if (!extUrlType.urlPatterns.any((pattern) {
        try {
          return RegExp(pattern).hasMatch(url);
        } on FormatException catch (err) {
          logger.w('Extension ${e.id} has an invalid url pattern', error: err);
          return false;
        }
      })) {
        continue;
      }
      final result = await e.handleUrl(url, token: token);
      if (result) {
        return true;
      }
    }
    return false;
  }

  Future<void> reload() async {
    loading = true;
    notifyListeners();
    try {
      for (final adapter in _adapters.values) {
        await adapter.reload();
      }
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  List<DataSource<RemoteExtension>> getRepoDataSources(
    RemoteExtensionRepo repo,
  ) {
    return _adapters.values
        .map((adapter) => adapter.getRepoDataSource(repo.data))
        .toList();
  }

  Future<RemoteExtensionRepo> getRepo(String url) async {
    if (url.contains('index.repo.json')) {
      final adapter = _adapters['dion'];
      if (adapter != null) {
        return await adapter.getRepo(url);
      }
    }
    if (url.contains('index.min.json') ||
        url.endsWith('.pb') ||
        url.endsWith('.pb.gz')) {
      final adapter = _adapters['mihon'];
      if (adapter == null) {
        throw Exception(
          'Failed to get repo from $url: the mihon adapter is unavailable '
          '(it failed to initialize at startup)',
        );
      }
      return await adapter.getRepo(url);
    }
    if (url.endsWith('plugins.min.json')) {
      final adapter = _adapters['lnreader'];
      if (adapter == null) {
        throw Exception(
          'Failed to get repo from $url: the lnreader adapter is unavailable '
          '(it failed to initialize at startup)',
        );
      }
      return await adapter.getRepo(url);
    }
    final candidates = [
      if (_adapters['mihon'] != null) _adapters['mihon']!,
      if (_adapters['dion'] != null) _adapters['dion']!,
      if (_adapters['lnreader'] != null) _adapters['lnreader']!,
    ];
    Object? lastError;
    for (final adapter in candidates) {
      try {
        return await adapter.getRepo(url);
      } catch (e) {
        lastError = e;
        logger.w(
          '${adapter.name} adapter failed to get repo from $url',
          error: e,
        );
      }
    }
    // Surface the underlying cause so the UI can show why a repo is broken
    // instead of a generic failure.
    throw Exception('Failed to get repo from $url: $lastError');
  }

  Future<void> install(String location) async {
    // Repository locations carry the bundle hash as a `#sha256=` fragment.
    final path = location.split('#').first;
    if (path.endsWith('.dion.js')) {
      logger.i('Installing dion extension from $location');
      final adapter = _adapters['dion'];
      if (adapter != null) {
        await adapter.install(location);
        return;
      }
    }
    if (path.endsWith('.apk')) {
      logger.i('Installing mihon extension from $location');
      final adapter = _adapters['mihon'];
      if (adapter != null) {
        await adapter.install(location);
        return;
      }
    }
    // LNReader plugins are plain `.js` files; the `.dion.js` case is matched above, so any other `.js` location belongs to the lnreader adapter.
    if (path.endsWith('.js')) {
      logger.i('Installing lnreader extension from $location');
      final adapter = _adapters['lnreader'];
      if (adapter != null) {
        await adapter.install(location);
        return;
      }
    }
    logger.i('Installing extension from $location using all adapters');
    for (final adapter in _adapters.values) {
      try {
        await adapter.install(location);
        return;
      } catch (e) {
        logger.e('Failed to install extension from $location', error: e);
      }
    }
    throw Exception('Failed to install extension from $location');
  }

  Future<void> uninstall(Extension ext) async {
    final adapter = _adapters.values
        .where((adapter) => adapter._extensions.contains(ext))
        .firstOrNull;
    if (adapter == null) {
      return;
    }
    await adapter.uninstall(ext);
    await _deleteSecrets(ext.id);
  }

  /// Removes the logins an extension stored, so they do not outlive it.
  Future<void> _deleteSecrets(String extensionId) async {
    try {
      final prefix = _secureKey(extensionId, '');
      final legacyPrefix = '${extensionId}_';
      final keys = (await storage.readAll()).keys.where(
        (key) =>
            key.startsWith(prefix) ||
            // Legacy keys are only this extension's when no other installed
            // id claims the same prefix (see _readSecure).
            (key.startsWith(legacyPrefix) &&
                !getExtensions().any(
                  (ext) =>
                      ext.id != extensionId && key.startsWith('${ext.id}_'),
                )),
      );
      for (final key in keys.toList()) {
        await storage.delete(key: key);
      }
    } catch (e, stack) {
      logger.w(
        'Failed to delete the stored logins of $extensionId',
        error: e,
        stackTrace: stack,
      );
    }
  }

  Future<SourcePath> source(EpisodePath ep, {rust.CancelToken? token}) async {
    final entry = ep.entry;
    final ext = entry.extension;
    if (ext == null) {
      throw Exception('Extension not found for id ${entry.boundExtensionId}');
    }
    return await ext.source(ep, token: token);
  }

  Extension? tryGetExtension(String id) {
    return getExtensions().where((e) => e.data.id == id).firstOrNull;
  }

  ExtensionAdapter? getAdapterForExtension(Extension ext) {
    return _adapters.values
        .where((adapter) => adapter._extensions.any((e) => identical(e, ext)))
        .firstOrNull;
  }

  static Future<void> ensureInitialized() async {
    register<ExtensionService>(await ExtensionService().init());
  }
}
