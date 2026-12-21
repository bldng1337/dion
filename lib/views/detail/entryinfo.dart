import 'dart:async';

import 'package:awesome_extensions/awesome_extensions.dart' hide NavigatorExt;
import 'package:dionysos/data/activity/rating.dart';
import 'package:dionysos/data/entry/entry.dart';
import 'package:dionysos/data/entry/entry_detailed.dart';
import 'package:dionysos/data/entry/entry_saved.dart';
import 'package:dionysos/data/rating.dart';
import 'package:dionysos/data/settings/appsettings.dart';
import 'package:dionysos/data/source.dart';
import 'package:dionysos/service/database.dart';
import 'package:dionysos/service/directoryprovider.dart';
import 'package:dionysos/service/downloads.dart';
import 'package:dionysos/service/extension.dart'
    show CustomUI, Extension, ExtensionService, RemoteExtension, ToastKind;
import 'package:dionysos/service/extension_updates.dart';
import 'package:dionysos/service/rating.dart';
import 'package:dionysos/utils/color.dart';
import 'package:dionysos/utils/custom_ui.dart';
import 'package:dionysos/utils/design_tokens.dart';
import 'package:dionysos/utils/file_utils.dart';
import 'package:dionysos/utils/log.dart';
import 'package:dionysos/utils/media_type.dart';
import 'package:dionysos/utils/observer.dart';
import 'package:dionysos/utils/placeholder.dart';
import 'package:dionysos/utils/safe_set_state.dart';
import 'package:dionysos/utils/service.dart';
import 'package:dionysos/utils/storage.dart';
import 'package:dionysos/utils/string.dart';
import 'package:dionysos/utils/time.dart';
import 'package:dionysos/utils/toast.dart';
import 'package:dionysos/views/customui.dart';
import 'package:dionysos/views/detail/library_picker.dart';
import 'package:dionysos/views/dialog/next_release.dart';
import 'package:dionysos/views/extension/permission_dialog.dart';
import 'package:dionysos/views/note/wiki_link.dart';
import 'package:dionysos/widgets/bounds.dart';
import 'package:dionysos/widgets/buttons/clickable.dart';
import 'package:dionysos/widgets/buttons/textbutton.dart';
import 'package:dionysos/widgets/dialog.dart';
import 'package:dionysos/widgets/foldabletext.dart';
import 'package:dionysos/widgets/image.dart';
import 'package:dionysos/widgets/note_markdown.dart';
import 'package:dionysos/widgets/stardisplay.dart';
import 'package:flutter/material.dart' show Colors, FontWeight, Icons;
import 'package:flutter/widgets.dart';
import 'package:flutter_dispose_scope/flutter_dispose_scope.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:rdion_runtime/rdion_runtime.dart' as rust;

class EntryInfo extends StatelessWidget {
  final Entry entry;

  final ValueChanged<Entry> onEntryChanged;

