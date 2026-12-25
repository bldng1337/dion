import 'dart:async';

import 'package:async/async.dart';
import 'package:dionysos/data/activity/activity.dart';
import 'package:dionysos/data/activity/entry_duration.dart';
import 'package:dionysos/data/activity/episode.dart';
import 'package:dionysos/data/category.dart';
import 'package:dionysos/data/entry/entry.dart';
import 'package:dionysos/data/entry/entry_saved.dart';
import 'package:dionysos/data/extension.dart';
import 'package:dionysos/data/library/library_query.dart';
import 'package:dionysos/data/settings/appsettings.dart';
import 'package:dionysos/service/directoryprovider.dart';
import 'package:dionysos/service/downloads.dart';
import 'package:dionysos/service/extension.dart';
import 'package:dionysos/service/extension_library.dart';
import 'package:dionysos/service/image_store.dart';
import 'package:dionysos/service/lansync/lansync_service.dart';
import 'package:dionysos/service/preference.dart';
import 'package:dionysos/utils/change.dart';
import 'package:dionysos/utils/log.dart';
import 'package:dionysos/utils/release_prediction.dart';
import 'package:dionysos/utils/service.dart';
import 'package:metis/adapter/dataclass.dart';
import 'package:metis/adapter/sync/repo.dart';
import 'package:metis/metis.dart';

const dbVersion = 6;
const entryTable = DBTable('entry');
const categoryTable = DBTable('category');
const activityTable = DBTable('activity');
const extensionTable = DBTable('extension');

const dbShareTag = 'dionysos-main-db';

enum DBEvent {
  entryUpdated,
  entryAddedOrRemoved,
  categoryUpdated,
  activityUpdated,
  extensionMetaDataUpdated,
}

class Database extends KeyedChangeNotifier<DBEvent> {
  late final AdapterSurrealDB db;

  DBDataClassAdapter get adapter => db.getAdapter();

  /// Wall time of each [init] phase, for startup diagnostics.
  final Map<String, Duration> initTimings = {};
  final _initLap = Stopwatch();

  void _lap(String phase) {
    initTimings[phase] = _initLap.elapsed;
    _initLap.reset();
  }

  static Future<void> ensureInitialized() async {
    final db = Database();
    await db.init();
    register<Database>(db);
    logger.i('Initialised Database!');
    await locateAsync<PreferenceService>(); //Rework this into a more sane way
    if (settings.sync.mode.value == SyncMode.file &&
        settings.sync.path.value != null) {
      logger.i('Syncing database with local file...');
      try {
        await locate<Database>().merge(settings.sync.path.value!.absolute.path);
        logger.i('Synced database with local file!');
      } catch (e) {
        logger.e('Failed to sync database with local file!', error: e);
      }
    }
  }

