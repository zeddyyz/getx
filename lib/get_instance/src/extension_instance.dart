import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../get_core/get_core.dart';
import 'lifecycle.dart';

typedef InstanceBuilderCallback<S> = S Function();
typedef InstanceCreateBuilderCallback<S> = S Function(BuildContext context);
typedef _Key = (Type, String?);

class InstanceInfo {
  final bool? isPermanent;
  final bool? isSingleton;
  bool get isCreate => isSingleton == false;
  final bool isRegistered;
  final bool isPrepared;
  final bool? isInit;
  final bool isStarting;

  /// Stable during one registration, including while a lazy value starts.
  /// Compare by identity to detect replacement under the same type and tag.
  final Object? registrationId;
  const InstanceInfo({
    required this.isPermanent,
    required this.isSingleton,
    required this.isRegistered,
    required this.isPrepared,
    required this.isInit,
    this.isStarting = false,
    this.registrationId,
  });

  @override
  String toString() =>
      'InstanceInfo(isPermanent: $isPermanent, isSingleton: $isSingleton, '
      'isRegistered: $isRegistered, isPrepared: $isPrepared, '
      'isInit: $isInit, isStarting: $isStarting)';
}

/// An independent ownership boundary, e.g. one signed-in account.
/// Use the returned scope for lookups. The global registry is unaffected.
class GetScope extends GetInterface {
  GetScope._();
  Future<void>? _closing;
  bool get isClosed => _closing != null;

  /// Stop accepting registrations and close owned objects in reverse order.
  Future<void> dispose() {
    if (_closing != null) return _closing!;
    final done = Completer<void>();
    _closing = done.future;
    done.complete(shutdown());
    return done.future;
  }
}

class _Entry {
  _Entry(
      {this.factory,
      this.permanent = false,
      this.fenix = false,
      this.singleton = true});

  final Object? Function()? factory;
  final bool permanent;
  final bool fenix;
  final bool singleton;
  Object? value;
  bool ready = false;
  late final id = Object();
  bool syncAccess = false;
  bool hasAsyncReader = false;
  bool building = false;
  bool dirty = false;
  Future<Object?>? pending;
  _Startup? startup;

  _Entry fresh() =>
      _Entry(factory: factory, permanent: permanent, fenix: fenix);
}

// A zone records which startup is requesting a dependency. Following active
// waits also detects cycles between services started by independent callers.
// Detach completed entries because streams may retain their creation zone.
class _Startup {
  _Startup(this.entry);
  _Entry? entry;
  final waiting = <_Startup>{};

  bool dependsOn(_Entry target, Set<_Startup> visited) {
    if (!visited.add(this)) return false;
    return identical(entry, target) ||
        waiting.any((child) => child.dependsOn(target, visited));
  }

  void finish() {
    entry = null;
    waiting.clear();
  }
}

class _Registry {
  final entries = <_Key, _Entry>{};
  final waiters = <_Key, Set<Completer<void>>>{};
  bool closing = false;

  void register(_Key key, _Entry entry) {
    entries[key] = entry;
    for (final waiter in waiters.remove(key) ?? const <Completer<void>>{}) {
      waiter.complete();
    }
  }

  void cancelWaits() {
    for (final group in waiters.values) {
      for (final waiter in group) {
        waiter.completeError(StateError('Registry closed during lookup'));
      }
    }
    waiters.clear();
  }
}

final _registries = Expando<_Registry>();
final _pathKey = Object();

class _RemovedDuringStartup extends StateError {
  _RemovedDuringStartup(_Key key) : super('$key removed during startup');
}

void _close(Object? value) {
  if (value is GetLifeCycleMixin) value.onDelete();
}

extension ResetInstance on GetInterface {
  /// Start cleanup synchronously. Use [Inst.shutdown] to await disposal.
  bool resetInstance({bool clearRouteBindings = true}) {
    final registry = _registries[this];
    if (registry == null) return true;
    final entries = registry.entries.values.toList().reversed;
    registry.entries.clear();
    registry.cancelWaits();
    Object? failure;
    StackTrace? trace;
    for (final entry in entries) {
      try {
        _close(entry.value);
      } catch (e, stack) {
        failure ??= e;
        trace ??= stack;
      }
    }
    if (failure != null) Error.throwWithStackTrace(failure, trace!);
    return true;
  }
}

