import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

class Cart extends GetxController {
  int quantity = 0;
  String? title;
  final price = 0.obs;
  final discount = 0.obs;
  final sale = false.obs;
}

class Preferences extends RxController {
  final scale = 0.obs;
}

class Data extends StateController<int> {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(Get.shutdown);

  testWidgets('100 unrelated updates rebuild watch but skip select',
      (tester) async {
    final cart = Get.put(Cart());
    int watched = 0;
    final quantities = <int>[];
    await tester.pumpWidget(Column(children: [
      GetMultiController(builder: (_, ref) {
        watched++;
        ref.watch<Cart>();
        return const SizedBox();
      }),
      GetMultiController(builder: (_, ref) {
        quantities.add(ref.select<Cart, int>((c) => c.quantity));
        return const SizedBox();
      }),
    ]));
    for (var i = 0; i < 100; i++) {
      cart.title = 'Item $i';
      cart.update();
      // Separate frames rule out coalescing as the reason for skipped builds.
      await tester.pump();
    }
    expect(watched, 101);
    expect(quantities, [0]);
    cart.quantity++;
    cart.update();
    await tester.pump();
    expect(quantities, [0, 1]);
    expect(watched, 102);
  });

  testWidgets('multiple tagged selections share one builder and respect IDs',
      (tester) async {
    final a = Get.put(Cart(), tag: 'a');
    final b = Get.put(Cart(), tag: 'b');
    final seen = <(int, int)>[];
    await tester.pumpWidget(GetMultiController(builder: (_, ref) {
      final first =
          ref.select<Cart, int>((c) => c.quantity, tag: 'a', id: 'total');
      final second = ref.select<Cart, int>((c) => c.quantity, tag: 'b');
      seen.add((first, second));
      return const SizedBox();
    }));
    a.quantity++;
    a.update();
    a.update(['other']);
    b.update();
    await tester.pump();
    expect(seen, [(0, 0)]);
    a.update(['total']);
    await tester.pump();
    b.quantity++;
    b.update();
    await tester.pump();
    expect(seen, [(0, 0), (1, 0), (1, 1)]);
    await tester.pumpWidget(const SizedBox());
    expect(a.containsId('total'), isFalse);
    expect(b.listenersLength, 0);
    expect(a.isClosed || b.isClosed, isFalse);
  });

  testWidgets('multiple selectors on one controller share the update listener',
      (tester) async {
    final cart = Get.put(Cart());
    final seen = <(bool, String?)>[];
    await tester.pumpWidget(GetMultiController(builder: (_, ref) {
      final hasItems = ref.select((Cart c) => c.quantity > 0);
      final title = ref.select<Cart, String?>((c) => c.title);
      seen.add((hasItems, title));
      return const SizedBox();
    }));
    expect(cart.listenersLength, 1);
    cart.quantity++;
    cart.update();
    await tester.pump();
    cart.quantity++;
    cart.update();
    await tester.pump();
    cart.title = 'a';
    cart.update();
    await tester.pump();
    cart.title = null;
    cart.quantity = 0;
    cart.update();
    await tester.pump();
    expect(seen, [(false, null), (true, null), (true, 'a'), (false, null)]);
    expect(cart.listenersLength, 1);
  });

  testWidgets(
      'Rx selection switches dependencies even when its result is equal',
      (tester) async {
    final cart = Get.put(Cart());
    final seen = <int>[];
    await tester.pumpWidget(GetMultiController(builder: (_, ref) {
      seen.add(ref.select<Cart, int>(
          (c) => (c.sale.value ? c.discount.value : c.price.value) ~/ 10));
      return const SizedBox();
    }));
    expect([cart.price.listenersLength, cart.discount.listenersLength], [1, 0]);
    cart.price.value = 5;
    await tester.pump();
    cart.sale.value = true;
    await tester.pump();
    expect([cart.price.listenersLength, cart.discount.listenersLength], [0, 1]);
    cart.price.value = 50;
    await tester.pump();
    expect(seen, [0]);
    cart.discount.value = 21;
    await tester.pump();
    expect(seen, [0, 2]);
    expect(cart.discount.listenersLength, 1);
    await tester.pumpWidget(const SizedBox());
    expect([cart.discount.listenersLength, cart.sale.listenersLength], [0, 0]);
  });

  testWidgets('custom equality works on a reactive-only controller',
      (tester) async {
    final preferences = Get.put(Preferences());
    final seen = <int>[];
    await tester.pumpWidget(GetMultiController(builder: (_, ref) {
      seen.add(ref.select<Preferences, int>((p) => p.scale.value,
          equals: (a, b) => (a - b).abs() < 3));
      return const SizedBox();
    }));
    for (final n in [1, 2, 3, 5, 6]) {
      preferences.scale.value = n;
      await tester.pump();
    }
    expect(seen, [0, 3, 6]);
    await tester.pumpWidget(const SizedBox());
    expect(preferences.scale.listenersLength, 0);
  });