  Future<void> initDB(AdapterSurrealDB db) async {
    _initLap
      ..reset()
      ..start();
    await db.use(db: 'default', ns: 'app');
    await db.query('''
DEFINE TABLE IF NOT EXISTS entry;
DEFINE TABLE IF NOT EXISTS category;
DEFINE TABLE IF NOT EXISTS activity;
DEFINE TABLE IF NOT EXISTS extension;
-- Indexes backing the hot read paths. Nested paths (entry.id.uid) index the
-- uid inside the serialized entry object; the sort_* columns and
-- search_text are derived on every entry write (EntrySaved.toJson) and
-- back the library's ORDER BY and full-text search with index walks.
-- A `FIELDS categories[*]` index is deliberately NOT defined here: as of
-- surrealdb-core 4.1.5 the planner does not use it for `categories
-- CONTAINS`, so it would only slow down writes.
DEFINE INDEX IF NOT EXISTS entry_uid_idx ON TABLE entry FIELDS entry.id.uid;
DEFINE INDEX IF NOT EXISTS entry_extensionid_idx ON TABLE entry FIELDS extensionid;
DEFINE INDEX IF NOT EXISTS entry_sort_title_idx ON TABLE entry FIELDS sort_title;
DEFINE INDEX IF NOT EXISTS entry_sort_chapters_idx ON TABLE entry FIELDS sort_total_chapters;
DEFINE INDEX IF NOT EXISTS entry_sort_read_idx ON TABLE entry FIELDS sort_chapters_read;
DEFINE INDEX IF NOT EXISTS entry_sort_unread_idx ON TABLE entry FIELDS sort_chapters_unread;
DEFINE INDEX IF NOT EXISTS entry_sort_rating_idx ON TABLE entry FIELDS sort_rating;
-- Prefix tokens make a half-typed word match; punct splits titles like
-- Fate/Zero.
REMOVE INDEX IF EXISTS entry_search_ft ON TABLE entry;
REMOVE ANALYZER IF EXISTS dion_search;
DEFINE ANALYZER IF NOT EXISTS dion_search_v2 TOKENIZERS blank, punct FILTERS ascii, lowercase, edgengram(1, 32);
DEFINE INDEX IF NOT EXISTS entry_search_v2_ft ON TABLE entry FIELDS search_text FULLTEXT ANALYZER dion_search_v2 BM25(1.2, 0.75);
DEFINE INDEX IF NOT EXISTS activity_time_idx ON TABLE activity FIELDS time;
DEFINE INDEX IF NOT EXISTS activity_entry_uid_idx ON TABLE activity FIELDS entry.entry.id.uid;
      ''');
    _lap('schema');
    final dataclass = await db.setDataClassAdapter();
    dataclass.registerDataClass(categoryTable, Category.fromJson);
    dataclass.registerDataClass(entryTable, EntrySaved.fromJson);
    dataclass.registerDataClass(activityTable, Activity.fromJson);
    dataclass.registerDataClass(extensionTable, ExtensionMetaData.fromJson);
    final crdt = await db.setCrdtAdapter(
      tablesToSync: const {
        SyncTable(
          version: dbVersion,
          range: VersionRange.exact(dbVersion),
          table: entryTable,
          fields: entrySyncFields,
        ),
        SyncTable(
          version: dbVersion,
          range: VersionRange.exact(dbVersion),
          table: categoryTable,
        ),
        SyncTable(
          version: dbVersion,
          range: VersionRange.exact(dbVersion),
          table: extensionTable,
        ),
        SyncTable(
          version: dbVersion,
          range: VersionRange.exact(dbVersion),
          table: activityTable,
        ),
      },
    );
    _lap('crdt');
    await db.setMigrationAdapter(
      version: dbVersion,
      migrationName: 'app',
      // WARNING: migrations race the Database service. They run inside
      // init(), before register<Database>(), so while they execute the
      // locator still reports Database as initializing and every
      // locate<Database>() throws. Migration queries hydrate records
      // through the registered fromJson callbacks, so any fromJson that
      // reaches back into the service (EntrySaved.fromJson ->
      // handleCategories) is a circular dependency.
      onMigrate: (migrateDb, from, to) => crdt.runUnstamped(() async {
        if (from < 4) {
          // v4 rewrites raw source timestamps (RFC-2822, epoch digits, ...)
          // into ISO-8601. Must run before any entry re-hydration: the
          // runtime now deserializes those fields as DateTimes through a
          // strict ISO parser, so unrewritten rows would fail to load.
          await _migrateLegacyTimestamps(db, entryTable);
        }
        if (from < 2) {
          final adapter = db.getAdapter<DBDataClassAdapter>();
          await _migrateBatched<Activity>(adapter, activityTable);
          await _migrateBatched<EntrySaved>(
            adapter,
            entryTable,
            fetch: 'categories',
          );
        }
        if (from < 6) {
          // v3 backfills the derived sort_* and search_text columns, v5
          // rewrites episode data from list positions to episode ids and v6
          // stores it as an object keyed by episode; all only need every
          // entry re-saved through toJson. The indexes were defined above, so
          // each re-save maintains them.
          final adapter = db.getAdapter<DBDataClassAdapter>();
          await _migrateBatched<EntrySaved>(
            adapter,
            entryTable,
            fetch: 'categories',
          );
        }
      }),
      onCreate: (db) {},
    );
    _lap('migration');
    this.db = db;
  }

  Future<void> _migrateBatched<T extends DBConstClass>(
    DBDataClassAdapter adapter,
    DBTable table, {
    String? fetch,
  }) async {
    const batchSize = 200;
    final fetchClause = fetch == null ? '' : ' FETCH $fetch';
    Future<List<T>> load(int offset, int limit) => adapter
        .queryDataClasses<T>(
          query:
              'SELECT * FROM type::table(\$table) ORDER BY id LIMIT \$limit START \$offset$fetchClause',
          vars: {'table': table.tb, 'limit': limit, 'offset': offset},
        )
        .toList();
    var offset = 0;
    while (true) {
      List<T?> batch;
      try {
        batch = await load(offset, batchSize);
      } catch (_) {
        // One row that does not load fails its whole batch. Load the batch
        // row by row so only that row is skipped, instead of the migration
        // failing on every launch.
        batch = [];
        for (var i = 0; i < batchSize; i++) {
          try {
            final row = await load(offset + i, 1);
            if (row.isEmpty) break;
            batch.add(row.single);
          } catch (e, stack) {
            logger.e(
              'Skipping unreadable ${table.tb} record during migration',
              error: e,
              stackTrace: stack,
            );
            batch.add(null);
          }
        }
      }
      if (batch.isEmpty) break;
      for (final item in batch.nonNulls) {
        try {
          // A whole write: the stored shape differs from toJson, which a diff
          // against the just-loaded instance cannot see.
          await adapter.save(item, full: true);
        } catch (e, stack) {
          logger.e(
            'Failed to migrate ${table.tb} record',
            error: e,
            stackTrace: stack,
          );
        }
      }
      if (batch.length < batchSize) break;
      offset += batchSize;
    }
  }

