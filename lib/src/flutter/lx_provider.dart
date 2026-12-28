import 'package:flutter/widgets.dart';

import 'package:logixa_state/core.dart';
import 'package:logixa_state/src/flutter/lx_scope.dart';

/// Injects an externally created store (or lazily built one) into the widget
/// tree, mirroring provider-style ergonomics while preserving `LxScope`
/// ownership semantics.
class LxProvider<T extends LxDisposable> extends StatelessWidget {
  /// Creates a provider that lazily builds its store with [create] the first
  /// time a descendant looks it up, and disposes it when the provider unmounts.
  const LxProvider({
    required T Function(BuildContext context) create,
    required this.child,
    bool lazy = true,
    super.key,
  }) : _create = create,
       _value = null,
       _lazy = lazy;

  /// Creates a provider forwarding [value] to descendants without disposing it
  /// when removed from the tree.
  const LxProvider.value({
    required T value,
    required this.child,
    super.key,
  }) : _value = value,
       _create = null,
       _lazy = false;

  final T? _value;
  final T Function(BuildContext context)? _create;
  final bool _lazy;

  /// Subtree that can access the provided store.
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final create = _create;
    if (create != null) {
      return LxScope<T>(
        create: create,
        lazy: _lazy,
        child: child,
      );
    }
    final value = _value;
    if (value == null) {
      throw FlutterError('LxProvider<$T> requires either create or value.');
    }
    return LxScope<T>.value(value: value, child: child);
  }
}