  const EntryInfo({
    super.key,
    required this.entry,
    required this.onEntryChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (entry is EntryDetailed &&
            ((entry as EntryDetailed).extension == null))
          _MissingExtensionWarning(extensionId: entry.boundExtensionId),
        if (entry is EntryDetailed &&
            !((entry as EntryDetailed).extension?.isenabled ?? true))
          _buildWarningBox(
            context,
            message: 'Extension disabled',
            buttonText: 'Enable',
            onTap: () async {
              await (entry as EntryDetailed).extension?.enable();
            },
          ),
        if (entry is EntrySaved)
          _AttachedExtensionWarnings(entry: entry as EntrySaved),
        _buildHeaderSection(context),
        _buildGenresSection(context),
        _buildLibraryButton(context),
        if (entry is EntrySaved) _UserRatingSection(entry: entry as EntrySaved),
        _buildDescriptionSection(context),
        if (entry is EntrySaved) _EntryNoteSection(entry: entry as EntrySaved),
        _buildCustomUISection(context),
        if (entry is EntryDetailed) ChapterInfo(entry: entry as EntryDetailed),
      ].whereType<Widget>().toList(),
    ).paddingSymmetric(horizontal: 20, vertical: DionSpacing.md);
  }

  Widget _buildHeaderSection(BuildContext context) {
    final isWide = !context.isCompactWindow;
    final coverSize = isWide ? 180.0 : 100.0;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (entry.cover != null)
          ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: coverSize,
              maxHeight: coverSize,
            ),
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(DionRadius.sm),
                boxShadow: [
                  BoxShadow(
                    color: context.theme.colorScheme.onSurface.withValues(
                      alpha: 0.17,
                    ),
                    blurRadius: 12,
                    offset: const Offset(4, 4),
                  ),
                ],
              ),
              clipBehavior: Clip.antiAlias,
              child: DionImage(
                hasPopup: true,
                imageUrl: entry.cover!.url,
                httpHeaders: entry.cover!.header,
                boxFit: BoxFit.cover,
              ),
            ),
          ).paddingOnly(right: DionSpacing.lg),

        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                entry.title,
                style: TextStyle(
                  fontSize: isWide ? 26 : 20,
                  height: 1.2,
                  fontWeight: FontWeight.w600,
                  letterSpacing: -0.5,
                  color: context.theme.colorScheme.onSurface,
                ),
              ).paddingOnly(bottom: 6),

              if (entry.author != null && entry.author!.isNotEmpty)
                Text(
                  entry.author!
                      .map((e) => e.trim().replaceAll('\n', ''))
                      .reduce((a, b) => '$a, $b'),
                  style: context.bodySmall?.copyWith(
                    fontWeight: FontWeight.w400,
                    letterSpacing: 0.1,
                    color: context.theme.colorScheme.onSurface.withValues(
                      alpha: 0.55,
                    ),
                  ),
                ).paddingOnly(bottom: 10),

              Row(
                children: [
                  if (entry.extension != null) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: context.theme.colorScheme.surfaceContainerHighest
                            .withValues(alpha: 0.6),
                        borderRadius: BorderRadius.circular(DionRadius.sm),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          DionImage(
                            imageUrl: entry.extension!.data.icon,
                            width: 12,
                            height: 12,
                            errorWidget: Icon(
                              Icons.extension,
                              size: 12,
                              color: context.theme.colorScheme.onSurface
                                  .withValues(alpha: 0.5),
                            ),
                          ).paddingOnly(right: 5),
                          Text(
                            entry.extension!.data.name,
                            style: context.labelSmall?.copyWith(
                              letterSpacing: 0.2,
                              fontWeight: FontWeight.w500,
                              fontSize: 10,
                              color: context.theme.colorScheme.onSurface
                                  .withValues(alpha: 0.7),
                            ),
                          ),
                        ],
                      ),
                    ).paddingOnly(right: DionSpacing.sm),
                  ],

                  // Status
                  isEntryDetailed(
                    context: context,
                    entry: entry,
                    isdetailed: (entry) => Text(
                      entry.status.asString().toUpperCase(),
                      style: context.labelSmall?.copyWith(
                        letterSpacing: 1.0,
                        fontWeight: FontWeight.w600,
                        fontSize: 9,
                        color: context.theme.colorScheme.onSurface.withValues(
                          alpha: 0.45,
                        ),
                      ),
                    ),
                    isnt: () => Text(
                      'UNKNOWN',
                      style: context.labelSmall?.copyWith(
                        letterSpacing: 1.0,
                        fontWeight: FontWeight.w600,
                        fontSize: 9,
                        color: context.theme.colorScheme.onSurface.withValues(
                          alpha: 0.45,
                        ),
                      ),
                    ),
                  ),
                ],
              ).paddingOnly(bottom: 10),

              if (entry.rating != null || entry.views != null)
                Row(
                  children: [
                    if (entry.rating != null) ...[
                      // Announces "Rating x of 5" on its own.
                      Stardisplay(
                        width: 14,
                        height: 14,
                        fill: entry.rating ?? 0,
                        color: const Color(0xFFE5A500),
                        bgcolor: context.theme.colorScheme.onSurface.withValues(
                          alpha: 0.15,
                        ),
                      ).paddingOnly(right: 6),
                      // Duplicates the star rating, so it is excluded to
                      // avoid reading it twice.
                      ExcludeSemantics(
                        child: Text(
                          (entry.rating! * 5).toStringAsFixed(1),
                          style: context.labelMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                            letterSpacing: -0.2,
                          ),
                        ),
                      ).paddingOnly(right: DionSpacing.xs),
                      if (entry.views != null) ...[
                        Container(
                          width: 1,
                          height: 12,
                          margin: const EdgeInsets.symmetric(horizontal: 10),
                          color: context.theme.colorScheme.onSurface.withValues(
                            alpha: 0.12,
                          ),
                        ).paddingOnly(right: DionSpacing.xs),
                      ],
                    ],
                    if (entry.views != null) ...[
                      Semantics(
                        label:
                            '${NumberFormat.compact().format(entry.views)} views',
                        excludeSemantics: true,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.visibility_outlined,
                              size: 13,
                              color: context.theme.colorScheme.onSurface
                                  .withValues(alpha: 0.4),
                            ).paddingOnly(right: DionSpacing.xs),
                            Text(
                              NumberFormat.compact().format(entry.views),
                              style: context.labelSmall?.copyWith(
                                fontWeight: FontWeight.w500,
                                color: context.theme.colorScheme.onSurface
                                    .withValues(alpha: 0.6),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
            ],
          ),
        ),
      ],
    ).paddingOnly(bottom: 20);
  }

  Widget _buildGenresSection(BuildContext context) {
    return isEntryDetailed(
      context: context,
      entry: entry,
      isdetailed: (entry) {
        if (entry.genres == null || entry.genres!.isEmpty) {
          return const SizedBox.shrink();
        }
        return Wrap(
          spacing: 6,
          runSpacing: 6,
          children: entry.genres!
              .map((e) => _buildGenreChip(context, e))
              .toList(),
        ).paddingOnly(bottom: 20);
      },
      isnt: () => Wrap(
        spacing: 6,
        runSpacing: 6,
        children: getWords(4).map((e) => _buildGenreChip(context, e)).toList(),
      ).paddingOnly(bottom: 20),
    );
  }

  Widget _buildGenreChip(BuildContext context, String genre) {
    final chipColor = getColor(
      genre.toUpperCase(),
      saturation: 35,
      brightness: 55,
    );
    return Container(
      decoration: BoxDecoration(
        color: chipColor.withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(DionRadius.sm),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      child: Text(
        genre.toUpperCase(),
        style: context.labelSmall?.copyWith(
          color: Colors.white.withValues(alpha: 0.95),
          letterSpacing: 0.6,
          fontWeight: FontWeight.w600,
          fontSize: 10,
        ),
      ),
    );
  }

  Widget _buildLibraryButton(BuildContext context) {
    return _LibraryButton(entry: entry, onEntryChanged: onEntryChanged);
  }

  Widget _buildDescriptionSection(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        isEntryDetailed(
          context: context,
          entry: entry,
          isdetailed: (entry) {
            if (entry.description.trim().isEmpty) {
              return const SizedBox.shrink();
            }
            return Foldabletext(
              maxLines: 5,
              entry.description.trim(),
              style: context.bodyMedium?.copyWith(
                height: 1.7,
                letterSpacing: 0.15,
                fontWeight: FontWeight.w400,
                color: context.theme.colorScheme.onSurface.withValues(
                  alpha: 0.8,
                ),
              ),
            );
          },
          isnt: () => Text(
            getText(70),
            maxLines: 5,
            overflow: TextOverflow.ellipsis,
            style: context.bodyMedium?.copyWith(
              height: 1.7,
              letterSpacing: 0.15,
              fontWeight: FontWeight.w400,
              color: context.theme.colorScheme.onSurface.withValues(alpha: 0.8),
            ),
          ),
        ),
      ],
    ).paddingOnly(bottom: DionSpacing.xl);
  }

  Widget _buildCustomUIContainer(
    BuildContext context, {
    required CustomUI ui,
    required Extension extension,
  }) {
    return Container(
      padding: const EdgeInsets.all(DionSpacing.lg),
      decoration: BoxDecoration(
        color: context.theme.colorScheme.surfaceContainerHighest.withValues(
          alpha: 0.3,
        ),
        borderRadius: BorderRadius.circular(DionRadius.sm),
        border: Border.all(
          color: context.theme.colorScheme.onSurface.withValues(alpha: 0.05),
          width: 0.5,
        ),
      ),
      child: CustomUIWidget.fromUI(ui: ui, extension: extension),
    ).paddingOnly(bottom: 20);
  }

  Widget _buildCustomUISection(BuildContext context) {
    return Center(
      child: isEntryDetailed(
        context: context,
        entry: entry,
        isdetailed: (entry) {
          final children = <Widget>[];
          if (entry.ui != null &&
              !entry.ui.isEmpty &&
              entry.extension != null) {
            children.add(
              _buildCustomUIContainer(
                context,
                ui: entry.ui!,
                extension: entry.extension!,
              ),
            );
          }
          if (entry is EntrySaved) {
            for (final ext in entry.entryExtensions) {
              if (ext.ui == null || ext.ui!.isEmpty || ext.extension == null) {
                continue;
              }
              children.add(
                _buildCustomUIContainer(
                  context,
                  ui: ext.ui!,
                  extension: ext.extension!,
                ),
              );
            }
            for (final ext in entry.sourceExtensions) {
              if (ext.ui == null || ext.ui!.isEmpty || ext.extension == null) {
                continue;
              }
              children.add(
                _buildCustomUIContainer(
                  context,
                  ui: ext.ui!,
                  extension: ext.extension!,
                ),
              );
            }
          }
          if (children.isEmpty) return const SizedBox.shrink();
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          );
        },
        shimmer: false,
      ),
    );
  }
}

