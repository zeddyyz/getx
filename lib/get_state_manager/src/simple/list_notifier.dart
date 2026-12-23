import 'dart:collection';

import 'package:flutter/foundation.dart';

// This callback remove the listener on addListener function
typedef Disposer = void Function();

// replacing StateSetter, return if the Widget is mounted for extra validation.
// if it brings overhead the extra call,
typedef GetStateUpdate = void Function();

class ListNotifier extends Listenable
    with ListNotifierSingleMixin, ListNotifierGroupMixin {}

/// A Notifier with single listeners
class ListNotifierSingle = ListNotifier with ListNotifierSingleMixin;

/// A notifier with group of listeners identified by id
class ListNotifierGroup = ListNotifier with ListNotifierGroupMixin;

/// This mixin add to Listenable the addListener, removerListener and
/// containsListener implementation
mixin ListNotifierSingleMixin on Listenable {
  List<GetStateUpdate>? _updaters = <GetStateUpdate>[];

  @override
  Disposer addListener(GetStateUpdate listener) {
    assert(_debugAssertNotDisposed());
    _updaters!.add(listener);
    return () => _updaters?.remove(listener);
  }

  bool containsListener(GetStateUpdate listener) {
    return _updaters?.contains(listener) ?? false;
  }

  @override
  void removeListener(VoidCallback listener) {
    assert(_debugAssertNotDisposed());
    _updaters!.remove(listener);
  }

  @protected
  void refresh() {
    assert(_debugAssertNotDisposed());
    _notifyUpdate();
  }

  @protected
  void reportRead() {
    Notifier.instance.read(this);
  }

  @protected
  void reportAdd(VoidCallback disposer) {
    Notifier.instance.add(disposer);
  }

  void _notifyUpdate() {
    final listeners = _updaters;
    if (listeners == null || listeners.isEmpty) return;
    if (listeners.length == 1) {
      listeners.first();
      return;
    }
    // Preserve snapshot semantics if an observer detaches during a callback.
    for (final listener in listeners.toList(growable: false)) {
      listener();
    }
  }

  bool get isDisposed => _updaters == null;

  bool _debugAssertNotDisposed() {
    assert(() {
      if (isDisposed) {
        throw FlutterError('''A $runtimeType was used after being disposed.\n
'Once you have called dispose() on a $runtimeType, it can no longer be used.''');
      }
      return true;
    }());
    return true;
  }

  int get listenersLength {
    assert(_debugAssertNotDisposed());
    return _updaters!.length;
  }

  @mustCallSuper
  void dispose() {
    assert(_debugAssertNotDisposed());
    _updaters = null;
  }
}

mixin ListNotifierGroupMixin on ListNotifierSingleMixin {
  HashMap<Object?, ListNotifierSingleMixin>? _updatersGroupIds =
      HashMap<Object?, ListNotifierSingleMixin>();

  void _notifyGroupUpdate(Object id) {
    if (_updatersGroupIds!.containsKey(id)) {
      _updatersGroupIds![id]!._notifyUpdate();
    }
  }

  @protected
  void notifyGroupChildrens(Object id) {
    assert(_debugAssertGroupNotDisposed());
    Notifier.instance.read(_updatersGroupIds![id]!);
  }

  bool containsId(Object id) {
    return _updatersGroupIds?.containsKey(id) ?? false;
  }

  @protected
  void refreshGroup(Object id) {
    assert(_debugAssertGroupNotDisposed());
    _notifyGroupUpdate(id);
  }

  bool _debugAssertGroupNotDisposed() {
    assert(() {
      if (_updatersGroupIds == null) {
        throw FlutterError('''A $runtimeType was used after being disposed.\n
'Once you have called dispose() on a $runtimeType, it can no longer be used.''');
      }
      return true;
    }());
    return true;
  }

  void removeListenerId(Object id, VoidCallback listener) {
    assert(_debugAssertGroupNotDisposed());
    final group = _updatersGroupIds![id];
    if (group == null) return;
    group.removeListener(listener);
    if (group.listenersLength == 0) _updatersGroupIds!.remove(id);
  }

  @override
  @mustCallSuper
  void dispose() {
    assert(_debugAssertGroupNotDisposed());
    _updatersGroupIds?.forEach((key, value) => value.dispose());
    _updatersGroupIds = null;
    super.dispose();
  }

  Disposer addListenerId(Object? key, GetStateUpdate listener) {
    final group = _updatersGroupIds![key] ??= ListNotifierSingle();
    final detach = group.addListener(listener);
    return () {
      detach();
      if (identical(_updatersGroupIds?[key], group) &&
          group.listenersLength == 0) {
        _updatersGroupIds!.remove(key);
      }
    };
  }

  /// To dispose an [id] from future updates(), this ids are registered
  /// by `GetBuilder()` or similar, so is a way to unlink the state change with
  /// the Widget from the Controller.
  void disposeId(Object id) {
    _updatersGroupIds?[id]?.dispose();
    _updatersGroupIds!.remove(id);
  }
}

