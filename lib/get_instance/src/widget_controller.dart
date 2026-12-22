import 'package:flutter/foundation.dart';

import '../../get_core/get_core.dart';
import 'extension_instance.dart';
import 'lifecycle.dart';

/// Shared by Binder, GetBuilder and GetX. Resolving a registered lazy
/// singleton does not transfer ownership from its original registrar.
class WidgetController<T> {
  WidgetController(
      {required this.global,
      required this.tag,
      this.factory,
      bool lazy = false,
      bool registeredHere = false}) {
    if (!global) return;
    final info = Get.getInstanceInfo<T>(tag: tag);
    if (!info.isRegistered) {
      final create = factory;
      if (create == null) {
        throw StateError('No registration or factory for $T (tag $tag)');
      }
      if (lazy) {
        Get.lazyPut<T>(create, tag: tag, fenix: false);
      } else {
        Get.put<T>(create(), tag: tag);
      }
    }
    _owned = registeredHere || !info.isRegistered;
    _spawned = info.isCreate;
    _remove = Get.removalFor<T>(tag: tag);
  }

  final bool global;
  final String? tag;
  final T Function()? factory;
  bool _owned = false;
  bool _spawned = false;
  VoidCallback? _remove;
  T? _instance;

  T get value => _instance ??= _resolve();

  T _resolve() {
    if (global) return Get.find<T>(tag: tag);
    final create = factory;
    if (create == null) throw StateError('Missing local factory for $T');
    final instance = create();
    if (instance is GetLifeCycleMixin) {
      if (instance.isClosed) throw StateError('Cannot start a closed $T');
      // A local factory may return a service or controller that an outer
      // owner has already started. Never take ownership from that owner.
      if (instance.initialized || instance.isInitializing) return instance;
      _owned = true;
      try {
        instance.onStart();
      } catch (_) {
        instance.onDelete();
        rethrow;
      }
    }
    return instance;
  }

  void release({required bool autoRemove, required bool assignId}) {
    final value = _instance;
    _instance = null;
    if (!autoRemove) return;
    if (((!global && _owned) || _spawned) && value is GetLifeCycleMixin) {
      value.onDelete();
    }
    if (global && (_owned || assignId)) _remove?.call();
  }
}