extension Inst on GetInterface {
  _Registry get _registry => _registries[this] ??= _Registry();
  Map<_Key, _Entry> get _entries => _registry.entries;

  GetScope scope() => GetScope._()..smartManagement = smartManagement;
  T call<T>() => find<T>();

  void _checkOpen() {
    final owner = this;
    if (_registry.closing || (owner is GetScope && owner.isClosed)) {
      throw StateError('Cannot register dependencies in a closed scope.');
    }
  }

  // Raw string keys are a legacy internal API. Reject ambiguous keys rather
  // than accidentally disposing a different registration.
  _Key _key<S>(String? tag, String? legacy) {
    if (legacy == null) return (S, tag);
    final matches =
        _entries.keys.where((k) => k.$1.toString() + (k.$2 ?? '') == legacy);
    if (matches.length > 1) throw StateError('Ambiguous registry key $legacy');
    return matches.firstOrNull ?? (Never, legacy);
  }

  _Entry _register(_Key key, _Entry Function() create) {
    _checkOpen();
    final old = _entries[key];
    if (old != null && !old.dirty) return old;
    final entry = create();
    _registry.register(key, entry);
    _close(old?.value);
    return entry;
  }

  S put<S>(S dependency, {String? tag, bool permanent = false}) {
    _register((S, tag), () => _Entry(permanent: permanent)..value = dependency);
    return find<S>(tag: tag);
  }

  S putOrFind<S>(InstanceBuilderCallback<S> dep, {String? tag}) {
    if (!isRegistered<S>(tag: tag)) lazyPut<S>(dep, tag: tag, fenix: false);
    return find<S>(tag: tag);
  }

  /// Register an existing object and await its onInit, sharing pending work.
  Future<S> putAsync<S>(S dependency, {String? tag, bool permanent = false}) =>
      ensureAsync<S>(() => dependency, tag: tag, permanent: permanent);

  /// Invoke the factory only if no registration exists. Failed attempts
  /// close the partial object and free the key for retry.
  Future<S> ensureAsync<S>(FutureOr<S> Function() create,
      {String? tag, bool permanent = false}) {
    try {
      final key = (S, tag);
      final entry = _register(key, () => _Entry(permanent: permanent));
      return _resolveAsync<S>(key, entry, create);
    } catch (error, stack) {
      return Future.error(error, stack);
    }
  }

  void lazyPut<S>(InstanceBuilderCallback<S> builder,
      {String? tag, bool? fenix, bool permanent = false}) {
    _register(
        (S, tag),
        () => _Entry(
            factory: builder,
            permanent: permanent,
            fenix: fenix ?? smartManagement == SmartManagement.keepFactory));
  }

  /// Each lookup creates an independent instance. The caller owns it.
  void spawn<S>(InstanceBuilderCallback<S> builder,
      {String? tag, bool permanent = true}) {
    _register((S, tag),
        () => _Entry(factory: builder, singleton: false, permanent: permanent));
  }

  InstanceInfo getInstanceInfo<S>({String? tag}) {
    final entry = _entries[(S, tag)];
    return InstanceInfo(
        registrationId: entry?.id,
        isPermanent: entry?.permanent,
        isSingleton: entry?.singleton,
        isRegistered: entry != null,
        isPrepared: isPrepared<S>(tag: tag),
        isInit: entry?.ready,
        isStarting: entry?.pending != null || entry?.building == true);
  }

  void markAsDirty<S>({String? tag, String? key}) {
    final entry = _entries[_key<S>(tag, key)];
    if (entry != null && !entry.permanent) entry.dirty = true;
  }

  bool isRegistered<S>({String? tag}) => _entries.containsKey((S, tag));

  bool isPrepared<S>({String? tag}) {
    final entry = _entries[(S, tag)];
    return entry != null &&
        !entry.ready &&
        entry.pending == null &&
        !entry.building;
  }

  bool isReady<S>({String? tag}) => _entries[(S, tag)]?.ready ?? false;

