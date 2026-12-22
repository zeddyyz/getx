import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

class Probe extends GetxController {
  final count = 0.obs;
  int ready = 0;
  int closes = 0;

  @override
  void onReady() => ready++;

  @override
  void onClose() {
    closes++;
    super.onClose();
  }
}

class SlowService extends GetxService {
  final startup = Completer<void>();
  int ready = 0;

  @override
  Future<void> onInit() async {
    super.onInit();
    await startup.future;
  }

  @override
  void onReady() => ready++;
}

void main() {
  tearDown(Get.resetInstance);

  for (final reactive in [false, true]) {
    for (final autoRemove in [false, true]) {
      testWidgets(
          '${reactive ? "GetX" : "GetBuilder"} local ownership with autoRemove=$autoRemove',
          (tester) async {
        final global = Get.put(Probe());
        final local = Probe();
        Widget builder(Probe c) => SizedBox(width: c.count.value.toDouble());
        await tester.pumpWidget(reactive
            ? GetX<Probe>(
                global: false,
                init: local,
                autoRemove: autoRemove,
                builder: builder)
            : GetBuilder<Probe>(
                global: false,
                init: local,
                autoRemove: autoRemove,
                builder: builder));
        expect(local.initialized, isTrue);
        await tester.pumpWidget(const SizedBox());
        expect(local.closes, autoRemove ? 1 : 0);
        expect(Get.find<Probe>(), same(global));
        expect(global.isClosed, isFalse);
        if (!autoRemove) local.onDelete();
        Get.delete<Probe>();
      });
    }
  }

  testWidgets('Bind.create is local and closes its own instance',
      (tester) async {
    final local = Probe();
    await tester.pumpWidget(Binds(
      binds: [Bind.create<Probe>((_) => local)],
      child: Builder(builder: (context) {
        expect(context.get<Probe>(), same(local));
        return const SizedBox();
      }),
    ));
    expect(Get.isRegistered<Probe>(), isFalse);
    await tester.pumpWidget(const SizedBox());
    expect(local.closes, 1);
  });

  testWidgets('a controller removed before the frame skips onReady',
      (tester) async {
    final c = Get.put(Probe());
    Get.delete<Probe>();
    await tester.pumpWidget(const SizedBox());
    expect(c.ready, 0);
  });

  testWidgets('service onReady waits for async startup and a frame',
      (tester) async {
    final s = SlowService();
    final pending = Get.putAsync(s);
    await tester.pumpWidget(const SizedBox());
    expect(s.ready, 0);
    s.startup.complete();
    await tester.pump();
    await pending;
    await tester.pump();
    expect(s.ready, 1);
    Get.delete<SlowService>(force: true);
  });

  testWidgets('a deleted service skips onReady when startup completes late',
      (tester) async {
    final s = SlowService();
    final pending = expectLater(Get.putAsync(s), throwsStateError);
    Get.delete<SlowService>(force: true);
    s.startup.complete();
    await tester.pump();
    await pending;
    await tester.pumpWidget(const SizedBox());
    expect(s.isClosed, isTrue);
    expect(s.ready, 0);
  });

  testWidgets('disposing workers cancels scheduled callbacks', (tester) async {
    final count = 0.obs;
    final calls = <int>[];
    final delayed = debounce(count, calls.add);
    final throttled = interval(count, calls.add);
    count.value++;
    await tester.pump();
    delayed.dispose();
    throttled.dispose();
    await tester.pump(const Duration(seconds: 2));
    expect(calls, isEmpty);
  });
}
