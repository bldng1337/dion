import 'package:dionysos/data/settings/appsettings.dart';
import 'package:dionysos/data/settings/settings.dart';
import 'package:dionysos/service/extension.dart';
import 'package:dionysos/service/extension_catalog.dart';
import 'package:dionysos/service/periodic_service.dart';
import 'package:dionysos/utils/log.dart';
import 'package:dionysos/utils/service.dart';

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
    if (settings.extension.repositories.value.isEmpty) return;
    final catalog = locate<ExtensionCatalogService>();
    ctx.update('Checking repositories');
    await catalog.refresh();
    for (final installed
        in locate<ExtensionService>().getExtensions().toList()) {
      final update = catalog.updateFor(installed);
      if (update == null) continue;
      try {
        final permissions = await newlyDeclaredPermissions(update, installed);
        if (permissions.isNotEmpty) {
          logger.i(
            'Extension ${update.id} ${update.version} requires new permissions; skipping auto-update',
          );
          continue;
        }
        logger.i(
          'Updating extension ${update.id} from ${installed.version} to ${update.version}',
        );
        ctx.update('Updating ${update.name}');
        await update.install();
      } catch (e, stack) {
        logger.e(
          'Updating extension ${update.id} failed',
          error: e,
          stackTrace: stack,
        );
      }
    }
  }
}
