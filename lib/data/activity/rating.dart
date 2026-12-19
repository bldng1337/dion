import 'package:dionysos/data/activity/activity.dart';
import 'package:dionysos/data/entry/entry.dart';

enum RatingSource {
  stars('stars'),
  beam('rating beam'),
  tierList('tier list'),
  extension('extension');

  final String label;
  const RatingSource(this.label);
}

class RatingActivity extends Activity {
  final Entry entry;
  final String extensionid;

  final double? from;

  final double? to;

  final int episode;
  final int totalEpisodes;

  final RatingSource source;

  const RatingActivity({
    required this.entry,
    required this.extensionid,
    required this.from,
    required this.to,
    required this.episode,
    required this.totalEpisodes,
    required this.source,
    required DateTime time,
    required String id,
    super.device,
  }) : super(time, id);

  factory RatingActivity.fromJson(Map<String, dynamic> json) {
    return RatingActivity(
      entry: Entry.fromJson(json['entry'] as Map<String, dynamic>),
      extensionid: json['extensionid'] as String,
      from: (json['from'] as num?)?.toDouble(),
      to: (json['to'] as num?)?.toDouble(),
      episode: json['episode'] as int? ?? 0,
      totalEpisodes: json['totalEpisodes'] as int? ?? 0,
      source:
          RatingSource.values
              .where((s) => s.name == json['source'])
              .firstOrNull ??
          RatingSource.stars,
      time: Activity.parseTime(json['time']),
      id: json['aid'] as String,
      device: Activity.parseDevice(json['device']),
    );
  }

  @override
  RatingActivity copyWith({
    double? to,
    bool clearTo = false,
    int? episode,
    int? totalEpisodes,
    RatingSource? source,
    DateTime? time,
    DeviceRef? device,
  }) {
    return RatingActivity(
      entry: entry,
      extensionid: extensionid,
      from: from,
      to: clearTo ? null : to ?? this.to,
      episode: episode ?? this.episode,
      totalEpisodes: totalEpisodes ?? this.totalEpisodes,
      source: source ?? this.source,
      time: time ?? this.time,
      id: id,
      device: device ?? this.device,
    );
  }

  @override
  Map<String, dynamic> toDBJson() {
    return {
      ...super.toDBJson(),
      'type': 'rating',
      'entry': entry.toEntryJson(),
      'extensionid': extensionid,
      'from': from,
      'to': to,
      'episode': episode,
      'totalEpisodes': totalEpisodes,
      'source': source.name,
    };
  }
}
