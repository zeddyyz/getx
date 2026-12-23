import 'package:flutter/widgets.dart';

import '../../../get_instance/src/widget_controller.dart';
import '../../../instance_manager.dart';
import '../rx_flutter/rx_ticket_provider_mixin.dart';
import 'controller_scope.dart';
import 'get_controllers.dart';
import 'list_notifier.dart';

/// Build one widget from any number of typed controllers and reactive values.
///
/// Each watch has its own tag and optional update ID. Conditional watches are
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

  /// Look up a controller without subscribing to update(). Use in callbacks
  /// while the widget is mounted. Reading .obs values inside the builder still
  /// establishes reactive dependencies.
  T read<T extends GetLifeCycleMixin>({String? tag, GetInterface? scope});
}

// Local factories use a null registration ID. Each spawn registration has
// a unique identity, including across independent sessions and replacements.
typedef _SlotKey = (Type, String?, Object?);
typedef _Slot = ({GetLifeCycleMixin value, VoidCallback release});

class _MultiControllerState extends State<GetMultiController>
    implements GetMultiControllerRef {
  late final _observer =
      NotifyData(updater: _update, disposers: [], throwException: false);
  final _listeners = Map<GetxController, Map<Object?, Disposer>>.identity();
  final _watches = Map<GetxController, Set<Object?>>.identity();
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
    if (_building == null) {
      throw StateError(
          'Call ref.watch during build. Use ref.read in callbacks.');
    }
    if (scope != null && create != null) {
      throw ArgumentError('Choose a registry or a local factory for $T.');
    }
    final controller = Notifier.instance
        .untracked(() => _resolve<T>(tag, scope, watch: true, create: create));
    if (controller is GetxController) {
      (_watches[controller] ??= {}).add(id);
    } else if (id != null) {
      throw ArgumentError('Update IDs require a GetxController, got $T.');
    }
    syncTickerMode(controller, context);
    return controller;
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
      final ids = _watches[controller];
      listeners.removeWhere((id, detach) {
        if (ids != null && ids.contains(id)) return false;
        detach();
        return true;
      });
      return listeners.isEmpty;
    });
    _watches.forEach((controller, ids) {
      final listeners = _listeners[controller] ??= {};
      for (final id in ids) {
        listeners.putIfAbsent(
            id,
            () => id == null
                ? controller.addListener(_update)
                : controller.addListenerId(id, _update));
      }
    });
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
        alreadyListeningToAll: _watches.keys,
      );
      _syncListeners();
      _active = next;
      return child;
    } finally {
      _building = null;
      _watches.clear();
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
    for (final listeners in _listeners.values) {
      for (final detach in listeners.values) {
        detach();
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
