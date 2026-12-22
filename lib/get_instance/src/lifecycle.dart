import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../get_core/get_core.dart';

/// The [GetLifeCycle]
///
/// ```dart
/// class SomeController with GetLifeCycle {
///   SomeController() {
///     configureLifeCycle();
///   }
/// }
/// ```
mixin GetLifeCycleMixin {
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

  /// Called before [onDelete] method. [onClose] might be used to
  /// dispose resources used by the controller. Like closing events,
  /// or streams before the controller is destroyed.
  /// Or dispose objects that can potentially create some memory leaks,
  /// like TextEditingControllers, AnimationControllers.
  /// Might be useful as well to persist some data on disk.
  void onClose() {}

  bool _initialized = false;

  /// Checks whether the controller has already been initialized.
  bool get initialized => _initialized;

  /// Called at the exact moment the widget is allocated in memory.
  /// It uses an internal "callable" type, to avoid any @overrides in subclasses.
  /// This method should be internal and is required to define the
  /// lifetime cycle of the subclass.
  // @protected
  @mustCallSuper
  @nonVirtual
  void onStart() {
    // _checkIfAlreadyConfigured();
    if (_initialized) return;
    final result = onInit();
    _initialized = true;
    if (result is Future<void>) {
      unawaited(result.then((_) => _scheduleReady()));
    } else {
      _scheduleReady();
    }
  }

  /// Async version of [onStart] that awaits [onInit] if it returns a Future.
  /// Used internally by [Get.putAsync] to ensure async initialization completes.
  @mustCallSuper
  @nonVirtual
  Future<void> onStartAsync() async {
    if (_initialized) return;
    await onInit();
    _initialized = true;
    _scheduleReady();
  }

  bool _isClosed = false;

  /// Checks whether the controller has already been closed.
  bool get isClosed => _isClosed;

  // Called when the controller is removed from memory.
  @mustCallSuper
  @nonVirtual
  void onDelete() {
    if (_isClosed) return;
    _isClosed = true;
    onClose();
  }

//   void _checkIfAlreadyConfigured() {
//     if (_initialized) {
//       throw """You can only call configureLifeCycle once.
// The proper place to insert it is in your class's constructor
// that inherits GetLifeCycle.""";
//     }
//   }
}

/// Allow track difference between GetxServices and GetxControllers
mixin GetxServiceMixin {}

/// Unlike GetxController, which serves to control events on each of its pages,
/// GetxService is not automatically disposed (nor can be removed with
/// Get.delete()).
/// It is ideal for situations where, once started, that service will
/// remain in memory, such as Auth control for example. Only way to remove
/// it is Get.reset().
abstract class GetxService with GetLifeCycleMixin, GetxServiceMixin {}