Widget _buildWarningBox(
  BuildContext context, {
  required String message,
  String? buttonText,
  FutureOr<void> Function()? onTap,
}) {
  return Container(
    padding: const EdgeInsets.symmetric(
      horizontal: DionSpacing.md,
      vertical: 10,
    ),
    decoration: BoxDecoration(
      color: context.theme.colorScheme.errorContainer.withValues(alpha: 0.5),
      borderRadius: BorderRadius.circular(DionRadius.sm),
      border: Border.all(
        color: context.theme.colorScheme.error.withValues(alpha: 0.2),
        width: 0.5,
      ),
    ),
    child: Row(
      children: [
        Icon(
          Icons.warning_amber_rounded,
          size: 18,
          color: context.theme.colorScheme.error,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            message,
            style: context.bodySmall?.copyWith(
              color: context.theme.colorScheme.onErrorContainer,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
        if (buttonText != null)
          DionTextbutton(
            type: ButtonType.ghost,
            color: context.theme.colorScheme.error,
            onPressed: onTap,
            child: Text(
              buttonText,
              style: context.labelSmall?.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
      ],
    ),
  ).paddingOnly(bottom: DionSpacing.lg);
}

Widget isEntryDetailed({
  required BuildContext context,
  required Entry entry,
  required Widget Function(EntryDetailed e) isdetailed,
  Widget Function()? isnt,
  bool shimmer = true,
}) {
  isnt ??= () => Container(color: Colors.white);
  if (entry is EntryDetailed) {
    return isdetailed(entry);
  }
  if (!shimmer) {
    return isnt();
  }
  return BoundsWidget(child: isnt()).applyShimmer(
    highlightColor: context.scaffoldBackgroundColor.lighten(20),
    baseColor: context.theme.scaffoldBackgroundColor,
  );
}

class ChapterInfo extends StatefulWidget {
  final EntryDetailed entry;

  const ChapterInfo({super.key, required this.entry});

  @override
  State<ChapterInfo> createState() => _ChapterInfoState();
}

class _ChapterInfoState extends State<ChapterInfo> {
  late Future<_DownloadInfoData> _downloadInfo = _calculateDownloadInfo();

  @override
  void didUpdateWidget(covariant ChapterInfo oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.entry != widget.entry) {
      setState(() {
        _downloadInfo = _calculateDownloadInfo();
      });
    }
  }

  Future<_DownloadInfoData> _calculateDownloadInfo() async {
    final entry = widget.entry;
    final downloadService = locate<DownloadService>();
    int downloadedCount = 0;

    for (int i = 0; i < entry.episodes.length; i++) {
      final episodePath = EpisodePath(entry, i);
      if (await downloadService.isDownloaded(episodePath)) {
        downloadedCount++;
      }
    }

    int totalSize = 0;
    if (downloadedCount > 0) {
      final downloadPath = locate<DirectoryProvider>().downloadspath
          .sub(pathEncode(entry.boundExtensionId))
          .sub(pathEncode(entry.id.uid));
      totalSize = await getDirectorySize(downloadPath);
    }

    return _DownloadInfoData(
      downloadedCount: downloadedCount,
      totalSize: totalSize,
    );
  }

  Widget _metaText(BuildContext context, String text) {
    return Text(
      text,
      style: context.labelMedium?.copyWith(
        fontWeight: FontWeight.w500,
        letterSpacing: 1.0,
        color: context.theme.colorScheme.onSurface.withValues(alpha: 0.8),
      ),
    );
  }

  Widget buildChapterCount(BuildContext context) {
    return _metaText(
      context,
      '${widget.entry.episodes.length} ${widget.entry.mediaType.getEpisodeNames(widget.entry.episodes.length)}',
    );
  }

  Widget _buildNextRelease(BuildContext context, EntrySaved entry) {
    final next = entry.nextRelease;
    final episodeName = entry.mediaType.episodeName.toLowerCase();
    final label = switch (next) {
      null => 'Set next release',
      final date when date.isAfter(DateTime.now()) =>
        'Next $episodeName ${date.formatrelative(allowFromNow: true)}',
      final date => 'Expected ${date.formatrelative()}',
    };
    return Clickable(
      onTap: () => showNextReleaseEditor(context, entry),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            entry.nextReleaseOverride != null
                ? Icons.event
                : Icons.event_outlined,
            size: 13,
            color: context.theme.colorScheme.onSurface.withValues(alpha: 0.8),
          ),
          const SizedBox(width: DionSpacing.xs),
          _metaText(context, label),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    if (entry is! EntrySaved) {
      return buildChapterCount(context);
    }
    return FutureBuilder<_DownloadInfoData>(
      future: _downloadInfo,
      builder: (context, snapshot) {
        final data = snapshot.data;
        final hasDownloads = data != null && data.downloadedCount > 0;
        final parts = <Widget>[
          buildChapterCount(context),
          if (hasDownloads)
            _metaText(
              context,
              '${data.downloadedCount} ${entry.mediaType.getEpisodeNames(data.downloadedCount)} downloaded',
            ),
          if (hasDownloads) _metaText(context, formatBytes(data.totalSize)),
          if (entry.lastRefreshed != null)
            _metaText(
              context,
              'Refreshed ${entry.lastRefreshed!.formatrelative()}',
            ),
          if (entry.status != rust.ReleaseStatus.complete)
            _buildNextRelease(context, entry),
        ];
        // Wrap instead of Row so the metadata line folds onto a second line on
        // narrow windows instead of overflowing; each bullet stays glued to
        // its text.
        return Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final (index, part) in parts.indexed)
              if (index == 0)
                part
              else
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _metaText(context, '•'),
                    const SizedBox(width: DionSpacing.sm),
                    part,
                  ],
                ),
          ],
        );
      },
    );
  }
}

