import 'package:pub_semver/pub_semver.dart';

/// Parses an extension version leniently: missing parts default to 0, parts
/// past the third (Mihon's `1.4.5.1`) order as build metadata, and anything
/// unparsable is [Version.none] instead of throwing, since one bad catalog
/// entry must not break the list or the update scan it is part of.
Version parseVersion(String version) {
  final parts = version.trim().split('+');
  final core = parts[0].split('.');
  final main = core.take(3).toList();
  while (main.length < 3) {
    main.add('0');
  }
  final build = [
    if (core.length > 3) core.sublist(3).join('.'),
    ...parts.skip(1),
  ];
  final normalized =
      '${main.join('.')}${build.isEmpty ? '' : '+${build.join('.')}'}';
  try {
    return Version.parse(normalized);
  } on FormatException {
    return Version.none;
  }
}
