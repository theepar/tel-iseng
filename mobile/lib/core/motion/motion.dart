import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../storage/local_store.dart';

class Motion extends ChangeNotifier with WidgetsBindingObserver {
  Motion._() {
    WidgetsBinding.instance.addObserver(this);
  }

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

  static Key? toggleKey(Object value) =>
      instance.enabled ? null : ValueKey(value);

  static Duration d(Duration base) => instance.enabled ? base : Duration.zero;
  static Duration get selectionDuration => d(const Duration(milliseconds: 180));

  static ChipAnimationStyle? get chipStyle => instance.enabled
      ? null
      : ChipAnimationStyle(
          enableAnimation: AnimationStyle.noAnimation,
          selectAnimation: AnimationStyle.noAnimation,
          avatarDrawerAnimation: AnimationStyle.noAnimation,
          deleteDrawerAnimation: AnimationStyle.noAnimation,
        );

  static Widget buttonContent(
    BuildContext context,
    Set<WidgetState> states,
    Widget? child,
  ) => _PressScale(
    pressed:
        states.contains(WidgetState.pressed) &&
        !states.contains(WidgetState.disabled),
    scale: 0.96,
    child: child ?? const SizedBox.shrink(),
  );

  @override
  void didChangeAccessibilityFeatures() => notifyListeners();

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
  static const Duration _duration = Duration(milliseconds: 240);

  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: _duration,
    value: 1,
  );
  late final Animation<double> _opacity = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOut,
  );
  late final Animation<Offset> _slide = Tween(
    begin: const Offset(0, 0.025),
    end: Offset.zero,
  ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic));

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
      child: SlideTransition(
        position: _slide,
        child: IndexedStack(index: widget.index, children: widget.children),
      ),
    );
  }
}

class Pressable extends StatefulWidget {
  const Pressable({
    super.key,
    required this.child,
    this.scale = 0.95,
    this.enabled = true,
  });

  final Widget child;
  final double scale;
  final bool enabled;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  int? _pointer;
  Offset _origin = Offset.zero;

  void _press(PointerDownEvent event) {
    if (!widget.enabled || !Motion.instance.enabled || _pointer != null) return;
    if ((event.buttons & kPrimaryButton) == 0) return;
    _origin = event.position;
    setState(() => _pointer = event.pointer);
  }

  void _release(PointerEvent event) {
    if (!mounted || _pointer != event.pointer) return;
    setState(() => _pointer = null);
  }

  @override
  void didUpdateWidget(Pressable oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled || !Motion.instance.enabled) _pointer = null;
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _press,
      onPointerMove: (event) {
        if ((event.position - _origin).distanceSquared >
            kTouchSlop * kTouchSlop) {
          _release(event);
        }
      },
      onPointerUp: _release,
      onPointerCancel: _release,
      child: _PressScale(
        pressed: _pointer != null,
        scale: widget.scale,
        child: widget.child,
      ),
    );
  }
}

class _PressScale extends StatelessWidget {
  const _PressScale({
    required this.pressed,
    required this.scale,
    required this.child,
  });

  final bool pressed;
  final double scale;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final activePress = pressed && Motion.instance.enabled;
    return TweenAnimationBuilder<double>(
      tween: Tween(end: activePress ? scale : 1),
      duration: Motion.d(Duration(milliseconds: activePress ? 90 : 160)),
      curve: Curves.easeOutCubic,
      child: child,
      builder: (context, value, child) =>
          Transform.scale(scale: value, transformHitTests: false, child: child),
    );
  }
}

class PressableInkWell extends StatelessWidget {
  const PressableInkWell({
    super.key,
    required this.onTap,
    required this.child,
    this.borderRadius,
    this.customBorder,
  });

  final VoidCallback? onTap;
  final Widget child;
  final BorderRadius? borderRadius;
  final ShapeBorder? customBorder;

