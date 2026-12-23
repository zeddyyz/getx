import 'package:flutter/widgets.dart';

import '../../../get_instance/src/widget_controller.dart';
import '../../../instance_manager.dart';
import '../rx_flutter/rx_ticket_provider_mixin.dart';
import 'controller_scope.dart';
import 'get_controllers.dart';
import 'list_notifier.dart';

/// Build one widget from any number of typed controllers and reactive values.
///
/// Watches and selections have independent tags and update IDs. Dependencies are
/// reconciled after each successful build. Registered singletons stay with
/// their original owner. Local factories and spawns live for as long as this
/// widget uses them.
///
/// ```dart
/// GetMultiController(builder: (context, ref) {
///   final home = ref.watch<ScoreController>(tag: 'home');
///   final away = ref.watch<ScoreController>(tag: 'away');
///   return Text('${home.score} – ${away.score}');
/// })
/// ```
class GetMultiController extends StatefulWidget {
  const GetMultiController({super.key, required this.builder});

  final Widget Function(BuildContext context, GetMultiControllerRef ref)
      builder;

  @override
  State<GetMultiController> createState() => _MultiControllerState();
}

/// A typed lookup bound to one mounted [GetMultiController].
abstract interface class GetMultiControllerRef {
  /// Watch update() or a specific update([id]) group during the builder.
  /// Reactive fields read by the builder are tracked independently.
  ///
  /// Untagged calls prefer a local controller, then Get. Tagged calls use Get.
  /// Pass [scope] to use an explicit registry instead. A [create] factory
  /// supplies a local controller keyed by type and tag, without registering it.
  T watch<T extends GetLifeCycleMixin>({
    String? tag,
    Object? id,
    GetInterface? scope,
    T Function()? create,
  });

  /// Rebuild for this subscription only when [selector] returns a different
  /// result. The selector runs on matching controller updates and changes to
  /// reactive values read inside it. Return an immutable value such as a
  /// number, string or record. [equals] defaults to Dart's == operator.
  ///
  /// Like [watch], call this during build. Use [read] for event handlers.
  R select<T extends GetLifeCycleMixin, R>(
    R Function(T controller) selector, {
    String? tag,
    Object? id,
    GetInterface? scope,
    T Function()? create,
    bool Function(R previous, R next)? equals,
  });

  /// Look up a controller without subscribing to update(). Use in callbacks
  /// while the widget is mounted. Reading .obs values inside the builder still
  /// establishes reactive dependencies.
  T read<T extends GetLifeCycleMixin>({String? tag, GetInterface? scope});
}

// Local factories use a null registration ID. Each spawn registration has
// a unique identity, including across independent sessions and replacements.
typedef _SlotKey = (Type, String?, Object?);
typedef _Slot = ({GetLifeCycleMixin value, VoidCallback release});

// One manual subscription per controller identity and update ID. Replacing
// the callbacks on commit picks up changed captures without re-subscribing.
class _Channel {
  _Channel(GetxController controller, Object? id) {
    detach = id == null
        ? controller.addListener(_notify)
        : controller.addListenerId(id, _notify);
  }

  late final Disposer detach;
  late Set<VoidCallback> callbacks;

  void _notify() {
    for (final callback in callbacks) {
      callback();
    }
  }
}

