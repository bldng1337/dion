import 'package:awesome_extensions/awesome_extensions.dart';
import 'package:dionysos/service/extension.dart' as src;
import 'package:dionysos/service/extension_catalog.dart';
import 'package:dionysos/utils/design_tokens.dart';
import 'package:dionysos/utils/language.dart';
import 'package:dionysos/utils/media_type.dart';
import 'package:flutter/material.dart';
import 'package:rdion_runtime/rdion_runtime.dart' as rust;

extension InstalledExtensionKinds on src.Extension {
  List<rust.ExtensionKind> get extensionKinds => [
    for (final type in data.extensionType)
      switch (type) {
        rust.ExtensionType_EntryProvider() => rust.ExtensionKind.entryProvider,
        rust.ExtensionType_SourceProcessor() =>
          rust.ExtensionKind.sourceProcessor,
        rust.ExtensionType_EntryProcessor() =>
          rust.ExtensionKind.entryProcessor,
        rust.ExtensionType_URLHandler() => rust.ExtensionKind.urlHandler,
      },
  ];
}

enum ExtensionPurpose {
  books('Books', isContent: true),
  comics('Comics', isContent: true),
  video('Video', isContent: true),
  audio('Audio', isContent: true),
  metadataTools('Metadata tools'),
  readerTools('Reader tools'),
  linkHandlers('Link handlers');

  final String label;
  final bool isContent;

  const ExtensionPurpose(this.label, {this.isContent = false});

  IconData get icon => switch (this) {
    books => rust.MediaType.book.icon,
    comics => rust.MediaType.comic.icon,
    video => rust.MediaType.video.icon,
    audio => rust.MediaType.audio.icon,
    metadataTools => Icons.tune,
    readerTools => Icons.document_scanner_outlined,
    linkHandlers => Icons.link,
  };
}

Set<ExtensionPurpose> extensionPurposes(
  Iterable<rust.ExtensionKind> kinds,
  Set<rust.MediaType> mediaTypes,
) {
  final processesEntries = kinds.contains(rust.ExtensionKind.entryProcessor);
  final providesContent =
      kinds.contains(rust.ExtensionKind.entryProvider) && !processesEntries;
  return {
    if (providesContent) ...{
      if (mediaTypes.contains(rust.MediaType.book)) ExtensionPurpose.books,
      if (mediaTypes.contains(rust.MediaType.comic)) ExtensionPurpose.comics,
      if (mediaTypes.contains(rust.MediaType.video)) ExtensionPurpose.video,
      if (mediaTypes.contains(rust.MediaType.audio)) ExtensionPurpose.audio,
    },
    if (processesEntries) ExtensionPurpose.metadataTools,
    if (kinds.contains(rust.ExtensionKind.sourceProcessor))
      ExtensionPurpose.readerTools,
    if (kinds.contains(rust.ExtensionKind.urlHandler))
      ExtensionPurpose.linkHandlers,
  };
}

class ExtensionListing {
  final String id;
  final String name;
  final String version;
  final Set<ExtensionPurpose> purposes;
  final Set<String> languages;
  final bool multilingual;
  final bool nsfw;
  final Set<String> repoUrls;
  final src.Extension? installed;
  final src.RemoteExtension? remote;
  final List<String> _searchText;

  ExtensionListing._({
    required this.id,
    required this.name,
    required this.version,
    required this.purposes,
    required List<String> languageCodes,
    required this.nsfw,
    required this.repoUrls,
    required List<String> searchTerms,
    this.installed,
    this.remote,
  }) : languages = {
         for (final code in languageCodes)
           if (!isMultilingualCode(code)) code.toLowerCase(),
       },
       multilingual = languageCodes.any(isMultilingualCode),
       _searchText = [
         name.toLowerCase(),
         for (final term in searchTerms) term.toLowerCase(),
       ];

  factory ExtensionListing.installed(
    src.Extension extension, {
    Set<String> repoUrls = const {},
  }) => ExtensionListing._(
    id: extension.id,
    name: extension.name,
    version: extension.data.version,
    purposes: extensionPurposes(
      extension.extensionKinds,
      extension.data.mediaType,
    ),
    languageCodes: extension.data.lang,
    nsfw: extension.data.nsfw,
    searchTerms: [...extension.data.author, ...extension.data.tags],
    repoUrls: repoUrls,
    installed: extension,
  );

  factory ExtensionListing.available(
    src.RemoteExtension extension, {
    required Set<String> repoUrls,
  }) => ExtensionListing._(
    id: extension.id,
    name: extension.name,
    version: extension.version,
    purposes: extensionPurposes(extension.extensionKinds, extension.mediaType),
    languageCodes: extension.lang,
    nsfw: extension.nsfw,
    searchTerms: [...extension.authors, ...extension.tags],
    repoUrls: repoUrls,
    remote: extension,
  );