  @override
  Widget build(BuildContext context) => Pressable(
    enabled: onTap != null,
    scale: 0.98,
    child: InkWell(
      onTap: onTap,
      borderRadius: borderRadius,
      customBorder: customBorder,
      child: child,
    ),
  );
}

class VerticalDragFeedback extends StatelessWidget {
  const VerticalDragFeedback({
    super.key,
    required this.offset,
    required this.dragging,
    required this.child,
  });

  final double offset;
  final bool dragging;
  final Widget child;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(end: offset),
    duration: dragging ? Duration.zero : Motion.selectionDuration,
    curve: Curves.easeOutCubic,
    child: child,
    builder: (context, value, child) =>
        Transform.translate(offset: Offset(0, value), child: child),
  );
}

class Reveal extends StatefulWidget {
  const Reveal({
    super.key,
    required this.child,
    this.offset = 14,
    this.delay = Duration.zero,
    this.animate = true,
  });

  final Widget child;
  final double offset;
  final Duration delay;
  final bool animate;

  static const Duration _base = Duration(milliseconds: 260);
  static const int _maxSteps = 6;
  static const int _lazyLimit = 8;

  static Duration _stagger(int index) =>
      Duration(milliseconds: 45 * math.min(index, _maxSteps));

  static List<Widget> list(List<Widget> children) => [
    for (final (index, child) in children.indexed)
      Reveal(
        key: child.key == null ? null : ValueKey(child.key),
        delay: _stagger(index),
        child: child,
      ),
  ];

  static Widget item(int index, Widget child) =>
      index < _lazyLimit ? Reveal(delay: _stagger(index), child: child) : child;

  @override
  State<Reveal> createState() => _RevealState();
}

class _RevealState extends State<Reveal> {
  late final bool _animate = Motion.instance.enabled;

  @override
  Widget build(BuildContext context) {
    if (!_animate) return widget.child;
    final total = Reveal._base + widget.delay;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: widget.animate ? 0 : 1, end: 1),
      duration: Motion.d(total),
      curve: Interval(
        widget.delay.inMilliseconds / total.inMilliseconds,
        1,
        curve: Curves.easeOutCubic,
      ),
      child: widget.child,
      builder: (context, value, child) {
        final t = Motion.instance.enabled ? value : 1.0;
        return Opacity(
          opacity: t,
          child: Transform.translate(
            offset: Offset(0, (1 - t) * widget.offset),
            child: child,
          ),
        );
      },
    );
  }
}

class MotionScope extends InheritedNotifier<Motion> {
  MotionScope({super.key, required super.child})
    : super(notifier: Motion.instance);

  static void watch(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<MotionScope>();
}

class MotionScrollBehavior extends MaterialScrollBehavior {
  const MotionScrollBehavior({required this.animate});

  final bool animate;

  @override
  Widget buildOverscrollIndicator(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) =>
      animate ? super.buildOverscrollIndicator(context, child, details) : child;

  @override
  bool shouldNotify(MotionScrollBehavior oldDelegate) =>
      oldDelegate.animate != animate;
}

class MotionSpinner extends StatelessWidget {
  const MotionSpinner({super.key, this.strokeWidth = 4, this.color});

  final double strokeWidth;
  final Color? color;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Motion.instance,
    builder: (context, _) => Motion.instance.enabled
        ? CircularProgressIndicator(strokeWidth: strokeWidth, color: color)
        : FittedBox(
            fit: BoxFit.scaleDown,
            child: Icon(
              Icons.hourglass_top,
              size: 32,
              color: color ?? Theme.of(context).colorScheme.primary,
            ),
          ),
  );
}

class MotionProgressBar extends StatelessWidget {
  const MotionProgressBar({
    super.key,
    this.value,
    this.minHeight = 4,
    this.backgroundColor,
    this.color,
    this.valueColor,
  });

