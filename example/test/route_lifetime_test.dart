import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:go_router/go_router.dart';
import 'package:simple_state_example/lifecycle_lab.dart';
import 'package:simple_state_example/main.dart';
import 'package:simple_state_example/portion_page.dart';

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

  testWidgets('popping a signed-in page closes the session but keeps the draft',
      (tester) async {
    final draft = await mount(tester);
    router.push('/lab');
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 200));
    final context = tester.element(find.byType(GetSelector<DraftFeed, String>));
    final feed = context.readController<DraftFeed>();
    final session = context.readScope();
    expect(session.find<DraftStore>(), same(feed.store));
    await tester.tap(find.text('Account A'));
    await tester.pumpAndSettle();
    expect(context.readScope(), same(session));
    await tester.tap(find.text('Slow read'));
    await tester.pump();
    router.pop();
    await tester.pumpAndSettle();
    expect(session.isClosed, isTrue);
    expect(feed.isClosed, isTrue);
    expect(feed.store.isClosed, isTrue);
    await tester.pump(const Duration(seconds: 2));
    expect(feed.stateOrNull, 'Account A · revision 1');
    expect(editor(tester), same(draft));
    expect(draft.isClosed, isFalse);
  });

  testWidgets('switching accounts isolates reads and signs out cleanly',
      (tester) async {
    final draft = await mount(tester);
    await tester.tap(find.text('Try account switching'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 200));
    DraftFeed feed() => tester
        .element(find.byType(GetSelector<DraftFeed, String>))
        .readController<DraftFeed>();
    final a = feed();
    expect(find.text('Account A · revision 1'), findsOneWidget);
    expect(Get.isRegistered<DraftStore>(), isFalse);
    await tester.tap(find.text('Slow read'));
    await tester.pump();
    await tester.tap(find.text('Fast read'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Account A · revision 3'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('Account A · revision 3'), findsOneWidget);

    await tester.tap(find.text('Slow read'));
    await tester.tap(find.text('Account B'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 2));
    expect(a.isClosed, isTrue);
    expect(a.store.isClosed, isTrue);
    expect(find.text('Account B · revision 1'), findsOneWidget);
    final b = feed();
    await tester.tap(find.text('Sign out'));
    await tester.pumpAndSettle();
    expect(find.text('Signed out'), findsOneWidget);
    expect(b.isClosed, isTrue);
    expect(b.store.isClosed, isTrue);

    await tester.tap(find.text('Account A'));
    await tester.pump();
    await tester.tap(find.text('Sign out'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Signed out'), findsOneWidget);
    router.pop();
    await tester.pumpAndSettle();
    expect(editor(tester), same(draft));
  });

  testWidgets(
      'multi-controller pages own independent tagged portions and units',
      (tester) async {
    final draft = await mount(tester);
    await tester.tap(find.text('Try multiple controllers'));
    await tester.pumpAndSettle();
    final ref =
        tester.state(find.byType(GetMultiController)) as GetMultiControllerRef;
    final lunch = ref.read<ServingsController>(tag: 'lunch');
    final dinner = ref.read<ServingsController>(tag: 'dinner');
    final units = ref.read<UnitsController>();
    expect(Get.isRegistered<ServingsController>(tag: 'lunch'), isFalse);
    expect(find.text('Dry pasta: 150 g'), findsOneWidget);

    // Neither selected count changed, so the builder should reuse its UI.
    final total = tester.widget<Text>(find.text('Dry pasta: 150 g'));
    lunch.update();
    dinner.update();
    await tester.pump();
    expect(tester.widget<Text>(find.text('Dry pasta: 150 g')), same(total));

    await tester.tap(find.byTooltip('Add a Lunch serving'));
    await tester.pumpAndSettle();
    expect(find.text('Lunch · 2'), findsOneWidget);
    expect(find.text('Dinner · 1'), findsOneWidget);
    expect(find.text('Dry pasta: 225 g'), findsOneWidget);
    await tester.tap(find.byTooltip('Remove a Dinner serving'));
    await tester.pumpAndSettle();
    expect(find.text('Dinner · 0'), findsOneWidget);
    await tester.tap(find.text('Show ounces'));
    await tester.pumpAndSettle();
    expect(find.text('Dry pasta: 5.3 oz'), findsOneWidget);
    expect([lunch.count, dinner.count, units.ounces.value], [2, 0, true]);

    router.push('/portions');
    await tester.pumpAndSettle();
    expect(find.text('Dry pasta: 150 g'), findsOneWidget);
    expect(lunch.isClosed, isFalse);
    router.pop();
    await tester.pumpAndSettle();
    expect(find.text('Dry pasta: 5.3 oz'), findsOneWidget);
    router.pop();
    await tester.pumpAndSettle();
    expect(
        [lunch.isClosed, dinner.isClosed, units.isClosed], [true, true, true]);
    expect(editor(tester), same(draft));
  });
}