  /// Rewrites every `timestamp` string in an entry row into ISO-8601 and
  /// re-saves the row. Rows written before the runtime update kept episode
  /// and custom-UI timestamps exactly as the source emitted them; the
  /// runtime now deserializes those fields as DateTimes, so hydration
  /// strict-parses. Runs on raw rows because hydrating first would throw.
  Future<void> _migrateLegacyTimestamps(
    AdapterSurrealDB db,
    DBTable table,
  ) async {
    const batchSize = 200;
    var offset = 0;
    while (true) {
      final [res as List<dynamic>] = await db.query(
        'SELECT * FROM type::table(\$table) ORDER BY id LIMIT \$limit START \$offset FETCH categories',
        vars: {'table': table.tb, 'limit': batchSize, 'offset': offset},
      );
      if (res.isEmpty) break;
      for (final row in res) {
        try {
          final json = Map<String, dynamic>.from(row as Map);
          if (!repairLegacyTimestamps(json)) continue;
          await db.getAdapter<DBDataClassAdapter>().save(
            await EntrySaved.fromJson(json),
          );
        } catch (e, stack) {
          logger.e(
            'Failed to migrate timestamps of ${table.tb} record',
            error: e,
            stackTrace: stack,
          );
        }
      }
      if (res.length < batchSize) break;
      offset += batchSize;
    }
  }

  static Future<void>? _bridgeInit;

  Future<void> init({bool inMemory = false}) async {
    final total = Stopwatch()..start();
    // The bridge refuses a second initialization in the same process.
    await (_bridgeInit ??= SurrealDB.ensureInitialized());
    late final AdapterSurrealDB currentdb;
    if (inMemory) {
      currentdb = await AdapterSurrealDB.connect('memory://');
    } else {
      final dir = await locateAsync<DirectoryProvider>();
      currentdb = await AdapterSurrealDB.connect(
        'surrealkv://${dir.databasepath.absolute.path}',
        opts: const Options(experimentalUpgradeFrom3X: true),
        shareTag: dbShareTag,
      );
      initTimings['connect'] = total.elapsed;
    }
    await initDB(currentdb);
    initTimings['total'] = total.elapsed;
    logger.i(
      'Database init: ${[for (final MapEntry(:key, :value) in initTimings.entries) '$key ${value.inMilliseconds}ms'].join(', ')}',
    );
  }

  // Category

  Future<List<Category>> getCategories() async {
    return await adapter
        .queryDataClasses<Category>(
          query: 'SELECT * FROM type::table(\$category) ORDER BY index ASC',
          vars: {'category': categoryTable.tb},
        )
        .toList();
    // return await adapter.selectDataClasses<Category>(categoryTable).toList();
  }

  /// Adds a category named [name], or returns the existing one of that name
  /// (ignoring case and surrounding whitespace). Returns null for a blank name.
  Future<Category?> addCategory(String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return null;
    final categories = await getCategories();
    final existing = categories
        .where((c) => c.name.trim().toLowerCase() == trimmed.toLowerCase())
        .firstOrNull;
    if (existing != null) return existing;
    // Past the highest index: the count repeats an index after a deletion.
    final index = categories.fold(
      -1,
      (max, c) => c.index > max ? c.index : max,
    );
    final category = Category.construct(trimmed, index + 1);
    await updateCategory(category);
    return category;
  }

  Future<void> updateCategory(Category category) async {
    await adapter.save(category);
    notifyListeners([DBEvent.categoryUpdated]);
  }

  Future<void> updateCategories(List<Category> categories) async {
    for (final category in categories) {
      await adapter.save(category);
    }
    notifyListeners([DBEvent.categoryUpdated]);
  }

  Future<void> removeCategory(Category category) async {
    // In batches, so that a large category does not become one long write.
    Object? unlinked;
    do {
      unlinked = (await db.query(
        'LET \$ids = SELECT VALUE id FROM type::table(\$entry) '
        'WHERE categories CONTAINS \$category LIMIT 10; '
        'FOR \$id IN \$ids { UPDATE \$id SET categories -= \$category; }; '
        'RETURN array::len(\$ids);',
        vars: {'entry': entryTable.tb, 'category': category.id},
      )).last;
    } while (unlinked != 0);
    await adapter.delete(category);
    notifyListeners([DBEvent.categoryUpdated, DBEvent.entryAddedOrRemoved]);
  }

  Future<List<Category>> getCategoriesbyId(Iterable<DBRecord> ids) async {
    if (ids.isEmpty) return [];
    final res = await Future.wait(
      ids.map((e) => adapter.selectDataClass<Category>(e)),
    );
    return res.nonNulls.toList();
  }

  Future<int> getNumEntries() async {
    return await _countSQL(
      query: 'SELECT count() FROM type::table(\$entry) GROUP ALL;',
      vars: {'entry': entryTable.tb},
    );
  }

