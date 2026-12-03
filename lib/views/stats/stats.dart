import 'package:dionysos/routes.dart';
import 'package:dionysos/utils/design_tokens.dart';
import 'package:dionysos/views/activity/insights/insights_section.dart';
import 'package:dionysos/views/settings/settings.dart';
import 'package:dionysos/widgets/scaffold.dart';
import 'package:flutter/material.dart' show Icons;
import 'package:flutter/widgets.dart';

class StatsView extends StatelessWidget {
  const StatsView({super.key});

  @override
  Widget build(BuildContext context) {
    return NavScaff(
      title: const Text('Stats'),
      destination: homedestinations,
      child: ListView(
        padding: const EdgeInsets.only(bottom: DionSpacing.xxxl),
        children: const [
          InsightsSection(),
          SettingsSection(
            title: 'Rank & compare',
            items: [
              SettingNav(
                title: 'Rating beam',
                subtitle: 'Place entries on a 0-5 line next to each other',
                icon: Icons.linear_scale,
                path: '/stats/beam',
              ),
              SettingNav(
                title: 'Tier list',
                subtitle: 'Sort entries into tiers and order them within',
                icon: Icons.view_agenda_outlined,
                path: '/stats/tiers',
              ),
            ],
          ),
          SettingsSection(
            title: 'History',
            items: [
              SettingNav(
                title: 'Activity',
                subtitle: 'Reading sessions and rating changes',
                icon: Icons.update,
                path: '/stats/activity',
              ),
              SettingNav(
                title: 'Calendar',
                subtitle: 'Past activity and upcoming releases',
                icon: Icons.calendar_month,
                path: '/stats/calendar',
              ),
            ],
          ),
        ],
      ),
    );
  }
}
