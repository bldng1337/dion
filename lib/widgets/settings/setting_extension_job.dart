import 'package:awesome_extensions/awesome_extensions.dart';
import 'package:dionysos/data/settings/extension_setting.dart';
import 'package:dionysos/data/settings/settings.dart';
import 'package:dionysos/service/extension.dart' show SettingsUI_Job;
import 'package:dionysos/service/extension_jobs.dart';
import 'package:dionysos/service/periodic_service.dart';
import 'package:dionysos/utils/design_tokens.dart';
import 'package:dionysos/utils/service.dart';
import 'package:dionysos/utils/time.dart';
import 'package:dionysos/widgets/buttons/iconbutton.dart';
import 'package:dionysos/widgets/dropdown/single_dropdown.dart';
import 'package:dionysos/widgets/progress.dart';
import 'package:dionysos/widgets/settings/setting_tile_wrapper.dart';
import 'package:flutter/material.dart';

const _intervals = <double>[0, 1, 3, 6, 12, 24, 72, 168];

String _intervalLabel(double hours) {
  if (hours <= 0) return 'Manual only';
  if (hours < 1) return 'Every ${(hours * 60).round()} minutes';
  if (hours >= 24 && hours % 24 == 0) {
    final days = hours ~/ 24;
    return days == 7 ? 'Every week' : 'Every $days day${days == 1 ? '' : 's'}';
  }
  final whole = hours == hours.roundToDouble();
  final count = whole ? hours.toInt().toString() : hours.toStringAsFixed(1);
  return hours == 1 ? 'Every hour' : 'Every $count hours';
}

class SettingExtensionJob extends StatelessWidget {
  final Setting<dynamic, DionRuntimeSettingMetaData<dynamic>> setting;
  final SettingsUI_Job ui;

  const SettingExtensionJob({
    super.key,
    required this.setting,
    required this.ui,
  });

  @override
  Widget build(BuildContext context) {
    final job = locate<PeriodicService>().extensionJob(
      setting.metadata.extId,
      ui.trigger,
    );
    return ListenableBuilder(
      listenable: Listenable.merge([setting, job.progress]),
      builder: (context, _) {
        final hours = switch (setting.value) {
          final num value when value > 0 => value.toDouble(),
          _ => 0.0,
        };
        final options = {..._intervals, hours}.toList()..sort();
        return Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: DionSpacing.lg,
            vertical: DionSpacing.md,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              SettingRow(
                icon: Icons.schedule_outlined,
                title: setting.metadata.label,
                subtitle: ui.description,
                control: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: DionDropdown<double>(
                        isExpanded: true,
                        value: hours,
                        items: [
                          for (final option in options)
                            DionDropdownItem(
                              value: option,
                              label: _intervalLabel(option),
                            ),
                        ],
                        onChanged: (value) => setting.value = value ?? 0.0,
                      ),
                    ),
                    const SizedBox(width: DionSpacing.sm),
                    JobRunButton(job: job),
                  ],
                ),
              ),
              const SizedBox(height: DionSpacing.xs),
              JobStatusLine(job: job, showSchedule: false),
            ],
          ),
        );
      },
    );
  }
}

class JobRunButton extends StatelessWidget {
  final PeriodicJob job;

  const JobRunButton({super.key, required this.job});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: job.progress,
      builder: (context, progress, _) {
        if (progress == null) {
          return DionIconbutton(
            icon: const Icon(Icons.play_arrow, size: 20),
            tooltip: 'Run now',
            onPressed: () => _run(context),
          );
        }
        final job = this.job;
        if (job is ExtensionJob) {
          return DionIconbutton(
            icon: const Icon(Icons.stop, size: 20),
            tooltip: 'Cancel',
            onPressed: job.cancel,
          );
        }
        return const SizedBox(
          width: 20,
          height: 20,
          child: DionProgressBar(size: 20),
        );
      },
    );
  }

  Future<void> _run(BuildContext context) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final ok = await job.runAndRecord(manual: true);
    if (ok) return;
    final error = locate<PeriodicService>().lastError(job);
    messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            error == null
                ? 'Failed to run "${job.displayName}"'
                : '"${job.displayName}" failed: ${error.message}',
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }
}

/// The schedule and last outcome of [job], or its progress while it runs.
class JobStatusLine extends StatelessWidget {
  final PeriodicJob job;
  final bool showSchedule;

  const JobStatusLine({super.key, required this.job, this.showSchedule = true});

  String get _schedule {
    final interval = job.interval;
    if (interval <= Duration.zero) return 'Manual only';
    final schedule = _intervalLabel(interval.inMinutes / 60);
    return job.enabled ? schedule : '$schedule • Disabled';
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: job.progress,
      builder: (context, progress, _) {
        if (progress != null) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                progress.status,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: DionTypography.bodySmall(context.textSecondary),
              ),
              const SizedBox(height: DionSpacing.xs),
              DionProgressBar(
                type: DionProgressType.linear,
                value: progress.progress,
              ),
            ],
          );
        }
        final service = locate<PeriodicService>();
        final lastError = service.lastError(job);
        final last = service.lastRun(job);
        final status = service.lastStatus(job);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              [
                if (showSchedule) _schedule,
                if (lastError != null)
                  'Last run failed: ${lastError.time.formatrelative()}'
                else if (last == null)
                  'Never run'
                else
                  'Last run: ${last.formatrelative()}',
                if (lastError == null && last != null && status != null) status,
              ].join(' • '),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: DionTypography.bodySmall(context.textTertiary),
            ),
            if (lastError != null) ...[
              const SizedBox(height: 2),
              Text(
                lastError.message,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: DionTypography.bodySmall(
                  context.theme.colorScheme.error,
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}