  Future<int> getNumEntriesInCategory(Category? category) async {
    if (category == null) {
      return await _countSQL(
        query: 'SELECT count() FROM type::table(\$entry) WHERE categories = [] GROUP ALL;',
        vars: {'entry': entryTable.tb},
      );
    }
    return await _countSQL(
      query: 'SELECT count() FROM type::table(\$entry) WHERE categories CONTAINS \$category GROUP ALL;',
      vars: {'category': category.id, 'entry': entryTable.tb},
    );
  }

  Stream<EntrySaved> getEntries(int page, int limit) {
    return _getEntriesSQL(
      'SELECT * FROM type::table(\$entry) ORDER BY id LIMIT \$limit START \$offset*\$limit',
      {'limit': limit, 'offset': page, 'entry': entryTable.tb},
    );
  }

  Stream<EntrySaved> getAllEntries() =>
      _scanEntries('*', batchSize: 25).asyncExpand(_hydrateEntries);

  Stream<List<Map<dynamic, dynamic>>> _scanEntries(
    String fields, {
    required int batchSize,
  }) async* {
    DBRecord? after;
    while (true) {
      final [rows as List<dynamic>] = await db.query(
        'SELECT $fields FROM type::table(\$entry)'
        '${after == null ? '' : ' WHERE id > \$after'} '
        'ORDER BY id LIMIT \$limit',
        vars: {'entry': entryTable.tb, 'limit': batchSize, 'after': after},
      );
      final batch = rows.cast<Map<dynamic, dynamic>>();
      yield batch;
      if (batch.length < batchSize) return;
      // The stored id, not the instance's: a cached instance with unsaved
      // edits to its identity would move the cursor.
      after = batch.last['id'] as DBRecord;
    }
  }

  Stream<EntrySaved> getCalendarEntries(int page, int limit) {
    return _getEntriesSQL(
      'SELECT * FROM type::table(\$entry) '
      "WHERE entry.status != 'Complete' "
      'ORDER BY id LIMIT \$limit START \$offset*\$limit',
      {'entry': entryTable.tb, 'limit': limit, 'offset': page},
    );
  }

  Stream<EntrySaved> getEntriesInCategory(
    Category? category,
    int page,
    int limit,
  ) {
    if (category == null) {
      return _getEntriesSQL(
        'SELECT * FROM type::table(\$entry) WHERE categories = [] ORDER BY id LIMIT \$limit START \$offset*\$limit',
        {'limit': limit, 'offset': page, 'entry': entryTable.tb},
      );
    }
    return _getEntriesSQL(
      'SELECT * FROM type::table(\$entry) WHERE categories CONTAINS \$category ORDER BY id LIMIT \$limit START \$offset*\$limit',
      {
        'limit': limit,
        'offset': page,
        'category': category.id,
        'entry': entryTable.tb,
      },
    );
  }

  Stream<EntrySaved> searchEntries(String query, int page, int limit) {
    // Full-text match over the derived search_text column (titles + authors,
    // word-tokenized, case-insensitive via the dion_search analyzer). @1@
    // is the numbered matches operator (plain @@ is WIP upstream); the
    // query string is analyzed with the index's analyzer.
    return _getEntriesSQL(
      'SELECT * FROM type::table(\$entry) WHERE search_text @1@ \$query '
      'ORDER BY id LIMIT \$limit START \$offset*\$limit',
      {'entry': entryTable.tb, 'query': query, 'limit': limit, 'offset': page},
    );
  }

  Stream<EntrySaved> queryEntries({
    EntryScope scope = const EntryScopeAll(),
    LibraryFilters filters = LibraryFilters.empty,
    LibrarySort sort = const LibrarySort(),
    required int page,
    int limit = 25,
  }) async* {
    final (where, vars) = await _buildEntryWhere(scope, filters);
    yield* _getEntriesSQL(
      'SELECT * FROM type::table(\$entry)$where${sort.orderClause} '
      'LIMIT \$limit START \$offset*\$limit',
      {'entry': entryTable.tb, 'limit': limit, 'offset': page, ...vars},
    );
  }

  Future<int> countEntries({
    EntryScope scope = const EntryScopeAll(),
    LibraryFilters filters = LibraryFilters.empty,
  }) async {
    final (where, vars) = await _buildEntryWhere(scope, filters);
    return await _countSQL(
      query: 'SELECT count() FROM type::table(\$entry)$where GROUP ALL;',
      vars: {'entry': entryTable.tb, ...vars},
    );
  }

