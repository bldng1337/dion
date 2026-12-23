import 'package:dionysos/data/settings/appsettings.dart';
import 'package:dionysos/data/settings/settings.dart';
import 'package:dionysos/utils/design_tokens.dart';
import 'package:dionysos/widgets/scaffold.dart';
import 'package:dionysos/widgets/settings/setting_dropdown.dart';
import 'package:dionysos/widgets/settings/setting_title.dart';
import 'package:dionysos/widgets/settings/setting_toggle.dart';
import 'package:flutter/material.dart';

class ReaderDockSettingsPage extends StatelessWidget {
  const ReaderDockSettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return NavScaff(
      title: const Text('Reader Dock'),
      child: ListView(
        padding: const EdgeInsets.only(bottom: DionSpacing.xxxl),
        children: const [ReaderDockSettings()],
      ),
    );
  }
}

class ReaderDockSettings extends StatelessWidget {
  const ReaderDockSettings({super.key});

  @override
  Widget build(BuildContext context) {
    final dock = settings.readerSettings.dock;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        SettingTitle(
          title: 'Dock',
          subtitle: 'Information at the bottom of every reader',
          children: [
            SettingToggle(
              title: 'Show Dock',
              description: 'Keep reading information in view',
              setting: dock.enabled,
            ),
          ],
        ),
        SettingTitle(
          title: 'Dock Content',
          children: [
            SettingDropdown(title: 'Left', setting: dock.left),
            SettingDropdown(title: 'Middle', setting: dock.middle),
            SettingDropdown(title: 'Right', setting: dock.right),
            SettingToggle(
              title: 'Progress Bar',
              description: 'Show how far you are in the chapter',
              setting: dock.progressBar,
            ),
            SettingDropdown(title: 'Style', setting: dock.style),
          ],
        ).conditional(dock.enabled),
      ],
    );
  }
}