class _DownloadInfoData {
  final int downloadedCount;
  final int totalSize;

  _DownloadInfoData({required this.downloadedCount, required this.totalSize});
}

class _LibraryButton extends StatefulWidget {
  final Entry entry;
  final ValueChanged<Entry> onEntryChanged;
  const _LibraryButton({required this.entry, required this.onEntryChanged});

  @override
  State<_LibraryButton> createState() => _LibraryButtonState();
}

class _LibraryButtonState extends State<_LibraryButton> {
  final GlobalKey _buttonKey = GlobalKey();
  OverlayEntry? _pickerEntry;

  bool get _isInLibrary => widget.entry is EntrySaved;
  bool get _isEnabled => widget.entry is EntryDetailed;

  void _showPicker() {
    if (_pickerEntry != null || !_isEnabled) return;
    final entry = widget.entry as EntryDetailed;
    // Measure the button's rect relative to the overlay the picker will be
    // inserted into; the picker positions itself statically from this rect.
    final overlay = Overlay.of(context, rootOverlay: true);
    final buttonBox =
        _buttonKey.currentContext?.findRenderObject() as RenderBox?;
    final overlayBox = overlay.context.findRenderObject()! as RenderBox;
    final anchor = buttonBox == null
        ? Rect.zero
        : Rect.fromPoints(
            buttonBox.localToGlobal(Offset.zero, ancestor: overlayBox),
            buttonBox.localToGlobal(
              buttonBox.size.bottomRight(Offset.zero),
              ancestor: overlayBox,
            ),
          );
    late final OverlayEntry overlayEntry;
    overlayEntry = OverlayEntry(
      builder: (context) => LibrarySaveSheet(
        anchor: anchor,
        entry: entry,
        onDismiss: _removePicker,
        onCommit: (result) {
          _removePicker();
          _applyPickerResult(result);
        },
      ),
    );
    setState(() {
      _pickerEntry = overlayEntry;
    });
    overlay.insert(overlayEntry);
  }

