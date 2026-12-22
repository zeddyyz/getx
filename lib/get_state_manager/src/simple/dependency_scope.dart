import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../../instance_manager.dart';

/// Owns a private registry for a subtree. Use a key such as ValueKey(userId)
/// to start a new session when the account changes. Registration runs once
/// per mount, even if the parent supplies a new closure on every rebuild.
///
/// Await asynchronous setup inside [register]. The child mounts only after
/// setup succeeds. Disposal begins synchronously when the owner unmounts.
/// Use an explicit Get.scope() and await dispose() when old and new sessions
/// must have exclusive access to the same resource.
class DependencyScope extends StatefulWidget {
  const DependencyScope({
    super.key,
    required this.register,
    required this.child,
    this.loading = const SizedBox.shrink(),
    this.errorBuilder,
  });

  final FutureOr<void> Function(GetScope scope) register;
  final Widget child;
  final Widget loading;
  final Widget Function(BuildContext context, Object error, VoidCallback retry)?
      errorBuilder;

  /// Subscribe to replacement of the nearest ready registry.
  static GetScope of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_RegistryProvider>()?.scope ??
      (throw StateError('No ready DependencyScope above this context.'));

  @override
  State<DependencyScope> createState() => _DependencyScopeState();
}

class _DependencyScopeState extends State<DependencyScope> {
  late GetScope _scope;
  bool _ready = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _start();
  }

  void _start() {
    final scope = Get.scope();
    _scope = scope;
    _error = null;
    _ready = false;
    try {
      final setup = widget.register(scope);
      if (setup is Future) {
        unawaited(_wait(scope, setup));
      } else {
        _ready = true;
      }
    } catch (error, stack) {
      unawaited(_failed(scope, error, stack));
    }
  }

  Future<void> _wait(GetScope scope, Future<dynamic> setup) async {
    try {
      await setup;
    } catch (error, stack) {
      await _failed(scope, error, stack);
      return;
    }
    if (mounted && identical(_scope, scope)) setState(() => _ready = true);
  }

  Future<void> _failed(GetScope scope, Object error, StackTrace stack) async {
    if (!mounted || !identical(_scope, scope)) return;
    // Close partial registrations before offering a new attempt.
    await _close(scope);
    if (!mounted || !identical(_scope, scope)) return;
    setState(() => _error = error);
    if (widget.errorBuilder == null) {
      FlutterError.reportError(FlutterErrorDetails(
        exception: error,
        stack: stack,
        library: 'get',
        context: ErrorDescription('while registering a DependencyScope'),
      ));
    }
  }

  Future<void> _close(GetScope scope) async {
    try {
      await scope.dispose();
    } catch (error, stack) {
      FlutterError.reportError(FlutterErrorDetails(
        exception: error,
        stack: stack,
        library: 'get',
        context: ErrorDescription('while disposing a DependencyScope'),
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    final error = _error;
    if (error != null) {
      final failed = _scope;
      return widget.errorBuilder?.call(context, error, () {
            if (mounted && identical(_scope, failed)) setState(_start);
          }) ??
          ErrorWidget(error);
    }
    if (!_ready) return widget.loading;
    return _RegistryProvider(_scope, widget.child);
  }

  @override
  void dispose() {
    if (!_scope.isClosed) unawaited(_close(_scope));
    super.dispose();
  }
}

class _RegistryProvider extends InheritedWidget {
  const _RegistryProvider(this.scope, Widget child) : super(child: child);
  final GetScope scope;
  @override
  bool updateShouldNotify(_RegistryProvider oldWidget) =>
      !identical(scope, oldWidget.scope);
}

extension DependencyLookup on BuildContext {
  /// Read without subscribing, including from event handlers.
  GetScope readScope() =>
      getInheritedWidgetOfExactType<_RegistryProvider>()?.scope ??
      (throw StateError('No ready DependencyScope above this context.'));

  /// Resolve only in the nearest session. For app-wide services use Get.find.
  T readDependency<T>({String? tag}) => readScope().find<T>(tag: tag);
}
