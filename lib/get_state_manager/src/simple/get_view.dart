import 'package:flutter/widgets.dart';

import '../../../instance_manager.dart';
import '../rx_flutter/rx_ticket_provider_mixin.dart';
import 'controller_scope.dart';
import 'get_state.dart';
import 'get_widget_cache.dart';

/// GetView is a great way of quickly access your Controller
/// without having to call `Get.find<AwesomeController>()` yourself.
///
/// Sample:
/// ```
/// class AwesomeController extends GetxController {
///   final String title = 'My Awesome View';
/// }
///
/// class AwesomeView extends GetView<AwesomeController> {
///   /// if you need you can pass the tag for
///   /// Get.find<AwesomeController>(tag:"myTag");
///   @override
///   final String tag = "myTag";
///
///   AwesomeView({Key key}):super(key:key);
///
///   @override
///   Widget build(BuildContext context) {
///     return Container(
///       padding: EdgeInsets.all(20),
///       child: Text( controller.title ),
///     );
///   }
/// }
///``
abstract class GetView<T> extends StatelessWidget {
  const GetView({super.key});

  final String? tag = null;

  T get controller => Get.find<T>(tag: tag)!;

  @override
  Widget build(BuildContext context);
}

/// Caches one controller per mounted element. Spawned instances close on
/// unmount or tag change. Registered singletons stay with their owner.
abstract class GetWidget<S extends GetLifeCycleMixin> extends GetWidgetCache {
  const GetWidget({super.key});

  @protected
  final String? tag = null;

  /// Capture this value during build if the same widget can be mounted in
  /// multiple places. A later callback can also use context.readController<S>().
  S get controller {
    final cache = _cache[this];
    if (cache == null || cache.controllers.isEmpty) {
      throw StateError('Cannot read $S from an unmounted GetWidget.');
    }
    final current = cache.building;
    if (current != null) return current as S;
    final first = cache.controllers.values.first;
    if (cache.controllers.values.every((c) => identical(c, first))) {
      return first as S;
    }
    throw StateError(
        'This GetWidget has several controllers. Capture controller '
        'in build or use context.readController<$S>() in the callback.');
  }

  static final _cache = Expando<_Mounts>();

  @protected
  Widget build(BuildContext context);

  @override
  WidgetCache createWidgetCache() => _GetCache<S>();
}

// A const widget may back multiple elements. A getter on that widget alone
// can only disambiguate them during build. Context stays element-specific.
class _Mounts {
  final controllers = Map<Object, GetLifeCycleMixin>.identity();
  GetLifeCycleMixin? building;
}

class _GetCache<S extends GetLifeCycleMixin> extends WidgetCache<GetWidget<S>> {
  late S _controller;
  bool _owns = false;

  void _resolve() {
    final tag = widget!.tag;
    _owns = Get.getInstanceInfo<S>(tag: tag).isCreate;
    _controller = Get.find<S>(tag: tag);
  }

  void _mount() {
    final mounts = GetWidget._cache[widget!] ??= _Mounts();
    mounts.controllers[this] = _controller;
  }

  void _unmount(GetWidget<S> old) {
    final mounts = GetWidget._cache[old];
    if (mounts == null) return;
    mounts.controllers.remove(this);
    if (mounts.controllers.isEmpty) GetWidget._cache[old] = null;
  }

  @override
  void onInit() {
    super.onInit();
    _resolve();
    _mount();
  }

  @override
  void didUpdateWidget(GetWidget<S> oldWidget) {
    _unmount(oldWidget);
    if (oldWidget.tag != widget!.tag) {
      if (_owns) _controller.onDelete();
      _resolve();
    }
    _mount();
  }

  @override
  void onClose() {
    _unmount(widget!);
    if (_owns) _controller.onDelete();
    super.onClose();
  }

  @override
  Widget build(BuildContext context) {
    syncTickerMode(_controller, context);
    return Binder<S>(
      key: ObjectKey(_controller),
      global: false,
      autoRemove: false,
      init: () => _controller,
      child: ControllerBinding<S>(_controller, Builder(builder: (context) {
        final mounts = GetWidget._cache[widget!]!;
        final previous = mounts.building;
        mounts.building = _controller;
        try {
          return widget!.build(context);
        } finally {
          mounts.building = previous;
        }
      })),
    );
  }
}
