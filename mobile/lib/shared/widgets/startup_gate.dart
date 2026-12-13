import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/motion/motion.dart';
import 'tel_iseng_bottom_nav.dart';

class StartupGate extends StatefulWidget {
  const StartupGate({super.key, required this.initialize, required this.child});

  final Future<void> Function(Future<void> firstScreenVisible) initialize;
  final Widget child;

  @override
  State<StartupGate> createState() => _StartupGateState();
}

class _StartupGateState extends State<StartupGate> {
  bool _splashHeld = true;
  bool _ready = false;
  bool _failed = false;
  final _firstScreenVisible = Completer<void>();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.deferFirstFrame();
    _start();
  }

  void _releaseSplash() {
    if (!_splashHeld) return;
    _splashHeld = false;
    WidgetsBinding.instance.allowFirstFrame();
  }

  Future<void> _start() async {
    if (_failed) setState(() => _failed = false);
    try {
      await Future<void>.microtask(
        () => widget.initialize(_firstScreenVisible.future),
      );
    } catch (error) {
      debugPrint('Startup failed: $error');
      if (!mounted) return;
      setState(() => _failed = true);
      _releaseSplash();
      return;
    }
    if (!mounted) return;
    setState(() => _ready = true);
    _releaseSplash();
    await WidgetsBinding.instance.endOfFrame;
    if (mounted) _firstScreenVisible.complete();
  }

  @override
  void dispose() {
    _releaseSplash();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnnotatedRegion<SystemUiOverlayStyle>(
    value: SystemUiOverlayStyle.dark,
    child: _ready
        ? widget.child
        : Material(
            color: Colors.white,
            child: Center(child: _waiting()),
          ),
  );

  Widget _waiting() {
    if (_failed) {
      return FilledButton(
        onPressed: _start,
        style: FilledButton.styleFrom(
          backgroundColor: const Color(0xFF005FBA),
          foregroundColor: Colors.white,
        ),
        child: const Text('Gagal memuat. Coba lagi'),
      );
    }
    return _splashHeld
        ? const SizedBox.shrink()
        : const MotionSpinner(color: SiagaLogo.blue);
  }
}
