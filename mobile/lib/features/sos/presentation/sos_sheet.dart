import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/app_data.dart';
import '../../../core/motion/motion.dart';
import '../../../core/strings/app_strings.dart';
import '../../../core/theme/app_theme.dart';
import '../data/sos_actions.dart';
import '../data/sos_contacts.dart';
import '../data/sos_message.dart';
import 'sos_contacts_screen.dart';

enum _SosPhase { idle, holding, countdown, sent }

String sosReceivedText(int count) =>
    '$count SOS diterima server dalam 24 jam terakhir.';

class SosSheet extends StatefulWidget {
  const SosSheet({
    super.key,
    this.loadCount,
    this.actions = const SosActions(),
  });

  final Future<int?> Function()? loadCount;
  final SosActions actions;

  @override
  State<SosSheet> createState() => _SosSheetState();
}

class _SosSheetState extends State<SosSheet> {
  _SosPhase _phase = _SosPhase.idle;
  double _holdProgress = 0;
  int _countdownSeconds = 5;
  int _received = 0;
  Timer? _holdTimer;
  Timer? _countdownTimer;
  SosContacts? _store;
  List<SosContact> _contacts = const [];
  String? _message;

  static const _holdDurationMs = 2000;
  static const _tickMs = 50;

  @override
  void initState() {
    super.initState();
    unawaited(_loadReceived());
    _readContacts();
  }

  void _readContacts() {
    try {
      _store = widget.actions.contacts();
      _contacts = _store!.all;
    } catch (e) {
      debugPrint('sos contacts unavailable: $e');
    }
  }