  bool speaks(String language) =>
      multilingual || languages.isEmpty || languages.contains(language);

  String get languageSummary {
    if (multilingual) return 'Multilingual';
    if (languages.length > 2) return '${languages.length} languages';
    return languages.map(languageName).join(', ');
  }
}

List<ExtensionListing> buildExtensionListings({
  required Iterable<src.Extension> installed,
  required Iterable<CatalogRepo> repos,
  Set<String> preferredRepoUrls = const {},
}) {
  final repoUrls = <String, Set<String>>{};
  final candidates = <String, (src.RemoteExtension, bool)>{};
  for (final repo in repos) {
    final preferred = preferredRepoUrls.contains(repo.url);
    for (final extension in repo.extensions) {
      repoUrls.putIfAbsent(extension.id, () => {}).add(repo.url);
      final current = candidates[extension.id];
      final better =
          current == null ||
          (preferred == current.$2
              ? compareCatalogCandidates(extension, current.$1) > 0
              : preferred);
      if (better) candidates[extension.id] = (extension, preferred);
    }
  }
  final installedIds = {for (final extension in installed) extension.id};
  return [
    for (final extension in installed)
      ExtensionListing.installed(
        extension,
        repoUrls: repoUrls[extension.id] ?? const {},
      ),
    for (final (extension, _) in candidates.values)
      if (!installedIds.contains(extension.id))
        ExtensionListing.available(
          extension,
          repoUrls: repoUrls[extension.id]!,
        ),
  ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
}

enum ExtensionFacet { purpose, language, repository }

class ExtensionFilters {
  final String query;
  final Set<ExtensionPurpose> purposes;
  final Set<String> languages;
  final Set<String> repoUrls;
  final bool showNsfw;

  const ExtensionFilters({
    this.query = '',
    this.purposes = const {},
    this.languages = const {},
    this.repoUrls = const {},
    this.showNsfw = false,
  });

  int get selectionCount =>
      purposes.length + languages.length + repoUrls.length;

  ExtensionFilters copyWith({
    String? query,
    Set<ExtensionPurpose>? purposes,
    Set<String>? languages,
    Set<String>? repoUrls,
    bool? showNsfw,
  }) => ExtensionFilters(
    query: query ?? this.query,
    purposes: purposes ?? this.purposes,
    languages: languages ?? this.languages,
    repoUrls: repoUrls ?? this.repoUrls,
    showNsfw: showNsfw ?? this.showNsfw,
  );

  ExtensionFilters cleared() => ExtensionFilters(showNsfw: showNsfw);

  bool matches(ExtensionListing listing, {ExtensionFacet? ignoring}) {
    if (listing.nsfw && !showNsfw && listing.installed == null) return false;
    if (ignoring != ExtensionFacet.purpose &&
        purposes.isNotEmpty &&
        !purposes.any(listing.purposes.contains)) {
      return false;
    }
    if (ignoring != ExtensionFacet.language &&
        languages.isNotEmpty &&
        !languages.any(listing.speaks)) {
      return false;
    }
    if (ignoring != ExtensionFacet.repository &&
        repoUrls.isNotEmpty &&
        !repoUrls.any(listing.repoUrls.contains)) {
      return false;
    }
    final needle = query.toLowerCase();
    return needle.isEmpty ||
        listing._searchText.any((text) => text.contains(needle));
  }
}

class ExtensionMetaChips extends StatelessWidget {
  final Set<ExtensionPurpose> purposes;
  final List<String> languages;

  const ExtensionMetaChips({
    super.key,
    required this.purposes,
    this.languages = const [],
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colorScheme;
    return Wrap(
      spacing: DionSpacing.xs,
      runSpacing: DionSpacing.xs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final purpose in purposes)
          _MetaBadge(
            background: colors.secondaryContainer,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  purpose.icon,
                  size: 12,
                  color: colors.onSecondaryContainer,
                ),
                const SizedBox(width: DionSpacing.xs),
                Text(
                  purpose.label,
                  style: context.bodySmall?.copyWith(
                    color: colors.onSecondaryContainer,
                  ),
                ),
              ],
            ),
          ),
        for (final language in languages)
          _MetaBadge(
            child: Text(
              isMultilingualCode(language)
                  ? 'Multilingual'
                  : languageName(language),
              style: context.bodySmall,
            ),
          ),
      ],
    );
  }
}

class _MetaBadge extends StatelessWidget {
  final Widget child;
  final Color? background;

  const _MetaBadge({required this.child, this.background});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: background ?? context.theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(DionRadius.sm),
      ),
      child: child,
    );
  }
}