class _MultiControllerState extends State<GetMultiController>
    implements GetMultiControllerRef {
  late final _observer =
      NotifyData(updater: _update, disposers: [], throwException: false);
  final _listeners = Map<GetxController, Map<Object?, _Channel>>.identity();
  final _watches =
      Map<GetxController, Map<Object?, Set<VoidCallback>>>.identity();
  List<NotifyData> _selections = [];
  List<NotifyData> _pendingSelections = [];
  Map<_SlotKey, _Slot> _active = {};
  Map<_SlotKey, _Slot>? _building;
  bool _disposed = false;

  void _update() {
    if (!_disposed && mounted) setState(() {});
  }

  @override
  T watch<T extends GetLifeCycleMixin>({
    String? tag,
    Object? id,
    GetInterface? scope,
    T Function()? create,
  }) {
    final controller = _forBuild<T>(tag, id, scope, create);
    _subscribe(controller, id, _update);
    return controller;
  }

  @override
  R select<T extends GetLifeCycleMixin, R>(
    R Function(T controller) selector, {
    String? tag,
    Object? id,
    GetInterface? scope,
    T Function()? create,
    bool Function(R previous, R next)? equals,
  }) {
    final controller = _forBuild<T>(tag, id, scope, create);
    late final R rendered;
    late final NotifyData observer;

    // Isolate these reads from the enclosing builder. Even if the result
    // stays equal, a conditional selector may now depend on different fields.
    R project() => Notifier.instance.append(
          observer,
          () => selector(controller),
          alreadyListeningTo: controller is GetxController ? controller : null,
        );

    void check() {
      if (_disposed) return;
      final next = project();
      if (equals?.call(rendered, next) ?? rendered == next) return;
      _update();
    }

    observer = NotifyData(updater: check, disposers: [], throwException: false);
    _pendingSelections.add(observer);
    rendered = project();
    _subscribe(controller, id, check);
    return rendered;
  }

  T _forBuild<T extends GetLifeCycleMixin>(
      String? tag, Object? id, GetInterface? scope, T Function()? create) {
    if (_building == null) {
      throw StateError('Call ref.watch or ref.select during build. '
          'Use ref.read in callbacks.');
    }
    if (scope != null && create != null) {
      throw ArgumentError('Choose a registry or a local factory for $T.');
    }
    final controller = Notifier.instance
        .untracked(() => _resolve<T>(tag, scope, watch: true, create: create));
    if (id != null && controller is! GetxController) {
      throw ArgumentError('Update IDs require a GetxController, got $T.');
    }
    syncTickerMode(controller, context);
    return controller;
  }

  void _subscribe(
      GetLifeCycleMixin controller, Object? id, VoidCallback callback) {
    if (controller is GetxController) {
      final groups = _watches[controller] ??= {};
      (groups[id] ??= {}).add(callback);
    }
  }

  @override
  T read<T extends GetLifeCycleMixin>({String? tag, GetInterface? scope}) {
    if (_disposed || !mounted) {
      throw StateError('Cannot read $T after GetMultiController unmounts.');
    }
    return Notifier.instance
        .untracked(() => _resolve<T>(tag, scope, watch: false));
  }

  T _resolve<T extends GetLifeCycleMixin>(
    String? tag,
    GetInterface? scope, {
    required bool watch,
    T Function()? create,
  }) {
    final slots = _building ?? _active;
    if (scope == null) {
      final key = (T, tag, null);
      final local = slots[key];
      if (local != null) return local.value as T;
      if (create != null) {
        final slot = slots[key] = _active[key] ?? _create<T>(create);
        return slot.value as T;
      }
      if (tag == null) {
        final inherited = context.maybeController<T>(watchIdentity: watch);
        if (inherited != null) return inherited;
      }
    }
    final registry = scope ?? Get;
    final info = registry.getInstanceInfo<T>(tag: tag);
    if (!info.isCreate) return registry.find<T>(tag: tag);
    final key = (T, tag, info.registrationId);
    final existing = slots[key] ?? _active[key];
    if (existing != null) {
      slots[key] = existing;
      return existing.value as T;
    }
    final spawned = registry.find<T>(tag: tag);
    slots[key] = (value: spawned, release: spawned.onDelete);
    return spawned;
  }

  _Slot _create<T extends GetLifeCycleMixin>(T Function() create) {
    final owner =
        WidgetController<T>(global: false, tag: null, factory: create);
    return (
      value: owner.value,
      release: () => owner.release(autoRemove: true, assignId: false),
    );
  }

  void _syncListeners() {
    _listeners.removeWhere((controller, listeners) {
      final groups = _watches[controller];
      listeners.removeWhere((id, channel) {
        if (groups?.containsKey(id) == true) return false;
        channel.detach();
        return true;
      });
      return listeners.isEmpty;
    });
    _watches.forEach((controller, groups) {
      final listeners = _listeners[controller] ??= {};
      groups.forEach((id, callbacks) {
        final channel = listeners[id] ??= _Channel(controller, id);
        channel.callbacks = callbacks;
      });
    });
  }

  // Selected reads have their own observer. A separate direct read of the
  // same StateMixin still belongs to the outer builder.
  Iterable<GetxController> get _broadWatches =>
      _watches.keys.where((controller) =>
          _watches[controller]!.values.any((group) => group.contains(_update)));

  void _clearSelections(List<NotifyData> selections) {
    for (final observer in selections) {
      observer.dispose();
    }
    selections.clear();
  }

  // A failing onClose must not strand the other controllers in this builder.
  void _release(_Slot slot) {
    try {
      slot.release();
    } catch (error, stack) {
      FlutterError.reportError(FlutterErrorDetails(
        exception: error,
        stack: stack,
        library: 'get',
        context: ErrorDescription(
            'while releasing ${slot.value.runtimeType} in GetMultiController'),
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    final next = <_SlotKey, _Slot>{};
    _building = next;
    final previous = _active;
    try {
      final child = Notifier.instance.append(
        _observer,
        () => widget.builder(context, this),
        // StateMixin reads report the controller itself. Respect its chosen
        // update IDs and avoid a second, ungrouped subscription.
        alreadyListeningToAll: _broadWatches,
      );
      _syncListeners();
      final previousSelections = _selections;
      _selections = _pendingSelections;
      _pendingSelections = previousSelections;
      _active = next;
      return child;
    } finally {
      _building = null;
      _watches.clear();
      _clearSelections(_pendingSelections);
      // On failure, release only new allocations and keep the last good build.
      final unused = identical(_active, next) ? previous : next;
      if (unused.isNotEmpty) {
        for (final key in unused.keys.toList().reversed) {
          if (!_active.containsKey(key)) _release(unused[key]!);
        }
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _observer.dispose();
    _clearSelections(_selections);
    for (final listeners in _listeners.values) {
      for (final channel in listeners.values) {
        channel.detach();
      }
    }
    _listeners.clear();
    for (final slot in _active.values.toList().reversed) {
      _release(slot);
    }
    _active.clear();
    super.dispose();
  }
}
