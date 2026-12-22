import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../get_rx/src/rx_workers/rx_workers.dart';
import 'lifecycle.dart';

/// Registers cleanup next to resource acquisition on a controller or service.
///
/// Call super.onClose() when overriding onClose. Cleanup starts in reverse
/// registration order. Use [drained] to wait for asynchronous callbacks.
mixin Cleanup on GetLifeCycleMixin {
  final _tasks = <FutureOr<void> Function()>[];
  final _done = Completer<void>();

  Future<void> get drained => _done.future;

  /// Schedule an action such as removing a listener.
  void defer(FutureOr<void> Function() dispose) {
    if (isClosed) throw StateError('Cannot add cleanup after close.');
    _tasks.add(dispose);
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
  Worker track(Worker worker) => own(worker, (w) => w.dispose());

  @override
  @mustCallSuper
  void onClose() {
    try {
      final pending = _tasks.reversed.map((task) {
        return Future<void>.sync(task).catchError((Object e, StackTrace trace) {
          FlutterError.reportError(FlutterErrorDetails(
            exception: e,
            stack: trace,
            library: 'get',
            context: ErrorDescription('while closing $runtimeType'),
          ));
        });
      }).toList();
      _tasks.clear();
      _done.complete(Future.wait(pending).then<void>((_) {}));
    } finally {
      super.onClose();
    }
  }
}