  final Color? color;
  final double? value;
  final double minHeight;
  final Color? backgroundColor;
  final Animation<Color?>? valueColor;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Motion.instance,
    builder: (context, _) {
      if (value != null || Motion.instance.enabled) {
        return LinearProgressIndicator(
          value: value,
          minHeight: minHeight,
          backgroundColor: backgroundColor,
          color: color,
          valueColor: valueColor,
        );
      }
      final tint =
          valueColor?.value ?? color ?? Theme.of(context).colorScheme.primary;
      return SizedBox(
        width: double.infinity,
        height: minHeight,
        child: ColoredBox(color: tint.withValues(alpha: 0.35)),
      );
    },
  );
}

class MotionRefresh extends StatefulWidget {
  const MotionRefresh({
    super.key,
    required this.onRefresh,
    required this.child,
  });

  final RefreshCallback onRefresh;
  final Widget child;

  @override
  State<MotionRefresh> createState() => _MotionRefreshState();
}

class _MotionRefreshState extends State<MotionRefresh> {
  bool _busy = false;

  Future<void> _refresh() async {
    setState(() => _busy = true);
    try {
      await widget.onRefresh();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (Motion.instance.enabled) {
      return RefreshIndicator(onRefresh: widget.onRefresh, child: widget.child);
    }
    return Stack(
      children: [
        Positioned.fill(
          child: RefreshIndicator.noSpinner(
            onRefresh: _refresh,
            child: widget.child,
          ),
        ),
        if (_busy)
          const Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: MotionProgressBar(),
          ),
      ],
    );
  }
}

extension MotionNotice on ScaffoldMessengerState {
  void showNotice(SnackBar bar) =>
      showSnackBar(bar, snackBarAnimationStyle: Motion.instance.overlayStyle);
}

class MapCameraAnimator {
  MapCameraAnimator(this.controller, this.vsync) {
    _mapEvents = controller.mapEventStream.listen((event) {
      switch (event.source) {
        case MapEventSource.dragStart:
        case MapEventSource.onDrag:
        case MapEventSource.multiFingerGestureStart:
        case MapEventSource.onMultiFinger:
        case MapEventSource.scrollWheel:
        case MapEventSource.doubleTap:
        case MapEventSource.doubleTapHold:
        case MapEventSource.keyboard:
          _animation?.stop();
        default:
          break;
      }
    });
  }

  final MapController controller;
  final TickerProvider vsync;
  late final StreamSubscription<MapEvent> _mapEvents;
  AnimationController? _animation;
  late MapCamera _origin;
  late LatLng _target;
  late double _targetZoom;

  void zoomBy(double delta, {required double min, required double max}) {
    final camera = controller.camera;
    final moving = _animation?.isAnimating ?? false;
    final center = moving ? _target : camera.center;
    final zoom = moving ? _targetZoom : camera.zoom;
    moveTo(center, (zoom + delta).clamp(min, max));
  }

  void moveTo(LatLng center, double zoom) {
    _animation?.stop();
    if (!Motion.instance.enabled) {
      controller.move(center, zoom);
      return;
    }
    _origin = controller.camera;
    if (_origin.center == center && _origin.zoom == zoom) return;
    _target = center;
    _targetZoom = zoom;
    final animation = _animation ??= (AnimationController(
      vsync: vsync,
      duration: const Duration(milliseconds: 320),
    )..addListener(_moveCamera));
    animation.forward(from: 0);
  }

  void _moveCamera() {
    final animation = _animation!;
    if (!Motion.instance.enabled) {
      animation.stop();
      controller.move(_target, _targetZoom);
      return;
    }
    final t = Curves.easeInOutCubic.transform(animation.value);
    final start = _origin.center;
    controller.move(
      LatLng(
        start.latitude + (_target.latitude - start.latitude) * t,
        start.longitude + (_target.longitude - start.longitude) * t,
      ),
      _origin.zoom + (_targetZoom - _origin.zoom) * t,
    );
  }

  void dispose() {
    unawaited(_mapEvents.cancel());
    _animation?.dispose();
  }
}
