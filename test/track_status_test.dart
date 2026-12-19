import 'package:dionysos/data/category.dart';
import 'package:dionysos/data/entry/entry_saved.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:metis/metis.dart';
import 'package:rdion_runtime/rdion_runtime.dart';

Category _category(String name, int index, [TrackStatus? status]) =>
    Category(name, DBRecord('category', name), index, trackStatus: status);

EntrySaved _entry(List<Category> categories) {
  const detail = EntryDetailed(
    id: EntryId(uid: 'a'),
    url: 'https://x.y',
    titles: ['A'],
    mediaType: MediaType.comic,
    status: ReleaseStatus.releasing,
    description: '',
    language: 'en',
    episodes: [],
  );
  return EntrySaved(
    entry: detail,
    original: detail,
    categories: categories,
    boundExtensionId: 'ext',
    episode: 0,
    savedSettings: EntrySavedSettings.defaultSettings(),
    extensionSettings: {},
    episodedata: {},
  );
}

void main() {
  final reading = _category('reading', 2, TrackStatus.current);
  final rereading = _category('rereading', 5, TrackStatus.current);
  final done = _category('done', 1, TrackStatus.completed);
  final favourites = _category('favourites', 0);

  test('the first status category by index decides the status', () {
    expect(trackStatusOf([favourites]), isNull);
    expect(
      trackStatusOf([rereading, favourites, reading]),
      TrackStatus.current,
    );
    expect(trackStatusOf([reading, done]), TrackStatus.completed);
  });

  test('a status maps to its first category by index', () {
    final all = [rereading, favourites, reading, done];
    expect(categoryForTrackStatus(all, TrackStatus.current), reading);
    expect(categoryForTrackStatus(all, TrackStatus.completed), done);
    expect(categoryForTrackStatus(all, TrackStatus.dropped), isNull);
  });

  test('the status survives serialization and clearing', () {
    final restored = Category.fromJson(reading.toJson());
    expect(restored.trackStatus, TrackStatus.current);
    expect(Category.fromJson(favourites.toJson()).trackStatus, isNull);
    expect(
      reading.copyWith(name: 'r').trackStatus,
      TrackStatus.current,
      reason: 'copyWith keeps the status unless asked to clear it',
    );
    expect(reading.copyWith(clearTrackStatus: true).trackStatus, isNull);
  });

  test('only rating, note and status changes since persisting count', () {
    final entry = _entry([favourites])..notePersistedScope();
    expect(entry.unpersistedActivities, isEmpty);

    entry
      ..userRating = 4
      ..note = 'good'
      ..categories = [favourites, done];
    expect(entry.unpersistedActivities, [
      const EntryActivity.ratingActivity(rating: 0.8),
      const EntryActivity.noteActivity(note: 'good'),
      const EntryActivity.statusActivity(status: TrackStatus.completed),
    ]);

    entry.notePersistedScope();
    entry.categories = [done, favourites];
    expect(
      entry.unpersistedActivities,
      isEmpty,
      reason: 'reordering categories keeps the status',
    );
  });

  test('a never persisted entry reports what it has', () {
    final entry = _entry([reading])..userRating = 2.5;
    expect(entry.unpersistedActivities, [
      const EntryActivity.ratingActivity(rating: 0.5),
      const EntryActivity.statusActivity(status: TrackStatus.current),
    ]);
  });
}
