import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get/get.dart';

/// The account controls live outside the signed-in subtree.
class LifecycleLab extends StatefulWidget {
  const LifecycleLab({super.key});

  @override
  State<LifecycleLab> createState() => _LabState();
}

class _LabState extends State<LifecycleLab> {
  String? account = 'A';

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Account lifetime')),
        body: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            Wrap(spacing: 12, children: [
              for (final id in ['A', 'B'])
                FilledButton(
                  onPressed: () => setState(() => account = id),
                  child: Text('Account $id'),
                ),
              TextButton(
                onPressed: () => setState(() => account = null),
                child: const Text('Sign out'),
              ),
            ]),
            const SizedBox(height: 24),
            if (account == null)
              const Text('Signed out')
            else
              _signedIn(account!),
          ],
        ),
      );
}

Widget _signedIn(String id) => DependencyScope(
      key: ValueKey(id),
      register: (scope) async {
        await scope.ensureAsync(() => DraftStore(id));
      },
      loading: const LinearProgressIndicator(),
      errorBuilder: (context, error, retry) => TextButton(
        onPressed: retry,
        child: const Text('Retry opening the store'),
      ),
      child: const _Session(),
    );

class DraftStore extends GetxService {
  DraftStore(this.account);
  final String account;

  @override
  Future<void> onInit() async {
    super.onInit();
    defer(() => debugPrint('Closed store $account'));
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }

  Future<String> read(int request, Duration latency) async {
    await Future<void>.delayed(latency);
    return 'Account $account · revision $request';
  }
}

class DraftFeed extends StateController<String> {
  DraftFeed(this.store);
  final DraftStore store;
  int _revision = 0;

  Future<void> fetch({bool slow = false}) => load(
      () => store.read(++_revision, Duration(milliseconds: slow ? 1500 : 100)));

  @override
  void onInit() {
    super.onInit();
    unawaited(fetch());
  }
}

class _Session extends StatelessWidget {
  const _Session();

  @override
  Widget build(BuildContext context) {
    final store = context.readDependency<DraftStore>();
    return GetBuilder<DraftFeed>.create(
      () => DraftFeed(store),
      // Keep the controls stable. Only the selector tracks feed changes.
      id: 'controls',
      builder: (_) => const _FeedControls(),
    );
  }
}

class _FeedControls extends StatelessWidget {
  const _FeedControls();

  @override
  Widget build(BuildContext context) {
    final feed = context.readController<DraftFeed>();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        GetSelector<DraftFeed, String>(
          select: (c) =>
              c.status.isError ? 'Read failed' : c.stateOrNull ?? 'Loading…',
          builder: (title) =>
              Text(title, style: Theme.of(context).textTheme.titleLarge),
        ),
        Obx(() => feed.isRefreshing
            ? const LinearProgressIndicator()
            : const SizedBox(height: 4)),
        const SizedBox(height: 16),
        const Text('Start a slow read, then tap Fast read. '
            'Only the latest result should appear.'),
        Wrap(children: [
          TextButton(
              onPressed: () => feed.fetch(slow: true),
              child: const Text('Slow read')),
          TextButton(
              onPressed: () => feed.fetch(), child: const Text('Fast read')),
        ]),
      ],
    );
  }
}
