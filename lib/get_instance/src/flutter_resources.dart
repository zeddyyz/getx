import 'package:flutter/widgets.dart';

import 'lifecycle.dart';

/// Create Flutter resources owned by this controller or service. Store each
/// result in a field so that rebuilding the view does not reallocate it.
extension FlutterResources on GetLifeCycleMixin {
  T _createResource<T extends ChangeNotifier>(T Function() create) {
    if (isClosed) throw StateError('Cannot create resources after close.');
    return own(create(), (value) => value.dispose());
  }

  TextEditingController textController({String? text}) =>
      _createResource(() => TextEditingController(text: text));

  FocusNode focusNode({
    String? debugLabel,
    bool canRequestFocus = true,
    bool skipTraversal = false,
  }) =>
      _createResource(() => FocusNode(
            debugLabel: debugLabel,
            canRequestFocus: canRequestFocus,
            skipTraversal: skipTraversal,
          ));

  ScrollController scrollController({
    double initialScrollOffset = 0,
    bool keepScrollOffset = true,
    String? debugLabel,
  }) =>
      _createResource(() => ScrollController(
            initialScrollOffset: initialScrollOffset,
            keepScrollOffset: keepScrollOffset,
            debugLabel: debugLabel,
          ));
}
