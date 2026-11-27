import 'package:dionysos/data/category.dart';
import 'package:dionysos/service/extension.dart';
import 'package:metis/metis.dart' show DBRecord;
import 'package:rdion_runtime/rdion_runtime.dart' show MediaType, ReleaseStatus;

sealed class EntryScope {
  const EntryScope();

  void writeCondition(List<String> conditions, Map<String, dynamic> vars);
}

class EntryScopeAll extends EntryScope {
  const EntryScopeAll();
  @override
  void writeCondition(List<String> conditions, Map<String, dynamic> vars) {
    // No restriction — every entry is in scope.
  }
}

class EntryScopeUncategorized extends EntryScope {
  const EntryScopeUncategorized();
  @override
  void writeCondition(List<String> conditions, Map<String, dynamic> vars) {
    conditions.add('categories = []');
  }
}

class EntryScopeCategory extends EntryScope {
  final Category category;
  const EntryScopeCategory(this.category);
  @override
  void writeCondition(List<String> conditions, Map<String, dynamic> vars) {
    conditions.add('categories CONTAINS \$scope_category');
    vars['scope_category'] = category.id;
  }

  @override
  bool operator ==(Object other) =>
      other is EntryScopeCategory && other.category == category;

  @override
  int get hashCode => category.hashCode;
}

enum LibrarySortKey {
  none,
  title,
  totalChapters,
  chaptersRead,
  chaptersUnread,
  rating;

  String get label => switch (this) {
    none => 'Default',
    title => 'Title',
    totalChapters => 'Total episodes',
    chaptersRead => 'Episodes finished',
    chaptersUnread => 'Episodes unfinished',
    rating => 'Rating',
  };
}

class LibrarySort {
  final LibrarySortKey key;
  final bool descending;

  const LibrarySort({this.key = LibrarySortKey.none, this.descending = false});

  bool get isActive => key != LibrarySortKey.none;

  LibrarySort copyWith({LibrarySortKey? key, bool? descending}) => LibrarySort(
    key: key ?? this.key,
    descending: descending ?? this.descending,
  );

  String? get _column => switch (key) {
    LibrarySortKey.none => null,
    LibrarySortKey.title => 'sort_title',
    LibrarySortKey.totalChapters => 'sort_total_chapters',
    LibrarySortKey.chaptersRead => 'sort_chapters_read',
    LibrarySortKey.chaptersUnread => 'sort_chapters_unread',
    LibrarySortKey.rating => 'sort_rating',
  };

  String get orderClause {
    final column = _column;
    if (column == null) return ' ORDER BY id';
    return ' ORDER BY $column ${descending ? 'DESC' : 'ASC'}, id';
  }

  @override
  bool operator ==(Object other) =>
      other is LibrarySort &&
      other.key == key &&
      other.descending == descending;

  @override
  int get hashCode => Object.hash(key, descending);
}

enum LibraryDownloadFilter {
  downloaded,
  notDownloaded;

  String get label => switch (this) {
    downloaded => 'Downloaded',
    notDownloaded => 'Not downloaded',
  };
}

class LibraryFilters {
  final Set<MediaType> mediaTypes;
  final Set<String> extensionIds;
  final Set<ReleaseStatus> statuses;
  final Set<LibraryDownloadFilter> downloadStates;
  final bool trackedOnly;

  const LibraryFilters({
    this.mediaTypes = const {},
    this.extensionIds = const {},
    this.statuses = const {},
    this.downloadStates = const {},
    this.trackedOnly = false,
  });

  static const LibraryFilters empty = LibraryFilters();

  bool get isActive =>
      mediaTypes.isNotEmpty ||
      extensionIds.isNotEmpty ||
      statuses.isNotEmpty ||
      downloadStates.isNotEmpty ||
      trackedOnly;

  LibraryFilters copyWith({
    Set<MediaType>? mediaTypes,
    Set<String>? extensionIds,
    Set<ReleaseStatus>? statuses,
    Set<LibraryDownloadFilter>? downloadStates,
    bool? trackedOnly,
  }) => LibraryFilters(
    mediaTypes: mediaTypes ?? this.mediaTypes,
    extensionIds: extensionIds ?? this.extensionIds,
    statuses: statuses ?? this.statuses,
    downloadStates: downloadStates ?? this.downloadStates,
    trackedOnly: trackedOnly ?? this.trackedOnly,
  );

  // Download state lives on the filesystem, so callers resolve the affected
  // entries up front and only pay for it when exactly one state is selected;
  // both (or neither) selected match every entry.
  void writeConditions(
    List<String> conditions,
    Map<String, dynamic> vars, {
    Set<DBRecord> downloadedIds = const {},
  }) {
    if (mediaTypes.isNotEmpty) {
      // Stored as capitalized strings ("Video", "Audio", …).
      final values = mediaTypes.map((m) => "'${m.jsonValue}'").join(', ');
      conditions.add('entry.media_type IN [$values]');
    }
    if (extensionIds.isNotEmpty) {
      vars['flt_extensions'] = extensionIds.toList();
      conditions.add('extensionid IN \$flt_extensions');
    }
    if (statuses.isNotEmpty) {
      final values = statuses.map((s) => "'${s.jsonValue}'").join(', ');
      conditions.add('entry.status IN [$values]');
    }
    if (downloadStates.length == 1) {
      vars['flt_downloaded'] = downloadedIds.toList();
      conditions.add(
        downloadStates.single == LibraryDownloadFilter.downloaded
            ? 'id IN \$flt_downloaded'
            : 'id NOT IN \$flt_downloaded',
      );
    }
    if (trackedOnly) {
      conditions.add('count(episodedata) > 0');
    }
  }

  @override
  bool operator ==(Object other) =>
      other is LibraryFilters &&
      _setEq(other.mediaTypes, mediaTypes) &&
      _setEq(other.extensionIds, extensionIds) &&
      _setEq(other.statuses, statuses) &&
      _setEq(other.downloadStates, downloadStates) &&
      other.trackedOnly == trackedOnly;

  @override
  int get hashCode => Object.hash(
    Object.hashAll(mediaTypes),
    Object.hashAll(extensionIds),
    Object.hashAll(statuses),
    Object.hashAll(downloadStates),
    trackedOnly,
  );
}

bool _setEq<T>(Set<T> a, Set<T> b) => a.length == b.length && a.containsAll(b);

extension on MediaType {
  String get jsonValue => switch (this) {
    MediaType.video => 'Video',
    MediaType.audio => 'Audio',
    MediaType.book => 'Book',
    MediaType.comic => 'Comic',
    MediaType.unknown => 'Unknown',
  };
}

extension on ReleaseStatus {
  String get jsonValue => switch (this) {
    ReleaseStatus.releasing => 'Releasing',
    ReleaseStatus.complete => 'Complete',
    ReleaseStatus.unknown => 'Unknown',
  };
}
