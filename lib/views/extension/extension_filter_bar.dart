import 'package:awesome_extensions/awesome_extensions.dart';
import 'package:dionysos/service/extension_catalog.dart';
import 'package:dionysos/utils/design_tokens.dart';
import 'package:dionysos/utils/language.dart';
import 'package:dionysos/views/extension/extension_meta.dart';
import 'package:dionysos/widgets/buttons/switch.dart';
import 'package:dionysos/widgets/buttons/textbutton.dart';
import 'package:dionysos/widgets/searchbar.dart';
import 'package:flutter/material.dart';

class ExtensionFilterOption {
  final String label;
  final IconData? icon;
  final bool selected;
  final int count;
  final VoidCallback onToggle;

  const ExtensionFilterOption({
    required this.label,
    required this.selected,
    required this.count,
    required this.onToggle,
    this.icon,
  });
}

class ExtensionFilterOptions {
  final List<ExtensionFilterOption> content;
  final List<ExtensionFilterOption> addOns;
  final List<ExtensionFilterOption> languages;
  final List<ExtensionFilterOption> repositories;
  final bool showNsfw;
  final VoidCallback onToggleNsfw;

  factory ExtensionFilterOptions({
    required ExtensionFilters filters,
    required List<ExtensionListing> listings,
    required Iterable<CatalogRepo> repos,
    required ValueChanged<ExtensionFilters> onChanged,
  }) {
    List<ExtensionListing> candidates(ExtensionFacet facet) => [
      for (final listing in listings)
        if (filters.matches(listing, ignoring: facet)) listing,
    ];
    int count(
      List<ExtensionListing> candidates,
      bool Function(ExtensionListing listing) matches,
    ) => candidates.where(matches).length;

    final purposeCandidates = candidates(ExtensionFacet.purpose);
    final languageCandidates = candidates(ExtensionFacet.language);
    final repoCandidates = candidates(ExtensionFacet.repository);

    List<ExtensionFilterOption> purposes({required bool isContent}) => [
      for (final purpose in ExtensionPurpose.values)
        if (purpose.isContent == isContent)
          ExtensionFilterOption(
            label: purpose.label,
            icon: purpose.icon,
            selected: filters.purposes.contains(purpose),
            count: count(
              purposeCandidates,
              (listing) => listing.purposes.contains(purpose),
            ),
            onToggle: () => onChanged(
              filters.copyWith(purposes: _toggled(filters.purposes, purpose)),
            ),
          ),
    ];

    final languages = {
      ...filters.languages,
      for (final listing in listings) ...listing.languages,
    }.toList()..sort((a, b) => languageName(a).compareTo(languageName(b)));

    return ExtensionFilterOptions._(
      content: purposes(isContent: true),
      addOns: purposes(isContent: false),
      languages: [
        for (final language in languages)
          ExtensionFilterOption(
            label: languageName(language),
            selected: filters.languages.contains(language),
            count: count(
              languageCandidates,
              (listing) => listing.speaks(language),
            ),
            onToggle: () => onChanged(
              filters.copyWith(
                languages: _toggled(filters.languages, language),
              ),
            ),
          ),
      ],
      repositories: [
        for (final repo in repos)
          ExtensionFilterOption(
            label: repo.label,
            icon: repo.error == null ? null : Icons.error_outline,
            selected: filters.repoUrls.contains(repo.url),
            count: count(
              repoCandidates,
              (listing) => listing.repoUrls.contains(repo.url),
            ),
            onToggle: () => onChanged(
              filters.copyWith(repoUrls: _toggled(filters.repoUrls, repo.url)),
            ),
          ),
      ],
      showNsfw: filters.showNsfw,
      onToggleNsfw: () =>
          onChanged(filters.copyWith(showNsfw: !filters.showNsfw)),
    );
  }

  const ExtensionFilterOptions._({
    required this.content,
    required this.addOns,
    required this.languages,
    required this.repositories,
    required this.showNsfw,
    required this.onToggleNsfw,
  });

  static Set<T> _toggled<T>(Set<T> values, T value) => values.contains(value)
      ? ({...values}..remove(value))
      : {...values, value};
}

class ExtensionFilterBar extends StatelessWidget {
  static const double _singleRowWidth = 720;

  final TextEditingController searchController;
  final ExtensionFilters filters;
  final ExtensionFilterOptions options;
  final ValueChanged<ExtensionFilters> onChanged;
  final VoidCallback onOpenSheet;

  const ExtensionFilterBar({
    super.key,
    required this.searchController,
    required this.filters,
    required this.options,
    required this.onChanged,
    required this.onOpenSheet,
  });

  @override
  Widget build(BuildContext context) {
    final search = DionSearchbar(
      controller: searchController,
      hintText: 'Search extensions',
      onChanged: (value) => onChanged(filters.copyWith(query: value.trim())),
    );
    if (context.isCompactWindow) {
      final selectionCount = filters.selectionCount;
      return Row(
        spacing: DionSpacing.sm,
        children: [
          Expanded(child: search),
          DionTextbutton(
            type: selectionCount > 0 ? ButtonType.elevated : ButtonType.ghost,
            onPressed: onOpenSheet,
            child: _ButtonLabel(
              text: selectionCount > 0 ? 'Filters $selectionCount' : 'Filters',
              leading: Icons.tune,
            ),
          ),
        ],
      );
    }
    final menus = [
      _FilterMenu(
        title: 'Type',
        groups: {'Content': options.content, 'Add-ons': options.addOns},
      ),
      _FilterMenu(title: 'Language', groups: {'': options.languages}),
      _FilterMenu(
        title: 'Repository',
        groups: {'': options.repositories},
        footer: _NsfwToggle(options: options),
      ),
      if (filters.selectionCount > 0)
        DionTextbutton(
          type: ButtonType.ghost,
          onPressed: () =>
              onChanged(filters.cleared().copyWith(query: filters.query)),
          child: const _ButtonLabel(text: 'Clear', leading: Icons.close),
        ),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= _singleRowWidth) {
          return Row(
            spacing: DionSpacing.sm,
            children: [
              Expanded(child: search),
              ...menus,
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: DionSpacing.sm,
          children: [
            search,
            Wrap(
              spacing: DionSpacing.sm,
              runSpacing: DionSpacing.sm,
              children: menus,
            ),
          ],
        );
      },
    );
  }
}