  /// [countEntries] for several scopes at once, from a single grouped scan
  /// instead of one scan per scope.
  Future<Map<EntryScope, int>> countEntriesByScope(
    Iterable<EntryScope> scopes, {
    LibraryFilters filters = LibraryFilters.empty,
  }) async {
    final (where, vars) = await _buildEntryWhere(
      const EntryScopeAll(),
      filters,
    );
    final [groups as List<dynamic>] = await db.query(
      'SELECT categories, count() AS n FROM type::table(\$entry)$where '
      'GROUP BY categories;',
      vars: {'entry': entryTable.tb, ...vars},
    );
    var total = 0;
    var uncategorized = 0;
    final byCategory = <DBRecord, int>{};
    for (final group in groups.cast<Map<dynamic, dynamic>>()) {
      final n = group['n'] as int;
      final ids = {...?(group['categories'] as List?)?.whereType<DBRecord>()};
      total += n;
      if (ids.isEmpty) uncategorized += n;
      for (final id in ids) {
        byCategory[id] = (byCategory[id] ?? 0) + n;
      }
    }
    return {
      for (final scope in scopes)
        scope: switch (scope) {
          EntryScopeAll() => total,
          EntryScopeUncategorized() => uncategorized,
          EntryScopeCategory(:final category) => byCategory[category.id] ?? 0,
        },
    };
  }

  Future<(String, Map<String, dynamic>)> _buildEntryWhere(
    EntryScope scope,
    LibraryFilters filters,
  ) async {
    final conditions = <String>[];
    final vars = <String, dynamic>{};
    scope.writeCondition(conditions, vars);
    final downloadedIds = filters.downloadStates.isEmpty
        ? const <DBRecord>{}
        : await _downloadedEntryIds();
    filters.writeConditions(conditions, vars, downloadedIds: downloadedIds);
    if (conditions.isEmpty) return ('', vars);
    return (' WHERE ${conditions.join(' AND ')}', vars);
  }

  Set<DBRecord>? _downloadedUidsCache;
  int _downloadedUidsRevision = -1;

  Future<Set<DBRecord>> _downloadedEntryIds() async {
    final revision = locate<DownloadService>().downloadsRevision;
    final cached = _downloadedUidsCache;
    if (cached != null && _downloadedUidsRevision == revision) {
      return cached;
    }
    final keys = await locate<DownloadService>().downloadedEntryKeys();
    final ids = <DBRecord>{
      for (final (extensionId, uid) in await getEntryKeys())
        if (keys.contains('${pathEncode(extensionId)}/${pathEncode(uid)}'))
          constructEntryDBRecord(EntryId(uid: uid), extensionId),
    };
    _downloadedUidsCache = ids;
    _downloadedUidsRevision = revision;
    return ids;
  }

  /// `(bound extension id, entry uid)` of every saved entry. A projection,
  /// so the library is not hydrated for it.
  Future<List<(String, String)>> getEntryKeys() async => [
    await for (final rows in _scanEntries(
      'id, extensionid, entry.id.uid AS uid',
      batchSize: 250,
    ))
      for (final row in rows)
        (row['extensionid'] as String, row['uid'] as String),
  ];

  /// The image urls every saved entry references (cover, poster, saved
  /// quote images; see ImageStoreService.entryImageUrls), keyed by record
  /// id. A projection, so the library is not hydrated for it.
  Future<Map<DBRecord, List<String>>> getEntryImageUrls() async => {
    await for (final rows in _scanEntries(
      'id, [entry.cover.url, entry.poster.url, '
      'overrides.cover.url, overrides.poster.url] AS covers, '
      'array::flatten(object::values(episodedata ?? {}).images).url AS images',
      batchSize: 250,
    ))
      for (final row in rows)
        row['id'] as DBRecord: [
          ...(row['covers'] as List).whereType<String>(),
          ...?(row['images'] as List?)?.whereType<String>(),
        ],
  };

  Future<int> _countSQL({
    required String query,
    Map<String, dynamic>? vars,
  }) async {
    final [res as List<dynamic>] = await db.query(query, vars: vars);
    if (res.isEmpty) return 0;
    return res[0]['count'] as int;
  }

  /// Runs an entry query and hydrates its rows. Category links are resolved
  /// from one lookup of the (small) category table instead of `FETCH
  /// categories`, which resolves every link of every row separately and
  /// costs more than the rest of the query.
  Stream<EntrySaved> _getEntriesSQL(
    String sqlfilter,
    Map<String, dynamic>? vars,
  ) async* {
    final [rows as List<dynamic>, ...] = await db.query(sqlfilter, vars: vars);
    yield* _hydrateEntries(rows);
  }

  Stream<EntrySaved> _hydrateEntries(List<dynamic> rows) async* {
    if (rows.isEmpty) return;
    final linked = rows.any(
      (row) => ((row as Map)['categories'] as List?)?.isNotEmpty ?? false,
    );
    final categories = linked
        ? {for (final c in await getCategories()) c.id: c}
        : const <DBRecord, Category>{};
    yield* adapter.loadDataClasses<EntrySaved>([
      for (final row in rows.cast<Map<dynamic, dynamic>>())
        {
          ...row,
          // Dangling links (category removed elsewhere) drop out, as they
          // did with FETCH.
          'categories': [
            for (final id in (row['categories'] as List?) ?? const [])
              ?categories[id],
          ],
        },
    ]);
  }

  Future<Activity?> getLastActivity() async {
    return await adapter
        .queryDataClasses<Activity>(
          query: 'SELECT * FROM type::table(\$activity) ORDER BY time DESC LIMIT 1',
          vars: {'activity': activityTable.tb},
        )
        .firstOrNull;
  }

