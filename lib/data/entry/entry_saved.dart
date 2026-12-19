import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:dionysos/data/category.dart';
import 'package:dionysos/data/entry/entry_detailed.dart';
import 'package:dionysos/data/entry/entry_overrides.dart';
import 'package:dionysos/data/rating.dart';
import 'package:dionysos/data/settings/extension_setting.dart';
import 'package:dionysos/data/settings/settings.dart';
import 'package:dionysos/data/text_replacement.dart';
import 'package:dionysos/data/versioning.dart';
import 'package:dionysos/service/database.dart';
import 'package:dionysos/service/downloads.dart';
import 'package:dionysos/service/extension.dart';
import 'package:dionysos/utils/log.dart';
import 'package:dionysos/utils/release_prediction.dart';
import 'package:dionysos/utils/service.dart';
import 'package:metis/adapter/dataclass.dart';
import 'package:metis/adapter/sync/repo.dart';
import 'package:metis/metis.dart';
import 'package:rdion_runtime/rdion_runtime.dart' as rust;

class SavedQuote {
  final String text;
  final DateTime savedAt;

  const SavedQuote({required this.text, required this.savedAt});

  @override
  bool operator ==(Object other) =>
      other is SavedQuote && text == other.text && savedAt == other.savedAt;

  @override
  int get hashCode => Object.hash(text, savedAt);

  @override
  String toString() => 'SavedQuote{text: $text, savedAt: $savedAt}';

  Map<String, dynamic> toJson() {
    return {'text': text, 'savedAt': savedAt.toIso8601String()};
  }

  factory SavedQuote.fromJson(Map<String, dynamic> json) {
    return SavedQuote(
      text: json['text'] as String,
      savedAt: DateTime.parse(json['savedAt'] as String),
    );
  }
}

class SavedImage {
  final String url;
  final Map<String, String>? headers;
  final DateTime savedAt;

  const SavedImage({required this.url, this.headers, required this.savedAt});

  @override
  bool operator ==(Object other) =>
      other is SavedImage && url == other.url && savedAt == other.savedAt;

  @override
  int get hashCode => Object.hash(url, savedAt);

  @override
  String toString() =>
      'SavedImage{url: $url, headers: $headers, savedAt: $savedAt}';

  Map<String, dynamic> toJson() {
    return {
      'url': url,
      if (headers != null) 'headers': headers,
      'savedAt': savedAt.toIso8601String(),
    };
  }

  factory SavedImage.fromJson(Map<String, dynamic> json) {
    return SavedImage(
      url: json['url'] as String,
      headers: (json['headers'] as Map<String, dynamic>?)?.cast(),
      savedAt: DateTime.parse(json['savedAt'] as String),
    );
  }
}

class EpisodeData {
  bool bookmark;
  bool finished;
  String? progress;
  List<SavedQuote> quotes;
  List<SavedImage> images;
  String? note;
  EpisodeData({
    required this.bookmark,
    required this.finished,
    this.progress,
    List<SavedQuote>? quotes,
    List<SavedImage>? images,
    this.note,
  }) : quotes = quotes ?? [],
       images = images ?? [];
  EpisodeData.empty() : this(bookmark: false, finished: false, progress: null);

  bool get isEmpty =>
      !bookmark &&
      !finished &&
      progress == null &&
      quotes.isEmpty &&
      images.isEmpty &&
      note == null;

  @override
  bool operator ==(Object other) =>
      other is EpisodeData &&
      bookmark == other.bookmark &&
      finished == other.finished &&
      progress == other.progress &&
      note == other.note &&
      _listEquals(quotes, other.quotes) &&
      _listEquals(images, other.images);

  @override
  int get hashCode => Object.hash(
    bookmark,
    finished,
    progress,
    note,
    Object.hashAll(quotes),
    Object.hashAll(images),
  );

  @override
  String toString() {
    return 'EpisodeData{bookmark: $bookmark, finished: $finished, '
        'progress: $progress, quotes: $quotes, images: $images, '
        'note: $note}';
  }

