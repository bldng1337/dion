import 'dart:io';

import 'package:dionysos/utils/file_utils.dart';
import 'package:dionysos/utils/log.dart';
import 'package:dionysos/utils/service.dart';
import 'package:path_provider/path_provider.dart';

class DirectoryProvider {
  final Directory basepath;
  final Directory extensionpath;
  final Directory databasepath;
  final Directory temppath;
  final Directory downloadspath;
  final Directory imagepath;
  final Directory logspath;

  const DirectoryProvider({
    required this.basepath,
    required this.extensionpath,
    required this.databasepath,
    required this.temppath,
    required this.downloadspath,
    required this.imagepath,
    required this.logspath,
  });

  /// The base path the last start attempted, kept so the data can still be
  /// wiped when the provider failed to start and was never registered.
  static Directory? _attemptedBasepath;

  static Future<void> ensureInitialized({bool clearTemp = true}) async {
    var basepath = await getBasePath();
    _attemptedBasepath = basepath;
    logger.i('Initializing DirectoryProvider to $basepath');
    final marker = _pendingClearMarker(basepath);
    if (clearTemp && await marker.exists()) {
      logger.i('Finishing pending data wipe');
      if (await _deleteBase(basepath)) {
        await marker.delete();
      }
      basepath = await basepath.create(recursive: true);
    }

    final temppath = (await getTemporaryDirectory()).sub('dion');
    try {
      if (clearTemp && await temppath.exists()) {
        await temppath.delete(recursive: true);
      }
      await temppath.create(recursive: true);
    } catch (e, stack) {
      logger.e(
        'Failed to recreate temp directory',
        error: e,
        stackTrace: stack,
      );
    }

    final logspath = await basepath.sub('logs').create(recursive: true);
    register<DirectoryProvider>(
      DirectoryProvider(
        basepath: basepath,
        temppath: temppath,
        extensionpath: await basepath.sub('extension').create(recursive: true),
        databasepath: await basepath.sub('database').create(recursive: true),
        downloadspath: await basepath.sub('downloads').create(recursive: true),
        imagepath: await basepath.sub('images').create(recursive: true),
        logspath: logspath,
      ),
    );
    // Runs in the main and the background isolate alike, pointing both at
    // the same log files.
    await LogStore.instance.init(logspath);
  }

  static File _pendingClearMarker(Directory basepath) =>
      File('${basepath.absolute.path}.pending_clear');

  static Future<bool> _deleteBase(Directory basepath) async {
    try {
      if (await basepath.exists()) {
        await basepath.delete(recursive: true);
      }
      return true;
    } catch (e, stack) {
      logger.w('Failed to delete $basepath', error: e, stackTrace: stack);
      return false;
    }
  }

  Future<void> clear() => _clear(basepath);

  /// Wipes all app data, whether or not the provider started.
  static Future<void> clearData() async {
    if (has<DirectoryProvider>()) return locate<DirectoryProvider>().clear();
    await _clear(_attemptedBasepath ?? await getBasePath());
  }

  static Future<void> _clear(Directory basepath) async {
    final marker = _pendingClearMarker(basepath);
    await marker.create(recursive: true);
    await LogStore.instance.close();
    if (await _deleteBase(basepath)) {
      await marker.delete();
    }
  }
}
