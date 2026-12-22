import 'package:flutter/widgets.dart';

import 'get_controllers.dart';
import '../rx_flutter/rx_ticket_provider_mixin.dart';

/// Provides a controller to descendants without a global registration.
///
/// [ControllerScope.create] owns one fresh controller for this element's lifetime.
/// [ControllerScope.value] borrows a controller whose lifetime is managed elsewhere.
/// Use a different key when an input changes the controller's identity.
class ControllerScope<T extends GetxController> extends StatelessWidget {
  /// Starts the controller synchronously and closes it on unmount.
  const ControllerScope.create(
      {super.key, required T Function() create, required this.child})
      : _create = create,
        _value = null;

  /// Never starts or closes the supplied instance.
  const ControllerScope.value(
      {super.key, required T value, required this.child})
      : _value = value,
        _create = null;

  final T Function()? _create;
  final T? _value;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final factory = _create;
    if (factory != null) return _Owner<T>(create: factory, child: child);
    final value = _value!;
    if (!value.initialized || value.isClosed) {
      throw StateError('Borrow an already started, open $T.');
    }
    syncTickerMode(value, context);
    return _Slot<T>(value, child);
  }
}

class _Owner<T extends GetxController> extends StatefulWidget {
  const _Owner({required this.create, required this.child});
  final T Function() create;
  final Widget child;
  @override
  State<_Owner<T>> createState() => _OwnerState<T>();
}

class _OwnerState<T extends GetxController> extends State<_Owner<T>> {
  late final T controller;
  @override
  void initState() {
    super.initState();
    controller = widget.create();
    if (controller.initialized ||
        controller.isInitializing ||
        controller.isClosed) {
      throw StateError(
          'create must return a fresh $T. Use value for a borrowed controller.');
    }
    try {
      controller.onStart();
    } catch (_) {
      controller.onDelete();
      rethrow;
    }
  }

  @override
  Widget build(BuildContext context) {
    syncTickerMode(controller, context);
    return _Slot<T>(controller, widget.child);
  }

  @override
  void dispose() {
    try {
      controller.onDelete();
    } finally {
      super.dispose();
    }
  }
}

/// Only depends on instance replacement, allowing selectors to subscribe
/// independently to individual fields.
class _Slot<T extends GetxController> extends InheritedWidget {
  _Slot(this.controller, Widget child)
      : super(child: _Updates<T>(controller, child));
  final T controller;
  @override
  bool updateShouldNotify(_Slot<T> oldWidget) =>
      !identical(oldWidget.controller, controller);
}

class _Updates<T extends GetxController> extends InheritedNotifier<T> {
  const _Updates(T controller, Widget child)
      : super(notifier: controller, child: child);
}

extension ControllerLookup on BuildContext {
  /// Resolve only a local instance. Optionally listen to controller replacement.
  T? maybeController<T extends GetxController>({bool watchIdentity = false}) {
    final slot = watchIdentity
        ? dependOnInheritedWidgetOfExactType<_Slot<T>>()
        : getInheritedWidgetOfExactType<_Slot<T>>();
    final value = slot?.controller;
    return value == null || value.isClosed ? null : value;
  }

  T readController<T extends GetxController>() =>
      maybeController<T>() ??
      (throw StateError('No live ControllerScope<$T> above this context.'));

  T watchController<T extends GetxController>() {
    dependOnInheritedWidgetOfExactType<_Updates<T>>();
    return maybeController<T>(watchIdentity: true) ??
        (throw StateError('No live ControllerScope<$T> above this context.'));
  }
}
