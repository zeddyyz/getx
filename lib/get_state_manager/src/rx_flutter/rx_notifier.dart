import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../../../get_utils/src/equality/equality.dart';

import '../../../get_rx/src/rx_types/rx_types.dart';
import '../../../instance_manager.dart';
import '../../get_state_manager.dart';
import '../simple/list_notifier.dart';

extension _Empty on Object {
  bool _isEmpty() {
    final val = this;
    // if (val == null) return true;
    var result = false;
    if (val is Iterable) {
      result = val.isEmpty;
    } else if (val is String) {
      result = val.trim().isEmpty;
    } else if (val is Map) {
      result = val.isEmpty;
    }
    return result;
  }
}

mixin StateMixin<T> on ListNotifier {
  T? _value;
  GetStatus<T>? _status;

  void _fillInitialStatus() {
    _status = (_value == null || _value!._isEmpty())
        ? GetStatus<T>.loading()
        : GetStatus<T>.success(_value as T);
  }

  GetStatus<T> get status {
    reportRead();
    return _status ??= GetStatus<T>.loading();
  }

  int _request = 0;
  bool _refreshing = false;
  StackTrace? _errorStack;
  Object? _lastError;

  bool get _closed =>
      isDisposed ||
      (this is GetLifeCycleMixin && (this as GetLifeCycleMixin).isClosed);
  bool get isRefreshing {
    reportRead();
    return _refreshing;
  }

  Object? get lastError {
    reportRead();
    return _lastError;
  }

  StackTrace? get errorStack {
    reportRead();
    return _errorStack;
  }

  T? get stateOrNull {
    reportRead();
    return _value;
  }

  T get state => value;

  set status(GetStatus<T> next) {
    if (_closed) return;
    ++_request;
    _publish(next, error: next.error);
  }

  void _publish(GetStatus<T> next,
      {bool refreshing = false, Object? error, StackTrace? stack}) {
    final changed = next != (_status ??= GetStatus<T>.loading()) ||
        refreshing != _refreshing ||
        !identical(_lastError, error) ||
        stack != _errorStack;
    _status = next;
    _refreshing = refreshing;
    _lastError = error;
    _errorStack = stack;
    if (next is SuccessStatus<T>) _value = next.data;
    if (next is EmptyStatus<T>) _value = null;
    if (changed) refresh();
  }

  @protected
  T get value {
    reportRead();
    if (_value == null && null is! T) {
      throw StateError('No $T data yet. Check status or use stateOrNull.');
    }
    return _value as T;
  }

  @protected
  set value(T newValue) {
    if (_closed || _value == newValue) return;
    status = GetStatus<T>.success(newValue);
  }

  @protected
  void change(GetStatus<T> next) => status = next;
  void setSuccess(T data) => change(GetStatus<T>.success(data));
  void setError(Object error) => change(GetStatus<T>.error(error));
  void setLoading() => change(GetStatus<T>.loading());
  void setEmpty() => change(GetStatus<T>.empty());

  /// Only the latest read can publish. Errors are available via status,
  /// lastError and errorStack. This does not cancel the underlying operation.
  Future<void> load(
    FutureOr<T> Function() fetch, {
    T? initialData,
    String? errorMessage,
    bool useEmpty = true,
    bool keepData = true,
    bool Function(T value)? isEmpty,
  }) async {
    if (_closed) return;
    final generation = ++_request;
    final previous = _status;
    if (keepData && (previous is SuccessStatus<T> || initialData != null)) {
      _publish(
          previous is SuccessStatus<T>
              ? previous
              : GetStatus<T>.success(initialData as T),
          refreshing: true);
    } else {
      if (!keepData) _value = null;
      _publish(GetStatus<T>.loading());
    }
    late final GetStatus<T> result;
    try {
      final data = await fetch();
      if (_closed || generation != _request) return;
      final empty = useEmpty &&
          (isEmpty?.call(data) ?? (data == null || data._isEmpty()));
      result = empty ? GetStatus<T>.empty() : GetStatus<T>.success(data);
    } catch (error, stack) {
      if (!_closed && generation == _request) {
        _publish(GetStatus<T>.error(errorMessage ?? error),
            error: error, stack: stack);
      }
      return;
    }
    if (!_closed && generation == _request) _publish(result);
  }

  Future<void> futurize(Future<T> Function() body,
          {T? initialData, String? errorMessage, bool useEmpty = true}) =>
      load(body,
          initialData: initialData,
          errorMessage: errorMessage,
          useEmpty: useEmpty);
}

typedef FuturizeCallback<T> = Future<T> Function(VoidCallback fn);

typedef VoidCallback = void Function();

class GetListenable<T> extends ListNotifierSingle implements RxInterface<T> {
  GetListenable(T val) : _value = val;

  StreamController<T>? _controller;

