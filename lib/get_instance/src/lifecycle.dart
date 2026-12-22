import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../get_core/get_core.dart';
import '../../get_rx/src/rx_workers/rx_workers.dart';

/// Common lifecycle and resource ownership for controllers and services.
mixin GetLifeCycleMixin {
  List<FutureOr<void> Function()>? _tasks;
  Completer<void>? _done;
  bool _draining = false;

  /// Completes once deletion has started and all owned cleanup has settled.
  Future<void> get drained {
    if (_draining && _done == null) return Future.value();
    return (_done ??= Completer<void>()).future;
  }

  /// Schedule an action such as removing a listener.
  void defer(FutureOr<void> Function() dispose) {
    if (isClosed) throw StateError('Cannot add cleanup after close.');
    (_tasks ??= []).add(dispose);
  }

  /// Take responsibility for a new resource. Never pass borrowed resources.
  T own<T>(T resource, FutureOr<void> Function(T resource) dispose) {
    defer(() => dispose(resource));
    return resource;
  }

  /// Cancel the subscription when this controller closes.
  StreamSubscription<T> listenTo<T>(Stream<T> stream, void Function(T) onData,
      {Function? onError}) {
    if (isClosed) throw StateError('Cannot subscribe after close.');
    return own(stream.listen(onData, onError: onError), (sub) => sub.cancel());
  }

  /// Dispose a worker when this controller closes.
  Worker track(Worker worker) => own(worker, (w) => w.disposeAsync());

  /// Called immediately after the widget is allocated in memory.
  /// You might use this to initialize something for the controller.
  ///
  /// This method can be overridden as either sync or async:
  /// ```dart
  /// // Sync version
  /// @override
  /// void onInit() {
  ///   super.onInit();
  ///   // sync initialization
  /// }
  ///
  /// // Async version (use with Get.putAsync)
  /// @override
  /// Future<void> onInit() async {
  ///   super.onInit();
  ///   await loadData();
  /// }
  /// ```
  @protected
  @mustCallSuper
  FutureOr<void> onInit() {}

  void _scheduleReady() {
    if (isClosed) return;
    final binding = Engine.instance;
    binding.addPostFrameCallback((_) {
      if (!isClosed) onReady();
    });
    binding.ensureVisualUpdate();
  }

  /// Called after initialization and a frame, if the instance is still open.
  void onReady() {}

  /// Called by [onDelete]. [onClose] might be used to
  /// dispose resources used by the controller. Like closing events,
  /// or streams before the controller is destroyed.
  /// Or dispose objects that can potentially create some memory leaks,
  /// like TextEditingControllers, AnimationControllers.
  /// Might be useful as well to persist some data on disk.
  void onClose() {}

  bool _initialized = false;

  /// Checks whether the controller has already been initialized.
  bool get initialized => _initialized;

  Future<void>? _starting;

  /// True until an asynchronous onInit completes.
  bool get isInitializing => _starting != null;

  /// Begin initialization once. Synchronous callers can use the instance
  /// immediately. Use [onStartAsync] to join an asynchronous initialization.
  @nonVirtual
  void onStart() {
    if (isClosed) throw StateError('Cannot restart a closed $runtimeType');
    if (_initialized || _starting != null) return;
    final result = onInit();
    if (result is Future<void>) {
      _starting = result.then((_) {
        if (!isClosed) {
          _initialized = true;
          _scheduleReady();
        }
      }).whenComplete(() => _starting = null);
    } else {
      _initialized = true;
      _scheduleReady();
    }
  }

  @nonVirtual
  Future<void> onStartAsync() async {
    onStart();
    await _starting;
  }

  bool _isClosed = false;

  /// Checks whether the controller has already been closed.
  bool get isClosed => _isClosed;

  /// Detach owned resources exactly once, including when onClose throws
  /// or an override forgets to call super. Start teardown in reverse order.
  @nonVirtual
  void onDelete() {
    if (_isClosed) return;
    _isClosed = true;
    try {
      onClose();
    } finally {
      disposeOwnedResources();
    }
  }

  /// Ticker mixins must release owned AnimationControllers before they
  /// assert that no active ticker remains. Other owners use onDelete.
  @protected
  @nonVirtual
  void disposeOwnedResources() {
    if (_draining || !isClosed) return;
    _draining = true;
    final tasks = _tasks;
    if (tasks == null) {
      _done?.complete();
      return;
    }
    final done = _done ??= Completer<void>();
    _tasks = null;
    final pending = tasks.reversed.map((task) {
      return Future<void>.sync(task).catchError((Object e, StackTrace trace) {
        FlutterError.reportError(FlutterErrorDetails(
          exception: e,
          stack: trace,
          library: 'get',
          context: ErrorDescription('while closing $runtimeType'),
        ));
      });
    });
    done.complete(Future.wait(pending).then<void>((_) {}));
  }
}

mixin GetxServiceMixin {}

/// Protected from ordinary deletion. Use force, shutdown, or dispose the scope.
abstract class GetxService with GetLifeCycleMixin, GetxServiceMixin {}