  Future<void> _manageContacts() async {
    final store = _store;
    if (store == null) return;
    await Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute<void>(
        builder: (_) => SosContactsScreen(contacts: store),
      ),
    );
    if (mounted) setState(_readContacts);
  }

  Future<void> _prepare() async {
    SosSituation situation;
    try {
      situation = await widget.actions.situation();
    } catch (e) {
      debugPrint('sos situation unavailable: $e');
      situation = const SosSituation();
    }
    if (!mounted) return;
    setState(
      () => _message = buildSosMessage(
        situation,
        now: DateTime.now(),
        name: _store?.myName ?? '',
      ),
    );
    if (_contacts.isNotEmpty) await _sendSms();
  }

  Future<void> _sendSms() => _open(
    widget.actions.sms([for (final c in _contacts) c.phone], _message!),
  );

  Future<void> _open(Future<bool> opening) async {
    if (await opening || !mounted) return;
    ScaffoldMessenger.of(context)
        .showNotice(const SnackBar(content: Text(AppStrings.sosOpenFailed)));
  }

  List<Widget> _sendActions() {
    final message = _message;
    if (message == null) {
      return const [
        Padding(
          padding: EdgeInsets.symmetric(vertical: 8),
          child: Text(
            AppStrings.sosPreparing,
            style: TextStyle(fontSize: 13.5, color: AppColors.textSecondary),
          ),
        ),
      ];
    }
    return [
      Container(
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          border: Border.all(color: AppColors.divider),
          borderRadius: BorderRadius.circular(12),
        ),
        child: SelectableText(
          message,
          style: const TextStyle(fontSize: 12.5, height: 1.4),
        ),
      ),
      const SizedBox(height: 10),
      if (_contacts.isEmpty) ...[
        const Text(
          AppStrings.sosNoContacts,
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
        ),
        TextButton(
          onPressed: _manageContacts,
          child: const Text(AppStrings.sosManageContacts),
        ),
      ] else ...[
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: _sendSms,
            icon: const Icon(Icons.sms_outlined, size: 18),
            label: const Text(AppStrings.sosSendSms),
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            for (final c in _contacts)
              ActionChip(
                label: Text('${AppStrings.sosWhatsApp} ${c.name}'),
                onPressed: () =>
                    _open(widget.actions.whatsApp(c.phone, message)),
              ),
          ],
        ),
      ],
      TextButton.icon(
        onPressed: () => _open(widget.actions.share(message)),
        icon: const Icon(Icons.share_outlined, size: 18),
        label: const Text(AppStrings.sosShare),
      ),
    ];
  }

  Future<void> _loadReceived() async {
    final load = widget.loadCount ?? AppData.instance.sync.sosCountLast24h;
    int? count;
    try {
      count = await load();
    } catch (e) {
      debugPrint('sos summary unavailable: $e');
    }
    if (!mounted || count == null) return;
    setState(() => _received = count!);
  }

  @override
  void dispose() {
    _holdTimer?.cancel();
    _countdownTimer?.cancel();
    super.dispose();
  }

  void _startHold() {
    if (_phase != _SosPhase.idle) return;
    setState(() {
      _phase = _SosPhase.holding;
      _holdProgress = 0;
    });

    var elapsed = 0;
    _holdTimer?.cancel();
    _holdTimer = Timer.periodic(const Duration(milliseconds: _tickMs), (timer) {
      elapsed += _tickMs;
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (elapsed >= _holdDurationMs) {
        timer.cancel();
        _startCountdown();
      } else {
        setState(() {
          _holdProgress = elapsed / _holdDurationMs;
        });
      }
    });
  }

  void _cancelHold() {
    if (_phase != _SosPhase.holding) return;
    _holdTimer?.cancel();
    setState(() {
      _phase = _SosPhase.idle;
      _holdProgress = 0;
    });
  }

  void _startCountdown() {
    setState(() {
      _phase = _SosPhase.countdown;
      _countdownSeconds = 5;
      _holdProgress = 1;
    });

    _countdownTimer?.cancel();
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_countdownSeconds <= 1) {
        timer.cancel();
        setState(() {
          _phase = _SosPhase.sent;
          _message = null;
        });
        unawaited(widget.actions.report());
        unawaited(_prepare());
      } else {
        setState(() {
          _countdownSeconds -= 1;
        });
      }
    });
  }

  void _cancelCountdown() {
    _countdownTimer?.cancel();
    setState(() {
      _phase = _SosPhase.idle;
      _holdProgress = 0;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Reveal(
      child: SafeArea(
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 14, 22, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppColors.dragHandle,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(height: 18),
                const Icon(
                  Icons.sos_rounded,
                  size: 40,
                  color: AppColors.iconRed,
                ),
                const SizedBox(height: 10),
                const Text(
                  AppStrings.sosTitle,
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 8),
                if (_phase == _SosPhase.idle ||
                    _phase == _SosPhase.holding) ...[
                  const Text(
                    AppStrings.sosInstruction,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13.5,
                      height: 1.4,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  TextButton.icon(
                    onPressed: _manageContacts,
                    icon: const Icon(Icons.group_outlined, size: 18),
                    label: Text(
                      '${AppStrings.sosContactCount(_contacts.length)} · ${AppStrings.sosManageContacts}',
                    ),
                  ),
                  if (_received > 0)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        sosReceivedText(_received),
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: AppColors.textMuted,
                        ),
                      ),
                    ),
                  const SizedBox(height: 20),
                  GestureDetector(
                    onTapDown: (_) => _startHold(),
                    onTapUp: (_) => _cancelHold(),
                    onTapCancel: _cancelHold,
                    child: Pressable(
                      scale: 0.98,
                      child: Container(
                        width: double.infinity,
                        height: 52,
                        decoration: BoxDecoration(
                          color: AppColors.iconRed,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            Align(
                              alignment: Alignment.centerLeft,
                              child: FractionallySizedBox(
                                widthFactor: _holdProgress,
                                heightFactor: 1,
                                child: Container(
                                  color: Colors.black.withValues(alpha: 0.2),
                                ),
                              ),
                            ),
                            Text(
                              _phase == _SosPhase.holding
                                  ? AppStrings.sosHolding
                                  : AppStrings.sosHoldButton,
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                color: Colors.white,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ] else if (_phase == _SosPhase.countdown) ...[
                  Text(
                    '${AppStrings.sosCountdownTitle} $_countdownSeconds...',
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: AppColors.iconRed,
                    ),
                  ),
                  const SizedBox(height: 18),
                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: OutlinedButton(
                      onPressed: _cancelCountdown,
                      child: const Text(AppStrings.sosCancel),
                    ),
                  ),
                ] else ...[
                  const Text(
                    AppStrings.sosSentTitle,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    AppStrings.sosSentDesc,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13.5,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 14),
                  ..._sendActions(),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: OutlinedButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text(AppStrings.close),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
