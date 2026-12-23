import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

class Counter extends GetxController {
  int count = 0;
  int closes = 0;
  final extra = 0.obs;

  void increment([Object? id]) {
    count++;
    update(id == null ? null : [id]);
  }

  @override
  void onClose() {
    closes++;
    super.onClose();
  }
}

class BrokenCounter extends Counter {
  @override
  void onClose() {
    super.onClose();
    throw StateError('failed to close');
  }
}

class Settings extends RxController {
  final multiplier = 1.obs;
}

class Result extends StateController<int> {}

class LazyCounter extends Counter {
  LazyCounter(this.seed);
  final RxInt seed;

  @override
  void onInit() {
    super.onInit();
    count = seed.value;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(Get.shutdown);

  testWidgets('one builder mixes tagged update and Rx controllers',
      (tester) async {
    final a = Get.put(Counter(), tag: 'a');
    final b = Get.put(Counter(), tag: 'b');
    final settings = Get.put(Settings(), tag: 'layout');
    final totals = <int>[];
    await tester.pumpWidget(GetMultiController(builder: (context, ref) {
      final left = ref.watch<Counter>(tag: 'a');
      final right = ref.watch<Counter>(tag: 'b');
      final mode = ref.watch<Settings>(tag: 'layout');
      totals.add((left.count + right.count + right.extra.value) *
          mode.multiplier.value);
      return const SizedBox();
    }));

    a.increment();
    await tester.pump();
    b.increment();
    await tester.pump();
    settings.multiplier.value = 3;
    await tester.pump();
    b.extra.value = 1;
    await tester.pump();
    a.increment();
    b.increment();
    b.extra.value = 2;
    await tester.pump();
    expect(totals, [0, 1, 2, 6, 9, 18]);

    await tester.pumpWidget(const SizedBox());
    expect([
      a.listenersLength,
      b.listenersLength,
      b.extra.listenersLength,
      settings.multiplier.listenersLength
    ], [
      0,
      0,
      0,
      0
    ]);
    expect([a.closes, b.closes], [0, 0]);
    expect(settings.isClosed, isFalse);
  });

  testWidgets(
      'IDs are independent of tags and duplicate watches share listeners',
      (tester) async {
    final a = Get.put(Counter(), tag: 'a');
    final b = Get.put(Counter(), tag: 'b');
    int builds = 0;
    Widget page(Object id) => GetMultiController(builder: (_, ref) {
          builds++;
          final left = ref.watch<Counter>(tag: 'a', id: id);
          expect(ref.watch<Counter>(tag: 'a', id: id), same(left));
          ref.watch<Counter>(tag: 'a', id: 'second');
          ref.watch<Counter>(tag: 'b');
          ref.watch<Counter>(tag: 'b');
          return const SizedBox();
        });

    await tester.pumpWidget(page('first'));
    expect(a.listenersLength, 0);
    expect(b.listenersLength, 1);
    a.update();
    b.update(['first']);
    await tester.pump();
    expect(builds, 1);
    a.update(['first']);
    await tester.pump();
    a.update(['second']);
    await tester.pump();
    expect(builds, 3);
    await tester.pumpWidget(page(42));
    expect(a.containsId('first'), isFalse);
    a.update(['first']);
    await tester.pump();
    expect(builds, 4);
    a.update([42]);
    await tester.pump();
    expect(builds, 5);
    await tester.pumpWidget(const SizedBox());
    expect(a.containsId('second') || a.containsId(42), isFalse);
    expect(b.listenersLength, 0);
  });

  testWidgets('changing the active tag prunes both kinds of dependency',
      (tester) async {
    final a = Get.put(Counter(), tag: 'a');
    final b = Get.put(Counter(), tag: 'b');
    final tag = 'a'.obs;
    int builds = 0;
    await tester.pumpWidget(GetMultiController(builder: (_, ref) {
      final c = ref.watch<Counter>(tag: tag.value);
      builds++;
      return SizedBox(width: c.extra.value.toDouble());
    }));
    expect(a.listenersLength, 1);
    tag.value = 'b';
    await tester.pump();
    expect([a.listenersLength, a.extra.listenersLength], [0, 0]);
    expect([b.listenersLength, b.extra.listenersLength], [1, 1]);
    a.increment();
    a.extra.value++;
    await tester.pump();
    expect(builds, 2);
    b.extra.value++;
    await tester.pump();
    expect(builds, 3);
  });

  testWidgets('read is non-listening and works in events while mounted',
      (tester) async {
    final counter = Get.put(Counter(), tag: 'action');
    late GetMultiControllerRef handle;
    int builds = 0;
    await tester.pumpWidget(GetMultiController(builder: (context, ref) {
      builds++;
      handle = ref;
      expect(ref.read<Counter>(tag: 'action'), same(counter));
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => ref.read<Counter>(tag: 'action').increment(),
        child: const SizedBox.expand(),
      );
    }));
    await tester.tap(find.byType(GestureDetector));
    await tester.pump();
    expect(counter.count, 1);
    expect(counter.listenersLength, 0);
    expect(builds, 1);
    expect(() => handle.watch<Counter>(tag: 'action'), throwsStateError);
    await tester.pumpWidget(const SizedBox());
    expect(() => handle.read<Counter>(tag: 'action'), throwsStateError);
  });

