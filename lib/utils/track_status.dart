import 'package:rdion_runtime/rdion_runtime.dart' show TrackStatus;

extension TrackStatusLabel on TrackStatus {
  String get label => switch (this) {
    TrackStatus.current => 'Current',
    TrackStatus.completed => 'Completed',
    TrackStatus.planning => 'Planning',
    TrackStatus.paused => 'Paused',
    TrackStatus.dropped => 'Dropped',
  };
}