  void _removePicker() {
    final entry = _pickerEntry;
    _pickerEntry = null;
    if (entry == null) return;
    entry.remove();
    entry.dispose();
  }

  @override
  void dispose() {
    // The picker lives in the root overlay, which outlives this page.
    _removePicker();
    super.dispose();
  }

  Future<void> _applyPickerResult(LibraryPickerResult result) async {
    final entry = widget.entry;
    if (entry is EntrySaved) {
      await _applyToSaved(entry, result);
    } else if (entry is EntryDetailed) {
      await _saveNew(entry, result);
    }
  }

  Future<void> _applyToSaved(
    EntrySaved entry,
    LibraryPickerResult result,
  ) async {
    final before = {for (final e in entry.entryExtensions) e.extensionId};
    entry.entryExtensions = _diffExtensions(
      entry.entryExtensions,
      result.entryExtensionIds,
    );
    entry.sourceExtensions = _diffExtensions(
      entry.sourceExtensions,
      result.sourceExtensionIds,
    );
    entry.categories = result.categories;
    // Like the entry settings do: drop removed extensions' changes from the
    // mapped entry, then run the newly attached ones.
    if (before.difference(result.entryExtensionIds).isNotEmpty) {
      try {
        await entry.extension?.recomposeEntry(entry);
      } catch (e) {
        logger.w(
          'Failed to recompose entry after removing extensions',
          error: e,
        );
      }
    }
    await _runEntryProcessors(
      entry,
      result.entryExtensionIds.difference(before),
    );
    await entry.save(notifyExtensions: true);
    if (mounted) {
      widget.onEntryChanged(entry);
    }
  }

