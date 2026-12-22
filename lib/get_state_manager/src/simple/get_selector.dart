import 'package:flutter/widgets.dart';

import '../../../instance_manager.dart';
import 'controller_scope.dart';
import 'get_controllers.dart';
import 'list_notifier.dart';

/// Rebuild only when a projection changes. Supports update(), IDs and
/// reactive reads. Return immutable values, or supply a custom comparator.
/// A global spawn is cached for this element until replacement or unmount.
/// Explicit controllers and instances obtained from a local owner are borrowed.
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
  Object? _spawnRegistration;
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
    final supplied = widget.controller ??
        (widget.tag == null
            ? context.maybeController<T>(watchIdentity: true)
            : null);
    final info =
        supplied == null ? Get.getInstanceInfo<T>(tag: widget.tag) : null;
    final spawn = info?.isCreate == true ? info!.registrationId : null;
    final current = supplied ??
        (spawn != null && identical(spawn, _spawnRegistration)
            ? _controller!
            : Get.find<T>(tag: widget.tag));
    final changed = !identical(_controller, current);
    if (changed || _id != widget.id) {
      _detach?.call();
      if (changed) {
        _observer.dispose();
        if (_spawnRegistration != null) _controller!.onDelete();
      }
      _controller = current;
      _id = widget.id;
      _detach = _id == null
          ? current.addListener(_changed)
          : current.addListenerId(_id, _changed);
    }
    _spawnRegistration = spawn;
    _selected = _read();
    return widget.builder(_selected);
  }

  @override
  void dispose() {
    _detach?.call();
    _observer.dispose();
    if (_spawnRegistration != null) _controller!.onDelete();
    super.dispose();
  }
}