  /// Capture registration identity so an outgoing widget cannot delete a
  /// replacement installed with the same tag during a transition.
  VoidCallback removalFor<S>({String? tag}) {
    final key = (S, tag);
    final original = _entries[key];
    return () {
      if (original != null && identical(_entries[key], original)) {
        _delete(key, force: false);
      }
    };
  }

  S find<S>({String? tag}) {
    final key = (S, tag);
    final entry = _entries[key];
    if (entry == null) {
      throw '"$S" not found. Register it with Get.put or Get.lazyPut.';
    }
    if (entry.ready || entry.syncAccess) return entry.value as S;
    if (entry.pending != null) {
      throw StateError('$key is starting. Await findAsync<$S>().');
    }
    if (entry.building) {
      throw StateError('Circular dependency while resolving $key');
    }
    entry.building = true;
    Object? instance;
    try {
      instance = entry.factory == null ? entry.value : entry.factory!();
      if (entry.singleton) entry.value = instance;
      if (instance is GetLifeCycleMixin) {
        if (instance.isClosed) throw StateError('$key was already closed');
        instance.onStart();
      }
      if (_entries[key] != entry) {
        throw _RemovedDuringStartup(key);
      }
      if (entry.singleton &&
          instance is GetLifeCycleMixin &&
          instance.isInitializing) {
        // Preserve immediate access for legacy synchronous put/find callers.
        // Async readers still join the original onInit and see its failure.
        entry.building = false;
        entry.syncAccess = true;
        // This extra listener owns only the implicit startup. Explicit async
        // readers still receive failures, including removal during startup.
        final startup = _resolveAsync<S>(key, entry, null);
        unawaited(startup.then<void>((_) {},
            onError: (Object error, StackTrace stack) {
          if (error is _RemovedDuringStartup || entry.hasAsyncReader) return;
          FlutterError.reportError(FlutterErrorDetails(
            exception: error,
            stack: stack,
            library: 'get',
            context: ErrorDescription('while initializing $key'),
          ));
        }));
      } else {
        entry.ready = entry.singleton;
      }
      return instance as S;
    } catch (_) {
      if (entry.singleton && _entries[key] == entry) _entries.remove(key);
      _close(instance);
      rethrow;
    } finally {
      entry.building = false;
    }
  }

  S? findOrNull<S>({String? tag}) {
    final entry = _entries[(S, tag)];
    if (entry == null || (entry.pending != null && !entry.syncAccess)) {
      return null;
    }
    return find<S>(tag: tag);
  }

  /// Resolve a registration without exposing a partially initialized object.
  /// Provide a timeout to also wait for a later registration without polling.
  Future<S> findAsync<S>({String? tag, Duration? timeout}) {
    final key = (S, tag);
    final entry = _entries[key];
    if (entry == null) {
      if (timeout == null) {
        return Future.error(StateError('$key not registered'));
      }
      return _waitFor<S>(key, timeout);
    }
    final future = _resolveAsync<S>(key, entry, null);
    return timeout == null ? future : future.timeout(timeout);
  }

  Future<S> _waitFor<S>(_Key key, Duration timeout) async {
    _checkOpen();
    final wait = Completer<void>();
    final group = _registry.waiters.putIfAbsent(key, () => {});
    group.add(wait);
    try {
      return await wait.future
          .then((_) => findAsync<S>(tag: key.$2))
          .timeout(timeout);
    } finally {
      group.remove(wait);
      if (group.isEmpty && identical(_registry.waiters[key], group)) {
        _registry.waiters.remove(key);
      }
    }
  }

