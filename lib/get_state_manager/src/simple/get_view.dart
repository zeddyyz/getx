import 'package:flutter/widgets.dart';

import '../../../instance_manager.dart';
import '../rx_flutter/rx_ticket_provider_mixin.dart';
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

  S get controller => GetWidget._cache[this] as S;

  // static final _cache = <GetWidget, GetLifeCycleBase>{};

  static final _cache = Expando<GetLifeCycleMixin>();

  @protected
  Widget build(BuildContext context);

  @override
  WidgetCache createWidgetCache() => _GetCache<S>();
}

class _GetCache<S extends GetLifeCycleMixin> extends WidgetCache<GetWidget<S>> {
  late S _controller;
  bool _owns = false;

  void _resolve() {
    final tag = widget!.tag;
    _owns = Get.getInstanceInfo<S>(tag: tag).isCreate;
    _controller = Get.find<S>(tag: tag);
    GetWidget._cache[widget!] = _controller;
  }

  @override
  void onInit() {
    super.onInit();
    _resolve();
  }

  @override
  void didUpdateWidget(GetWidget<S> oldWidget) {
    if (oldWidget.tag != widget!.tag) {
      if (_owns) _controller.onDelete();
      _resolve();
    } else {
      GetWidget._cache[widget!] = _controller;
    }
  }

  @override
  void onClose() {
    if (_owns) _controller.onDelete();
    super.onClose();
  }

  @override
  Widget build(BuildContext context) {
    syncTickerMode(_controller, context);
    GetWidget._cache[widget!] = _controller;
    return Binder<S>(
        key: ObjectKey(_controller),
        global: false,
        autoRemove: false,
        init: () => _controller,
        child: widget!.build(context));
  }
}