  Future<void> addActivity(Activity activity) async {
    await adapter.save(_stampDevice(activity));
    notifyListeners([DBEvent.activityUpdated]);
  }

  Future<void> addActivities(Iterable<Activity> activities) async {
    for (final activity in activities) {
      await adapter.save(_stampDevice(activity));
    }
    notifyListeners([DBEvent.activityUpdated]);
  }

  /// Activities carry the device they were created on so synced history can
  /// be attributed. Records arriving over sync are written by the CRDT
  /// adapter directly and keep the creating device's stamp; only activities
  /// created on this device are stamped here. Null before the LAN sync
  /// service is up (its identity is the device identity).
  Activity _stampDevice(Activity activity) {
    if (activity.device != null || !has<LanSyncService>()) return activity;
    final identity = locate<LanSyncService>().identity;
    return activity.copyWith(
      device: DeviceRef(deviceId: identity.deviceId, name: identity.name),
    );
  }

  Future<void> removeActivity(Activity activity) async {
    await adapter.delete(activity);
    notifyListeners([DBEvent.activityUpdated]);
  }

  Future<void> clearActivities() async {
    await db.query('DELETE activity');
    notifyListeners([DBEvent.activityUpdated]);
  }

  Stream<Activity> getActivities(int page, int limit) {
    return adapter.queryDataClasses<Activity>(
      query: 'SELECT * FROM activity ORDER BY time DESC LIMIT \$limit START \$offset*\$limit',
      vars: {'limit': limit, 'offset': page},
    );
  }

  /// Activities whose start time falls into [start] (inclusive) … [end]
  /// (exclusive). The activity_time index backs the range scan.
  Future<List<Activity>> getActivitiesBetween(DateTime start, DateTime end) {
    return adapter
        .queryDataClasses<Activity>(
          query:
              'SELECT * FROM type::table(\$activity) '
              'WHERE time >= \$start AND time < \$end ORDER BY time DESC',
          vars: {'activity': activityTable.tb, 'start': start, 'end': end},
        )
        .toList();
  }

  Future<Duration> getActivityDuration(DateTime time, Duration duration) async {
    final end = time.add(duration);
    // End-exclusive: callers pass back-to-back day ranges, and an activity
    // starting exactly at midnight belongs to the second day only.
    final [dbres] = await db.query(
      '''
math::sum(
SELECT VALUE duration FROM activity
WHERE
  time >= \$start AND
  time < \$end AND
  duration > 0
)'''
          .trim(),
      vars: {'start': time, 'end': end},
    );
    if (dbres == null) return Duration.zero;
    return Duration(seconds: (dbres as num).toInt());
  }

  /// Measured time per local calendar day, keyed by UTC midnight of that
  /// date. Grouped here rather than in the query, which only knows UTC days.
  Future<Map<DateTime, Duration>> getDailyActivityDurations({
    DateTime? startDate,
    int days = 365,
  }) async {
    final start =
        startDate ?? DateTime.now().subtract(Duration(days: days)).toUtc();
    final end = DateTime.now().toUtc();

    final Map<DateTime, Duration> result = {};
    // Converting to local time is slow and most rows share their day with the
    // previous one.
    var dayStart = DateTime.utc(0);
    var dayEnd = dayStart;
    var day = dayStart;
    await for (final rows in _scanActivities('time, duration', start, end)) {
      for (final row in rows) {
        final time = row['time'] as DateTime;
        if (time.isBefore(dayStart) || !time.isBefore(dayEnd)) {
          final local = time.toLocal();
          dayStart = DateTime(local.year, local.month, local.day);
          dayEnd = DateTime(local.year, local.month, local.day + 1);
          day = DateTime.utc(local.year, local.month, local.day);
        }
        final duration = switch (row['duration']) {
          final Duration d => d,
          final num seconds => Duration(seconds: seconds.toInt()),
          _ => Duration.zero,
        };
        result[day] = (result[day] ?? Duration.zero) + duration;
      }
    }
    return result;
  }

  Stream<List<Map<dynamic, dynamic>>> _scanActivities(
    String fields,
    DateTime start,
    DateTime end, {
    String? groupBy,
  }) async* {
    const window = Duration(days: 30);
    for (var from = start; !from.isAfter(end); from = from.add(window)) {
      final [rows as List<dynamic>] = await db.query(
        'SELECT $fields FROM type::table(\$activity) '
        'WHERE time >= \$from AND time < \$until AND time <= \$end '
        'AND duration > 0'
        '${groupBy == null ? '' : ' GROUP BY $groupBy'}',
        vars: {
          'activity': activityTable.tb,
          'from': from,
          'until': from.add(window),
          'end': end,
        },
      );
      yield rows.cast<Map<dynamic, dynamic>>();
    }
  }

