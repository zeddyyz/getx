import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

void main() {
  test('RxList() starts empty and can grow independently', () {
    final items = RxList<int>();
    final other = RxList<int>();
    expect(items, isEmpty);

    items.add(1);
    items.addAll([2, 3]);

    expect(items, [1, 2, 3]);
    expect(other, isEmpty);
  });

  test('RxMap() starts empty and accepts entries independently', () {
    final items = RxMap<String, int>();
    final other = RxMap<String, int>();
    expect(items, isEmpty);

    items['one'] = 1;

    expect(items, {'one': 1});
    expect(other, isEmpty);
  });

  test('RxSet() starts empty and accepts unique elements independently', () {
    final items = RxSet<String>();
    final other = RxSet<String>();
    expect(items, isEmpty);

    expect(items.add('one'), isTrue);
    expect(items.add('one'), isFalse);

    expect(items, {'one'});
    expect(other, isEmpty);
  });

  test('explicit initial collections keep their identity', () {
    final list = [1];
    final map = {'one': 1};
    final set = {'one'};

    expect(RxList<int>(list).value, same(list));
    expect(RxMap<String, int>(map).value, same(map));
    expect(RxSet<String>(set).value, same(set));
  });
}
