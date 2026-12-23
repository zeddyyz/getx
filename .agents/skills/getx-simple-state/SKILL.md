---
name: getx-simple-state
description: Use when implementing, reviewing, debugging, or migrating Flutter state management and dependency injection with the zeddyyz/getx simple-state fork. Covers GoRouter screen lifetimes, controllers, services, sessions, GetBuilder, GetX, Obx, GetSelector, GetMultiController, ref.select, tagged dependencies, async loading, rebuilds, and disposal.
---

# GetX simple state

Choose **who owns the state**, **what should trigger a rebuild**, and **which widget should rebuild**. Solve those questions independently. Preserve a working local pattern when it fits the task.

## Check the project first

1. Inspect `pubspec.yaml`, overrides, and `pubspec.lock`. For a Git dependency, check the resolved revision. Use `.dart_tool/package_config.json` to locate the installed source if needed. Inside the fork, inspect the current checkout and public exports.
2. This guide targets `zeddyyz/getx` on `simple-state-lifecycle` at `5.1.0-dev.6`. Stable `simple-state` at `5.0.3` lacks the preview features. `GetMultiController` arrived in dev.5 and `ref.select` in dev.6. Verify availability before using them. Keep the app's existing pin unless the task includes upgrading it.
3. Trace where the current instance is registered, read, updated, and closed. Search by type **and tag**. Check the closest feature and its tests before introducing new abstractions.
4. Import `package:get/get.dart` in apps. Keep GoRouter in charge of navigation. This fork has no GetX routing or HTTP layer. Keep the app's existing router and repositories. The `ref` methods below belong to this fork and require no Riverpod dependency.

## Choose one owner

| Required lifetime | Use | End of lifetime |
| --- | --- | --- |
| One local scalar or toggle | Flutter state, `ValueBuilder` or `ObxValue` | Unmount. Set `ValueBuilder(autoDispose: false)` for a borrowed notifier or stream controller. |
| One widget | `GetBuilder<T>.create(T.new, builder: ...)` for manual updates or `GetX<T>.create(T.new, builder: ...)` for reactive fields | Fresh controllers close on unmount or key change. |
| A screen or shared subtree | `ControllerScope<T>.create(create: T.new, child: ...)` with a fresh `GetxController` | Unmount the owner. Use `.value(value: existing, ...)` to lend an initialized, open controller. |
| A signed-in subtree | `DependencyScope(key: ValueKey(userId), register: ..., child: ...)` | Removing the subtree or changing the account key closes its registry, including services. |
| A session that outlives navigation | Store `final session = Get.scope()` on the coordinator | `await session.dispose()` before opening the next session if resources are exclusive. |
| App-wide state or services | `Get.lazyPut`, `Get.put` or `Get.ensureAsync` at app startup | The registrar handles deletion. `await Get.shutdown()` closes the entire registry, including protected services. |

- Prefer factories over `init: Controller()` in frequently rebuilt parents. Dart evaluates the constructor on every build. Keep initialization and network work out of `build`.
- A consumer borrowing a singleton, even the first consumer of a lazy registration, should leave deletion to its owner. Avoid registering a widget-owned object globally or calling `onClose` manually.
- Choose `GetxService` for long-lived infrastructure such as storage. Ordinary `delete` protects services and permanent entries. Close their owning session or use targeted forced deletion at the owning boundary. Never force-delete a shared service from a page.
- For existing `Bind` or `Binds` code, account for registration at mount. Keep one registration path per dependency.
- Use `GetView` for registered singletons. `Get.spawn` produces a new object per lookup. A direct caller owns it. `GetWidget` caches a spawn per element. When reusing a widget object, capture `controller` during build or use the element's `context.readController<T>()` in callbacks.

### GoRouter and lookup boundaries

Place a page owner inside the route builder. Use a stable key such as `ValueKey(recipeId)` when changing the ID must reset the editor. A pushed page can cover an editor without unmounting it. Popping a page closes its owner after removal. Indexed shell tabs stay mounted while hidden. Handle visibility separately from disposal.

| Source | Lookup |
| --- | --- |
| Local controller below a scope or local builder | `context.readController<T>()` for actions. `context.watchController<T>()` for ungrouped `update()` notifications. Use a descendant context. |
| Nearest session | `context.readDependency<T>(tag: ...)` or `context.readScope()`. Pass that scope to multi-controller lookups. |
| App registry | `Get.find<T>(tag: ...)`. A local or session registration stays in its own scope. |

A dialog or separately pushed route may sit outside the owner. Pass the object explicitly or lend it with `ControllerScope.value`. Move the owner above the shared navigator if both routes need it to stay alive.

## Choose the smallest useful rebuild

| Task | Preferred pattern |
| --- | --- |
| Render plain fields after a command | `GetxController` with `GetBuilder` and `update()`. Pair `id: 'total'` with `update(['total'])` for a targeted group. |
| Render observable values | Read `.value` or the Rx collection inside a small `Obx`. Use `RxController` for reactive-only logic. |
| Combine manual and reactive updates on one controller | Keep `MixinBuilder` if both signals affect the same output. Otherwise scope `Obx` to the reactive child. |
| Render one derived value | `GetSelector<T, R>` with an immutable projection. Pass `controller:` explicitly for a session instance. |
| Combine several controllers in one result | One `GetMultiController` with typed `ref.select` or `ref.watch` calls. Give each lookup its own tag as needed. |
| Update two independent regions | Give each region its own `GetSelector`, `Obx`, `GetBuilder` or multi-controller builder. |
| Perform an action without a UI subscription | Use `ref.read<T>()` in a mounted callback. Reading an Rx field directly during build still tracks it. |

