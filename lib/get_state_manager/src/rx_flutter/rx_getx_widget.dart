import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../../get_instance/src/widget_controller.dart';
import 'rx_ticket_provider_mixin.dart';
import '../../../get_instance/src/lifecycle.dart';
import '../simple/controller_scope.dart' show ControllerBinding;
import '../simple/list_notifier.dart';

typedef GetXControllerBuilder<T extends GetLifeCycleMixin> = Widget Function(
    T controller);

class GetX<T extends GetLifeCycleMixin> extends StatefulWidget {
  final GetXControllerBuilder<T> builder;
  final bool global;
  final bool autoRemove;
  final bool assignId;
  final void Function(GetXState<T> state)? initState,
      dispose,
      didChangeDependencies;
  final void Function(GetX oldWidget, GetXState<T> state)? didUpdateWidget;
  final T? init;
  final T Function()? _factory;
  final String? tag;

  const GetX({
    super.key,
    this.tag,
    required this.builder,
    this.global = true,
    this.autoRemove = true,
    this.initState,
    this.assignId = false,
    //  this.stream,
    this.dispose,
    this.didChangeDependencies,
    this.didUpdateWidget,
    this.init,
  }) : _factory = null;

  /// One local factory call per element. Descendants can use readController.
  /// Fresh controllers are owned here. Already started instances are borrowed.
  const GetX.create(T Function() create,
      {super.key,
      required this.builder,
      this.initState,
      this.dispose,
      this.didChangeDependencies,
      this.didUpdateWidget})
      : _factory = create,
        init = null,
        global = false,
        tag = null,
        autoRemove = true,
        assignId = false;

  @override
  StatefulElement createElement() => StatefulElement(this);

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(
        DiagnosticsProperty<T>('controller', init),
      )
      ..add(DiagnosticsProperty<String>('tag', tag))
      ..add(
          ObjectFlagProperty<GetXControllerBuilder<T>>.has('builder', builder));
  }

  @override
  GetXState<T> createState() => GetXState<T>();
}

class GetXState<T extends GetLifeCycleMixin> extends State<GetX<T>> {
  T? controller;
  late WidgetController<T> _handle;
  late final _observer = NotifyData(
      disposers: disposers,
      updater: _update,
      throwException: widget._factory == null);

  void _attach() {
    _handle = WidgetController<T>(
        global: widget.global,
        tag: widget.tag,
        factory: widget._factory ??
            (widget.init == null ? null : () => widget.init!));
    controller = _handle.value;
    widget.initState?.call(this);
  }

  @override
  void initState() {
    super.initState();
    _attach();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.didChangeDependencies != null) {
      widget.didChangeDependencies!(this);
    }
  }

  @override
  void didUpdateWidget(GetX oldWidget) {
    super.didUpdateWidget(oldWidget as GetX<T>);
    if (oldWidget.tag != widget.tag || oldWidget.global != widget.global) {
      _detach(oldWidget);
      _attach();
    }
    widget.didUpdateWidget?.call(oldWidget, this);
  }

  void _detach(GetX<T> config) {
    config.dispose?.call(this);
    _observer.dispose();
    _handle.release(autoRemove: config.autoRemove, assignId: config.assignId);
    controller = null;
  }

  @override
  void dispose() {
    _detach(widget);
    super.dispose();
  }

  void _update() {
    if (mounted) {
      setState(() {});
    }
  }

  final disposers = <Disposer>[];

  @override
  Widget build(BuildContext context) {
    syncTickerMode(controller, context);
    final child =
        Notifier.instance.append(_observer, () => widget.builder(controller!));
    return widget.global ? child : ControllerBinding<T>(controller!, child);
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(DiagnosticsProperty<T>('controller', controller));
  }
}
