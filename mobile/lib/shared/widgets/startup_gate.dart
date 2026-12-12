import 'dart:async';
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/motion/motion.dart';
import '../../core/strings/app_strings.dart';
import 'tel_iseng_bottom_nav.dart';

/// Mount the navigator only after local data and launch actions are ready.
class StartupGate extends StatefulWidget {
  const StartupGate({super.key, required this.initialize, required this.child});

  /// Only background tasks may await the first screen inside initialization.
  final Future<void> Function(Future<void> firstScreenVisible) initialize;
  final Widget child;

  static const slowStart = Duration(milliseconds: 900);

  @override
  State<StartupGate> createState() => _StartupGateState();
}

class _StartupGateState extends State<StartupGate>
    with SingleTickerProviderStateMixin {
  late final _timeline = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 700),
  );
  Timer? _slowTimer;
  bool _slow = false;
  bool _ready = false;
  bool _failed = false;
  bool _finished = false;
  final _firstScreenVisible = Completer<void>();

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    if (_failed) setState(() => _failed = false);
    final entrance = _timeline.animateTo(.45);
    _slow = false;
    _slowTimer?.cancel();
    _slowTimer = Timer(StartupGate.slowStart, () => _slow = true);
    try {
      await Future<void>.microtask(
        () => widget.initialize(_firstScreenVisible.future),
      );
    } catch (error) {
      _slowTimer?.cancel();
      debugPrint('Startup failed: $error');
      if (mounted) setState(() => _failed = true);
      return;
    }
    _slowTimer?.cancel();
    if (!mounted) return;
    setState(() {
      _ready = true;
      _finished = _slow || !Motion.instance.enabled;
    });
    if (!_finished) {
      await entrance;
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      await _timeline.forward();
      if (!mounted) return;
      setState(() => _finished = true);
    }
    await WidgetsBinding.instance.endOfFrame;
    if (mounted) _firstScreenVisible.complete();
  }

  @override
  void dispose() {
    _slowTimer?.cancel();
    _timeline.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      if (_ready)
        ExcludeSemantics(
          excluding: !_finished,
          child: AnnotatedRegion<SystemUiOverlayStyle>(
            value: SystemUiOverlayStyle.dark,
            child: IgnorePointer(ignoring: !_finished, child: widget.child),
          ),
        ),
      if (!_finished)
        AnimatedBuilder(
          key: const ValueKey('startup-screen'),
          animation: Listenable.merge([_timeline, Motion.instance]),
          builder: (context, _) => _LaunchView(
            time: Motion.instance.enabled ? _timeline.value : .45,
            retry: _failed ? _start : null,
          ),
        ),
    ],
  );
}

class _LaunchView extends StatelessWidget {
  const _LaunchView({required this.time, required this.retry});

  final double time;
  final VoidCallback? retry;

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    final bottom = MediaQuery.paddingOf(context).bottom;
    final compact = screen.height < 480;
    final enter = const Interval(
      0,
      .40,
      curve: Curves.easeOutCubic,
    ).transform(time);
    final travel = const Interval(
      .45,
      .86,
      curve: Curves.easeInOutCubic,
    ).transform(time);
    final reveal = const Interval(
      .75,
      .99,
      curve: Curves.easeInOut,
    ).transform(time);
    final title =
        const Interval(.08, .41, curve: Curves.easeOut).transform(time) *
        (1 - const Interval(.45, .62).transform(time));
    final size = (screen.shortestSide * .36).clamp(68.0, 128.0);
    final start = screen.height * .5;
    final rest = start - (compact ? 42 : 50);
    final target =
        screen.height - bottom - TelIsengBottomNav.logoCenterFromBottom;
    final center = lerpDouble(lerpDouble(start, rest, enter), target, travel)!;
    final side = lerpDouble(size, TelIsengBottomNav.logoSize, travel)!;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Material(
        type: MaterialType.transparency,
        child: Stack(
          fit: StackFit.expand,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    SiagaLogo.blue.withValues(alpha: 1 - reveal),
                    Color.lerp(
                      SiagaLogo.blue,
                      const Color(0xFF003794),
                      enter,
                    )!.withValues(alpha: 1 - reveal),
                  ],
                ),
              ),
              child: CustomPaint(painter: _Contours(enter * (1 - reveal))),
            ),
            Positioned(
              left: 24,
              right: 24,
              top: rest + size / 2 + (compact ? 8 : 18) + 10 * (1 - title),
              height: compact ? 32 : 46,
              child: Opacity(
                opacity: title,
                child: const FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    AppStrings.appName,
                    style: TextStyle(
                      fontFamily: 'Inter',
                      fontSize: 38,
                      height: 1.1,
                      letterSpacing: 5,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              left: 16,
              right: 16,
              bottom: bottom + (compact ? 12 : screen.height * .1),
              child: Opacity(
                opacity: title,
                child: Center(
                  child: retry != null
                      ? FilledButton(
                          onPressed: retry,
                          style: FilledButton.styleFrom(
                            backgroundColor: Colors.white,
                            foregroundColor: const Color(0xFF003794),
                          ),
                          child: const Text('Gagal memuat. Coba lagi'),
                        )
                      : SizedBox(
                          width: 108,
                          child: Motion.instance.enabled
                              ? const LinearProgressIndicator(
                                  semanticsLabel: 'Menyiapkan SIAGA',
                                  minHeight: 3,
                                  borderRadius: BorderRadius.all(
                                    Radius.circular(2),
                                  ),
                                  backgroundColor: Color(0x44FFFFFF),
                                  color: Colors.white,
                                )
                              : const Text(
                                  'Menyiapkan…',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(color: Colors.white),
                                ),
                        ),
                ),
              ),
            ),
            Positioned(
              top: center - side / 2,
              left: (screen.width - side) / 2,
              child: Opacity(
                opacity: 1 - const Interval(.94, 1).transform(time),
                child: Container(
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    color: SiagaLogo.blue,
                    borderRadius: BorderRadius.circular(
                      side * (.24 + .26 * travel),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFF001E66)
                            .withValues(alpha: .27 * enter * (1 - travel)),
                        offset: const Offset(0, 10),
                        blurRadius: 28,
                      ),
                    ],
                  ),
                  child: SiagaLogo(
                    key: const ValueKey('startup-logo'),
                    size: side,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Contours extends CustomPainter {
  const _Contours(this.strength);

  final double strength;

  @override
  void paint(Canvas canvas, Size size) {
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final w = size.width;
    final h = size.height;
    for (var i = 0; i < 15; i++) {
      final t = i / 14;
      pen.color = Colors.white.withValues(alpha: (.04 + t * .12) * strength);
      final line = Path()
        ..moveTo(0, h * (.69 + .23 * t))
        ..cubicTo(
          .26 * w,
          h * (.68 + .34 * t),
          .27 * w,
          h * (.93 + .12 * t),
          .61 * w,
          h * (.80 + .26 * t),
        )
        ..cubicTo(
          .82 * w,
          h * (.72 + .31 * t),
          .76 * w,
          h * (.63 + .30 * t),
          w,
          h * (.61 + .31 * t),
        );
      canvas.drawPath(line, pen);
    }
  }

  @override
  bool shouldRepaint(_Contours oldDelegate) => oldDelegate.strength != strength;
}
