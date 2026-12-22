import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

class Pager extends GetxController with ScrollMixin {
  final errors = <Object>[];
  @override
  void onScrollError(Object error, StackTrace stack) => errors.add(error);
  int attempts = 0;
  @override
  Future<void> onEndScroll() async {
    attempts++;
    if (attempts == 1) throw StateError('request failed');
  }

  @override
  Future<void> onTopScroll() async {}
}

class Motion extends GetxController with GetSingleTickerProviderStateMixin {
  late final Ticker ticker;
  @override
  void onInit() {
    super.onInit();
    ticker = createTicker((_) {});
  }

  @override
  void onClose() {
    ticker.dispose();
    super.onClose();
  }
}

class OwnedMotion extends GetxController with GetTickerProviderStateMixin {
  @override
  void onInit() {
    super.onInit();
    own(AnimationController(vsync: this, duration: const Duration(seconds: 1)),
        (c) => c.dispose()).repeat();
  }
}

class AppObserver extends FullLifeCycleController with FullLifeCycleMixin {
  int pauses = 0;
  @override
  void onPaused() {
    pauses++;
  }
}

class Model extends GetxController {}

class Cached extends GetWidget<Model> {
  const Cached(this.title, {super.key});
  final String title;
  @override
  Widget build(BuildContext context) =>
      Text(title, textDirection: TextDirection.ltr);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(Get.resetInstance);

  testWidgets('failed pagination can be retried', (tester) async {
    final pager = Get.put(Pager());
    await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: ListView(
            controller: pager.scroll,
            children: const [SizedBox(height: 3000)])));
    final scroll = pager.scroll;
    scroll.jumpTo(scroll.position.maxScrollExtent);
    await tester.pump();
    expect(pager.errors.single, isA<StateError>());
    scroll.jumpTo(10);
    scroll.jumpTo(scroll.position.maxScrollExtent);
    await tester.pump();
    expect(pager.attempts, 2);
    await tester.pumpWidget(const SizedBox());
    Get.delete<Pager>();
  });

  testWidgets('a controller ticker follows TickerMode', (tester) async {
    final motion = Motion();
    await tester.pumpWidget(TickerMode(
        enabled: false,
        child: GetBuilder<Motion>(
            init: motion, builder: (c) => const SizedBox())));
    expect(motion.ticker.muted, isTrue);
    await tester.pumpWidget(TickerMode(
        enabled: true,
        child: GetBuilder<Motion>(builder: (c) => const SizedBox())));
    expect(motion.ticker.muted, isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('full lifecycle observer stops receiving events on delete',
      (tester) async {
    final observer = Get.put(AppObserver());
    final binding = tester.binding;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    expect(observer.pauses, 1);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    Get.delete<AppObserver>();
    binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    expect(observer.pauses, 1);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  });

  testWidgets(
      'GetWidget uses the updated widget configuration after parent update',
      (tester) async {
    Get.put(Model());
    await tester.pumpWidget(const Cached('first'));
    await tester.pumpWidget(const Cached('second'));
    expect(find.text('first'), findsNothing);
    expect(find.text('second'), findsOneWidget);
  });

  testWidgets('Bind.put registers on mount and closes on unmount',
      (tester) async {
    final instance = Model();
    final entry = Bind.put(instance);
    expect(Get.isRegistered<Model>(), isFalse);
    await tester.pumpWidget(Binds(binds: [entry], child: const SizedBox()));
    expect(Get.find<Model>(), same(instance));
    await tester.pumpWidget(const SizedBox());
    expect(instance.isClosed, isTrue);
    expect(Get.isRegistered<Model>(), isFalse);
  });

  testWidgets('owned animations stop before the ticker leak check',
      (tester) async {
    await tester.pumpWidget(
        GetBuilder.create(OwnedMotion.new, builder: (_) => const SizedBox()));
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  });

  testWidgets('ValueBuilder can borrow a notifier', (tester) async {
    final counter = ValueNotifier(0);
    await tester.pumpWidget(ValueBuilder(
      initialValue: counter,
      autoDispose: false,
      builder: (_, update) => const SizedBox(),
    ));
    await tester.pumpWidget(const SizedBox());
    counter.value++;
    expect(counter.value, 1);
    counter.dispose();
  });

  testWidgets('Bind.builder honors its local initializer', (tester) async {
    final instance = Model();
    await tester.pumpWidget(Bind<Model>.builder(
        global: false,
        init: () => instance,
        child: Builder(builder: (context) {
          expect(context.get<Model>(), same(instance));
          return const SizedBox();
        })));
    expect(Get.isRegistered<Model>(), isFalse);
    await tester.pumpWidget(const SizedBox());
    expect(instance.isClosed, isTrue);
  });
}