  Future<S> _resolveAsync<S>(
      _Key key, _Entry entry, FutureOr<S> Function()? create) {
    if (entry.ready) return Future.value(entry.value as S);
    final caller = Zone.current[_pathKey] as _Startup?;
    final active = caller?.entry;
    final startup = entry.startup ?? _Startup(entry);
    if (entry.building || (active != null && startup.dependsOn(active, {}))) {
      return Future.error(
          StateError('Circular dependency while resolving $key'));
    }
    if (active != null) caller!.waiting.add(startup);
    final pending = entry.pending;
    if (pending != null) {
      entry.hasAsyncReader = true;
      return pending as Future<S>;
    }
    final result = Completer<S>();
    if (entry.singleton) {
      entry.pending = result.future;
      entry.startup = startup;
    }
    runZoned(() async {
      Object? instance;
      try {
        // A synchronous lazy lookup has already invoked the factory.
        final raw = entry.syncAccess
            ? entry.value
            : entry.factory != null
                ? entry.factory!()
                : create!();
        instance = raw is Future ? await raw : raw;
        if (_entries[key] != entry) {
          throw _RemovedDuringStartup(key);
        }
        if (entry.singleton) entry.value = instance;
        if (instance is GetLifeCycleMixin) {
          if (instance.isClosed) throw StateError('$key was already closed');
          await instance.onStartAsync();
        }
        if (_entries[key] != entry ||
            (instance is GetLifeCycleMixin && instance.isClosed)) {
          throw _RemovedDuringStartup(key);
        }
        entry.ready = entry.singleton;
        result.complete(instance as S);
      } catch (e, stack) {
        if (entry.singleton && _entries[key] == entry) _entries.remove(key);
        try {
          _close(instance);
          if (instance is GetLifeCycleMixin) await instance.drained;
        } catch (cleanupError, trace) {
          FlutterError.reportError(
              FlutterErrorDetails(exception: cleanupError, stack: trace));
        } finally {
          result.completeError(e, stack);
        }
      } finally {
        startup.finish();
        entry.startup = null;
        entry.pending = null;
      }
    }, zoneValues: {_pathKey: startup});
    return result.future;
  }

  void replace<P>(P child, {String? tag}) {
    final old = _entries.remove((P, tag));
    if (!identical(old?.value, child)) _close(old?.value);
    put<P>(child, tag: tag, permanent: old?.permanent ?? false);
  }

  void lazyReplace<P>(InstanceBuilderCallback<P> builder,
      {String? tag, bool? fenix}) {
    final old = _entries.remove((P, tag));
    _close(old?.value);
    lazyPut<P>(builder, tag: tag, fenix: fenix ?? old?.permanent ?? false);
  }

  bool _delete(_Key key, {required bool force, bool reload = false}) {
    final entry = _entries[key];
    if (entry == null ||
        (!force && (entry.permanent || entry.value is GetxServiceMixin))) {
      return false;
    }
    // A supplied instance cannot be recreated. Never reinsert a closed one.
    if (reload && (entry.factory == null || !entry.singleton)) return false;
    if (reload || entry.fenix) {
      _entries[key] = entry.fresh();
    } else {
      _entries.remove(key);
    }
    _close(entry.value);
    return true;
  }

  bool delete<S>({String? tag, String? key, bool force = false}) =>
      _delete(_key<S>(tag, key), force: force);

  void deleteAll({bool force = false}) {
    for (final key in _entries.keys.toList().reversed) {
      _delete(key, force: force);
    }
  }

  void reload<S>({String? tag, String? key, bool force = false}) =>
      _delete(_key<S>(tag, key), force: force, reload: true);

  void reloadAll({bool force = false}) {
    for (final key in _entries.keys.toList().reversed) {
      _delete(key, force: force, reload: true);
    }
  }

  /// Remove all entries, including services and permanent values. Shutdown
  /// waits for cleanup and invalidates in-flight startup before it can publish.
  Future<void> shutdown() async {
    final registry = _registry;
    if (registry.closing) throw StateError('Shutdown already in progress');
    registry.closing = true;
    final entries = _entries.values.toList().reversed;
    _entries.clear();
    registry.cancelWaits();
    try {
      final work = <Future<void>>[];
      for (final entry in entries) {
        work.add(() async {
          final instance = entry.value;
          try {
            _close(instance);
          } finally {
            if (instance is GetLifeCycleMixin) await instance.drained;
            if (entry.pending != null) {
              try {
                await entry.pending;
              } catch (_) {
                // The original caller receives the startup failure.
              }
            }
          }
        }());
      }
      await Future.wait(work);
    } finally {
      registry.closing = false;
    }
  }
}
