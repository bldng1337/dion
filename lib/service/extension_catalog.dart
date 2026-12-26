import 'package:dionysos/data/settings/appsettings.dart';
import 'package:dionysos/service/extension.dart';
import 'package:dionysos/utils/log.dart';
import 'package:dionysos/utils/observer.dart';
import 'package:dionysos/utils/service.dart';
import 'package:dionysos/utils/version.dart';
import 'package:flutter/foundation.dart';

class CatalogRepo {
  final String url;
  final String name;
  final List<RemoteExtension> extensions;
  final bool loading;
  final Object? error;
  final DateTime? checkedAt;

  const CatalogRepo({
    required this.url,
    this.name = '',
    this.extensions = const [],
    this.loading = false,
    this.error,
    this.checkedAt,
  });

  String get label {
    if (name.isNotEmpty) return name;
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.isEmpty) return url;
    final folders = uri.pathSegments.take(uri.pathSegments.length - 1).take(2);
    return [uri.host, ...folders].join('/');
  }

  CatalogRepo asLoading() => CatalogRepo(
    url: url,
    name: name,
    extensions: extensions,
    checkedAt: checkedAt,
    loading: true,
  );

  CatalogRepo asFailed(Object error) => CatalogRepo(
    url: url,
    name: name,
    extensions: extensions,
    checkedAt: checkedAt,
    error: error,
  );
}

typedef CatalogRepoLoader = Future<CatalogRepo> Function(String url);

int compareCatalogCandidates(RemoteExtension a, RemoteExtension b) {
  if (a.compatible != b.compatible) return a.compatible ? 1 : -1;
  return parseVersion(a.version).compareTo(parseVersion(b.version));
}

class ExtensionCatalogService with ChangeNotifier {//This could reuse the DionMapCache, but an LRU cache is not really wanted here
  static const _maxAge = Duration(hours: 1);

  final CatalogRepoLoader _loadRepo;
  Map<String, CatalogRepo> _repos = {};
  Map<String, RemoteExtension> _bestById = {};
  Future<void>? _refresh;
  bool _requested = false;

  ExtensionCatalogService({this._loadRepo = _fetchRepo}) {
    Observer(
      _syncRepos,
      settings.extension.repositories,
      callOnInit: false,
      callIndirectly: false,
    );
  }

  static Future<void> ensureInitialized() async {
    register<ExtensionCatalogService>(ExtensionCatalogService());
    logger.i('Initialised ExtensionCatalogService!');
  }

  static Future<CatalogRepo> _fetchRepo(String url) async {
    final repo = await locate<ExtensionService>().getRepo(url);
    return CatalogRepo(
      url: url,
      name: repo.data.name,
      extensions: await repo.fetchExtensions(),
      checkedAt: DateTime.now(),
    );
  }

  Iterable<CatalogRepo> get repos => _repos.values;

  bool get loading => _repos.values.any((repo) => repo.loading);

  DateTime? get lastChecked => _repos.values
      .map((repo) => repo.checkedAt)
      .nonNulls
      .fold(null, (a, b) => a == null || b.isBefore(a) ? b : a);

  RemoteExtension? updateFor(Extension installed) {
    final candidate = _bestById[installed.id];
    if (candidate == null || !candidate.compatible) return null;
    return parseVersion(candidate.version) > installed.version
        ? candidate
        : null;
  }

  Future<void> ensureFresh() async {
    _requested = true;
    _reconcileRepos();
    final stale = _repos.values.where(
      (repo) => !repo.loading && _isStale(repo),
    );
    await Future.wait(stale.toList().map((repo) => _load(repo.url)));
  }

  bool _isStale(CatalogRepo repo) {
    final checkedAt = repo.checkedAt;
    return checkedAt == null || DateTime.now().difference(checkedAt) > _maxAge;
  }

  Future<void> refresh() =>
      _refresh ??= _refreshAll().whenComplete(() => _refresh = null);

  Future<void> retry(String url) => _load(url);

  Future<RemoteExtension?> search(String id) async {
    await refresh();
    return _bestById[id];
  }

  Future<void> _refreshAll() async {
    _requested = true;
    _reconcileRepos();
    await Future.wait(_repos.keys.toList().map(_load));
  }

  void _reconcileRepos() {
    _repos = {
      for (final url in settings.extension.repositories.value)
        url: _repos[url] ?? CatalogRepo(url: url),
    };
  }

  void _syncRepos() {
    if (!_requested) return;
    final known = _repos.keys.toSet();
    _reconcileRepos();
    _publish();
    _repos.keys.toSet().difference(known).forEach(_load);
  }

  Future<void> _load(String url) async {
    final known = _repos[url];
    if (known == null) return;
    _repos[url] = known.asLoading();
    notifyListeners();
    CatalogRepo result;
    try {
      result = await _loadRepo(url);
    } catch (e, stack) {
      logger.e('Failed to load repo $url', error: e, stackTrace: stack);
      result = known.asFailed(e);
    }
    if (!_repos.containsKey(url)) return;
    _repos[url] = result;
    _publish();
  }

  void _publish() {
    final best = <String, RemoteExtension>{};
    for (final repo in _repos.values) {
      for (final extension in repo.extensions) {
        final current = best[extension.id];
        if (current == null ||
            compareCatalogCandidates(extension, current) > 0) {
          best[extension.id] = extension;
        }
      }
    }
    _bestById = best;
    notifyListeners();
  }
}
