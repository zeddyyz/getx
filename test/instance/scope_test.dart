import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

class Account extends GetxController {}

class AccountX extends Account {}

class BadClose extends GetxController {
  @override
  void onClose() => throw StateError('failed to close');
}

class Storage extends GetxService {
  Storage(this.init);
  final Future<void> Function() init;
  @override
  Future<void> onInit() async {
    super.onInit();
    await init();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(Get.shutdown);

  test('typed tags do not collide and lazy putOrFind starts once', () {
    Get.lazyPut(Account.new, tag: 'X');
    final c = Get.putOrFind(Account.new, tag: 'X');
    expect(c.initialized, isTrue);
    expect(Get.find<Account>(tag: 'X'), same(c));
    expect(Get.isRegistered<AccountX>(), isFalse);
    Get.put(AccountX());
    expect(Get.find<AccountX>(), isNot(same(c)));
  });

  test('sessions are isolated and await reverse cleanup on sign-out', () async {
    final app = Get.put(Account());
    final a = Get.scope(), b = Get.scope();
    final first = a.put(Account(), permanent: true);
    final second = a.put(Account(), tag: 'other');
    final third = b.put(Account());
    final order = <int>[];
    first.defer(() async {
      await Future<void>.delayed(Duration.zero);
      order.add(1);
    });
    second.defer(() => order.add(2));
    await Future.wait([a.dispose(), a.dispose()]);
    expect(order, [2, 1]);
    expect(Get.find<Account>(), same(app));
    expect(b.find<Account>(), same(third));
    expect(() => a.put(Account()), throwsStateError);
    await b.dispose();
    expect(third.isClosed, isTrue);
  });

  test('async resolution shares one startup and rejects partial reads',
      () async {
    final gate = Completer<void>();
    int calls = 0;
    final pending = Get.ensureAsync(() {
      calls++;
      return Storage(() => gate.future);
    });
    final sameFuture = Get.ensureAsync(() {
      calls++;
      return Storage(() => gate.future);
    });
    final lookup = Get.findAsync<Storage>();
    final duplicate = Get.putAsync(Storage(() => gate.future));
    expect(sameFuture, same(pending));
    expect(lookup, same(pending));
    expect(calls, 1);
    expect(Get.findOrNull<Storage>(), isNull);
    expect(() => Get.find<Storage>(), throwsStateError);
    expect(Get.getInstanceInfo<Storage>().isStarting, isTrue);
    gate.complete();
    final values = await Future.wait([pending, lookup, duplicate]);
    expect(values.every((v) => identical(v, Get.find<Storage>())), isTrue);
    expect(Get.isReady<Storage>(), isTrue);
  });

  test('failed startup closes the object, removes the entry and permits retry',
      () async {
    final failed = Storage(() async => throw StateError('failed'));
    await expectLater(Get.putAsync(failed), throwsStateError);
    expect(failed.isClosed, isTrue);
    expect(Get.isRegistered<Storage>(), isFalse);
    final service = await Get.ensureAsync(() async => Storage(() async {}));
    expect(service.initialized, isTrue);
  });

  test('a late factory cannot overwrite its replacement', () async {
    final gate = Completer<Account>();
    final old = Account();
    final result = expectLater(
        Get.ensureAsync<Account>(() => gate.future), throwsStateError);
    Get.delete<Account>();
    final replacement = Get.put(Account());
    gate.complete(old);
    await result;
    expect(old.isClosed, isTrue);
    expect(Get.find<Account>(), same(replacement));
  });

  test('dispose during startup invalidates late work', () async {
    final scope = Get.scope();
    final gate = Completer<void>();
    final service = Storage(() => gate.future);
    final result = expectLater(scope.putAsync(service), throwsStateError);
    final done = scope.dispose();
    gate.complete();
    await Future.wait([result, done]);
    expect(service.isClosed, isTrue);
    expect(scope.isRegistered<Storage>(), isFalse);
  });

  test('late registration can be awaited or timed out', () async {
    final future = Get.findAsync<Account>(timeout: const Duration(seconds: 1));
    Get.lazyPut(Account.new);
    expect(await future, same(Get.find<Account>()));
    await expectLater(Get.findAsync<AccountX>(timeout: Duration.zero),
        throwsA(isA<TimeoutException>()));
  });

  test('circular initialization fails instead of hanging', () async {
    await expectLater(Get.ensureAsync<Account>(() => Get.findAsync<Account>()),
        throwsStateError);
    expect(Get.isRegistered<Account>(), isFalse);
  });

  test('reload only recreates factories and replacement evicts fenix', () {
    final supplied = Get.put(Account());
    Get.reload<Account>();
    expect(Get.find<Account>(), same(supplied));
    expect(supplied.isClosed, isFalse);
    Get.lazyPut(Account.new, tag: 'lazy', fenix: true);
    final old = Get.find<Account>(tag: 'lazy');
    Get.reloadAll();
    expect(old.isClosed, isTrue);
    final replacement = Account();
    Get.replace<Account>(replacement, tag: 'lazy');
    expect(Get.find<Account>(tag: 'lazy'), same(replacement));
    Get.resetInstance();
    expect(supplied.isClosed, isTrue);
    expect(replacement.isClosed, isTrue);
  });

  test('async readers join initialization started by a synchronous put',
      () async {
    final gate = Completer<void>();
    var attempts = 0;
    final service = Get.put(Storage(() {
      attempts++;
      return gate.future;
    }));
    expect(Get.find<Storage>(), same(service));
    expect(Get.isReady<Storage>(), isFalse);
    final ready = Get.findAsync<Storage>();
    final other = service.onStartAsync();
    expect(attempts, 1);
    gate.complete();
    expect(await ready, same(service));
    await other;
    expect(Get.isReady<Storage>(), isTrue);
    expect(attempts, 1);
  });

  test('registry reset finishes other cleanup if one owner throws', () async {
    final account = Get.put(Account());
    final broken = Get.put(BadClose());
    var cleaned = false;
    broken.defer(() => cleaned = true);
    expect(Get.resetInstance, throwsStateError);
    await broken.drained;
    expect(account.isClosed, isTrue);
    expect(cleaned, isTrue);
  });

  test('scope shutdown awaits cleanup even if onClose fails', () async {
    final scope = Get.scope();
    final broken = scope.put(BadClose());
    final gate = Completer<void>();
    var cleaned = false;
    broken.defer(() async {
      await gate.future;
      cleaned = true;
    });
    final done = expectLater(scope.dispose(), throwsStateError);
    expect(cleaned, isFalse);
    gate.complete();
    await done;
    expect(cleaned, isTrue);
  });

  test('closing a scope cancels outstanding registration waits', () async {
    final scope = Get.scope();
    final result = expectLater(
      scope.findAsync<Account>(timeout: const Duration(minutes: 1)),
      throwsStateError,
    );
    await scope.dispose();
    await result;
  });

  test('independently started services cannot wait on each other', () async {
    final gate = Completer<void>();
    final a = Get.ensureAsync<Account>(() async {
      await gate.future;
      await Get.findAsync<AccountX>();
      return Account();
    });
    final b = Get.ensureAsync<AccountX>(() async {
      await gate.future;
      await Get.findAsync<Account>();
      return AccountX();
    });
    gate.complete();
    await Future.wait([
      expectLater(a, throwsStateError),
      expectLater(b, throwsStateError),
    ]).timeout(const Duration(seconds: 2));
    expect(Get.isRegistered<Account>(), isFalse);
    expect(Get.isRegistered<AccountX>(), isFalse);
  });
}
