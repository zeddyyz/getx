# GetX -- State Management & Dependency Injection

A high-performance, lightweight state management and dependency injection solution for Flutter. This package provides reactive and simple state managers, a powerful DI system, and controller lifecycle management -- without any dependency on navigation, HTTP, or other unrelated concerns.

> **Migration note:** This version removes navigation (`GetMaterialApp`, `Get.to`, named routes), HTTP (`GetConnect`), animations, internationalization, `GetPlatform`, `GetResponsiveView`, context extensions, and general utilities. Use your own router. A widget can own a local controller through `ControllerScope.create`. For global registrations use `Get.delete()` at the ownership boundary. The `permanent` flag protects a registration from ordinary deletion.

## Testing the lifecycle branch (5.1.0-dev.6)

Use the `simple-state-lifecycle` Git ref and run `flutter pub get`. If this branch is already in your lockfile, run `flutter pub upgrade get` to fetch the latest commit. See the [GoRouter example](example/lib/main.dart) and [navigation tests](example/test/route_lifetime_test.dart). GoRouter is only a dependency of the example.

```yaml
dependencies:
  get:
    git:
      url: https://github.com/zeddyyz/getx.git
      ref: simple-state-lifecycle
```

To combine multiple tagged controllers in one builder, see [GetMultiController](#getmulticontroller).

Wrap the page inside the route builder. Flutter mounts the owner, starts one fresh controller and calls its `onDelete()` when the owner is disposed. This in turn calls `onClose()` once. Rebuilding with the same key preserves the controller.

```dart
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
)
```

Inside `EditorPage`, use `context.readController<EditorController>()` for a one-time lookup, or `context.watchController<EditorController>()` to rebuild on ungrouped `update()` calls. Use `Obx` for reactive fields. Use a context below the scope. Existing `Get.find()` and `GetView` lookups only see global registrations.

| Navigation action | Lifetime |
| --- | --- |
| Push a page or show a dialog | A covered editor stays alive while mounted. |
| Pop the editor | Its owner closes when Flutter unmounts it, typically after the exit animation. An intercepted or canceled pop keeps it alive. |
| Change the recipe ID on the same route | `ValueKey(id)` replaces the owner and starts a fresh editor. Choose a key that represents the controller's identity. |
| Switch branches of `StatefulShellRoute.indexedStack` | Visited branches stay mounted. Pause work on visibility changes separately if needed. |
| Redirect or call `go` | Only removed subtrees close. A shared shell can outlive several pages. |

A separately pushed page or dialog may sit outside the original subtree. To borrow a controller, pass it explicitly or wrap that page in `ControllerScope<EditorController>.value(value: editor, child: ...)`. The borrower never closes it. Put the owner above the shared navigator if it must outlive multiple routes. Never register a scope-owned object globally or delete it manually.

### Pick one owner

| Lifetime | Setup | Cleanup |
| --- | --- | --- |
| One widget | `GetBuilder.create(Controller.new, builder: ...)` or `GetX.create(Controller.new, builder: ...)` | A fresh controller closes on unmount or key change. Descendants can use `context.readController<T>()`. |
| A screen or subtree | `ControllerScope.create` | Unmount the owner. Descendants can borrow it with `.value`. |
| A signed-in subtree | `DependencyScope(key: ValueKey(userId), register: ..., child: ...)` | The scope closes all session registrations on account change or unmount. |
| A session managed outside the UI | `final session = Get.scope()` | `await session.dispose()` also closes permanent values and services. |
| The app | `Get.put`, `Get.lazyPut` or `Get.ensureAsync` | Delete at the owning boundary, or `await Get.shutdown()` at app teardown. |

### Own one session per account

Place the owner above the signed-in area. Keep the same key to preserve the session on rebuild. Change the key on account switch and remove the widget on sign-out. The [GoRouter example](example/lib/lifecycle_lab.dart) demonstrates this lifecycle, including signing out while startup is in progress.

```dart
DependencyScope(
  key: ValueKey(userId),
  register: (scope) async {
    final store = await scope.ensureAsync(() => DraftStore(userId));
    scope.lazyPut(() => DraftFeed(store));
  },
  loading: const LinearProgressIndicator(),
  errorBuilder: (context, error, retry) =>
      TextButton(onPressed: retry, child: const Text('Try again')),
  child: const SignedInArea(),
)
```

Return or await every startup future that the child needs. The child mounts after registration completes. A failed attempt closes partially registered dependencies before offering retry. Each retry starts with an empty registry.

From a descendant, `context.readDependency<DraftFeed>()` reads from the nearest session, including lazy registrations. Use `context.readScope()` to access the registry in an event handler or `DependencyScope.of(context)` to subscribe to registry replacement. A missing registration stays local to that scope. Use `Get.find` explicitly for app-wide dependencies. As with `Get.spawn`, callers own any spawned instances they request from a scope.

### Own a session outside Flutter

Keep the session on a coordinator or a State object outside `build`. Each scope is independent. Use `session.find` or pass the instance to its consumers. Switching accounts does not change what global `Get.find` returns.

```dart
final session = Get.scope();
final store = await session.ensureAsync(() => DraftStore(userId));
final feed = session.put(DraftFeed(store));
// When the signed-in area is finished
await session.dispose();
```

If a store must have exclusive access to a file or database, await the old session's disposal before opening the next one. Flutter cannot await a widget's `dispose`. The [account example](example/lib/lifecycle_lab.dart) uses independent stores and a new keyed subtree for each account.

### Register cleanup alongside setup

Controllers and services include `own`, `defer`, `listenTo` and `track`. Existing `with Cleanup` declarations still work.

```dart
class SearchController extends GetxController {
  late final text = textController();
  late final focus = focusNode(debugLabel: 'Search');
  late final resultsScroll = scrollController();
  final query = ''.obs;

  @override
  void onInit() {
    super.onInit();
    void changed() => query.value = text.text;
    text.addListener(changed);
    defer(() => text.removeListener(changed));
    track(debounce(query, (value) => debugPrint(value)));
  }
}
```

Store each helper result in a `late final` field. Each call creates a new resource and registers its disposal. Use `own` for any other resource, for example `own(TextEditingController.fromValue(initial), (c) => c.dispose())`.

Use `listenTo(stream, handler)` to own a subscription or `rx.bindStream(stream, owner: this)` to bind a field. Without an owner, save the returned subscription and cancel it when finished. Cleanup callbacks start in reverse order. Await `controller.drained` after deletion to wait for asynchronous cleanup. Call `super.onClose()` when overriding the method so other mixins can finish their work.

### What changes for existing code

- `GetBuilder.create` and `GetX.create` now make their controller available below the builder through the same `context.readController<T>()` lookup as `ControllerScope.create`. For `GetxController`, `watchController` subscribes to ungrouped `update()` calls. Use `Obx` to observe reactive values. A factory returning an already started object borrows it. Prefer `ControllerScope.value` for intentional sharing.
- A synchronous lookup of a lazy controller with async `onInit` now shares that exact instance with `findAsync`. Removing it before startup completes still rejects an explicit async lookup. The implicit background wait handles normal removal quietly.
- `GetSelector` owns one instance when it resolves a global `Get.spawn` registration. Changing registrations or unmounting closes that instance. Explicitly passed and locally provided controllers remain borrowed.

- A widget that resolves an existing singleton, including one created lazily, borrows it. The original registrar owns deletion. A widget cannot delete a replacement installed under the same tag. Existing local `global: false` widgets close their instance by default. Use `autoRemove: false` for external ownership.
- `Bind.put`, `Bind.lazyPut` and `Bind.spawn` register when mounted. `Bind.create` stays local. Use a fresh key for a new controller of the same type and tag. `ValueBuilder` disposes the current notifier or stream controller by default. Set `autoDispose: false` when borrowing.
- `Get.reload` and `Get.reloadAll` only recreate singletons backed by factories. Use `replace` to change an instance registered via `put`. `Get.resetInstance()` now starts cleanup for all entries, including protected services. Use `shutdown` to wait for completion.
- `ScrollMixin` allows retries after errors. Override `onScrollError` to show an error and `prefetchDistance` to request more data before reaching an edge. Builder widgets and controller scopes forward Flutter's `TickerMode` to controller ticker mixins.

### Try it with GoRouter

Run these commands from a checkout of this branch.

```sh
flutter pub get
flutter test
cd example
flutter test
flutter run -d chrome
```

Enter a draft, push an editor, and go back. The draft should survive. Open **Try account switching**, tap **Slow read** then **Fast read**, and check that the older response never replaces the latest revision. Switch accounts while a read is pending, then sign out. The debug console shows when each store closes.

Open **Try multiple controllers** to adjust lunch and dinner independently and toggle ounces. The [portion calculator](example/lib/portion_page.dart) uses `ref.select` to combine the serving counts from two tagged controllers with an observable unit preference. Pop the route and reopen it to start fresh.

## Contents

- [Installing](#installing)
- [Quick Start](#quick-start)
- [State Management](#state-management)
  - [GetMultiController](#getmulticontroller)
    - [Filtering rebuilds with ref.select](#filtering-rebuilds-with-refselect)
  - [Reactive State Manager](#reactive-state-manager)
- [Dependency Management](#dependency-management)
- [Reactive Variables (.obs)](#reactive-variables-obs)
- [StateMixin](#statemixin)
- [ObxValue](#obxvalue)
- [Useful Widgets](#useful-widgets)
  - [GetView](#getview)
  - [GetWidget](#getwidget)
  - [GetxService](#getxservice)
- [Testing](#testing)
- [Community](#community)

# Installing

Use the Git dependency above. The package requires Dart 3.4 or later in the 3.x series and Flutter 3.22 or later. Import `package:get/get.dart` in application code.

# Quick Start

```dart
import 'package:flutter/material.dart';
import 'package:get/get.dart';

class Counter extends GetxController {
  final count = 0.obs;
  void increment() => count.value++;
}

void main() => runApp(MaterialApp(
  home: GetX<Counter>.create(
    Counter.new,
    builder: (counter) => Scaffold(
      body: Center(child: Text(counter.count.value.toString())),
      floatingActionButton: FloatingActionButton(
        onPressed: counter.increment,
        child: const Icon(Icons.add),
      ),
    ),
  ),
));
```

# State Management

Use `GetBuilder` for explicit `controller.update()` calls. An `id` limits the subscription to matching `update([id])` calls. Use `MixinBuilder` when the same widget needs both these calls and reactive reads.

## GetMultiController

Use one builder when a single part of your UI needs several controllers. Each `ref.watch<T>()` returns a typed controller and accepts its own tag. You can use the same type more than once, combine different types, and watch conditionally. This follows the [Riverpod Consumer pattern](https://riverpod.dev/docs/concepts2/consumers) using the existing Get registry and Rx subscriptions.

For controllers already registered with `Get.put` or `Get.lazyPut`, match the tags at each lookup.

```dart
GetMultiController(
  builder: (context, ref) {
    final lunch = ref.watch<ServingsController>(tag: 'lunch');
    final dinner = ref.watch<ServingsController>(tag: 'dinner');
    final units = ref.watch<UnitsController>();
    final total = lunch.count + dinner.count;
    final grams = total * 75;
    return TextButton(
      onPressed: () => ref.read<ServingsController>(tag: 'lunch').change(1),
      child: Text(units.ounces.value
          ? '${(grams / 28.3495).toStringAsFixed(1)} oz'
          : '$grams g'),
    );
  },
)
```

- `watch` subscribes to `update()` on a `GetxController`. Use `ref.watch<CartController>(tag: 'cart', id: 'total')` to subscribe to `update(['total'])` for that controller. Repeating the same watch shares one listener.
- The builder also tracks Rx values it reads directly, including fields on `RxController`. An ID filters manual updates only. Read reactive fields inside the builder so they can trigger it.
- Use `ref.read<T>(tag: ...)` in callbacks while the widget is mounted. It adds no `update()` subscription. A reactive field read during build still subscribes to that field.
- An untagged watch checks the nearest local controller before the global registry. A tag selects a global registration. To use a session, pass `scope: context.readScope()` on that lookup. Pass `scope: Get` to request a global explicitly.

To own a controller for just this part of the UI, supply a factory in the builder.

```dart
final lunch = ref.watch<ServingsController>(
  tag: 'lunch',
  create: ServingsController.new,
);
```

A factory creates one local instance per widget, type and tag. Its tag is private to this widget. Keep the same tag to retain the instance across rebuilds. Use `create` or `scope` on a lookup, never both.

After each successful build, unused subscriptions detach. Fresh local controllers and spawned instances close when omitted or when the widget unmounts. Borrowed controllers stay with their owners. If a registry entry is replaced, the next build picks up the replacement.

### Filtering rebuilds with ref.select

Any matching `watch` or direct reactive read can rerun the whole builder. Use `ref.select<T, R>` when the UI only needs a particular value. It takes a function from controller `T` to result `R`, plus the same `tag`, `id`, `scope` and `create` options as `watch`. You can also let Dart infer the types by writing `ref.select((CartController c) => c.itemCount)`.

```dart
GetMultiController(
  builder: (context, ref) {
    final lunch = ref.select<ServingsController, int>(
      (c) => c.count,
      tag: 'lunch',
    );
    final dinner = ref.select<ServingsController, int>(
      (c) => c.count,
      tag: 'dinner',
    );
    final ounces = ref.select<UnitsController, bool>((c) => c.ounces.value);
    final grams = (lunch + dinner) * 75;
    return TextButton(
      onPressed: () => ref.read<ServingsController>(tag: 'lunch').change(1),
      child: Text(ounces ? '${(grams / 28.3495).toStringAsFixed(1)} oz' : '$grams g'),
    );
  },
)
```

Each selector runs on matching `update()` calls and on changes to the Rx values it reads. If its result stays equal, that subscription skips the rebuild. For example, updating a meal's title leaves the serving count unchanged. A different count or unit reruns the entire builder. For independent parts of a page, use separate `GetMultiController` or `GetSelector` widgets.

- Choose a small, immutable result such as a number, a string or a Dart record like `(c.count, c.price.value)`. Dart `==` is the default. Pass `equals: (previous, next) => ...` to customize comparison. Mutating the same list in place does not preserve a previous snapshot.
- Keep selectors pure and inexpensive. Their reactive dependencies are tracked separately from the builder and can change even when the result stays equal. An `id` restricts manual updates only.
- Use `select` in place of a broad `watch` for the same controller. A separate `watch`, an Rx read outside the selector, or a parent rebuild can still rerun the builder. Use `read` for event handlers.

See the [rebuild-count tests](test/state_manager/get_multi_select_test.dart) and [Riverpod's selector guide](https://riverpod.dev/docs/how_to/select) for the filtering pattern.

## Reactive State Manager

`Obx` and `GetX` subscribe to the reactive values read during a successful build. When a condition changes, they release dependencies that the new build no longer reads.

Use `GetSelector` to rebuild a smaller widget only when the selected value changes. The following example displays the number of complete groups of ten.

```dart
GetSelector<Counter, int>(
  controller: counter,
  select: (c) => c.count.value ~/ 10,
  builder: (groups) => Text(groups.toString()),
)
```

Pass a controller explicitly, or omit it to use the closest local controller from `ControllerScope`, a local builder or `GetWidget`, followed by a global lookup. For session registrations, pass `controller: context.readDependency<Counter>()`. A tag requests a tagged global instance. Select immutable values or provide `equals`. A selector can also respond to `update()` and optional group IDs.

## Dependency Management

`Get.put(instance)` registers immediately. `Get.lazyPut(Controller.new)` waits until the first lookup. Use `Get.putOrFind(Controller.new)` to construct only when needed. The registry identifies each dependency by its Dart type and optional tag.

For asynchronous startup use `ensureAsync(factory)` or `putAsync(instance)`. Concurrent callers share one attempt. A failed attempt closes the partial instance and frees the registration for retry.

```dart
final ready = Get.ensureAsync(DbService.new, permanent: true);
final db = await Get.findAsync<DbService>(); // Joins the same startup.
await ready;
```

During asynchronous registration, `Get.find` throws a `StateError` and `findOrNull` returns null until the dependency is ready. `isRegistered` includes pending registrations. Check `isReady` for completion. Synchronous `put` still permits immediate reads for compatibility. Prefer asynchronous registration when consumers require fully initialized services.

`findAsync` fails on a missing registration unless you provide a timeout, such as `Get.findAsync<DbService>(timeout: const Duration(seconds: 5))`. The deadline covers registration and startup. Closing a scope cancels registration waits. Timeouts and closing cannot cancel arbitrary network requests. Add transport-level cancellation or deadlines for long operations.

# Reactive Variables (.obs)

```dart
final count = 0.obs;
final names = <String>[].obs;

count.value++;
names.add('Alex');
Obx(() => Text(names.join(', ')));
```

Mutating a field inside a custom object does not notify observers. Assign a new value or call `refresh()` after changing a field in place.

# StateMixin

Use `StateController<T>` or add `with StateMixin<T>` to a controller. `load` publishes only the most recent read and ignores completions after close. It preserves the previous successful result during refresh by default. Use `keepData: false` to show a fresh loading state, or `useEmpty: false` to accept empty results as successes.

```dart
class Results extends StateController<List<String>> {
  Results(this.search);
  final Future<List<String>> Function(String) search;

  Future<void> find(String query) => load(() => search(query));
}

Widget resultsView(Results results) => results.obx(
  (names) => Text(names.join(', ')),
  onEmpty: const Text('No results'),
  onError: (message) => Text(message ?? 'Search failed'),
);
```

Use `stateOrNull` before the first success. `isRefreshing` distinguishes refresh from initial loading. Errors are published through `status`, `lastError` and `errorStack`. You can also set `GetStatus` directly or call `setSuccess`, `setError`, `setLoading` or `setEmpty`. `futurize` now delegates to `load`. Keep writes that must run in order separate from this read API.

# ObxValue

Similar to `Obx`, but designed for local reactive state. You pass an Rx instance and it
updates automatically:

```dart
ObxValue((data) => Switch(
        value: data.value,
        onChanged: data, // Rx has a _callable_ function! You could use (flag) => data.value = flag,
    ),
    false.obs,
),
```

# Useful Widgets

## GetView

A `const Stateless` Widget that has a getter `controller` for a registered `Controller`, that's all.

```dart
class AwesomeController extends GetxController {
  final String title = 'My Awesome View';
}

// ALWAYS remember to pass the `Type` you used to register your controller!
class AwesomeView extends GetView<AwesomeController> {
  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.all(20),
      child: Text(controller.title), // just call `controller.something`
    );
  }
}
```

## GetWidget

`Get.spawn(Controller.new)` creates a fresh instance for each lookup. The caller owns that instance. `GetWidget<Controller>` caches a spawned controller for one mounted element and closes it on unmount or a tag change. `GetView` performs a new lookup on each getter call and works best with a singleton.

If the same `GetWidget` object is mounted in multiple places, each mount can own a different spawned controller. Capture `final current = controller` in `build`, or read through that element's context in a callback. A direct `controller` getter outside build throws `StateError` if several distinct controllers match.

```dart
class CounterRow extends GetWidget<Counter> {
  const CounterRow({super.key});

  @override
  Widget build(BuildContext context) {
    final current = controller;
    return TextButton(
      onPressed: () => context.readController<Counter>().increment(),
      child: Obx(() => Text(current.count.value.toString())),
    );
  }
}
```

## GetxService

`GetxService` shares the controller lifecycle and is protected from ordinary deletion. Use `Get.delete<DbService>(force: true)`, scope disposal or shutdown when its owner finishes. Return a `Future<void>` from async `onInit` so callers can wait for it. `onReady` runs after successful startup and a frame if the instance remains open.

```dart
class DbService extends GetxService {
  @override
  Future<void> onInit() async {
    super.onInit();
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Get.ensureAsync(DbService.new, permanent: true);
  runApp(const MyApp());
}
```

For one service outside any registry, keep a `ServiceSlot(DbService.new)` on its owner. Await `slot.start()` before reading `slot.value` and `slot.close()` when finished.

# Testing

You can test your controllers like any other class, including their lifecycles:

```dart
class Controller extends GetxController {
  @override
  void onInit() {
    super.onInit();
    name.value = 'name2';
  }

  @override
  void onClose() {
    name.value = '';
    super.onClose();
  }

  final name = 'name1'.obs;

  void changeName() => name.value = 'name3';
}

void main() {
  test('Test the state of the reactive variable "name" across all of its lifecycles', () {
    final controller = Controller();
    expect(controller.name.value, 'name1');

    // If you are using GetX DI, you can test everything,
    // including the state of the application after each lifecycle.
    Get.put(controller); // onInit was called
    expect(controller.name.value, 'name2');

    // Test your functions
    controller.changeName();
    expect(controller.name.value, 'name3');

    // onClose was called
    Get.delete<Controller>();

    expect(controller.name.value, '');
  });
}
```

### Tips

#### Mockito or mocktail
If you need to mock your GetxController/GetxService, you should extend GetxController, and mixin it with Mock, that way:

```dart
class NotificationServiceMock extends GetxService with Mock implements NotificationService {}
```

#### Test isolation

Call `TestWidgetsFlutterBinding.ensureInitialized()` in unit tests that start controllers. Use `tearDown(Get.shutdown)` to await cleanup after each test.

# Community

## Community channels

GetX has a highly active and helpful community. If you have questions, or would like any assistance regarding the use of this framework, please join our community channels, your question will be answered more quickly, and it will be the most suitable place. This repository is exclusive for opening issues, and requesting resources, but feel free to be part of GetX Community.

| **Slack**                                                                                                                   | **Discord**                                                                                                                 | **Telegram**                                                                                                          |
| :-------------------------------------------------------------------------------------------------------------------------- | :-------------------------------------------------------------------------------------------------------------------------- | :-------------------------------------------------------------------------------------------------------------------- |
| [![Get on Slack](https://img.shields.io/badge/slack-join-orange.svg)](https://communityinviter.com/apps/getxworkspace/getx) | [![Discord Shield](https://img.shields.io/discord/722900883784073290.svg?logo=discord)](https://discord.com/invite/9Hpt99N) | [![Telegram](https://img.shields.io/badge/chat-on%20Telegram-blue.svg)](https://t.me/joinchat/PhdbJRmsZNpAqSLJL6bH7g) |

## How to contribute

_Want to contribute to the project? We will be proud to highlight you as one of our collaborators. Here are some points where you can contribute and make Get (and Flutter) even better._

- Adding documentation to the readme.
- Write articles or make videos teaching how to use Get.
- Offering PRs for code/tests.
- Including new functions.

Any contribution is welcome!

## Articles and videos

- [Complete GetX State Management](https://www.youtube.com/watch?v=CNpXbeI_slw) - State management video by Amateur Coder.
- [The Flutter GetX Ecosystem ~ State Management](https://medium.com/flutter-community/the-flutter-getx-ecosystem-state-management-881c7235511d) - State management by [Aachman Garg](https://github.com/imaachman).
- [The Flutter GetX Ecosystem ~ Dependency Injection](https://medium.com/flutter-community/the-flutter-getx-ecosystem-dependency-injection-8e763d0ec6b9) - Dependency Injection by [Aachman Garg](https://github.com/imaachman).
- [Flutter State Management with GetX -- Complete App](https://www.appwithflutter.com/flutter-state-management-with-getx/) - by App With Flutter.
