import 'dart:async';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:get/get_state_manager/src/simple/list_notifier.dart';

class Model extends GetxController {
  final rx = 0.obs;
  int count = 0;
}

class Loader extends StateController<List<int>> {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(Get.resetInstance);

  for (final reactive in [false, true]) {
    testWidgets('factory creates once per mount, reactive=$reactive',
        (tester) async {
      final created = <Model>[];
      Model create() {
        final m = Model();
        created.add(m);
        return m;
      }

      Widget builder(Model m) => SizedBox(width: m.rx.value.toDouble());
      Widget page() => reactive
          ? GetX.create(create, builder: builder)
          : GetBuilder.create(create, builder: builder);
      await tester.pumpWidget(page());
      await tester.pumpWidget(page());
      expect(created.single.initialized, isTrue);
      expect(Get.isRegistered<Model>(), isFalse);
      await tester.pumpWidget(const SizedBox());
      expect(created.single.isClosed, isTrue);
    });

    testWidgets(
        'retagging rebinds without closing borrowed instances, reactive=$reactive',
        (tester) async {
      final a = Get.put(Model(), tag: 'a');
      final b = Get.put(Model(), tag: 'b');
      Model? last;
      Widget builder(Model m) {
        last = m;
        return SizedBox(width: m.rx.value.toDouble());
      }

      Widget page(String tag) => reactive
          ? GetX<Model>(tag: tag, builder: builder)
          : GetBuilder<Model>(tag: tag, builder: builder);
      await tester.pumpWidget(page('a'));
      await tester.pumpWidget(page('b'));
      expect(last, same(b));
      expect(a.isClosed, isFalse);
      expect(a.rx.listenersLength, 0);
      expect(a.listenersLength, 0);
    });
  }

  testWidgets('a lazy singleton survives its first consumer', (tester) async {
    Get.lazyPut(Model.new);
    Widget panel(String id) =>
        GetBuilder<Model>(key: ValueKey(id), builder: (_) => const SizedBox());
    await tester.pumpWidget(Column(children: [panel('a'), panel('b')]));
    final m = Get.find<Model>();
    await tester.pumpWidget(Column(children: [panel('b')]));
    expect(m.isClosed, isFalse);
    expect(Get.find<Model>(), same(m));
  });

  testWidgets('outgoing widget cannot delete an installed replacement',
      (tester) async {
    await tester.pumpWidget(
        GetBuilder<Model>(init: Model(), builder: (_) => const SizedBox()));
    final newer = Model();
    Get.replace(newer);
    await tester.pumpWidget(const SizedBox());
    expect(Get.find<Model>(), same(newer));
    expect(newer.isClosed, isFalse);
  });

  testWidgets('changing a builder ID detaches and prunes the old group',
      (tester) async {
    final model = Get.put(Model());
    var builds = 0;
    Widget page(String id) => GetBuilder<Model>(
        id: id,
        builder: (_) {
          builds++;
          return const SizedBox();
        });
    await tester.pumpWidget(page('a'));
    await tester.pumpWidget(page('b'));
    final before = builds;
    expect(model.containsId('a'), isFalse);
    model.update(['a']);
    await tester.pump();
    expect(builds, before);
    model.update(['b']);
    await tester.pump();
    expect(builds, before + 1);
  });

  testWidgets('selector filters update and reactive reads in a local scope',
      (tester) async {
    final m = Model();
    final builds = <int>[];
    await tester.pumpWidget(ControllerScope<Model>.create(
        create: () => m,
        child: GetSelector<Model, int>(
            select: (m) => m.count ~/ 2 + m.rx.value,
            builder: (value) {
              builds.add(value);
              return const SizedBox();
            })));
    m.count = 1;
    m.update();
    await tester.pump();
    expect(builds, [0]);
    m.count = 2;
    m.update();
    await tester.pump();
    m.rx.value++;
    await tester.pump();
    expect(builds, [0, 1, 2]);
    await tester.pumpWidget(const SizedBox());
    expect(m.rx.listenersLength, 0);
  });

