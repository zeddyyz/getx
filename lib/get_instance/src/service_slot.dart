import 'lifecycle.dart';

/// A single, explicitly owned service with shared asynchronous startup.
///
/// Keep this slot on the owner, outside build. Return a Future from onInit
/// so [start] can await it. The slot never registers a global instance.
class ServiceSlot<T extends GetxService> {
  ServiceSlot(this._create);

  final T Function() _create;
  Future<T>? _pending;
  T? _ready;
  Future<void>? _closing;

  /// Only available after successful startup and before close.
  T get value => _ready ?? (throw StateError('$T is not ready'));

  /// Shares the current attempt. A failed start may be retried.
  Future<T> start() {
    if (_closing != null) return Future.error(StateError('Slot is closed'));
    final current = _ready;
    if (current != null) return Future.value(current);
    return _pending ??= Future.microtask(_initialize);
  }

  Future<T> _initialize() async {
    try {
      if (_closing != null) throw StateError('Slot is closed');
      final instance = _create();
      if (instance.initialized ||
          instance.isInitializing ||
          instance.isClosed) {
        throw StateError('Factory must return a new $T');
      }
      try {
        await instance.onStartAsync();
        if (_closing != null || instance.isClosed) {
          throw StateError('Closed during startup');
        }
        _ready = instance;
        return instance;
      } catch (_) {
        await _dispose(instance);
        rethrow;
      }
    } finally {
      _pending = null;
    }
  }

  Future<void> _dispose(T instance) async {
    try {
      instance.onDelete();
    } finally {
      await instance.drained;
    }
  }

  /// Prevent late publication and await any pending startup and cleanup.
  /// This does not cancel arbitrary network operations.
  Future<void> close() {
    final current = _ready;
    _ready = null;
    return _closing ??= Future.microtask(() async {
      if (current != null) await _dispose(current);
      final starting = _pending;
      if (starting != null) {
        try {
          await starting;
        } catch (_) {
          // Startup errors are delivered to the start() callers.
        }
      }
    });
  }
}