  Future<List<EntryDuration>> getEntryDurations({int days = 365}) async {
    final start = DateTime.now().subtract(Duration(days: days)).toUtc();

    final totals = <(String, String), Duration>{};
    await for (final rows in _scanActivities(
      'entry.boundExtensionId AS ext, entry.entry.id.uid AS uid, '
      'math::sum(duration) AS total',
      start,
      DateTime.now().toUtc(),
      groupBy: 'ext, uid',
    )) {
      for (final row in rows) {
        final ext = row['ext'];
        final uid = row['uid'];
        if (ext is! String || uid is! String) continue;
        totals[(ext, uid)] =
            (totals[(ext, uid)] ?? Duration.zero) +
            Duration(seconds: (row['total'] as num).toInt());
      }
    }
    final order = totals.keys.toList()
      ..sort((a, b) => totals[b]!.compareTo(totals[a]!));
    if (order.isEmpty) return [];

    (String, String) keyOf(Entry e) => (e.boundExtensionId, e.id.uid);
    final byKey = <(String, String), Entry>{};
    const batchSize = 25;
    for (var i = 0; i < order.length; i += batchSize) {
      final saved = _getEntriesSQL(
        'SELECT * FROM type::table(\$entry) WHERE id IN \$ids',
        {
          'entry': entryTable.tb,
          'ids': [
            for (final (ext, uid) in order.skip(i).take(batchSize))
              constructEntryDBRecord(EntryId(uid: uid), ext),
          ],
        },
      );
      await for (final e in saved) {
        byKey[keyOf(e)] = e;
      }
    }

    for (final key in order) {
      if (byKey.containsKey(key)) continue;
      final [rows as List<dynamic>] = await db.query(
        'SELECT entry, time FROM type::table(\$activity) '
        'WHERE entry.entry.id.uid = \$uid AND entry.boundExtensionId = \$ext '
        'ORDER BY time DESC LIMIT 1',
        vars: {'activity': activityTable.tb, 'ext': key.$1, 'uid': key.$2},
      );
      for (final row in rows.cast<Map<dynamic, dynamic>>()) {
        try {
          byKey[key] = Entry.fromJson(
            Map<String, dynamic>.from(row['entry'] as Map),
          );
        } catch (e, stack) {
          logger.e(
            'Failed to parse activity entry payload',
            error: e,
            stackTrace: stack,
          );
        }
      }
    }

    return [
      for (final key in order)
        if (byKey[key] case final entry?)
          EntryDuration(entry: entry, duration: totals[key]!),
    ];
  }

  Future<Map<String, Entry>> resolveActivityEntries(
    Iterable<Activity> activities,
  ) async {
    final byKey = <String, Entry>{};
    final ids = <DBRecord>{
      for (final activity in activities)
        if (activity is EpisodeActivity) activity.entry.dbId,
    };
    if (ids.isEmpty) return byKey;

    final saved = await _getEntriesSQL(
      'SELECT * FROM type::table(\$entry) WHERE id IN \$ids',
      {'entry': entryTable.tb, 'ids': ids.toList()},
    ).toList();
    for (final entry in saved) {
      byKey[entry.key] = entry;
    }
    for (final activity in activities) {
      if (activity is! EpisodeActivity) continue;
      byKey.putIfAbsent(activity.entry.key, () => activity.entry);
    }
    return byKey;
  }

  Future<List<double>> getUserRatings() async {
    final [res] = await db.query(
      'SELECT VALUE userRating FROM type::table(\$entry)',
      vars: {'entry': entryTable.tb},
    );
    if (res is! List) return const [];
    return [
      for (final rating in res)
        if (rating is num) rating.toDouble(),
    ];
  }

  Future<EntrySaved?> getSavedById(EntryId id, String extensionId) async {
    return await adapter.selectDataClass<EntrySaved>(
      constructEntryDBRecord(id, extensionId),
    );
  }

  Future<EntrySaved?> getSavedForExtension(
    EntryId id,
    String extensionId,
  ) async {
    final bound = await getSavedById(id, extensionId);
    if (bound != null) return bound;
    final candidates = await _getEntriesSQL(
      'SELECT * FROM type::table(\$entry) WHERE entry.id.uid = \$id',
      {'entry': entryTable.tb, 'id': id.uid},
    ).toList();
    return candidates
        .where(
          (e) =>
              e.entryExtensions.any((x) => x.extensionId == extensionId) ||
              e.sourceExtensions.any((x) => x.extensionId == extensionId),
        )
        .firstOrNull;
  }

  Future<EntrySaved?> isSaved(Entry entry) async {
    return await adapter.selectDataClass(entry.dbId);
  }

  Future<void> removeEntry(EntrySaved entry) async {
    await adapter.delete(entry);
    notifyListeners([DBEvent.entryAddedOrRemoved]);
    _downloadedUidsCache = null;
    if (has<ImageStoreService>()) {
      locate<ImageStoreService>().forgetEntry(entry);
    }
    if (!has<DownloadService>()) return;
    try {
      await locate<DownloadService>().deleteEntry(entry);
    } catch (e, stack) {
      logger.e(
        'Failed to cleanup downloads for entry',
        error: e,
        stackTrace: stack,
      );
    }
  }