  for (final obx in [true, false]) {
    testWidgets('conditional dependencies detach, obx=$obx', (tester) async {
      final index = 0.obs;
      final sources = List.generate(50, (_) => 0.obs);
      var builds = 0;
      Widget body() {
        builds++;
        return SizedBox(width: sources[index.value].value.toDouble());
      }

      await tester.pumpWidget(
          obx ? Obx(body) : GetX.create(Model.new, builder: (_) => body()));
      for (int i = 1; i < 50; i++) {
        index.value = i;
        await tester.pumpAndSettle();
      }
      expect(sources.where((s) => s.listenersLength > 0).length, 1);
      final before = builds;
      sources.first.value++;
      await tester.pumpAndSettle();
      expect(builds, before);
      await tester.pumpWidget(const SizedBox());
      expect(sources.every((s) => s.listenersLength == 0), isTrue);
    });
  }

  test('nested observers restore the outer tracker after a failed build', () {
    final a = 0.obs, b = 0.obs;
    final outer = NotifyData(updater: () {}, disposers: []);
    final inner = NotifyData(updater: () {}, disposers: []);
    Notifier.instance.append(outer, () {
      expect(
          () => Notifier.instance.append(inner, () {
                b.value;
                throw StateError('failed');
              }),
          throwsStateError);
      return a.value;
    });
    expect(a.listenersLength, 1);
    expect(b.listenersLength, 0);
    outer.dispose();
    expect(a.listenersLength, 0);
  });

  test('resubscription works and binding ends at owner close', () async {
    final m = Get.put(Model());
    final seen = <int>[];
    final first = m.rx.listen(seen.add);
    m.rx.value = 1;
    await Future<void>.delayed(Duration.zero);
    await first.cancel();
    final second = m.rx.listen(seen.add);
    final feed = StreamController<int>();
    m.rx.bindStream(feed.stream, owner: m);
    feed.add(2);
    await Future<void>.delayed(Duration.zero);
    expect(seen, [1, 2]);
    await second.cancel();
    Get.delete<Model>();
    await m.drained;
    expect(feed.hasListener, isFalse);
    await feed.close();
  });

  test('load publishes only the latest request once and ignores late errors',
      () async {
    final m = Get.put(Loader());
    expect(m.stateOrNull, isNull);
    final changes = <List<int>?>[];
    m.addListener(() => changes.add(m.stateOrNull));
    final old = Completer<List<int>>();
    final a = m.futurize(() => old.future);
    await m.load(() async => [2]);
    old.completeError(StateError('old'));
    await a;
    expect(changes, [
      [2]
    ]);
    expect(m.lastError, isNull);
    final work = Completer<List<int>>();
    final pending = m.load(() => work.future);
    expect(m.isRefreshing, isTrue);
    expect(m.state, [2]);
    work.complete([]);
    await pending;
    expect(m.status.isEmpty, isTrue);
    expect(m.stateOrNull, isNull);
  });

  test(
      'load preserves the exception, accepts retry and ignores updates after close',
      () async {
    final m = Get.put(Loader());
    final error = StateError('offline');
    await m.load(() => throw error, errorMessage: 'Retry');
    expect(m.status.errorMessage, 'Retry');
    expect(m.lastError, same(error));
    expect(m.errorStack, isNotNull);
    await m.load(() => [1]);
    expect(m.state, [1]);
    final pending = m.load(() => [2]);
    Get.delete<Loader>();
    await pending;
    expect(m.state, [1]);
  });

  testWidgets('StateMixin selectors subscribe to their controller only once',
      (tester) async {
    final model = Get.put(Loader());
    await tester.pumpWidget(GetSelector<Loader, int>(
      select: (m) => m.stateOrNull?.length ?? 0,
      builder: (n) => SizedBox(width: n.toDouble()),
    ));
    expect(model.listenersLength, 1);
    model.setSuccess([1]);
    await tester.pump();
    expect(tester.widget<SizedBox>(find.byType(SizedBox)).width, 1);
    await tester.pumpWidget(const SizedBox());
    expect(model.listenersLength, 0);
  });
}
