import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:go_router/go_router.dart';

import 'lifecycle_lab.dart';
import 'portion_page.dart';

void main() => runApp(MaterialApp.router(routerConfig: createRouter()));

GoRouter createRouter() => GoRouter(routes: [
      GoRoute(
        path: '/edit/:id',
        builder: (context, state) {
          final id = state.pathParameters['id']!;
          return ControllerScope<EditorController>.create(
            key: ValueKey(id),
            create: () => EditorController(id),
            child: const EditorPage(),
          );
        },
      ),
      GoRoute(path: '/portions', builder: (_, __) => const PortionPage()),
      GoRoute(path: '/lab', builder: (_, __) => const LifecycleLab()),
      GoRoute(
        path: '/preview',
        builder: (context, state) => Scaffold(
          appBar: AppBar(title: const Text('Preview')),
          body:
              const Center(child: Text('Go back to return to the same draft.')),
        ),
      ),
      StatefulShellRoute.indexedStack(
        builder: (context, state, shell) => Scaffold(
          body: shell,
          bottomNavigationBar: NavigationBar(
            selectedIndex: shell.currentIndex,
            onDestinationSelected: (index) => shell.goBranch(index),
            destinations: const [
              NavigationDestination(icon: Icon(Icons.edit), label: 'Draft'),
              NavigationDestination(icon: Icon(Icons.bookmark), label: 'Saved'),
            ],
          ),
        ),
        branches: [
          StatefulShellBranch(routes: [
            GoRoute(
              path: '/',
              builder: (context, state) =>
                  ControllerScope<EditorController>.create(
                create: () => EditorController('draft'),
                child: const EditorPage(),
              ),
            ),
          ]),
          StatefulShellBranch(routes: [
            GoRoute(
              path: '/saved',
              builder: (context, state) => const Center(
                child: Text('Switch back to Draft to see your changes.'),
              ),
            ),
          ]),
        ],
      ),
    ]);

class EditorController extends GetxController {
  EditorController(this.id);

  final String id;
  late final title = textController();
  late final focus = focusNode(debugLabel: 'Recipe title');
  late final scroll = scrollController();

  @override
  void onInit() {
    super.onInit();
    debugPrint('Opened editor $id');
  }

  @override
  void onClose() {
    debugPrint('Closed editor $id');
    super.onClose();
  }
}

class EditorPage extends StatelessWidget {
  const EditorPage({super.key});

  @override
  Widget build(BuildContext context) {
    final editor = context.readController<EditorController>();
    return Scaffold(
      appBar: AppBar(title: Text('Editor · ${editor.id}')),
      body: ListView(
        controller: editor.scroll,
        padding: const EdgeInsets.all(24),
        children: [
          TextField(
              controller: editor.title,
              focusNode: editor.focus,
              decoration: const InputDecoration(labelText: 'Recipe title')),
          const SizedBox(height: 24),
          FilledButton(
            onPressed: () => context.push('/preview'),
            child: const Text('Preview and keep this editor'),
          ),
          TextButton(
            onPressed: () => context.push('/edit/1'),
            child: const Text('Push an independent editor'),
          ),
          TextButton(
            onPressed: () =>
                context.go(editor.id == '1' ? '/edit/2' : '/edit/1'),
            child: const Text('Replace with another recipe'),
          ),
          TextButton(
            onPressed: () => context.push('/lab'),
            child: const Text('Try account switching'),
          ),
          TextButton(
            onPressed: () => context.push('/portions'),
            child: const Text('Try multiple controllers'),
          ),
          if (editor.id != 'draft')
            TextButton(
              onPressed: () => context.go('/'),
              child: const Text('Go to Draft'),
            ),
        ],
      ),
    );
  }
}
