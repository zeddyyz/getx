import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:go_router/go_router.dart';
import 'package:simple_state_example/main.dart';

EditorController editor(WidgetTester tester) =>
    tester.element(find.byType(EditorPage)).readController<EditorController>();

void main() {
  late GoRouter router;

  Future<EditorController> mount(WidgetTester tester) async {
    router = createRouter();
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
    return editor(tester);
  }

  testWidgets('pushing preview preserves the covered editor and its draft',
      (tester) async {
    final draft = await mount(tester);
    await tester.enterText(find.byType(TextField), 'Pasta');
    await tester.tap(find.text('Preview and keep this editor'));
    await tester.pumpAndSettle();
    expect(find.text('Preview'), findsOneWidget);
    expect(draft.isClosed, isFalse);

    router.pop();
    await tester.pumpAndSettle();
    expect(editor(tester), same(draft));
    expect(find.text('Pasta'), findsOneWidget);
  });

  testWidgets('stacked editors of the same recipe close independently',
      (tester) async {
    final draft = await mount(tester);
    router.push('/edit/1');
    await tester.pumpAndSettle();
    final first = editor(tester);
    router.push('/edit/1');
    await tester.pumpAndSettle();
    final second = editor(tester);
    expect(second, isNot(same(first)));
    expect(Get.isRegistered<EditorController>(), isFalse);

    router.pop();
    await tester.pumpAndSettle();
    expect(second.isClosed, isTrue);
    expect(first.isClosed, isFalse);
    expect(editor(tester), same(first));

    router.pop();
    await tester.pumpAndSettle();
    expect(first.isClosed, isTrue);
    expect(editor(tester), same(draft));
  });

  testWidgets('go removes the shell and a changed recipe ID resets state',
      (tester) async {
    final draft = await mount(tester);
    router.go('/edit/1');
    await tester.pumpAndSettle();
    expect(draft.isClosed, isTrue);
    final first = editor(tester);
    first.title.text = 'Pasta';

    router.go('/edit/2');
    await tester.pumpAndSettle();
    final second = editor(tester);
    expect(first.isClosed, isTrue);
    expect(second.id, '2');
    expect(second.title.text, isEmpty);
    expect(second.isClosed, isFalse);
  });

  testWidgets('indexed shell switches preserve a visited branch until unmount',
      (tester) async {
    final draft = await mount(tester);
    draft.title.text = 'Soup';
    await tester.tap(find.text('Saved'));
    await tester.pumpAndSettle();
    expect(find.byType(EditorPage), findsNothing);
    expect(draft.isClosed, isFalse);
    await tester.tap(find.text('Draft'));
    await tester.pumpAndSettle();
    expect(editor(tester), same(draft));
    expect(draft.title.text, 'Soup');

    await tester.pumpWidget(const SizedBox());
    expect(draft.isClosed, isTrue);
  });
}