  testWidgets('borrow local, global and session controllers of the same type',
      (tester) async {
    final local = Counter()..onStart();
    final next = Counter()..onStart();
    final global = Get.put(Counter());
    final session = Get.scope();
    final other = session.put(Counter(), tag: 'a');
    final tagged = Get.put(Counter(), tag: 'a');
    final seen = <Counter>[];
    final child = GetMultiController(builder: (_, ref) {
      seen.add(ref.watch<Counter>());
      expect(ref.watch<Counter>(scope: Get), same(global));
      expect(ref.watch<Counter>(scope: session, tag: 'a'), same(other));
      expect(ref.watch<Counter>(tag: 'a'), same(tagged));
      return const SizedBox();
    });
    Widget page(Counter c) =>
        ControllerScope<Counter>.value(value: c, child: child);
    await tester.pumpWidget(page(local));
    await tester.pumpWidget(page(next));
    local.increment();
    await tester.pump();
    expect(seen, [local, next]);
    other.increment();
    await tester.pump();
    expect(seen, [local, next, next]);
    await tester.pumpWidget(const SizedBox());
    expect(
        [local, next, global, other, tagged].every((c) => !c.isClosed), isTrue);
    await session.dispose();
    expect(other.closes, 1);
    local.onDelete();
    next.onDelete();
  });

  testWidgets('lazy initialization does not introduce reactive dependencies',
      (tester) async {
    final seed = 1.obs;
    Get.lazyPut(() => LazyCounter(seed), tag: 'a');
    final values = <int>[];
    await tester.pumpWidget(GetMultiController(builder: (_, ref) {
      values.add(ref.watch<LazyCounter>(tag: 'a').count);
      return const SizedBox();
    }));
    seed.value++;
    await tester.pump();
    expect(values, [1]);
    expect(seed.listenersLength, 0);
    final counter = Get.find<LazyCounter>(tag: 'a');
    counter.increment();
    await tester.pump();
    expect(values, [1, 2]);
    await tester.pumpWidget(const SizedBox());
    expect(counter.closes, 0);
  });

  testWidgets('factories are local per tag and close when no longer requested',
      (tester) async {
    final global = Get.put(Counter(), tag: 'a');
    final created = <Counter>[];
    Counter make() {
      final c = Counter();
      created.add(c);
      return c;
    }

    late GetMultiControllerRef handle;
    Widget page(bool both) => GetMultiController(builder: (_, ref) {
          handle = ref;
          final a = ref.watch<Counter>(tag: 'a', create: make);
          expect(ref.watch<Counter>(tag: 'a', create: make), same(a));
          if (both) ref.watch<Counter>(tag: 'b', create: make);
          return const SizedBox();
        });
    await tester.pumpWidget(page(true));
    expect(created.length, 2);
    expect(handle.read<Counter>(tag: 'a'), same(created.first));
    expect(handle.read<Counter>(tag: 'b'), same(created.last));
    expect(Get.isRegistered<Counter>(tag: 'b'), isFalse);
    expect(Get.find<Counter>(tag: 'a'), same(global));
    created.first.increment();
    await tester.pump();
    await tester.pumpWidget(page(true));
    expect(created.length, 2);
    expect(created.every((c) => c.initialized), isTrue);
    await tester.pumpWidget(page(false));
    expect(created.map((c) => c.closes), [0, 1]);
    await tester.pumpWidget(const SizedBox());
    expect(created.map((c) => c.closes), [1, 1]);
    expect(global.closes, 0);
  });