  Future<void> _saveNew(EntryDetailed entry, LibraryPickerResult result) async {
    // The picker's ticks are the explicit decision, so auto-add rules are not
    // applied on top of them here (they already pre-ticked the defaults).
    final saved = await entry.toSavedWithCategories(
      result.categories,
      applyRules: false,
    );
    await _attachTicked(saved, result.entryExtensionIds, result);
    saved.sourceExtensions = _diffExtensions(
      const [],
      result.sourceExtensionIds,
    );
    await saved.save();
    if (mounted) {
      widget.onEntryChanged(saved);
    }
  }

  Future<void> _attachTicked(
    EntrySaved entry,
    Set<String> ids,
    LibraryPickerResult result,
  ) async {
    for (final id in ids) {
      final ext = locate<ExtensionService>().tryGetExtension(id);
      if (ext == null) continue;
      entry.entryExtensions = [
        ...entry.entryExtensions,
        EntryExtension(extensionId: id, extensionSettings: {}),
      ];
      if (ext.getExtensionTypeOrNull<rust.ExtensionType_EntryProcessor>() !=
          null) {
        try {
          await entry.extension?.refreshEntryExtension(entry, ext);
        } catch (e) {
          logger.w(
            'Failed to refresh newly added entry extension $id',
            error: e,
          );
        }
      }
    }
  }

  Future<void> _runEntryProcessors(EntrySaved entry, Set<String> ids) async {
    for (final id in ids) {
      final ext = locate<ExtensionService>().tryGetExtension(id);
      if (ext?.getExtensionTypeOrNull<rust.ExtensionType_EntryProcessor>() ==
          null) {
        continue;
      }
      try {
        await entry.extension?.refreshEntryExtension(entry, ext!);
      } catch (e) {
        logger.w('Failed to refresh newly added entry extension $id', error: e);
      }
    }
  }