  testWidgets(
      'StateMixin selections filter updates and have no duplicate subscription',
      (tester) async {
    final d = Get.put(Data());
    final seen = <bool>[];
    await tester.pumpWidget(GetMultiController(builder: (_, ref) {
      seen.add(
          ref.select<Data, bool>((c) => c.stateOrNull != null, id: 'data'));
      return const SizedBox();
    }));
    expect(d.listenersLength, 0);
    d.setSuccess(5);
    await tester.pump();
    expect(seen, [false]);
    d.update(['data']);
    await tester.pump();
    d.setSuccess(6);
    d.update(['data']);
    await tester.pump();
    expect(seen, [false, true]);
  });

  testWidgets(
      'select cannot silence a full watch or an independent reactive read',
      (tester) async {
    final c = Get.put(Cart());
    int builds = 0;
    await tester.pumpWidget(GetMultiController(builder: (_, ref) {
      ref.select<Cart, bool>((c) => c.price.value > 10);
      ref.watch<Cart>();
      ref.read<Cart>().price.value;
      builds++;
      return const SizedBox();
    }));
    expect(c.listenersLength, 1);
    c.update();
    await tester.pump();
    c.price.value = 1;
    await tester.pump();
    expect(builds, 3);
    await tester.pumpWidget(const SizedBox());
    expect([c.listenersLength, c.price.listenersLength], [0, 0]);
  });

  testWidgets('tag, group and callback changes replace earlier selections',
      (tester) async {
    final a = Get.put(Cart(), tag: 'a');
    final b = Get.put(Cart(), tag: 'b');
    final seen = <int>[];
    Widget page(String tag, int factor) =>
        GetMultiController(builder: (_, ref) {
          seen.add(ref.select<Cart, int>((c) => c.price.value * factor,
              tag: tag, id: factor));
          return const SizedBox();
        });
    await tester.pumpWidget(page('a', 1));
    await tester.pumpWidget(page('b', 1));
    await tester.pumpWidget(page('b', 0));
    expect(a.containsId(1), isFalse);
    expect(a.price.listenersLength, 0);
    expect(b.containsId(1), isFalse);
    a.price.value = 5;
    b.price.value = 4;
    await tester.pump();
    expect(seen, [0, 0, 0]);
    await tester.pumpWidget(page('b', 2));
    b.price.value = 5;
    await tester.pump();
    expect(seen, [0, 0, 0, 8, 10]);
    expect(b.price.listenersLength, 1);
  });

  testWidgets('select and read share factories, sessions and owned spawns',
      (tester) async {
    final session = Get.scope();
    final scoped = session.put(Cart(), tag: 'a');
    final local = Cart();
    final spawned = Cart();
    var creations = 0;
    int spawns = 0;
    Get.spawn<Cart>(() {
      spawns++;
      return spawned;
    }, tag: 'b');
    late GetMultiControllerRef handle;
    final seen = <int>[];
    Widget page(bool show) => GetMultiController(builder: (_, ref) {
          handle = ref;
          if (show) {
            final a = ref.select<Cart, int>((c) => c.quantity,
                tag: 'a', scope: session);
            final b = ref.select<Cart, int>((c) => c.price.value, tag: 'b');
            final c =
                ref.select<Cart, int>((c) => c.quantity, tag: 'a', create: () {
              creations++;
              return local;
            });
            seen.add(a + b + c);
          }
          return const SizedBox();
        });
    await tester.pumpWidget(page(true));
    expect(handle.read<Cart>(tag: 'a'), same(local));
    expect(handle.read<Cart>(tag: 'a', scope: session), same(scoped));
    scoped.quantity++;
    scoped.update();
    await tester.pump();
    spawned.price.value = 2;
    await tester.pump();
    local.quantity++;
    local.update();
    await tester.pump();
    expect(seen, [0, 1, 3, 4]);
    expect([creations, spawns], [1, 1]);
    expect(() => handle.select<Cart, int>((c) => c.quantity), throwsStateError);
    await tester.pumpWidget(page(false));
    expect([local.isClosed, spawned.isClosed, scoped.isClosed],
        [true, true, false]);
    expect([scoped.listenersLength, spawned.price.listenersLength], [0, 0]);
    await session.dispose();
  });

  testWidgets(
      'failed build retains the last committed filters and drops new ones',
      (tester) async {
    final c = Get.put(Cart());
    Widget page(bool fail) => GetMultiController(builder: (_, ref) {
          ref.select<Cart, int>((c) => fail ? c.discount.value : c.price.value);
          if (fail) throw StateError('builder failed');
          return const SizedBox();
        });
    await tester.pumpWidget(page(false));
    await tester.pumpWidget(page(true));
    expect(tester.takeException(), isA<StateError>());
    expect([
      c.listenersLength,
      c.price.listenersLength,
      c.discount.listenersLength
    ], [
      1,
      1,
      0
    ]);
    await tester.pumpWidget(page(false));
    await tester.pumpWidget(const SizedBox());
    expect([
      c.listenersLength,
      c.price.listenersLength,
      c.discount.listenersLength
    ], [
      0,
      0,
      0
    ]);
  });
}
