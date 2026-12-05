import 'package:dionysos/utils/version.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pub_semver/pub_semver.dart';

void main() {
  test('short versions are padded', () {
    expect(parseVersion('1.4'), Version(1, 4, 0));
  });

  test('a fourth part orders between patches', () {
    expect(parseVersion('1.4.5.1') > parseVersion('1.4.5'), isTrue);
    expect(parseVersion('1.4.5.2') > parseVersion('1.4.5.1'), isTrue);
    expect(parseVersion('1.4.6') > parseVersion('1.4.5.1'), isTrue);
  });

  test('unparsable versions do not throw', () {
    expect(parseVersion('beta'), Version.none);
  });
}