  List<EntryExtension> _diffExtensions(
    List<EntryExtension> current,
    Set<String> wantedIds,
  ) {
    return [
      ...current.where((e) => wantedIds.contains(e.extensionId)),
      for (final id in wantedIds)
        if (!current.any((e) => e.extensionId == id))
          EntryExtension(extensionId: id, extensionSettings: {}),
    ];
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onSecondaryTapUp: _isEnabled ? (details) => _showPicker() : null,
      child: SizedBox(
        key: _buttonKey,
        width: double.infinity,
        child: DionTextbutton(
          type: _isInLibrary ? ButtonType.elevated : ButtonType.filled,
          onPressed: _isEnabled
              ? () async {
                  if (widget.entry is EntrySaved) {
                    final saved = widget.entry as EntrySaved;
                    final confirmed = await showConfirmDialog(
                      context,
                      title: 'Remove from Library',
                      message:
                          'Remove "${saved.title}" from your library? Its '
                          'progress, notes, categories and downloads are '
                          'deleted.',
                      confirmLabel: 'Remove',
                      destructive: true,
                    );
                    if (!confirmed) return;
                    try {
                      final entryDetailed = await saved.toDetailed();
                      await saved.delete();
                      if (mounted) {
                        widget.onEntryChanged(entryDetailed);
                      }
                    } catch (e, stack) {
                      logger.e(
                        'Failed to remove entry from library',
                        error: e,
                        stackTrace: stack,
                      );
                      showToast(
                        'Could not remove "${saved.title}": $e',
                        ToastKind.error,
                      );
                    }
                  } else if (widget.entry is EntryDetailed) {
                    final saved = await (widget.entry as EntryDetailed)
                        .toSaved();
                    if (mounted) {
                      widget.onEntryChanged(saved);
                    }
                  }
                }
              : null,
          onLongPress: _isEnabled ? _showPicker : null,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                _isInLibrary ? Icons.check_circle : Icons.add_circle_outline,
                size: 18,
              ).paddingOnly(right: DionSpacing.sm),
              Text(
                _isInLibrary ? 'IN LIBRARY' : 'ADD TO LIBRARY',
                style: context.labelMedium?.copyWith(
                  letterSpacing: 0.8,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    ).paddingOnly(bottom: 28);
  }
}

class _UserRatingSection extends StatefulWidget {
  final EntrySaved entry;

  const _UserRatingSection({required this.entry});

  @override
  State<_UserRatingSection> createState() => _UserRatingSectionState();
}

class _UserRatingSectionState extends State<_UserRatingSection> {
  double? _preview;

  @override
  Widget build(BuildContext context) {
    final muted = context.theme.colorScheme.onSurface.withValues(alpha: 0.8);
    return ListenableBuilder(
      listenable: Listenable.merge([
        locate<Database>().getListenable(DBEvent.entryUpdated),
        settings.library.rating.step,
      ]),
      builder: (context, _) {
        final shown = _preview ?? widget.entry.userRating;
        return Row(
          children: [
            Text(
              'YOUR RATING',
              style: context.labelMedium?.copyWith(
                fontWeight: FontWeight.w500,
                letterSpacing: 1.0,
                color: muted,
              ),
            ).paddingOnly(right: DionSpacing.md),
            StarRatingInput(
              value: widget.entry.userRating,
              size: 20,
              step: settings.library.rating.step.value,
              onChanged: (value) => setState(() => _preview = value),
              onChangeEnd: (value) {
                setState(() => _preview = null);
                unawaited(
                  locate<RatingService>().setRating(
                    widget.entry,
                    value,
                    RatingSource.stars,
                  ),
                );
              },
            ),
            if (shown != null)
              Text(
                shown.toStringAsFixed(
                  settings.library.rating.step.value == RatingStep.free ? 2 : 1,
                ),
                style: context.labelMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color: muted,
                ),
              ).paddingOnly(left: DionSpacing.sm),
          ],
        );
      },
    ).paddingOnly(bottom: 20);
  }
}

class _EntryNoteSection extends StatelessWidget {
  final EntrySaved entry;

  const _EntryNoteSection({required this.entry});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: locate<Database>().getListenable(DBEvent.entryUpdated),
      builder: (context, _) {
        final note = entry.note?.trim() ?? '';
        if (note.isEmpty) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Clickable(
              onTap: () => context.push('/note', extra: [entry]),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.sticky_note_2_outlined,
                    size: 13,
                    color: context.theme.colorScheme.onSurface.withValues(
                      alpha: 0.8,
                    ),
                  ),
                  const SizedBox(width: DionSpacing.xs + 2),
                  Text(
                    'NOTES',
                    style: context.labelMedium?.copyWith(
                      fontWeight: FontWeight.w500,
                      letterSpacing: 1.0,
                      color: context.theme.colorScheme.onSurface.withValues(
                        alpha: 0.8,
                      ),
                    ),
                  ),
                  const SizedBox(width: DionSpacing.sm),
                  Icon(
                    Icons.edit_outlined,
                    size: 12,
                    color: context.theme.colorScheme.onSurface.withValues(
                      alpha: 0.45,
                    ),
                  ),
                ],
              ),
            ).paddingOnly(bottom: DionSpacing.xs),
            NoteMarkdown(
              data: note,
              onWikiLink: (target) => openWikiLink(context, entry, target),
            ),
          ],
        ).paddingOnly(bottom: DionSpacing.xl);
      },
    );
  }
}

sealed class _RepoSearch {
  const _RepoSearch();
}

class _RepoSearchIdle extends _RepoSearch {
  const _RepoSearchIdle();
}