  testWidgets('factory returning an existing instance does not take ownership',
      (tester) async {
    final shared = Get.put(Counter());
    await tester.pumpWidget(GetMultiController(builder: (_, ref) {
      ref.watch<Counter>(create: () => shared);
      ref.watch<Counter>(tag: 'other', create: () => shared);
      return const SizedBox();
    }));
    expect(shared.listenersLength, 1);
    await tester.pumpWidget(const SizedBox());
    expect(shared.closes, 0);
    expect(shared.listenersLength, 0);
  });

  testWidgets('spawns stay separate per registry and rebind on replacement',
      (tester) async {
    final session = Get.scope();
    final created = <Counter>[];
    Counter factory() {
      final c = Counter();
      created.add(c);
      return c;
    }

    Get.spawn(factory, tag: 'a');
    session.spawn(factory, tag: 'a');
    Widget page() => GetMultiController(builder: (_, ref) {
          final a = ref.watch<Counter>(tag: 'a');
          final b = ref.watch<Counter>(tag: 'a', scope: session);
          expect(ref.read<Counter>(tag: 'a'), same(a));
          expect(a, isNot(same(b)));
          return const SizedBox();
        });
    await tester.pumpWidget(page());
    await tester.pumpWidget(page());
    expect(created.length, 2);
    Get.delete<Counter>(tag: 'a', force: true);
    Get.spawn(factory, tag: 'a');
    await tester.pumpWidget(page());
    expect(created.map((c) => c.closes), [1, 0, 0]);
    await tester.pumpWidget(const SizedBox());
    expect(created.map((c) => c.closes), [1, 1, 1]);
    await session.dispose();
  });

  testWidgets(
      'StateMixin data follows the requested ID without a second listener',
      (tester) async {
    final model = Get.put(Result());
    final seen = <int?>[];
    await tester.pumpWidget(GetMultiController(builder: (_, ref) {
      seen.add(ref.watch<Result>(id: 'visible').stateOrNull);
      return const SizedBox();
    }));
    expect(model.listenersLength, 0);
    model.setSuccess(5);
    await tester.pump();
    expect(seen, [null]);
    model.update(['visible']);
    await tester.pump();
    expect(seen, [null, 5]);
  });

  testWidgets(
      'a failed build releases new factories and preserves prior watches',
      (tester) async {
    final owned = Counter();
    final temporary = Counter();
    Widget page(bool fail) => GetMultiController(builder: (_, ref) {
          final current = ref.watch<Counter>(tag: 'kept', create: () => owned);
          if (fail) {
            ref.watch<Counter>(tag: 'temp', create: () => temporary);
            throw StateError('failed');
          }
          return SizedBox(width: current.extra.value.toDouble());
        });
    await tester.pumpWidget(page(false));
    await tester.pumpWidget(page(true));
    expect(tester.takeException(), isA<StateError>());
    expect(temporary.closes, 1);
    expect(owned.closes, 0);
    expect(owned.listenersLength, 1);
    expect(owned.extra.listenersLength, 1);
    await tester.pumpWidget(page(false));
    await tester.pumpWidget(const SizedBox());
    expect(owned.closes, 1);
  });

  testWidgets('a failing close cannot strand the other local controllers',
      (tester) async {
    final first = Counter();
    final broken = BrokenCounter();
    await tester.pumpWidget(GetMultiController(builder: (_, ref) {
      ref.watch<Counter>(tag: 'a', create: () => first);
      ref.watch<Counter>(tag: 'b', create: () => broken);
      return const SizedBox();
    }));
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isA<StateError>());
    expect(first.closes, 1);
    expect(broken.closes, 1);
    expect([first.listenersLength, broken.listenersLength], [0, 0]);
  });

  testWidgets('an action reads a replacement and the next build rebinds',
      (tester) async {
    final old = Get.put(Counter(), tag: 'a');
    late GetMultiControllerRef handle;
    final seen = <Counter>[];
    Widget page() => GetMultiController(builder: (_, ref) {
          handle = ref;
          seen.add(ref.watch<Counter>(tag: 'a'));
          return const SizedBox();
        });
    await tester.pumpWidget(page());
    final replacement = Counter();
    Get.replace(replacement, tag: 'a');
    expect(handle.read<Counter>(tag: 'a'), same(replacement));
    await tester.pumpWidget(page());
    expect(old.listenersLength, 0);
    replacement.increment();
    await tester.pump();
    expect(seen, [old, replacement, replacement]);
    await tester.pumpWidget(const SizedBox());
    expect(replacement.isClosed, isFalse);
  });
}
