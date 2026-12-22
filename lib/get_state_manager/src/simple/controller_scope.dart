import 'package:flutter/widgets.dart';

import 'get_controllers.dart';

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
    if (controller.initialized || controller.isClosed) {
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
  Widget build(BuildContext context) => _Slot<T>(controller, widget.child);

  @override
  void dispose() {
    try {
      controller.onDelete();
    } finally {
      super.dispose();
    }
  }
}

class _Slot<T extends GetxController> extends InheritedNotifier<T> {
  const _Slot(T controller, Widget child)
      : super(notifier: controller, child: child);
  @override
  bool updateShouldNotify(covariant _Slot<T> oldWidget) =>
      !identical(oldWidget.notifier, notifier);
}

extension ControllerLookup on BuildContext {
  /// Read in event handlers. No update subscription.
  T readController<T extends GetxController>() =>
      _resolve(getInheritedWidgetOfExactType<_Slot<T>>());

  /// Rebuild on ungrouped `update()` calls and when the borrowed instance changes.
  T watchController<T extends GetxController>() =>
      _resolve(dependOnInheritedWidgetOfExactType<_Slot<T>>());

  T _resolve<T extends GetxController>(_Slot<T>? slot) {
    final value = slot?.notifier;
    if (value == null || value.isClosed) {
      throw StateError('No live ControllerScope<$T> above this context.');
    }
    return value;
  }
}