class Notifier {
  Notifier._();

  static final instance = Notifier._();
  NotifyData? _observer;
  Set<ListNotifierSingleMixin>? _reads;

  void add(VoidCallback listener) => _observer?.disposers.add(listener);

  void read(ListNotifierSingleMixin source) => _reads?.add(source);

  /// Lazy factories can read reactive values during initialization. Those
  /// reads belong to the controller, not the widget resolving it.
  T untracked<T>(T Function() action) {
    final parent = _observer;
    final parentReads = _reads;
    _observer = null;
    _reads = null;
    try {
      return action();
    } finally {
      _observer = parent;
      _reads = parentReads;
    }
  }

  /// Commit subscriptions only after a successful build. Restoring both
  /// pointers also protects an outer observer when a nested builder throws.
  T append<T>(NotifyData data, T Function() builder,
      {ListNotifierSingleMixin? alreadyListeningTo,
      Iterable<ListNotifierSingleMixin>? alreadyListeningToAll}) {
    final parent = _observer;
    final parentReads = _reads;
    final reads = Set<ListNotifierSingleMixin>.identity();
    _observer = data;
    _reads = reads;
    try {
      final result = builder();
      if (reads.isEmpty &&
          data.disposers.isEmpty &&
          !data._observed &&
          data.throwException) {
        throw const ObxError();
      }
      if (alreadyListeningTo != null) reads.remove(alreadyListeningTo);
      if (alreadyListeningToAll != null) reads.removeAll(alreadyListeningToAll);
      data._sync(reads);
      return result;
    } finally {
      _observer = parent;
      _reads = parentReads;
    }
  }
}

class NotifyData {
  NotifyData(
      {required this.updater,
      required this.disposers,
      this.throwException = true});
  final GetStateUpdate updater;
  final List<VoidCallback> disposers;
  final bool throwException;
  bool _observed = false;
  // Rx equality and hash codes depend on the current value. Track identity.
  final _sources = Map<ListNotifierSingleMixin, Disposer>.identity();

  void _sync(Set<ListNotifierSingleMixin> reads) {
    _observed = true;
    _sources.removeWhere((source, detach) {
      if (reads.contains(source)) return false;
      detach();
      return true;
    });
    for (final source in reads) {
      _sources.putIfAbsent(source, () => source.addListener(updater));
    }
  }

  void dispose() {
    for (final detach in _sources.values) {
      detach();
    }
    _sources.clear();
    for (final dispose in disposers) {
      dispose();
    }
    disposers.clear();
    _observed = false;
  }
}

class ObxError {
  const ObxError();
  @override
  String toString() {
    return """
      [Get] the improper use of a GetX has been detected. 
      You should only use GetX or Obx for the specific widget that will be updated.
      If you are seeing this error, you probably did not insert any observable variables into GetX/Obx 
      or insert them outside the scope that GetX considers suitable for an update 
      (example: GetX => HeavyWidget => variableObservable).
      If you need to update a parent widget and a child widget, wrap each one in an Obx/GetX.
      """;
  }
}