A **key** identifies the Flutter owner. A **tag** distinguishes instances of the same type. An **ID** filters manual updates on one controller. Only `GetxController` supports update IDs. IDs do not filter Rx notifications.

### Use selections deliberately

- Call `ref.watch<T>()` in the builder when any matching controller update matters. Use `ref.select<T, R>((c) => ...)` when only the projected result matters. The selector runs on matching `update()` calls and changes to Rx values read inside it. A changed result reruns the entire builder. Other watches, direct Rx reads and parent rebuilds can still trigger it.
- Select cheap, pure, immutable values such as `items.length`, `isLoading.value` or `(c.name, c.avatar)`. Equality defaults to `==`. Supply `equals:` for a domain comparison. A list mutated in place loses the previous snapshot.
- Avoid a broad watch of the same controller alongside a selection unless both subscriptions are intentional. Use `read` for callbacks. Keep widget refs and contexts out of long-lived controllers.
- Untagged lookups prefer the nearest local controller and then the global registry. A tag selects a global registration unless the builder already has a matching local factory instance. Use `scope: context.readScope()` for session data. Use `create: Cart.new` for an instance private to this builder and tag. Choose either `scope` or `create`. A conditional local factory or spawn closes when a successful build stops using it.

### Example for two carts in one account

Use this pattern when both counts contribute to the same label. The account owns both carts. A title-only update leaves the counts unchanged and skips the label rebuild.

```dart
import 'package:flutter/material.dart';
import 'package:get/get.dart';

class Cart extends GetxController {
  int count = 0;
  String title = '';

  void add() {
    count++;
    update();
  }

  void rename(String value) {
    title = value;
    update();
  }
}

Widget cartSummary(String userId) => DependencyScope(
  key: ValueKey(userId),
  register: (scope) {
    scope.put(Cart(), tag: 'home');
    scope.put(Cart(), tag: 'work');
  },
  child: GetMultiController(
    builder: (context, ref) {
      final session = context.readScope();
      final home = ref.select<Cart, int>(
        (c) => c.count,
        scope: session,
        tag: 'home',
      );
      final work = ref.select<Cart, int>(
        (c) => c.count,
        scope: session,
        tag: 'work',
      );
      return TextButton(
        onPressed: () => ref.read<Cart>(scope: session, tag: 'home').add(),
        child: Text('Items ${home + work}'),
      );
    },
  ),
);
```

## Start, load and close safely

- **Async startup.** Use `await Get.ensureAsync(Storage.new)` for a factory or `await Get.putAsync(instance)` for an existing object. Return `Future<void>` from async `onInit` and call `super.onInit()`. Await required dependencies inside `DependencyScope.register`. Provide `loading` and `errorBuilder` with retry when users need feedback.
- **Readiness.** `isRegistered` includes pending dependencies. Use `isReady` or `await findAsync<T>()` on the owning registry. A timeout also allows waiting for future registration. Avoid polling. Use `ServiceSlot` for a single service outside a registry and await its `close()`.
- **Async reads.** Choose `StateController<T>` or `GetxController with StateMixin<T>`. Call `load(() => repository.fetch())` for latest-request-wins reads. Render with `controller.obx` or check `status` and `stateOrNull`. Use `isRefreshing` for refresh UI and `lastError` and `errorStack` for diagnosis. Handle ordered writes and transport cancellation separately.
- **Resources.** Keep `late final` fields initialized by `textController()`, `focusNode()` or `scrollController()`. Use `own` for other owned resources, `defer` for custom cleanup, `listenTo` for streams, `track` for workers and `rx.bindStream(stream, owner: this)` for bindings. Avoid disposing these a second time.
- **Lifecycle.** Widget factories start controllers synchronously. If the first build needs initialized data, await setup in the owning registry before mounting the child. Use `onReady` for work requiring a frame. Call `super.onClose()` in overrides. Cleanup starts in reverse registration order. Await `drained` after deletion when completion matters. Flutter cannot await widget disposal.
- **Mixins.** Use `ScrollMixin` for edge loading with `onScrollError` and optional `prefetchDistance`. Use `FullLifeCycleController with FullLifeCycleMixin` for app lifecycle events or `SuperController<T>` when you also need async state. Prefer view-owned animations. If a controller needs vsync, use `GetSingleTickerProviderStateMixin` or `GetTickerProviderStateMixin` and dispose owned animations before ticker teardown.

## Verify the behavior you changed

Run the smallest relevant tests, format changed Dart files and run `dart analyze`. In a consuming app, use that app's test commands. In the fork, run `flutter test` at the root and run `flutter test` inside `example/` for router changes. Preserve its Dart and Flutter requirements and keep router dependencies in the example.

- **Rebuilds** — Pump separate frames for unrelated and selected changes. Count builder calls. Check tag and ID switches, conditional reads and listener removal. See `test/state_manager/get_multi_select_test.dart`.
- **Ownership** — Rebuild with the same key, replace it, then unmount. Assert one initialization and one close per owned instance and that borrowed objects remain open. See `test/state_manager/lifecycle_regressions_test.dart`.
- **Sessions and navigation** — Exercise A → B → sign-out, startup failure and retry, late completion, push/pop and indexed tabs. See `test/state_manager/dependency_scope_test.dart` and `example/test/route_lifetime_test.dart`.
- **Registry tests** — Initialize the Flutter test binding when starting controllers and use `tearDown(Get.shutdown)` for isolated global registry tests. See `test/instance/scope_test.dart`.

Report the chosen owner, the exact event or value that triggers a rebuild, the cleanup boundary, and what was verified.
