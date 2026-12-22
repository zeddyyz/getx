import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

class FormController extends GetxController with Cleanup {
  int closes = 0;
  @override
  void onClose() {
    closes++;
    super.onClose();
  }
}

class Storage extends GetxService with Cleanup {
  Storage(this.gate);
  final Future<void> gate;
  @override
  Future<void> onInit() async {
    super.onInit();
    await gate;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(Get.resetInstance);

  testWidgets(
      '100 builds create one local instance and never close a global peer',
      (tester) async {
    final global = Get.put(FormController());
    final created = <FormController>[];
    for (var i = 0; i < 100; i++) {
      await tester.pumpWidget(ControllerScope<FormController>.create(
        create: () {
          final c = FormController();
          created.add(c);
          return c;
        },
        child: Builder(builder: (context) {
          expect(
              context.readController<FormController>(), same(created.single));
          return const SizedBox();
        }),
      ));
    }
    expect(created.single.initialized, isTrue);
    await tester.pumpWidget(const SizedBox());
    expect(created.single.closes, 1);
    expect(Get.find<FormController>(), same(global));
    expect(global.closes, 0);
    Get.delete<FormController>();
  });

  testWidgets('a key change replaces the instance', (tester) async {
    final mounted = <FormController>[];
    Widget screen(int id) => ControllerScope<FormController>.create(
        key: ValueKey(id),
        create: FormController.new,
        child: Builder(builder: (context) {
          mounted.add(context.readController<FormController>());
          return const SizedBox();
        }));
    await tester.pumpWidget(screen(1));
    await tester.pumpWidget(screen(2));
    expect(mounted.first.closes, 1);
    expect(mounted.last.closes, 0);
    expect(mounted.first, isNot(same(mounted.last)));
    await tester.pumpWidget(const SizedBox());
    expect(mounted.last.closes, 1);
  });

  testWidgets('borrow, swap, and unmount do not close external controllers',
      (tester) async {
    final a = FormController()..onStart();
    final b = FormController()..onStart();
    final seen = <FormController>[];
    final child = Builder(builder: (context) {
      seen.add(context.watchController<FormController>());
      return const SizedBox();
    });
    Widget page(FormController c) =>
        ControllerScope<FormController>.value(value: c, child: child);
    await tester.pumpWidget(page(a));
    await tester.pumpWidget(page(b));
    a.update();
    await tester.pump();
    expect(seen, [a, b]);
    b.update();
    await tester.pump();
    expect(seen, [a, b, b]);
    await tester.pumpWidget(const SizedBox());
    expect([a.closes, b.closes], [0, 0]);
    a.onDelete();
    b.onDelete();
  });

  testWidgets('read does not rebuild, watch coalesces a synchronous burst',
      (tester) async {
    late FormController current;
    int reads = 0, watches = 0;
    await tester.pumpWidget(ControllerScope<FormController>.create(
        create: FormController.new,
        child: Column(children: [
          Builder(builder: (context) {
            reads++;
            current = context.readController<FormController>();
            return const SizedBox();
          }),
          Builder(builder: (context) {
            watches++;
            context.watchController<FormController>();
            return const SizedBox();
          }),
        ])));
    for (int i = 0; i < 100; i++) {
      current.update();
    }
    await tester.pump();
    expect([reads, watches], [1, 2]);
  });

  testWidgets('two scopes of one type do not need tags', (tester) async {
    final seen = <FormController>[];
    Widget panel() => ControllerScope<FormController>.create(
        create: FormController.new,
        child: Builder(builder: (context) {
          seen.add(context.readController<FormController>());
          return const SizedBox();
        }));
    await tester.pumpWidget(Column(children: [panel(), panel()]));
    expect(seen[0], isNot(same(seen[1])));
    expect(Get.isRegistered<FormController>(), isFalse);
    await tester.pumpWidget(const SizedBox());
    expect(seen.map((e) => e.closes), [1, 1]);
  });

  test('cleanup starts in reverse order, once, and can be awaited', () async {
    final controller = Get.put(FormController());
    final gate = Completer<void>();
    final order = <String>[];
    controller.own('first', (s) => order.add(s));
    controller.defer(() async {
      order.add('second');
      await gate.future;
      order.add('done');
    });
    Get.delete<FormController>();
    controller.onDelete();
    expect(order, ['second', 'first']);
    gate.complete();
    await controller.drained;
    expect(order, ['second', 'first', 'done']);
  });

  test('delete cancels the owned stream subscription and worker', () async {
    final controller = Get.put(FormController());
    final feed = StreamController<int>();
    final counter = 0.obs;
    final seen = <int>[];
    controller.listenTo(feed.stream, seen.add);
    final worker = controller.track(ever(counter, seen.add));
    feed.add(1);
    counter.value = 2;
    await Future<void>.delayed(Duration.zero);
    Get.delete<FormController>();
    await controller.drained;
    expect(worker.disposed, isTrue);
    expect(feed.hasListener, isFalse);
    counter.value = 3;
    await Future<void>.delayed(Duration.zero);
    expect(seen, unorderedEquals([1, 2]));
    await feed.close();
  });

  test('slot close waits for asynchronous cleanup', () async {
    final gate = Completer<void>();
    final service = Storage(Future.value());
    final owner = ServiceSlot(() => service);
    await owner.start();
    service.defer(() => gate.future);
    bool done = false;
    final close = owner.close().then((_) => done = true);
    await Future<void>.delayed(Duration.zero);
    expect(done, isFalse);
    gate.complete();
    await close;
    expect(done, isTrue);
  });

  test('parallel service startup shares one future and hides partial state',
      () async {
    final gate = Completer<void>();
    int runs = 0;
    final slot = ServiceSlot(() {
      runs++;
      return Storage(gate.future);
    });
    final requests = List.generate(10, (_) => slot.start());
    await Future<void>.delayed(Duration.zero);
    expect(runs, 1);
    expect(requests.every((f) => identical(f, requests.first)), isTrue);
    expect(() => slot.value, throwsStateError);
    gate.complete();
    final results = await Future.wait(requests);
    expect(results.every((s) => identical(s, slot.value)), isTrue);
    await slot.close();
    expect(results.first.isClosed, isTrue);
  });

  test('failed start closes the instance and allows retry', () async {
    final attempts = <Storage>[];
    final slot = ServiceSlot(() {
      final s = Storage(attempts.isEmpty
          ? Future.error(StateError('first'))
          : Future.value());
      attempts.add(s);
      return s;
    });
    await expectLater(slot.start(), throwsStateError);
    expect(attempts.first.isClosed, isTrue);
    expect(() => slot.value, throwsStateError);
    expect(await slot.start(), same(attempts.last));
    expect(attempts.length, 2);
    await slot.close();
  });

  test('close during startup prevents late publication', () async {
    final gate = Completer<void>();
    final s = Storage(gate.future);
    final slot = ServiceSlot(() => s);
    final start = expectLater(slot.start(), throwsStateError);
    await Future<void>.delayed(Duration.zero);
    final closed = slot.close();
    gate.complete();
    await Future.wait([closed, start]);
    expect(s.isClosed, isTrue);
    expect(() => slot.value, throwsStateError);
    await expectLater(slot.start(), throwsStateError);
  });
}
