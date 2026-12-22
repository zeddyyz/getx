import 'lifecycle.dart';

/// Compatibility for the first lifecycle preview. Cleanup helpers now live
/// directly on every GetLifeCycleMixin, including controllers and services.
mixin Cleanup on GetLifeCycleMixin {}