class _RepoSearchRunning extends _RepoSearch {
  const _RepoSearchRunning();
}

class _RepoSearchFound extends _RepoSearch {
  final RemoteExtension remote;
  final bool installing;
  const _RepoSearchFound(this.remote, {this.installing = false});
}

class _RepoSearchMissing extends _RepoSearch {
  const _RepoSearchMissing();
}

class _MissingExtensionWarning extends StatefulWidget {
  final String extensionId;

  const _MissingExtensionWarning({required this.extensionId});

  @override
  State<_MissingExtensionWarning> createState() =>
      _MissingExtensionWarningState();
}

class _MissingExtensionWarningState extends State<_MissingExtensionWarning> {
  _RepoSearch _search = const _RepoSearchIdle();

  Future<void> _runSearch() async {
    setState(() => _search = const _RepoSearchRunning());
    final remote = await locate<ExtensionUpdateService>().findInRepos(
      widget.extensionId,
    );
    safeSetState(() {
      _search = remote == null
          ? const _RepoSearchMissing()
          : _RepoSearchFound(remote);
    });
  }

  Future<void> _install(RemoteExtension remote) async {
    setState(() => _search = _RepoSearchFound(remote, installing: true));
    try {
      await installExtensionWithConsent(context, extension: remote);
    } catch (e, stack) {
      logger.e(
        'Failed to install extension ${remote.id}',
        error: e,
        stackTrace: stack,
      );
      showToast("Failed to install '${remote.name}'", ToastKind.error);
    }
    safeSetState(() => _search = _RepoSearchFound(remote));
  }

  @override
  Widget build(BuildContext context) {
    final hasRepos = settings.extension.repositories.value.isNotEmpty;
    return switch (_search) {
      _RepoSearchIdle() => _buildWarningBox(
        context,
        message: 'Extension not found',
        buttonText: hasRepos ? 'Search repos' : null,
        onTap: _runSearch,
      ),
      _RepoSearchRunning() => _buildWarningBox(
        context,
        message: 'Extension not found',
        buttonText: 'Searching…',
      ),
      _RepoSearchMissing() => _buildWarningBox(
        context,
        message: 'Extension not found in any connected repository',
        buttonText: 'Search again',
        onTap: _runSearch,
      ),
      _RepoSearchFound(:final remote, :final installing) => _buildWarningBox(
        context,
        message: remote.compatible
            ? "Extension not installed — '${remote.name}' v${remote.version} is available"
            : "Extension not installed — '${remote.name}' v${remote.version} was found but is incompatible",
        buttonText: !remote.compatible
            ? null
            : installing
            ? 'Installing…'
            : 'Install',
        onTap: installing ? null : () => _install(remote),
      ),
    };
  }
}

/// Attached entry/source extensions only contribute their content while
/// enabled, and Detail only listens to the bound extension — so observe the
/// attached ones directly to keep the warnings in sync with enable/disable.
class _AttachedExtensionWarnings extends StatefulWidget {
  final EntrySaved entry;

  const _AttachedExtensionWarnings({required this.entry});

  @override
  State<_AttachedExtensionWarnings> createState() =>
      _AttachedExtensionWarningsState();
}

class _AttachedExtensionWarningsState extends State<_AttachedExtensionWarnings>
    with StateDisposeScopeMixin {
  List<(String kind, EntryExtension attached)> get _attached => [
    for (final attached in widget.entry.entryExtensions)
      ('Entry extension', attached),
    for (final attached in widget.entry.sourceExtensions)
      ('Source extension', attached),
  ];

  List<Observer> _observers = const [];

  @override
  void initState() {
    super.initState();
    _observeExtensions();
  }

  @override
  void didUpdateWidget(covariant _AttachedExtensionWarnings oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.entry, widget.entry)) {
      _observeExtensions();
    }
  }

  void _observeExtensions() {
    for (final observer in _observers) {
      observer.dispose();
    }
    _observers = [
      for (final (_, attached) in _attached)
        if (attached.extension case final extension?)
          Observer(() => safeSetState(), extension)..disposedBy(scope),
    ];
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (kind, attached) in _attached)
          if (attached.extension case final extension?
              when !extension.isenabled)
            _buildWarningBox(
              context,
              message: "$kind '${extension.name}' is disabled",
              buttonText: 'Enable',
              onTap: extension.enable,
            ),
      ],
    );
  }
}
