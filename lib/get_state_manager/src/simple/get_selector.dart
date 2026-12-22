import 'package:flutter/widgets.dart';

import '../../../instance_manager.dart';
import 'controller_scope.dart';
import 'get_controllers.dart';
import 'list_notifier.dart';

/// Rebuild only when a projection changes. Supports update(), IDs and
/// reactive reads. Return immutable values, or supply a custom comparator.
class GetSelector<T extends GetxController, R> extends StatefulWidget {
  const GetSelector(
      {super.key,
      required this.select,
      required this.builder,
      this.controller,
      this.tag,
      this.id,
      this.equals});
  final R Function(T controller) select;
  final Widget Function(R value) builder;
  final T? controller;
  final String? tag;
  final Object? id;
  final bool Function(R previous, R next)? equals;

  @override
  State<GetSelector<T, R>> createState() => _SelectorState<T, R>();
}

class _SelectorState<T extends GetxController, R>
    extends State<GetSelector<T, R>> {
  T? _controller;
  Object? _id;
  Disposer? _detach;
  late R _selected;
  late final _observer =
      NotifyData(updater: _changed, disposers: [], throwException: false);

  R _read() =>
      Notifier.instance.append(_observer, () => widget.select(_controller!),
          alreadyListeningTo: _controller);

  void _changed() {
    if (!mounted) return;
    final next = _read();
    if (widget.equals?.call(_selected, next) ?? _selected == next) return;
    setState(() => _selected = next);
  }

  @override
  Widget build(BuildContext context) {
    final current = widget.controller ??
        (widget.tag == null
            ? context.maybeController<T>(watchIdentity: true)
            : null) ??
        Get.find<T>(tag: widget.tag);
    if (!identical(_controller, current) || _id != widget.id) {
      _detach?.call();
      _controller = current;
      _id = widget.id;
      _detach = _id == null
          ? current.addListener(_changed)
          : current.addListenerId(_id, _changed);
    }
    _selected = _read();
    return widget.builder(_selected);
  }

  @override
  void dispose() {
    _detach?.call();
    _observer.dispose();
    super.dispose();
  }
}