  StreamController<T> get subject =>
      _controller ??= StreamController<T>.broadcast(
        onListen: () => addListener(_streamListener),
        onCancel: () {
          if (!isDisposed) removeListener(_streamListener);
        },
      );

  void _streamListener() => _controller?.add(_value);

  @override
  @mustCallSuper
  void close() {
    if (isDisposed) return;
    removeListener(_streamListener);
    _controller?.close();
    dispose();
  }

  Stream<T> get stream {
    return subject.stream;
  }

  T _value;

  @override
  T get value {
    reportRead();
    return _value;
  }

  void _notify() {
    refresh();
  }

  set value(T newValue) {
    if (_value == newValue) return;
    _value = newValue;
    _notify();
  }

  T? call([T? v]) {
    if (v != null) {
      value = v;
    }
    return value;
  }

  @override
  StreamSubscription<T> listen(
    void Function(T)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) =>
      stream.listen(
        onData,
        onError: onError,
        onDone: onDone,
        cancelOnError: cancelOnError ?? false,
      );

  @override
  String toString() => value.toString();
}

class Value<T> extends ListNotifier
    with StateMixin<T>
    implements ValueListenable<T?> {
  Value(T val) {
    _value = val;
    _fillInitialStatus();
  }

  @override
  T get value {
    reportRead();
    return _value as T;
  }

  @override
  set value(T newValue) {
    if (_value == newValue) return;
    _value = newValue;
    refresh();
  }

  T? call([T? v]) {
    if (v != null) {
      value = v;
    }
    return value;
  }

  void update(T Function(T? value) fn) {
    value = fn(value);
    // refresh();
  }

  @override
  String toString() => value.toString();

  dynamic toJson() => (value as dynamic)?.toJson();
}

/// GetNotifier has a native status and state implementation, with the
/// Get Lifecycle
abstract class GetNotifier<T> extends Value<T> with GetLifeCycleMixin {
  GetNotifier(super.initial);
}

extension StateExt<T> on StateMixin<T> {
  Widget obx(
    NotifierBuilder<T> widget, {
    Widget Function(String? error)? onError,
    Widget? onLoading,
    Widget? onEmpty,
    WidgetBuilder? onCustom,
  }) {
    return Observer(builder: (context) {
      if (status.isLoading) {
        return onLoading ?? const Center(child: CircularProgressIndicator());
      } else if (status.isError) {
        return onError != null
            ? onError(status.errorMessage)
            : Center(child: Text('An error occurred: ${status.errorMessage}'));
      } else if (status.isEmpty) {
        return onEmpty ??
            const SizedBox.shrink(); // Also can be widget(null); but is risky
      } else if (status.isSuccess) {
        return widget(value);
      } else if (status.isCustom) {
        return onCustom?.call(context) ??
            const SizedBox.shrink(); // Also can be widget(null); but is risky
      }
      return widget(value);
    });
  }
}

typedef NotifierBuilder<T> = Widget Function(T state);

abstract class GetStatus<T> with Equality {
  const GetStatus();

  factory GetStatus.loading() => LoadingStatus<T>();

  factory GetStatus.error(Object message) => ErrorStatus<T, Object>(message);

  factory GetStatus.empty() => EmptyStatus<T>();

  factory GetStatus.success(T data) => SuccessStatus<T>(data);

  factory GetStatus.custom() => CustomStatus<T>();
}

class CustomStatus<T> extends GetStatus<T> {
  @override
  List get props => [];
}

class LoadingStatus<T> extends GetStatus<T> {
  @override
  List get props => [];
}

class SuccessStatus<T> extends GetStatus<T> {
  final T data;

  const SuccessStatus(this.data);

  @override
  List get props => [data];
}

class ErrorStatus<T, S> extends GetStatus<T> {
  final S? error;

  const ErrorStatus([this.error]);

  @override
  List get props => [error];
}

class EmptyStatus<T> extends GetStatus<T> {
  @override
  List get props => [];
}

extension StatusDataExt<T> on GetStatus<T> {
  bool get isLoading => this is LoadingStatus;

  bool get isSuccess => this is SuccessStatus;

  bool get isError => this is ErrorStatus;

  bool get isEmpty => this is EmptyStatus;

  bool get isCustom => !isLoading && !isSuccess && !isError && !isEmpty;

  dynamic get error {
    if (this is ErrorStatus) {
      return (this as ErrorStatus).error;
    }
    return null;
  }

  String get errorMessage {
    final isError = this is ErrorStatus;
    if (isError) {
      final err = this as ErrorStatus;
      if (err.error != null) {
        if (err.error is String) {
          return err.error as String;
        }
        return err.error.toString();
      }
    }

    return '';
  }

  T? get data {
    if (this is SuccessStatus<T>) {
      final success = this as SuccessStatus<T>;
      return success.data;
    }
    return null;
  }
}
