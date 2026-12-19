import 'package:dionysos/data/category.dart';
import 'package:dionysos/data/entry/entry_saved.dart';
import 'package:dionysos/service/database.dart';
import 'package:dionysos/service/extension_library.dart';
import 'package:dionysos/service/rating.dart';
import 'package:dionysos/utils/service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:metis/metis.dart' as metis;
import 'package:mocktail/mocktail.dart';
import 'package:rdion_runtime/rdion_runtime.dart' as rust;

import 'utils/mock.dart';

const _tracker = 'tracker';

Future<Database> _openDb() async {
  final db = Database();
  await db.init(inMemory: true);
  return db;
}

rust.EntryDetailed _detail(String uid, {int episodes = 3}) =>
    rust.EntryDetailed(
      id: rust.EntryId(uid: uid),
      url: 'https://x.y/$uid',
      titles: [uid],
      mediaType: rust.MediaType.video,
      status: rust.ReleaseStatus.releasing,
      description: '',
      language: 'en',
      episodes: [
        for (var i = 0; i < episodes; i++)
          rust.Episode(
            id: rust.EpisodeId(uid: '$uid/$i'),
            name: '$i',
            url: 'https://x.y/$uid/$i',
          ),
      ],
    );

EntrySaved _entry(
  String uid, {
  String bound = _tracker,
  List<String> attached = const [],
}) {
  final detail = _detail(uid);
  return EntrySaved(
    entry: detail,
    original: detail,
    categories: [],
    boundExtensionId: bound,
    episode: 0,
    savedSettings: EntrySavedSettings.defaultSettings(),
    extensionSettings: {},
    entryExtensions: [
      for (final id in attached)
        EntryExtension(extensionId: id, extensionSettings: {}),
    ],
    episodedata: {},
  );
}

metis.CrdtAdapter _crdt(Database db) => db.db.getAdapter<metis.CrdtAdapter>();

Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 150));

Future<EntrySaved> _stored(Database db, EntrySaved entry) async =>
    EntrySaved.fromJson(
      Map<String, dynamic>.from(await db.db.select(entry.dbId) as Map),
    );