class _ButtonLabel extends StatelessWidget {
  final String text;
  final IconData? leading;
  final IconData? trailing;

  const _ButtonLabel({required this.text, this.leading, this.trailing});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: DionSpacing.xs,
      children: [
        if (leading != null) Icon(leading, size: 18),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 160),
          child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
        if (trailing != null) Icon(trailing, size: 18),
      ],
    );
  }
}

class _FilterMenu extends StatelessWidget {
  static const int _maxNamedSelections = 2;

  final String title;
  final Map<String, List<ExtensionFilterOption>> groups;
  final Widget? footer;

  const _FilterMenu({required this.title, required this.groups, this.footer});

  String _buttonText(List<String> selected) {
    if (selected.isEmpty) return title;
    final named = selected.take(_maxNamedSelections).join(', ');
    final hidden = selected.length - _maxNamedSelections;
    return hidden > 0 ? '$named +$hidden' : named;
  }

  @override
  Widget build(BuildContext context) {
    final selected = [
      for (final options in groups.values)
        for (final option in options)
          if (option.selected) option.label,
    ];
    return MenuAnchor(
      style: MenuStyle(
        maximumSize: WidgetStatePropertyAll(
          Size(320, MediaQuery.sizeOf(context).height * 0.7),
        ),
      ),
      menuChildren: [
        for (final MapEntry(key: heading, value: options)
            in groups.entries) ...[
          if (heading.isNotEmpty) _GroupHeading(heading),
          for (final option in options) _MenuOption(option: option),
        ],
        ?footer,
      ],
      builder: (context, menu, _) => DionTextbutton(
        type: selected.isEmpty ? ButtonType.ghost : ButtonType.elevated,
        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
        child: _ButtonLabel(
          text: _buttonText(selected),
          trailing: Icons.expand_more,
        ),
      ),
    );
  }
}

class _GroupHeading extends StatelessWidget {
  final String text;

  const _GroupHeading(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        DionSpacing.md,
        DionSpacing.md,
        DionSpacing.md,
        DionSpacing.xs,
      ),
      child: Text(
        text,
        style: DionTypography.labelMedium(context.textSecondary),
      ),
    );
  }
}

class _MenuOption extends StatelessWidget {
  final ExtensionFilterOption option;

  const _MenuOption({required this.option});

  @override
  Widget build(BuildContext context) {
    final primary = context.theme.colorScheme.primary;
    return Semantics(
      selected: option.selected,
      child: MenuItemButton(
        closeOnActivate: false,
        onPressed: option.onToggle,
        style: option.selected
            ? ButtonStyle(
                backgroundColor: WidgetStatePropertyAll(
                  primary.withValues(alpha: 0.15),
                ),
                foregroundColor: WidgetStatePropertyAll(primary),
                iconColor: WidgetStatePropertyAll(primary),
              )
            : null,
        leadingIcon: option.icon == null ? null : Icon(option.icon, size: 18),
        trailingIcon: Text(
          '${option.count}',
          style: DionTypography.bodySmall(context.textTertiary),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 120, maxWidth: 200),
          child: Text(option.label),
        ),
      ),
    );
  }
}

class _NsfwToggle extends StatelessWidget {
  final ExtensionFilterOptions options;

  const _NsfwToggle({required this.options});

  @override
  Widget build(BuildContext context) {
    return MergeSemantics(
      child: InkWell(
        onTap: options.onToggleNsfw,
        child: Padding(
          padding: const EdgeInsets.only(left: DionSpacing.md),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Expanded(
                child: Text(
                  'Show 18+',
                  style: DionTypography.bodyMedium(context.textPrimary),
                ),
              ),
              DionSwitch(
                value: options.showNsfw,
                onChanged: (_) => options.onToggleNsfw(),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class ExtensionFilterSheet extends StatelessWidget {
  final ExtensionFilterOptions options;
  final int resultCount;

  const ExtensionFilterSheet({
    super.key,
    required this.options,
    required this.resultCount,
  });

  @override
  Widget build(BuildContext context) {
    final groups = {
      'Content': options.content,
      'Add-ons': options.addOns,
      'Language': options.languages,
      'Repository': options.repositories,
    };
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Flexible(
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final MapEntry(key: heading, value: group)
                    in groups.entries)
                  if (group.isNotEmpty) ...[
                    _GroupHeading(heading),
                    Wrap(
                      spacing: DionSpacing.sm,
                      runSpacing: DionSpacing.xs,
                      children: [
                        for (final option in group)
                          FilterChip(
                            avatar: option.icon == null
                                ? null
                                : Icon(option.icon, size: 18),
                            label: Text(option.label),
                            showCheckmark: false,
                            selected: option.selected,
                            onSelected: (_) => option.onToggle(),
                          ),
                      ],
                    ).paddingSymmetric(horizontal: DionSpacing.md),
                  ],
                _NsfwToggle(options: options).paddingOnly(top: DionSpacing.sm),
              ],
            ),
          ),
        ),
        DionTextbutton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(
            'Show $resultCount extension${resultCount == 1 ? '' : 's'}',
          ),
        ).paddingAll(DionSpacing.md),
      ],
    );
  }
}
