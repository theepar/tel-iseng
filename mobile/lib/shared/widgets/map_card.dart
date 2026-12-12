import 'package:flutter/widgets.dart';

import '../../core/motion/motion.dart';

/// Keep the previous card on screen only long enough to animate it away.
class MapCardTransition extends StatelessWidget {
  const MapCardTransition({super.key, required this.child});

  final Widget? child;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Motion.instance,
      builder: (context, _) {
        if (!Motion.instance.enabled) return child ?? const SizedBox.shrink();
        // AnimatedSwitcher skips the first child on mount.
        return Reveal(
          offset: 24,
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 260),
            reverseDuration: const Duration(milliseconds: 180),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeOutQuad,
            layoutBuilder: _layout,
            transitionBuilder: _transition,
            child: child,
          ),
        );
      },
    );
  }

  static Widget _layout(Widget? current, List<Widget> previous) {
    if (current == null && previous.isEmpty) return const SizedBox.shrink();
    return Stack(
      alignment: Alignment.bottomCenter,
      clipBehavior: Clip.none,
      children: [
        for (final card in [...previous, ?current])
          IgnorePointer(
            key: card.key,
            ignoring: card != current,
            child: ExcludeSemantics(excluding: card != current, child: card),
          ),
      ],
    );
  }

  static Widget _transition(Widget child, Animation<double> animation) {
    return FadeTransition(
      opacity: animation,
      child: SlideTransition(
        position: Tween(
          begin: const Offset(0, 0.20),
          end: Offset.zero,
        ).animate(animation),
        child: ScaleTransition(
          alignment: Alignment.bottomCenter,
          scale: Tween(begin: 0.97, end: 1.0).animate(animation),
          child: child,
        ),
      ),
    );
  }
}

/// Own drag updates here so the map and card contents stay out of the drag loop.
class MapCardDrag extends StatefulWidget {
  const MapCardDrag({
    super.key,
    required this.child,
    this.onExpand,
    this.onCollapse,
    this.onDismiss,
  });

  final Widget child;
  final VoidCallback? onExpand;
  final VoidCallback? onCollapse;
  final VoidCallback? onDismiss;

  @override
  State<MapCardDrag> createState() => _MapCardDragState();
}

class _MapCardDragState extends State<MapCardDrag> {
  double _offset = 0;
  bool _dragging = false;

  void _reset() => setState(() {
    _dragging = false;
    _offset = 0;
  });

  void _release(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    if (_offset < -36 || velocity < -150) {
      widget.onExpand?.call();
    } else if (_offset > 48 || velocity > 150) {
      if (widget.onCollapse == null && widget.onDismiss != null) {
        // Keep the release position while the outgoing card fades away.
        widget.onDismiss!();
        return;
      }
      widget.onCollapse?.call();
    }
    _reset();
  }

  @override
  Widget build(BuildContext context) {
    final canDismiss = widget.onCollapse == null && widget.onDismiss != null;
    final resistance = _offset < 0
        ? 0.28
        : canDismiss
        ? 1.0
        : 0.42;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onVerticalDragStart: (_) => setState(() => _dragging = true),
      onVerticalDragUpdate: (details) => setState(() {
        _offset = (_offset + details.delta.dy).clamp(-120.0, 220.0);
      }),
      onVerticalDragEnd: _release,
      onVerticalDragCancel: _reset,
      child: VerticalDragFeedback(
        offset: _offset * resistance,
        dragging: _dragging,
        child: widget.child,
      ),
    );
  }
}