Future<Database> _setUp() async {
  final db = await _openDb();
  register<Database>(db);
  register(RatingService());
  register(ExtensionLibraryService());
  final extensions = await mockSourceExtension();
  when(() => extensions.tryGetExtension(any())).thenReturn(null);
  when(extensions.getExtensions).thenReturn([]);
  return db;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final library = ExtensionLibraryService();
  final yesterday = DateTime.now().subtract(const Duration(days: 1));

  testWidgets('an extension sees only entries it is bound or attached to', (
    tester,
  ) async {
    final db = await _setUp();
    await db.addEntry(_entry('bound'));
    await db.addEntry(
      _entry('attached', bound: 'source', attached: [_tracker]),
    );
    await db.addEntry(_entry('other', bound: 'source'));
    await _settle();

    final entries = await library.entries(_tracker);
    expect(
      {for (final e in entries) e.entry.id.uid: e.bound},
      {'bound': true, 'attached': false},
    );
    expect(
      await library.setRating(
        _tracker,
        const rust.EntryId(uid: 'other'),
        1,
        null,
      ),
      isFalse,
    );
  });

  testWidgets('an older tracker rating does not replace a newer one', (
    tester,
  ) async {
    final db = await _setUp();
    final entry = _entry('series');
    await db.addEntry(entry);
    await library.setRating(_tracker, entry.id, 0.5, null);
    await _settle();

    expect(await library.setRating(_tracker, entry.id, 1, yesterday), isFalse);
    expect((await _stored(db, entry)).userRating, 2.5);
    expect(
      await library.setRating(
        _tracker,
        entry.id,
        1,
        DateTime.now().add(const Duration(minutes: 1)),
      ),
      isTrue,
    );
    expect((await _stored(db, entry)).userRating, 5);
  });

  testWidgets('a backdated tracker rating loses to a newer one after sync', (
    tester,
  ) async {
    final a = await _setUp();
    final b = await _openDb();
    final entryA = _entry('series');
    await a.addEntry(entryA);
    await _settle();
    await _crdt(a).sync(_crdt(b).syncRepo);
    await _settle();

    final entryB = (await b.isSaved(entryA))!;
    entryB.userRating = 2;
    await b.updateEntry(entryB);
    await _settle();
    expect(await library.setRating(_tracker, entryA.id, 1, yesterday), isTrue);
    await _settle();
    expect(
      (await a.entryFieldChangedAt(
        entryA,
        'userRating',
      ))!.isBefore(DateTime.now().subtract(const Duration(hours: 1))),
      isTrue,
    );

    await _crdt(a).sync(_crdt(b).syncRepo);
    for (final db in [a, b]) {
      expect((await _stored(db, entryA)).userRating, 2);
    }
  });

  testWidgets('a status moves the entry between status categories', (
    tester,
  ) async {
    final db = await _setUp();
    final favourites = Category.construct('favourites', 0);
    final watching = Category.construct(
      'watching',
      1,
    ).copyWith(trackStatus: rust.TrackStatus.current);
    final done = Category.construct(
      'done',
      2,
    ).copyWith(trackStatus: rust.TrackStatus.completed);
    await db.updateCategories([favourites, watching, done]);
    final entry = _entry('series')..categories = [favourites, watching];
    await db.addEntry(entry);
    await _settle();

    expect(
      await library.setStatus(
        _tracker,
        entry.id,
        rust.TrackStatus.dropped,
        null,
      ),
      isFalse,
      reason: 'no category has that status',
    );
    expect(
      await library.setStatus(
        _tracker,
        entry.id,
        rust.TrackStatus.completed,
        null,
      ),
      isTrue,
    );
    await _settle();
    final raw = await db.db.select(entry.dbId) as Map;
    expect(raw['categories'], unorderedEquals([favourites.id, done.id]));
    expect(
      await library.setStatus(
        _tracker,
        entry.id,
        rust.TrackStatus.current,
        yesterday,
      ),
      isFalse,
      reason: 'the status changed after yesterday',
    );
    expect((await library.entries(_tracker)).single.status, isNotNull);
  });

  testWidgets('imports are added once with status, progress and rating', (
    tester,
  ) async {
    final db = await _setUp();
    final planned = Category.construct(
      'planned',
      0,
    ).copyWith(trackStatus: rust.TrackStatus.planning);
    await db.updateCategories([planned]);
    final import = rust.EntryImport(
      entry: _detail('imported'),
      settings: {},
      entrySettings: {},
      status: rust.TrackStatus.planning,
      progress: 2,
      rating: 0.8,
    );

    final first = await library.import(_tracker, [
      import,
      rust.EntryImport(entry: _detail(''), settings: {}, entrySettings: {}),
    ]);
    expect(first[0], isA<rust.ImportResult_Added>());
    expect(first[1], isA<rust.ImportResult_Failed>());
    await _settle();

    final [entry] = await library.entries(_tracker);
    expect(entry.bound, isTrue);
    expect(entry.status, rust.TrackStatus.planning);
    expect(entry.rating, closeTo(0.8, 1e-9));
    final saved = (await db.getSavedById(entry.entry.id, _tracker))!;
    expect(saved.entryExtensions.map((e) => e.extensionId), [_tracker]);
    expect(
      [
        for (final ep in saved.entry.episodes)
          saved.getEpisodeDataById(ep.id.uid).finished,
      ],
      [true, true, false],
    );

    final again = await library.import(_tracker, [import]);
    expect(again.single, isA<rust.ImportResult_Exists>());
  });

  testWidgets('an extension only removes entries bound to it', (tester) async {
    final db = await _setUp();
    final bound = _entry('bound');
    final attached = _entry('attached', bound: 'source', attached: [_tracker]);
    await db.addEntry(bound);
    await db.addEntry(attached);
    await _settle();

    expect(await library.remove(_tracker, attached.id), isFalse);
    expect(await library.remove(_tracker, bound.id), isTrue);
    await _settle();
    expect(await db.db.select(bound.dbId), isNull);
    expect(await db.db.select(attached.dbId), isNotNull);
  });
}
