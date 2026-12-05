import 'package:dionysos/utils/cache.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inline_result/inline_result.dart';

void main() {
  test('a load that throws an error is retried on the next get', () async {
    var calls = 0;
    final cache = DionMapCache<int, int>.fromsize(
      maximumSize: 4,
      loader: (key) => Future(() {
        calls++;
        if (calls == 1) throw StateError('first load fails');
        return key * 2;
      }),
    );

    await expectLater(cache.get(1), throwsStateError);
    expect(cache.getState(1), CacheState.absent);
    expect((await cache.get(1)).getOrNull, 2);
    expect(calls, 2);
  });
}
