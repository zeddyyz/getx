import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

class Store extends GetxService {
  Store(this.id);
  final String id;
  int closes = 0;

  @override
  void onClose() {
    closes++;
    super.onClose();
  }
}

class Editor extends GetxController {
  late final input = textController(text: 'Draft');
  late final focus = focusNode(debugLabel: 'Title', skipTraversal: true);
  late final scroll =
      scrollController(initialScrollOffset: 12, keepScrollOffset: false);
}

class Reactive extends RxController {
  final count = 0.obs;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(Get.shutdown);

  testWidgets(
      'a session owns registrations once across rebuilds and closes on key change',
      (tester) async {
    final app = Get.put(Store('app'));
    final sessions = <GetScope>[];
    final stores = <Store>[];
    final editors = <Editor>[];
    Widget page(String id) => DependencyScope(
          key: ValueKey(id),
          register: (scope) {
            sessions.add(scope);
            stores.add(scope.put(Store(id), permanent: true));
            scope.lazyPut(Editor.new, tag: 'editor');
          },
          child: Builder(builder: (context) {
            expect(DependencyScope.of(context), same(sessions.last));
            expect(context.readScope(), same(sessions.last));
            expect(context.readDependency<Store>().id, id);
            editors.add(context.readDependency<Editor>(tag: 'editor'));
            return const SizedBox();
          }),
        );
    await tester.pumpWidget(page('A'));
    await tester.pumpWidget(page('A'));
    expect(sessions, hasLength(1));
    expect(editors.first, same(editors.last));
    await tester.pumpWidget(page('B'));
    expect(stores.map((s) => s.closes), [1, 0]);
    expect(editors.first.isClosed, isTrue);
    expect(sessions.first.isClosed, isTrue);
    await tester.pumpWidget(const SizedBox());
    expect(stores.map((s) => s.closes), [1, 1]);
    expect(editors.last.isClosed, isTrue);
    expect(Get.find<Store>(), same(app));
    expect(app.closes, 0);
  });

  testWidgets(
      'a nested scope stays isolated from its parent and the global registry',
      (tester) async {
    Get.put(Store('app'));
    late GetScope outer, inner;
    await tester.pumpWidget(DependencyScope(
      register: (scope) {
        outer = scope;
        scope.put(Store('outer'));
      },
      child: DependencyScope(register: (scope) {
        inner = scope;
      }, child: Builder(builder: (context) {
        expect(context.readScope(), same(inner));
        expect(identical(inner, outer), isFalse);
        expect(() => context.readDependency<Store>(), throwsA(anything));
        return const SizedBox();
      })),
    ));
    await tester.pumpWidget(const SizedBox());
    expect(outer.isClosed && inner.isClosed, isTrue);
  });

  testWidgets('late setup cannot reveal a signed-out session', (tester) async {
    final gate = Completer<Store>();
    final old = Store('A');
    final shown = <String>[];
    Widget page(String id) => DependencyScope(
          key: ValueKey(id),
          register: (scope) async {
            await scope
                .ensureAsync<Store>(() => id == 'A' ? gate.future : Store(id));
          },
          loading: const SizedBox(key: ValueKey('loading')),
          child: Builder(builder: (context) {
            shown.add(context.readDependency<Store>().id);
            return const SizedBox();
          }),
        );
    await tester.pumpWidget(page('A'));
    expect(find.byKey(const ValueKey('loading')), findsOneWidget);
    expect(shown, isEmpty);
    await tester.pumpWidget(page('B'));
    await tester.pumpAndSettle();
    gate.complete(old);
    await tester.pumpAndSettle();
    expect(shown, ['B']);
    expect(old.closes, 1);
    expect(tester.takeException(), isNull);
  });

  for (final synchronous in [false, true]) {
    testWidgets(
        'setup failure closes partial state and retry starts fresh, sync=$synchronous',
        (tester) async {
      final gate = Completer<void>();
      final stores = <Store>[];
      late VoidCallback retry;
      var mounted = 0;
      await tester.pumpWidget(DependencyScope(
        register: (scope) {
          final store = scope.put(Store('attempt'));
          stores.add(store);
          if (stores.length == 1) {
            store.defer(() => gate.future);
            if (synchronous) throw StateError('failed');
            return Future<void>.error(StateError('failed'));
          }
        },
        errorBuilder: (context, error, again) {
          expect(error, isStateError);
          retry = again;
          return const SizedBox(key: ValueKey('retry'));
        },
        child: Builder(builder: (context) {
          mounted++;
          expect(context.readDependency<Store>(), same(stores.last));
          return const SizedBox();
        }),
      ));
      await tester.pump();
      expect(mounted, 0);
      expect(find.byKey(const ValueKey('retry')), findsNothing);
      gate.complete();
      await tester.pumpAndSettle();
      expect(stores.first.closes, 1);
      expect(find.byKey(const ValueKey('retry')), findsOneWidget);
      retry();
      retry();
      await tester.pump();
      expect(mounted, 1);
      expect(stores.length, 2);
      await tester.pumpWidget(const SizedBox());
      expect(stores.last.closes, 1);
      retry();
      expect(stores.length, 2);
    });
  }

  test('resource helpers create configured resources and dispose on close',
      () async {
    final editor = Get.put(Editor());
    expect(editor.input.text, 'Draft');
    expect(editor.focus.debugLabel, 'Title');
    expect(editor.focus.skipTraversal, isTrue);
    expect(editor.scroll.initialScrollOffset, 12);
    expect(editor.scroll.keepScrollOffset, isFalse);
    final resources = <ChangeNotifier>[
      editor.input,
      editor.focus,
      editor.scroll
    ];
    Get.delete<Editor>();
    await editor.drained;
    for (final resource in resources) {
      expect(() => resource.addListener(() {}), throwsFlutterError);
    }
    expect(() => editor.textController(), throwsStateError);
    expect(() => editor.focusNode(), throwsStateError);
    expect(() => editor.scrollController(), throwsStateError);
  });

  testWidgets('a reactive-only local controller is readable below GetX.create',
      (tester) async {
    final model = Reactive();
    await tester.pumpWidget(GetX.create(() => model,
        builder: (_) => Builder(builder: (context) {
              final local = context.readController<Reactive>();
              expect(local, same(model));
              return Obx(() => SizedBox(width: local.count.value.toDouble()));
            })));
    model.count.value = 5;
    await tester.pumpAndSettle();
    expect(tester.widget<SizedBox>(find.byType(SizedBox)).width, 5);
    await tester.pumpWidget(const SizedBox());
    expect(model.isClosed, isTrue);
  });
}