  Map<String, dynamic> toJson() {
    return {
      'bookmark': bookmark,
      'finished': finished,
      'progress': progress,
      'quotes': quotes.map((e) => e.toJson()).toList(),
      'images': images.map((e) => e.toJson()).toList(),
      'note': note,
    };
  }

  factory EpisodeData.fromJson(Map<String, dynamic> json) {
    return EpisodeData(
      bookmark: json['bookmark'] as bool,
      finished: json['finished'] as bool,
      progress: json['progress'] as String?,
      quotes:
          (json['quotes'] as List<dynamic>?)
              ?.map((e) => SavedQuote.fromJson(e as Map<String, dynamic>))
              .toList() ??
          [],
      images:
          (json['images'] as List<dynamic>?)
              ?.map((e) => SavedImage.fromJson(e as Map<String, dynamic>))
              .toList() ??
          [],
      note: json['note'] as String?,
    );
  }
}

bool _listEquals<T>(List<T> a, List<T> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (int i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

class EntrySavedSettings {
  Setting<bool, SettingMetaData> reverse;
  Setting<bool, SettingMetaData> hideFinishedEpisodes;
  Setting<bool, SettingMetaData> onlyShowBookmarked;

  Setting<int, SettingMetaData> downloadNextEpisodes;
  Setting<bool, SettingMetaData> deleteOnFinish;
  Setting<List<TextReplacement>, SettingMetaData> replacements;

  EntrySavedSettings({
    bool? reverse,
    bool? hideFinishedEpisodes,
    int? downloadNextEpisodes,
    bool? deleteOnFinish,
    bool? onlyShowBookmarked,
    List<TextReplacement>? replacements,
  }) : reverse = Setting(reverse ?? false, const SettingMetaData()),
       hideFinishedEpisodes = Setting(
         hideFinishedEpisodes ?? false,
         const SettingMetaData(),
       ),
       onlyShowBookmarked = Setting(
         onlyShowBookmarked ?? false,
         const SettingMetaData(),
       ),
       downloadNextEpisodes = Setting(
         downloadNextEpisodes ?? 0,
         const SettingMetaData(),
       ),
       deleteOnFinish = Setting(
         deleteOnFinish ?? false,
         const SettingMetaData(),
       ),
       replacements = Setting(
         replacements ?? const [],
         const SettingMetaData(),
       );

  factory EntrySavedSettings.defaultSettings() {
    return EntrySavedSettings();
  }

  factory EntrySavedSettings.fromJson(dynamic json) {
    if (json == null) return EntrySavedSettings.defaultSettings();
    return EntrySavedSettings(
      reverse: json['reverse'] as bool,
      hideFinishedEpisodes: json['hideFinishedEpisodes'] as bool,
      downloadNextEpisodes: json['downloadNextEpisodes'] as int,
      deleteOnFinish: json['deleteOnFinish'] as bool,
      onlyShowBookmarked: json['onlyShowBookmarked'] as bool,
      replacements: (json['replacements'] as List<dynamic>?)
          ?.map((e) => TextReplacement.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'reverse': reverse.value,
      'hideFinishedEpisodes': hideFinishedEpisodes.value,
      'downloadNextEpisodes': downloadNextEpisodes.value,
      'deleteOnFinish': deleteOnFinish.value,
      'onlyShowBookmarked': onlyShowBookmarked.value,
      'replacements': replacements.value.map((e) => e.toJson()).toList(),
    };
  }
}

class EntryExtension {
  final String extensionId;
  Map<String, rust.Setting> extensionSettings;

  CustomUI? ui;

  List<Map<String, dynamic>>? patch;
  int? patchGeneration;

  EntryExtension({
    required this.extensionId,
    required this.extensionSettings,
    this.ui,
    this.patch,
    this.patchGeneration,
  });

  factory EntryExtension.fromJson(Map<String, dynamic> json) {
    return EntryExtension(
      extensionId: json['extensionId'] as String,
      extensionSettings: (json['settings'] as Map<String, dynamic>).map(
        (key, value) => MapEntry(key, rust.JsonSetting.fromJson(value)),
      ),
      ui: json['ui'] == null ? null : JsonCustomUI.fromJson(json['ui']),
      patch: (json['patch'] as List<dynamic>?)
          ?.map((e) => Map<String, dynamic>.from(e as Map))
          .toList(),
      patchGeneration: json['patchGeneration'] as int?,
    );
  }

  Extension? get extension =>
      locate<ExtensionService>().tryGetExtension(extensionId);

  Map<String, dynamic> toJson() {
    return {
      'extensionId': extensionId,
      'settings': extensionSettings.map(
        (key, value) => MapEntry(key, value.toJson()),
      ),
      'ui': ui?.toJson(),
      if (patch != null)
        'patch': patch!.map((op) => Map<String, dynamic>.from(op)).toList(),
      if (patchGeneration != null) 'patchGeneration': patchGeneration,
    };
  }
}

const entrySyncFields = FieldCrdt(
  groups: {
    // What a refresh rewrites. `entry` is folded from `original` and the extension patches, so these only make sense together.
    'source': [
      'entry',
      'original',
      'generation',
      'entryExtensions',
      'sourceExtensions',
      'lastRefreshed',
      'predictedNextRelease',
      'releaseInterval',
    ],
  },
  passive: {'source', 'extensionSettings'},
  lww: {
    'userRating': null,
    'note': null,
    'episode': 0,
    'nextReleaseOverride': null,
    'overrides': null,
    'savedSettings': null,
    'extensionSettings': null,
  },
  maps: {
    'episodedata': FieldMap(
      fields: {
        'bookmark': false,
        'finished': false,
        'progress': null,
        'note': null,
      },
      sets: {'quotes', 'images'},
    ),
  },
  sets: {'categories'},
  derived: {
    'version',
    'sort_title',
    'sort_total_chapters',
    'sort_chapters_read',
    'sort_chapters_unread',
    'sort_rating',
    'search_text',
  },
  recompute: recomputeEntryColumns,
);

Map<String, dynamic> recomputeEntryColumns(Map<String, dynamic> row) {
  final entry = row['entry'] as Map;
  final episodes = entry['episodes'] as List;
  final overrides = EntryOverrides.fromJson(row['overrides']);
  final titles = overrides.applyTitles(
    (entry['titles'] as List).cast<String>(),
  );
  final authors =
      overrides.author ?? (entry['author'] as List?)?.cast<String>();
  final data = row['episodedata'] as Map? ?? const {};
  final readCount = episodes.where((episode) {
    final item = data[(episode as Map)['id']['uid']];
    return item is Map && item['finished'] == true;
  }).length;
  return {
    ...row,
    'sort_title': titles.isEmpty ? '' : titles.first,
    'sort_total_chapters': episodes.length,
    'sort_chapters_read': readCount,
    'sort_chapters_unread': max(0, episodes.length - readCount),
    'sort_rating': entry['rating'] ?? 0,
    'search_text': [...titles, ...?authors].join(' '),
  };
}

class EntrySaved
    with DBConstClass, DBModifiableClass, DBLiveClass
    implements EntryDetailed {
  @override
  String boundExtensionId;

  rust.EntryDetailed original;

  rust.EntryDetailed entry;

  int generation;

  List<Category> categories;
  @override
  Map<String, rust.Setting> extensionSettings;
  EntrySavedSettings savedSettings;

  Map<String, EpisodeData> _episodedata;
  int episode;

  /// Category record ids as last persisted or hydrated. Null until the row was saved or read.
  Set<DBRecord>? _persistedCategoryIds;

  double? _persistedRating;
  String? _persistedNote;
  rust.TrackStatus? _persistedTrackStatus;

  List<EntryExtension> entryExtensions;
  List<EntryExtension> sourceExtensions;

  double? userRating;

  String? note;

  DateTime? lastRefreshed;

  DateTime? predictedNextRelease;

  Duration? releaseInterval;

  DateTime? nextReleaseOverride;

  EntryOverrides overrides;

  DateTime? get nextRelease => nextReleaseOverride ?? predictedNextRelease;

  @override
  rust.EntryDetailed get toRust => entry;

  EntrySaved({
    required this.entry,
    required this.original,
    this.generation = 0,
    required this.categories,
    required this.boundExtensionId,
    required this.episode,
    required this.savedSettings,
    required this.extensionSettings,
    this.entryExtensions = const [],
    this.sourceExtensions = const [],
    this.userRating,
    this.note,
    this.lastRefreshed,
    this.predictedNextRelease,
    this.releaseInterval,
    this.nextReleaseOverride,
    this.overrides = EntryOverrides.none,
    required this._episodedata,
  });

  Map<String, EpisodeData> get episodedata => _episodedata;

  bool get categoriesUnchangedSincePersisted {
    final persisted = _persistedCategoryIds;
    if (persisted == null) return false;
    return persisted.length == categories.length &&
        categories.every((c) => persisted.contains(c.id));
  }

  void notePersistedScope() {
    _persistedCategoryIds = {for (final c in categories) c.id};
    _persistedRating = userRating;
    _persistedNote = note;
    _persistedTrackStatus = trackStatusOf(categories);
  }

  List<rust.EntryActivity> get unpersistedActivities {
    final status = trackStatusOf(categories);
    final rating = userRating;
    return [
      if (rating != _persistedRating)
        rust.EntryActivity.ratingActivity(
          rating: rating == null ? null : rating / maxUserRating,
        ),
      if (note != _persistedNote) rust.EntryActivity.noteActivity(note: note),
      if (status != _persistedTrackStatus)
        rust.EntryActivity.statusActivity(status: status),
    ];
  }

  int get latestEpisode =>
      entry.episodes.lastIndexWhere(
        (e) => _episodedata[e.id.uid]?.finished ?? false,
      ) +
      1;
  int get totalEpisodes => episodes.length;

  EpisodeData getEpisodeData(int index) {
    final list = entry.episodes;
    if (index < 0 || index >= list.length) return EpisodeData.empty();
    return getEpisodeDataById(list[index].id.uid);
  }

  EpisodeData getEpisodeDataById(String uid) =>
      _episodedata.putIfAbsent(uid, EpisodeData.empty);

  void setSetting(String key, dynamic value) {
    final setting = extensionSettings[key];
    if (setting == null) return;
    extensionSettings[key] = setting.copyWith(
      value: setting.value.updateWith(value),
    );
  }

  rust.Setting? getSetting(String key) {
    return extensionSettings[key];
  }

  List<Setting<dynamic, EntrySettingMetaData<dynamic>>> get extsettings {
    return extensionSettings.entries.map((e) {
      final meta = EntrySettingMetaData(
        this,
        e.key,
        e.value.label,
        e.value.visible,
        e.value.ui,
      );
      return Setting.fromValue(
        e.value.default_.data as dynamic,
        e.value.value.data,
        meta,
      );
    }).toList();
  }

  @override
  Link? get poster => overrides.poster ?? entry.poster;
  @override
  EntryId get id => entry.id;
  @override
  String get url => entry.url;
  @override
  String get title => overrides.title ?? entry.titles.firstOrNull ?? '';
  @override
  List<String>? get titles => overrides.applyTitles(entry.titles);
  @override
  MediaType get mediaType => entry.mediaType;
  @override
  Link? get cover => overrides.cover ?? entry.cover;
  @override
  List<String>? get author => overrides.author ?? entry.author;
  @override
  double? get rating => entry.rating;
  @override
  double? get views => entry.views;
  @override
  int? get length => entry.length;
  @override
  CustomUI? get ui => original.ui;
  @override
  rust.ReleaseStatus get status => entry.status;
  @override
  String get description => overrides.description ?? entry.description;
  @override
  String get language => entry.language;
  @override
  List<Episode> get episodes => entry.episodes;
  @override
  List<String>? get genres => overrides.genres ?? entry.genres;
  @override
  Extension? get extension =>
      locate<ExtensionService>().tryGetExtension(boundExtensionId);

  @override
  FutureOr<EntryDetailed> toDetailed({rust.CancelToken? token}) {
    return EntryDetailed.fromSaved(this);
  }

  @override
  FutureOr<EntrySaved> toSaved({bool applyRules = true}) {
    return this;
  }

  @override
  Future<EntrySaved> toSavedWithCategories(
    List<Category> categories, {
    bool applyRules = true,
  }) async {
    // Already saved: rule application only happens on the initial save.
    this.categories = categories;
    await save();
    return this;
  }

  @override
  FutureOr<EntryDetailed> refresh({
    CancelToken? token,
    bool full = false,
  }) async {
    final previousReleased = releasedEpisodes;
    await locate<ExtensionService>().detail(this, token: token, full: full);
    unawaited(pruneHangingDownloads(this));
    lastRefreshed = DateTime.now();
    updateReleasePrediction();
    if (releasedEpisodes > previousReleased) {
      // The awaited release arrived; a user-set date no longer applies.
      nextReleaseOverride = null;
    }
    await save();
    return this;
  }

  void updateReleasePrediction() {
    final prediction = predictNextRelease(
      entry.episodes.map((e) => e.timestamp),
    );
    predictedNextRelease = prediction?.nextRelease;
    // A pre-announced next release carries no interval; keep the last
    // cadence estimate instead of discarding it.
    if (prediction != null && prediction.interval > Duration.zero) {
      releaseInterval = prediction.interval;
    }
  }

  Future<void> save({bool notifyExtensions = false, String? origin}) async {
    await locate<Database>().updateEntry(
      this,
      notifyExtensions: notifyExtensions,
      origin: origin,
    );
  }

  Future<void> delete() async {
    await locate<Database>().removeEntry(this);
  }

  @override
  Future<void> onDBChange(DBChange change) async {
    try {
      if (change.deleted) {
        locate<Database>().notifyListeners([DBEvent.entryAddedOrRemoved]);
        return;
      }
      final fresh = await EntrySaved.fromJson(await _changedRow(change));
      final categoriesChanged = !_sameCategories(fresh);
      boundExtensionId = fresh.boundExtensionId;
      entry = fresh.entry;
      original = fresh.original;
      generation = fresh.generation;
      categories = fresh.categories;
      extensionSettings = fresh.extensionSettings;
      savedSettings = fresh.savedSettings;
      _episodedata = fresh._episodedata;
      episode = fresh.episode;
      entryExtensions = fresh.entryExtensions;
      sourceExtensions = fresh.sourceExtensions;
      lastRefreshed = fresh.lastRefreshed;
      predictedNextRelease = fresh.predictedNextRelease;
      releaseInterval = fresh.releaseInterval;
      nextReleaseOverride = fresh.nextReleaseOverride;
      overrides = fresh.overrides;
      userRating = fresh.userRating;
      note = fresh.note;
      _persistedCategoryIds = fresh._persistedCategoryIds;
      _persistedRating = fresh._persistedRating;
      _persistedNote = fresh._persistedNote;
      _persistedTrackStatus = fresh._persistedTrackStatus;
      locate<Database>().notifyListeners([
        if (categoriesChanged) DBEvent.entryAddedOrRemoved,
        DBEvent.entryUpdated,
      ]);
    } catch (e, stack) {
      logger.e(
        'Failed to apply live database change to $dbId',
        error: e,
        stackTrace: stack,
      );
    }
  }

  bool _sameCategories(EntrySaved other) {
    final ids = {for (final c in categories) c.id};
    return ids.length == other.categories.length &&
        other.categories.every((c) => ids.contains(c.id));
  }

  Future<Map<String, dynamic>> _changedRow(DBChange change) async {
    final state = change.state;
    if (state != null) return state;
    final row = await locate<Database>().db.select(dbId);
    if (row is! Map) {
      throw StateError('Row $dbId vanished during live change: $row');
    }
    return Map<String, dynamic>.from(row);
  }

  Future<void> onEntryActivity(
    int episodeNumber, {
    rust.CancelToken? token,
  }) async {
    for (final ext in entryExtensions) {
      await ext.extension?.onEntryActivity(
        EntryActivity.episodeActivity(progress: episodeNumber),
        this,
        ext.extensionSettings,
        token: token,
      );
    }
  }

  Map<String, dynamic> toJson() {
    return recomputeEntryColumns({
      'version': entrySerializeVersion.current,
      'entry': entry.toJson(),
      'original': original.toJson(),
      'generation': generation,
      'extensionid': boundExtensionId,
      'episodedata': {
        for (final MapEntry(:key, :value) in _episodedata.entries)
          if (!value.isEmpty) key: value.toJson(),
      },
      'episode': episode,
      'categories': categories.map((e) => e.id).toList(),
      'entryExtensions': entryExtensions.map((e) => e.toJson()).toList(),
      'sourceExtensions': sourceExtensions.map((e) => e.toJson()).toList(),
      'userRating': userRating,
      'note': note,
      'savedSettings': savedSettings.toJson(),
      // Stored with their zone: naive local times shift when the device's
      // time zone changes or the entry syncs to a device in another one.
      // Older rows without a zone still parse as local.
      'lastRefreshed': lastRefreshed?.toUtc().toIso8601String(),
      'predictedNextRelease': predictedNextRelease?.toUtc().toIso8601String(),
      'releaseInterval': releaseInterval?.inMilliseconds,
      'nextReleaseOverride': nextReleaseOverride?.toUtc().toIso8601String(),
      'overrides': overrides.toJson(),
      'extensionSettings': extensionSettings.map((key, value) {
        return MapEntry(key, value.toJson());
      }),
    });
  }

  static Future<List<Category>> handleCategories(dynamic categoryData) async {
    if (categoryData is! List) return [];
    final categories = <Category>[];
    final records = <DBRecord>[];
    for (final item in categoryData.nonNulls) {
      switch (item) {
        case final Category category:
          categories.add(category);
        case final DBRecord record:
          records.add(record);
        case final Map<dynamic, dynamic> json:
          categories.add(Category.fromJson(Map<String, dynamic>.from(json)));
      }
    }
    if (records.isNotEmpty && has<Database>()) {
      categories.addAll(await locate<Database>().getCategoriesbyId(records));
    }
    return categories;
  }

  static Map<String, EpisodeData> _parseEpisodeData(
    dynamic raw,
    List<Episode> episodes,
  ) {
    final result = <String, EpisodeData>{};
    if (raw is Map) {
      for (final MapEntry(:key, :value) in raw.entries) {
        final data = EpisodeData.fromJson(
          Map<String, dynamic>.from(value as Map),
        );
        if (!data.isEmpty) result[key as String] = data;
      }
      return result;
    }
    if (raw is! List) return result;
    for (final (index, item) in raw.indexed) {
      final json = item as Map<String, dynamic>;
      final uid =
          json['episode'] as String? ??
          (index < episodes.length ? episodes[index].id.uid : null);
      if (uid == null) continue;
      final data = EpisodeData.fromJson(json);
      if (!data.isEmpty) result[uid] = data;
    }
    return result;
  }

  static Future<EntrySaved> fromJson(Map<String, dynamic> json) async {
    switch (json['version']) {
      case 1:
        final entry = rust.EntryDetailed(
          id: EntryId(uid: json['entry']['id'] as String),
          url: json['entry']['url'] as String,
          author: (json['entry']['author'] as List<dynamic>?)?.cast(),
          cover: Link(
            url: json['entry']['cover'] as String,
            header: (json['entry']['coverHeader'] as Map<String, dynamic>?)
                ?.cast(),
          ),
          genres: (json['entry']['genres'] as List<dynamic>?)?.cast(),
          length: json['entry']['length'] as int?,
          meta: (json['entry']['meta'] as Map<String, dynamic>?)?.cast(),
          rating: json['entry']['rating'] as double?,
          views: json['entry']['views'] as double?,
          titles: [json['entry']['title'] as String],
          mediaType: JsonMediaType.fromJson(json['entry']['mediaType']),
          status: JsonReleaseStatus.fromJson(json['entry']['status']),
          description: json['entry']['description'] as String,
          language: json['entry']['language'] as String,
          episodes: (json['entry']['episodes'] as List<dynamic>)
              .map(
                (ep) => Episode(
                  id: EpisodeId(uid: ep['id'] as String),
                  name: ep['name'] as String,
                  url: ep['url'] as String,
                  cover: ep['cover'] != null
                      ? Link(
                          url: ep['cover'] as String,
                          header: (ep['coverheader'] as Map<String, dynamic>?)
                              ?.cast(),
                        )
                      : null,
                  description: ep['description'] as String?,
                  // V1 rows kept the raw source string; lenient-parse it
                  // into the DateTime the runtime model now carries.
                  timestamp: ep['timestamp'] == null
                      ? null
                      : parseEpisodeTimestamp(ep['timestamp'] as String),
                ),
              )
              .toList(),
        );
        return EntrySaved(
          entry: entry,
          // No separate source entry existed back then; the folded entry is
          // the best available refresh input until the next refresh.
          original: entry,
          categories: await handleCategories(json['categories']),
          episodedata: _parseEpisodeData(json['episodedata'], entry.episodes),
          boundExtensionId: json['extensionid'] as String,
          episode: (json['episode'] as int?) ?? 0,
          savedSettings: EntrySavedSettings.fromJson(json['settings']),
          extensionSettings: {},
        )..notePersistedScope();
    }
    final entry = rust.JsonEntryDetailed.fromJson(
      json['entry'] as Map<String, dynamic>,
    );
    return EntrySaved(
      entry: entry,
      // Rows written before the original/final split only stored the folded
      // entry; it doubles as the original until the next refresh.
      original: json['original'] == null
          ? entry
          : rust.JsonEntryDetailed.fromJson(
              json['original'] as Map<String, dynamic>,
            ),
      generation: (json['generation'] as int?) ?? 0,
      categories: await handleCategories(json['categories']),
      episodedata: _parseEpisodeData(json['episodedata'], entry.episodes),
      boundExtensionId: json['extensionid'] as String,
      episode: (json['episode'] as int?) ?? 0,
      savedSettings: EntrySavedSettings.fromJson(json['savedSettings']),
      extensionSettings:
          (json['extensionSettings'] as Map<String, dynamic>?)?.map(
            (key, value) => MapEntry(
              key,
              rust.JsonSetting.fromJson(value as Map<String, dynamic>),
            ),
          ) ??
          {},
      sourceExtensions:
          (json['sourceExtensions'] as List<dynamic>?)
              ?.map((e) => EntryExtension.fromJson(e as Map<String, dynamic>))
              .toList() ??
          [],
      entryExtensions:
          (json['entryExtensions'] as List<dynamic>?)
              ?.map((e) => EntryExtension.fromJson(e as Map<String, dynamic>))
              .toList() ??
          [],
      lastRefreshed: DateTime.tryParse(json['lastRefreshed'] as String? ?? ''),
      userRating: (json['userRating'] as num?)?.toDouble(),
      note: json['note'] as String?,
      predictedNextRelease: DateTime.tryParse(
        json['predictedNextRelease'] as String? ?? '',
      ),
      releaseInterval: json['releaseInterval'] == null
          ? null
          : Duration(milliseconds: json['releaseInterval'] as int),
      nextReleaseOverride: DateTime.tryParse(
        json['nextReleaseOverride'] as String? ?? '',
      ),
      overrides: EntryOverrides.fromJson(json['overrides']),
    )..notePersistedScope();
  }

  @override
  Map<String, dynamic> toEntryJson() {
    return {
      'version': entrySerializeVersion.current,
      'type': 'entry',
      'boundExtensionId': boundExtensionId,
      'entry': rust.Entry(
        id: entry.id,
        url: entry.url,
        title: title,
        mediaType: entry.mediaType,
        cover: cover,
        author: author,
        rating: entry.rating,
        views: entry.views,
        length: entry.length,
      ).toJson(),
    };
  }

  @override
  DBRecord get dbId => constructEntryDBRecord(id, boundExtensionId);

  @override
  FutureOr<Map<String, dynamic>> toDBJson() {
    return toJson();
  }
}

DBRecord constructEntryDBRecord(EntryId id, String extensionId) =>
    DBRecord('entry', base64.encode(utf8.encode('${id.uid}_$extensionId')));

Iterable<DBRecord> fromDynamic(Iterable<dynamic> list) {
  return list.map(
    (e) => e is DBRecord ? e : DBRecord.fromJson(e as Map<String, dynamic>),
  );
}
