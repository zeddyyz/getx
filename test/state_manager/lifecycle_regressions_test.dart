import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

class Model extends GetxController {
  final n = 0.obs;
  int closes = 0;
  @override
  void onClose() {
    closes++;
    super.onClose();
  }
}

class Slow extends Model {
  Slow(this.startup);
  final Future<void> startup;
  @override
  Future<void> onInit() async {
    super.onInit();
    await startup;
  }
}

class Item extends GetWidget<Model> {
  const Item(this.onTap, {super.key});
  final void Function(Model, Model) onTap;
  @override
  Widget build(BuildContext context) {
    final current = controller;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => onTap(current, context.readController<Model>()),
      child: const SizedBox(height: 80, width: 80),
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(Get.shutdown);

  test('sync lookup and async readers share one lazy initialization', () async {
    final gate = Completer<void>();
    final all = <Slow>[];
    Get.lazyPut<Slow>(() {
      final s = Slow(gate.future);
      all.add(s);
      return s;
    });
    final first = Get.find<Slow>();
    final future = Get.findAsync<Slow>();
    expect(Get.find<Slow>(), same(first));
    expect(all, [first]);
    gate.complete();
    expect(await future, same(first));
    expect(Get.isReady<Slow>(), isTrue);
    await Get.shutdown();
    expect(first.closes, 1);
  });

  test('early delete of synchronous put has no unobserved startup error',
      () async {
    final errors = <Object>[];
    final gate = Completer<void>();
    final instance = Slow(gate.future);
    runZonedGuarded(() {
      Get.put(instance);
      Get.delete<Slow>();
      gate.complete();
    }, (e, stack) => errors.add(e));
    await Future<void>.delayed(Duration.zero);
    expect(errors, isEmpty);
    expect(instance.closes, 1);
  });

  test('explicit readers still see removal and startup failures', () async {
    final gate = Completer<void>();
    final old = Get.put(Slow(gate.future));
    final pending = expectLater(Get.findAsync<Slow>(), throwsStateError);
    Get.delete<Slow>();
    gate.complete();
    await pending;
    expect(old.closes, 1);
    final failing = Completer<void>();
    Get.lazyPut(() => Slow(failing.future));
    final current = Get.find<Slow>();
    final failed = expectLater(Get.findAsync<Slow>(), throwsArgumentError);
    failing.completeError(ArgumentError('actual failure'));
    await failed;
    expect(current.closes, 1);
    expect(Get.isRegistered<Slow>(), isFalse);
  });

  test('a genuine implicit startup failure reaches Flutter exactly once',
      () async {
    final errors = <Object>[];
    final saved = FlutterError.onError;
    final gate = Completer<void>();
    final failure = ArgumentError('setup');
    final controller = Slow(gate.future);
    try {
      FlutterError.onError = (details) => errors.add(details.exception);
      Get.put(controller);
      gate.completeError(failure);
      await Future<void>.delayed(Duration.zero);
    } finally {
      FlutterError.onError = saved;
    }
    expect(errors, [failure]);
    expect(controller.closes, 1);
    expect(Get.isRegistered<Slow>(), isFalse);
  });

  testWidgets(
      'selector owns one spawn per registration and closes it on switch',
      (tester) async {
    final all = <Model>[];
    Model create() {
      final m = Model();
      all.add(m);
      return m;
    }

    Get.spawn(create);
    Get.spawn(create, tag: 'other');
    Widget page({String? tag, Model? borrowed}) => GetSelector<Model, int>(
        tag: tag,
        controller: borrowed,
        select: (c) => c.n.value,
        builder: (_) => const SizedBox());
    await tester.pumpWidget(page());
    all.first.n.value++;
    await tester.pump();
    await tester.pumpWidget(page());
    expect(all, hasLength(1));
    expect(all.first.closes, 0);
    await tester.pumpWidget(page(tag: 'other'));
    expect(all.first.closes, 1);
    Get.delete<Model>(tag: 'other', force: true);
    Get.spawn(create, tag: 'other');
    await tester.pumpWidget(page(tag: 'other'));
    expect(all[1].closes, 1);
    final borrowed = Get.put(Model(), tag: 'owned');
    await tester.pumpWidget(page(borrowed: borrowed));
    expect(all[2].closes, 1);
    await tester.pumpWidget(page());
    await tester.pumpWidget(const SizedBox());
    expect(all.map((m) => m.closes), [1, 1, 1, 1]);
    expect(borrowed.closes, 0);
  });

  testWidgets('one GetWidget mounted twice resolves callbacks by element',
      (tester) async {
    final all = <Model>[];
    final taps = <Model>[];
    Get.spawn<Model>(() {
      final m = Model();
      all.add(m);
      return m;
    });
    final item = Item((captured, local) {
      expect(captured, same(local));
      taps.add(local);
    });
    await tester.pumpWidget(Column(children: List.filled(2, item)));
    // Outside build the shared widget object has no element identity.
    expect(() => item.controller, throwsStateError);
    await tester.tap(find.byType(Item).first);
    await tester.tap(find.byType(Item).last);
    expect(taps, all);
    await tester.pumpWidget(Column(children: [item]));
    expect(item.controller, same(all.first));
    await tester.pumpWidget(const SizedBox());
    expect(all.map((m) => m.closes), [1, 1]);
    expect(() => item.controller, throwsStateError);
  });

  for (final rx in [false, true]) {
    testWidgets('a local factory borrows an already started controller, rx=$rx',
        (tester) async {
      final instance = Get.put(Model());
      Widget builder(Model m) => SizedBox(width: m.n.value.toDouble());
      await tester.pumpWidget(rx
          ? GetX<Model>.create(() => instance, builder: builder)
          : GetBuilder<Model>.create(() => instance, builder: builder));
      await tester.pumpWidget(const SizedBox());
      expect(instance.isClosed, isFalse);
      expect(Get.find<Model>(), same(instance));
      Get.delete<Model>();
      expect(instance.closes, 1);
    });
    testWidgets('local builder descendants can read, watch and select, rx=$rx',
        (tester) async {
      final global = Get.put(Model());
      final local = Model();
      var reads = 0, watches = 0;
      final selected = <int>[];
      final child = Column(children: [
        Builder(builder: (context) {
          reads++;
          expect(context.readController<Model>(), same(local));
          return const SizedBox();
        }),
        Builder(builder: (context) {
          watches++;
          expect(context.watchController<Model>(), same(local));
          return const SizedBox();
        }),
        GetSelector<Model, int>(
            select: (m) => m.n.value,
            builder: (n) {
              selected.add(n);
              return const SizedBox();
            }),
      ]);
      await tester.pumpWidget(rx
          ? GetX<Model>.create(() => local, builder: (_) => child)
          : GetBuilder<Model>.create(() => local, builder: (_) => child));
      local.update();
      await tester.pump();
      local.n.value = 3;
      await tester.pump();
      expect([reads, watches], [1, 2]);
      expect(selected, [0, 3]);
      await tester.pumpWidget(const SizedBox());
      expect(local.closes, 1);
      expect(global.closes, 0);
    });
  }
}
