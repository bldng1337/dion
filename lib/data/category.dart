import 'dart:async';

import 'package:dionysos/data/entry/entry_saved.dart';
import 'package:dionysos/data/versioning.dart';
import 'package:dionysos/service/database.dart';
import 'package:dionysos/utils/service.dart';
import 'package:dionysos/widgets/dynamic_grid.dart';
import 'package:metis/adapter/dataclass.dart';
import 'package:metis/metis.dart';
import 'package:rdion_runtime/rdion_runtime.dart' show JsonTrackStatus, TrackStatus;
import 'package:uuid/uuid.dart';

class Category with DBConstClass {
  final DBRecord id;
  final String name;
  final int index;

  final TrackStatus? trackStatus;

  const Category(this.name, this.id, this.index, {this.trackStatus});

  factory Category.construct(String name, int index) =>
      Category(name, DBRecord('category', const Uuid().v4()), index);

  Category copyWith({
    String? name,
    DBRecord? id,
    int? index,
    TrackStatus? trackStatus,
    bool clearTrackStatus = false,
  }) {
    return Category(
      name ?? this.name,
      id ?? this.id,
      index ?? this.index,
      trackStatus: clearTrackStatus ? null : trackStatus ?? this.trackStatus,
    );
  }

  Category.fromJson(Map<String, dynamic> json)
    : name = json['name'] as String,
      id = json['id'] as DBRecord,
      index = json['index'] as int? ?? 0,
      trackStatus = json['trackStatus'] == null
          ? null
          : JsonTrackStatus.fromJson(json['trackStatus']);

  Map<String, dynamic> toJson() => {
    'version': categorySerializeVersion.current,
    'name': name,
    'id': id,
    'index': index,
    if (trackStatus != null) 'trackStatus': trackStatus!.toJson(),
  };

  @override
  bool operator ==(Object other) {
    return other is Category && other.name == name && other.id == id;
  }

  @override
  int get hashCode => Object.hash(name, id);

  @override
  DBRecord get dbId => id;

  @override
  FutureOr<Map<String, dynamic>> toDBJson() => toJson();

  DataSource<EntrySaved> getEntries() => SingleStreamSource(
    (i) => locate<Database>().getEntriesInCategory(this, i, 25),
    pageSize: 25,
  );
}

TrackStatus? trackStatusOf(Iterable<Category> categories) =>
    (categories.where((c) => c.trackStatus != null).toList()
          ..sort((a, b) => a.index.compareTo(b.index)))
        .firstOrNull
        ?.trackStatus;

Category? categoryForTrackStatus(
  Iterable<Category> categories,
  TrackStatus status,
) =>
    (categories.where((c) => c.trackStatus == status).toList()
          ..sort((a, b) => a.index.compareTo(b.index)))
        .firstOrNull;