  Future<void> addEntry(
    EntrySaved entry, {
    bool notifyExtensions = false,
    String? origin,
  }) async {
    final activities = notifyExtensions
        ? entry.unpersistedActivities
        : const <EntryActivity>[];
    await adapter.save(entry);
    entry.notePersistedScope();
    notifyListeners([DBEvent.entryAddedOrRemoved]);
    _downloadedUidsCache = null;
    storeEntryImages(entry);
    _notifyExtensions(entry, activities, origin);
  }

  Future<void> updateEntry(
    EntrySaved entry, {
    bool notifyExtensions = false,
    String? origin,
  }) async {
    final activities = notifyExtensions
        ? entry.unpersistedActivities
        : const <EntryActivity>[];
    await adapter.save(entry);
    // Instances are mutated in place before saving, so a category change can
    // only be detected against the ids last persisted or hydrated. A scope
    // change alters which library tabs an entry belongs to.
    final scopeChanged = !entry.categoriesUnchangedSincePersisted;
    notifyListeners([
      if (scopeChanged) DBEvent.entryAddedOrRemoved,
      DBEvent.entryUpdated,
    ]);
    entry.notePersistedScope();
    storeEntryImages(entry);
    _notifyExtensions(entry, activities, origin);
  }

  void _notifyExtensions(
    EntrySaved entry,
    List<EntryActivity> activities,
    String? origin,
  ) {
    if (activities.isEmpty || !has<ExtensionLibraryService>()) return;
    unawaited(
      locate<ExtensionLibraryService>().notify(
        entry,
        activities,
        origin: origin,
      ),
    );
  }

  Future<List<EntrySaved>> getEntriesForExtension(String extensionId) =>
      _getEntriesSQL(
        'SELECT * FROM type::table(\$entry) '
        'WHERE extensionid = \$id OR \$id IN entryExtensions.extensionId',
        {'entry': entryTable.tb, 'id': extensionId},
      ).toList();

  Future<DateTime?> entryFieldChangedAt(
    EntrySaved entry,
    String field, {
    Object? element,
  }) => db
      .getAdapter<CrdtAdapter>()
      .fieldChangedAt(entry.dbId, field, element: element);

  Future<void> backdateEntryField(
    EntrySaved entry,
    String field,
    DateTime at, {
    Iterable<Object?>? elements,
  }) => db
      .getAdapter<CrdtAdapter>()
      .backdateField(entry.dbId, field, at, elements: elements);

  void storeEntryImages(EntrySaved entry) {
    if (!has<ImageStoreService>()) return;
    final store = locate<ImageStoreService>();
    unawaited(store.storeLink(ImageStoreKind.entryCover, entry.cover));
    unawaited(store.storeLink(ImageStoreKind.entryCover, entry.poster));
    store.noteEntryImages(entry);
  }

  Future<void> clear() async {
    final crdt = db.getAdapter<CrdtAdapter>();
    // Unstamped: the stamps are wiped along with the rows.
    await crdt.runUnstamped(
      () => db.writeTransaction((txn) async {
        for (final table in [
          entryTable.tb,
          activityTable.tb,
          categoryTable.tb,
          extensionTable.tb,
          crdt.crdtTableName,
          crdt.fieldsTableName,
        ]) {
          await txn.query(
            'DELETE FROM type::table(\$table) RETURN NONE',
            vars: {'table': table},
          );
        }
      }),
    );
    _downloadedUidsCache = null;
    if (has<ImageStoreService>()) {
      locate<ImageStoreService>().schedulePrune();
    }
  }

  Future<void> merge(String path) async {
    final otherdbConnection = await AdapterSurrealDB.connect(
      'surrealkv://$path',
    );
    final otherdb = Database();
    try {
      await otherdb.initDB(otherdbConnection);
      final localAdapter = db.getAdapter<CrdtAdapter>();
      final remoteAdapter = otherdb.db.getAdapter<CrdtAdapter>();
      await localAdapter.sync(remoteAdapter.syncRepo);
    } finally {
      otherdbConnection.dispose();
    }
    _downloadedUidsCache = null;
  }

  Future<ExtensionMetaData> getExtensionMetaData(ExtensionData extdata) async {
    final data = await adapter.selectDataClass<ExtensionMetaData>(
      constructExtensionDBRecord(extdata.id),
    );
    return data ?? ExtensionMetaData.empty(extdata.id);
  }

  Future<List<ExtensionMetaData>> getExtensionsMetadata() async {
    return await adapter
        .queryDataClasses<ExtensionMetaData>(
          query: 'SELECT * FROM type::table(\$extension)',
          vars: {'extension': extensionTable.tb},
        )
        .toList();
  }

  Future<void> setExtensionMetaData(ExtensionMetaData data) async {
    await adapter.save(data);
    notifyListeners([DBEvent.extensionMetaDataUpdated]);
  }
}
