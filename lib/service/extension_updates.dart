import 'dart:async';

import 'package:dionysos/data/settings/appsettings.dart';
import 'package:dionysos/data/settings/settings.dart';
import 'package:dionysos/service/extension.dart';
import 'package:dionysos/service/periodic_service.dart';
import 'package:dionysos/utils/log.dart';
import 'package:dionysos/utils/service.dart';
import 'package:dionysos/utils/version.dart';
import 'package:flutter/foundation.dart';

const int _maxPagesPerRepo = 5;

const int _maxSearchPagesPerRepo = 20;

class ExtensionUpdateJob extends SettingsPeriodicJob {
  @override
  String get taskName => 'extensionUpdates';

  @override
  String get displayName => 'Extension updates';

  @override
  Setting<bool, dynamic> get enabledSetting =>
      settings.extension.autoUpdate.enabled;

  @override
  Setting<int, dynamic> get intervalSetting =>
      settings.extension.autoUpdate.interval;

  @override
  Future<void> run(PeriodicJobContext ctx) async {
    final repos = settings.extension.repositories.value;
    if (repos.isEmpty) return;
    final installed = {
      for (final e in locate<ExtensionService>().getExtensions()) e.id: e,
    };
    final updates = await _collectUpdates(
      repos,
      onPage: (repoIndex, repoUrl, page) => ctx.update(
        'Checking $repoUrl (page $page)',
        progress:
            repoIndex / repos.length +
            (page - 1) / _maxPagesPerRepo / repos.length,
      ),
    );
    for (final remote in updates.values) {
      final inst = installed[remote.id];
      if (inst == null) continue;
      try {
        if (await declaresNewPermissions(remote, inst)) {
          logger.i(
            'Extension ${remote.id} ${remote.version} requires new permissions; skipping auto-update',
          );
          continue;
        }
        logger.i(
          'Updating extension ${remote.id} from ${inst.version} to ${remote.version}',
        );
        ctx.update('Updating ${remote.id}');
        await remote.install();
      } catch (e) {
        logger.e('Updating extension ${remote.id} failed', error: e);
      }
    }
  }
}

Future<Map<String, RemoteExtension>> _collectUpdates(
  List<String> repos, {
  void Function(int repoIndex, String repoUrl, int page)? onPage,
}) async {
  final sourceExt = locate<ExtensionService>();
  final installed = {
    for (final e in sourceExt.getExtensions()) e.id: e.version,
  };
  final found = <String, RemoteExtension>{};
  for (final (repoIndex, repoUrl) in repos.indexed) {
    try {
      final repo = await sourceExt.getRepo(repoUrl);
      for (var page = 1; page <= _maxPagesPerRepo; page++) {
        onPage?.call(repoIndex, repoUrl, page);
        final res = await repo.browse(page: page);
        if (res.isEmpty) break;
        for (final remote in res) {
          if (!remote.compatible) continue;
          final current = installed[remote.id];
          if (current == null) continue;
          final version = parseVersion(remote.version);
          if (version <= current) continue;
          final best = found[remote.id];
          if (best != null && parseVersion(best.version) >= version) continue;
          found[remote.id] = remote;
        }
      }
    } catch (e) {
      logger.e('Update check failed for $repoUrl', error: e);
    }
  }
  return found;
}

class ExtensionUpdateService {
  final ValueNotifier<Map<String, RemoteExtension>> updates = ValueNotifier({});

  final ValueNotifier<bool> checking = ValueNotifier(false);

  static Future<void> ensureInitialized() async {
    final service = ExtensionUpdateService();
    register<ExtensionUpdateService>(service);
    logger.i('Initialised ExtensionUpdateService!');
  }

  Future<void> checkNow() async {
    if (checking.value) return;
    checking.value = true;
    try {
      updates.value = await _findUpdates();
      logger.i(
        'Extension update foreground check complete: ${updates.value.length} updates',
      );
    } catch (e, stack) {
      logger.e('Extension update check failed', error: e, stackTrace: stack);
    } finally {
      checking.value = false;
    }
  }

  void markUpdated(String id) {
    if (updates.value.containsKey(id)) {
      updates.value = {...updates.value}..remove(id);
    }
  }

  Future<Map<String, RemoteExtension>> _findUpdates() async {
    final repos = settings.extension.repositories.value;
    if (repos.isEmpty) return {};
    return _collectUpdates(repos);
  }

  Future<RemoteExtension?> findInRepos(String id) async {
    final sourceExt = locate<ExtensionService>();
    final repos = settings.extension.repositories.value;
    final matches = await Future.wait([
      for (final url in repos) _findInRepo(sourceExt, url, id),
    ]);
    final found = matches.nonNulls.toList()
      ..sort((a, b) {
        if (a.compatible != b.compatible) return a.compatible ? -1 : 1;
        return parseVersion(b.version).compareTo(parseVersion(a.version));
      });
    return found.firstOrNull;
  }

  Future<RemoteExtension?> _findInRepo(
    ExtensionService sourceExt,
    String url,
    String id,
  ) async {
    try {
      final repo = await sourceExt.getRepo(url);
      for (var page = 1; page <= _maxSearchPagesPerRepo; page++) {
        final res = await repo.browse(page: page);
        if (res.isEmpty) break;
        final match = res.where((e) => e.id == id).firstOrNull;
        if (match != null) return match;
      }
    } catch (e) {
      logger.w('Searching $url for extension $id failed', error: e);
    }
    return null;
  }

  void dispose() {
    updates.dispose();
    checking.dispose();
  }
}
