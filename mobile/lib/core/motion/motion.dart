import 'package:flutter/material.dart';

import '../storage/local_store.dart';

class Motion extends ChangeNotifier {
  Motion._();

  static final Motion instance = Motion._();

  static const String storageKey = 'settings.animations';

  LocalStore? _store;
  bool _preference = true;

  bool get preference => _preference;

  bool get enabled => _preference && !_systemDisabled;

  bool get _systemDisabled => WidgetsBinding
      .instance
      .platformDispatcher
      .accessibilityFeatures
      .disableAnimations;

  AnimationStyle? get overlayStyle =>
      enabled ? null : AnimationStyle.noAnimation;

  static Duration d(Duration base) => instance.enabled ? base : Duration.zero;

  void load(LocalStore store) {
    _store = store;
    final saved = store.getBool(storageKey, true);
    if (saved == _preference) return;
    _preference = saved;
    notifyListeners();
  }

  Future<void> setEnabled(bool value) async {
    if (value == _preference) return;
    _preference = value;
    notifyListeners();
    await _store?.setBool(storageKey, value);
  }

  @visibleForTesting
  void reset() {
    _store = null;
    _preference = true;
    notifyListeners();
  }
}

class MotionPageTransitionsBuilder extends PageTransitionsBuilder {
  const MotionPageTransitionsBuilder();

  static const PageTransitionsBuilder _delegate =
      FadeForwardsPageTransitionsBuilder();
  static const Duration _duration = Duration(milliseconds: 320);

  @override
  Duration get transitionDuration => Motion.d(_duration);

  @override
  Duration get reverseTransitionDuration => Motion.d(_duration);

  @override
  DelegatedTransitionBuilder? get delegatedTransition =>
      Motion.instance.enabled ? _delegate.delegatedTransition : null;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (!Motion.instance.enabled) return child;
    return _delegate.buildTransitions<T>(
      route,
      context,
      animation,
      secondaryAnimation,
      child,
    );
  }
}

class FadeIndexedStack extends StatefulWidget {
  const FadeIndexedStack({
    super.key,
    required this.index,
    required this.children,
  });

  final int index;
  final List<Widget> children;

  @override
  State<FadeIndexedStack> createState() => _FadeIndexedStackState();
}

class _FadeIndexedStackState extends State<FadeIndexedStack>
    with SingleTickerProviderStateMixin {
  static const Duration _duration = Duration(milliseconds: 180);

  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: _duration,
    value: 1,
  );
  late final Animation<double> _opacity = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOut,
  );

  @override
  void didUpdateWidget(FadeIndexedStack oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index == widget.index) return;
    if (!Motion.instance.enabled) {
      _controller.value = 1;
      return;
    }
    _controller.forward(from: 0);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _opacity,
      child: IndexedStack(index: widget.index, children: widget.children),
    );
  }
}

class Pressable extends StatefulWidget {
  const Pressable({super.key, required this.child, this.scale = 0.95});

  final Widget child;
  final double scale;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _down = false;

  void _set(bool value) {
    if (_down == value) return;
    setState(() => _down = value);
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => _set(true),
      onPointerUp: (_) => _set(false),
      onPointerCancel: (_) => _set(false),
      child: AnimatedScale(
        scale: _down ? widget.scale : 1,
        duration: Motion.d(const Duration(milliseconds: 90)),
        curve: Curves.easeOut,
        child: widget.child,
      ),
    );
  }
}
