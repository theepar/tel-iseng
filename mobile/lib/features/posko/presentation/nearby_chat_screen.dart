import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/app_theme.dart';

enum _Link { idle, connecting, listening, connected }

class NearbyChatScreen extends StatefulWidget {
  const NearbyChatScreen({super.key});

  @override
  State<NearbyChatScreen> createState() => _NearbyChatScreenState();
}

class _NearbyChatScreenState extends State<NearbyChatScreen>
    with WidgetsBindingObserver {
  static const _methods = MethodChannel('tel_iseng/nearby_chat');
  static const _events = EventChannel('tel_iseng/nearby_chat_events');

  final _draft = TextEditingController();
  final _controller = ScrollController();
  final _conversations = <String, List<({bool outgoing, String text})>>{};
  StreamSubscription<Object?>? _subscription;
  Map<String, String> _devices = const {};
  String? _peer;
  String? _error;
  bool _loaded = false;
  bool _supported = false;
  bool _allowed = false;
  bool _enabled = false;
  bool _sending = false;
  _Link _link = _Link.idle;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _subscription = _events.receiveBroadcastStream().listen(
      _onEvent,
      onError: (Object _) => _showError('Sambungan Bluetooth terputus.'),
    );
    unawaited(_refresh());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_refresh());
  }

  Future<void> _refresh() async {
    try {
      final info = await _methods.invokeMapMethod<Object?, Object?>('status');
      if (info == null || !mounted) return;
      final devices = info['devices'] as List? ?? const [];
      setState(() {
        _loaded = true;
        _supported = info['supported'] == true;
        _allowed = info['allowed'] == true;
        _enabled = info['enabled'] == true;
        _devices = {
          for (final device in devices.whereType<Map>())
            if (device['id'] is String && device['name'] is String)
              device['id'] as String: device['name'] as String,
        };
        if (!_devices.containsKey(_peer)) _peer = null;
      });
    } on MissingPluginException {
      if (mounted) setState(() => _loaded = true);
    } on PlatformException {
      if (mounted) setState(() => _loaded = true);
      _showError('Bluetooth belum bisa dibuka. Coba lagi.');
    }
  }

  Future<void> _requestPermission() async {
    try {
      final granted = await _methods.invokeMethod<bool>('permission');
      if (granted != true) {
        _showError('Izinkan Perangkat sekitar di pengaturan aplikasi.');
      }
      await _refresh();
    } on PlatformException {
      _showError('Izin Bluetooth belum tersedia.');
    }
  }

  Future<void> _openSettings() async {
    try {
      await _methods.invokeMethod<void>('settings');
    } on PlatformException {
      _showError('Buka pengaturan Bluetooth dari menu perangkat.');
    }
  }

  Future<void> _pickPeer() async {
    if (_devices.isEmpty || _link != _Link.idle) return;
    final picked = await showModalBottomSheet<String>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      backgroundColor: AppColors.surfaceWhite,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => _PeerPickerSheet(devices: _devices, selectedId: _peer),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _peer = picked;
      _error = null;
      _draft.clear();
    });
  }

  Future<void> _openLink(String method) async {
    final peer = _peer;
    if (peer == null || _link != _Link.idle) return;
    setState(() {
      _link = _Link.connecting;
      _error = null;
    });
    try {
      await _methods.invokeMethod<void>(method, {'id': peer});
    } on PlatformException {
      if (!mounted) return;
      setState(() => _link = _Link.idle);
      _showError(
        'Perangkat belum bisa disambungkan. Periksa Bluetooth di kedua HP.',
      );
      unawaited(_refresh());
    }
  }

  Future<void> _disconnect() async {
    try {
      await _methods.invokeMethod<void>('disconnect');
    } on PlatformException {
      _showError('Sambungan belum bisa ditutup. Coba lagi.');
      return;
    }
    if (!mounted) return;
    setState(() => _link = _Link.idle);
    await _refresh();
  }

  void _onEvent(Object? event) {
    if (!mounted || event is! Map) return;
    switch (event['type']) {
      case 'listening':
        setState(() => _link = _Link.listening);
      case 'connected':
        setState(() {
          _link = _Link.connected;
          _error = null;
        });
      case 'message':
        final peer = _peer;
        final text = event['text'];
        if (peer != null && text is String) _add(peer, text, outgoing: false);
      case 'disconnected':
        final previous = _link;
        setState(() => _link = _Link.idle);
        _showError(
          previous == _Link.connected
              ? 'Sambungan terputus.'
              : 'Sambungan gagal. Dekatkan kedua HP, lalu coba lagi.',
        );
        unawaited(_refresh());
    }
  }

  void _showError(String message) {
    if (mounted) setState(() => _error = message);
  }

  void _add(String peer, String text, {required bool outgoing}) {
    setState(() {
      final messages = _conversations.putIfAbsent(peer, () => []);
      messages.add((text: text, outgoing: outgoing));
      if (messages.length > 100) messages.removeAt(0);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_controller.hasClients) {
        _controller.jumpTo(_controller.position.maxScrollExtent);
      }
    });
  }

  Future<void> _send() async {
    final text = _draft.text.trim();
    final peer = _peer;
    if (text.isEmpty || peer == null || _link != _Link.connected || _sending) {
      return;
    }
    setState(() => _sending = true);
    try {
      await _methods.invokeMethod<void>('send', {'text': text});
      if (!mounted) return;
      _draft.clear();
      _add(peer, text, outgoing: true);
    } on PlatformException {
      _showError('Pesan gagal dikirim. Teks tetap ada di kolom pesan.');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_subscription?.cancel());
    _draft.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final messages = _conversations[_peer] ?? const [];
    final connectable = _peer != null && _link == _Link.idle;
    final status = switch (_link) {
      _Link.idle => 'Pilih HP yang sudah dipasangkan.',
      _Link.connecting => 'Membuka sambungan…',
      _Link.listening => 'Menunggu. Ketuk Sambungkan di HP satunya.',
      _Link.connected => 'Terhubung ke ${_devices[_peer] ?? 'perangkat'}',
    };
    final statusColor = switch (_link) {
      _Link.connected => const Color(0xFF047857),
      _Link.connecting || _Link.listening => AppColors.primaryBlue,
      _Link.idle => AppColors.textSecondary,
    };
    final statusBg = switch (_link) {
      _Link.connected => const Color(0xFFECFDF5),
      _Link.connecting || _Link.listening => const Color(0xFFEFF6FF),
      _Link.idle => const Color(0xFFF1F5F9),
    };

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        backgroundColor: AppColors.surfaceWhite,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        titleSpacing: 0,
        title: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Chat Bluetooth',
              style: TextStyle(
                fontSize: 16.5,
                fontWeight: FontWeight.w800,
                color: AppColors.textPrimary,
              ),
            ),
            Text(
              'Obrolan langsung tanpa internet',
              style: TextStyle(fontSize: 12, color: AppColors.textMuted),
            ),
          ],
        ),
        actions: [
          if (_supported)
            IconButton(
              tooltip: 'Pengaturan Bluetooth',
              onPressed: _openSettings,
              icon: const Icon(Icons.bluetooth, color: AppColors.primaryBlue),
            ),
        ],
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1, thickness: 1, color: AppColors.divider),
        ),
      ),
      body: Column(
        children: [
          const _BluetoothNote(),
          Expanded(
            child: ListView(
              controller: _controller,
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
              children: [
                if (!_loaded)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 12),
                    child: ClipRRect(
                      borderRadius: BorderRadius.all(Radius.circular(4)),
                      child: LinearProgressIndicator(minHeight: 4),
                    ),
                  ),
                if (_loaded && !_supported)
                  const _SetupCard(
                    icon: Icons.bluetooth_disabled,
                    title: 'Bluetooth tidak tersedia',
                    body: 'Perangkat ini tidak mendukung sambungan Bluetooth.',
                  ),
                if (_supported && !_allowed)
                  _SetupCard(
                    icon: Icons.security_outlined,
                    title: 'Izin perangkat sekitar diperlukan',
                    body: 'Berikan izin agar SIAGA bisa mencari HP pasangan di dekat Anda.',
                    action: FilledButton.icon(
                      onPressed: _requestPermission,
                      icon: const Icon(Icons.check_circle_outline, size: 18),
                      label: const Text('Izinkan perangkat sekitar'),
                    ),
                  ),
                if (_allowed && !_enabled)
                  _SetupCard(
                    icon: Icons.bluetooth_disabled_outlined,
                    title: 'Bluetooth belum menyala',
                    body: 'Aktifkan Bluetooth untuk menyambung dan mengirim pesan di posko.',
                    action: FilledButton.icon(
                      onPressed: _openSettings,
                      icon: const Icon(Icons.bluetooth, size: 18),
                      label: const Text('Nyalakan Bluetooth'),
                    ),
                  ),
                if (_enabled && _devices.isEmpty)
                  _SetupCard(
                    icon: Icons.devices_other_outlined,
                    title: 'Belum ada perangkat pasangan',
                    body: 'Pasangkan kedua HP dari pengaturan Bluetooth, lalu buka Chat Bluetooth di keduanya.',
                    action: OutlinedButton.icon(
                      onPressed: _openSettings,
                      icon: const Icon(Icons.settings_bluetooth, size: 18),
                      label: const Text('Pasangkan perangkat'),
                    ),
                  ),
                if (_enabled && _devices.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: AppColors.surfaceWhite,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(
                        color: _link == _Link.connected
                            ? const Color(0xFFA7F3D0)
                            : AppColors.divider,
                      ),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x080F172A),
                          blurRadius: 10,
                          offset: Offset(0, 2),
                        ),
                      ],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: statusBg,
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    _link == _Link.connected
                                        ? Icons.bluetooth_connected
                                        : Icons.bluetooth_searching,
                                    size: 15,
                                    color: statusColor,
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    status,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w700,
                                      color: statusColor,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        if (_link == _Link.idle) ...[
                          _PeerSelectorTile(
                            selectedName: _peer == null
                                ? null
                                : _devices[_peer],
                            onTap: _pickPeer,
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                flex: 6,
                                child: SizedBox(
                                  height: 46,
                                  child: OutlinedButton.icon(
                                    style: OutlinedButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                      ),
                                    ),
                                    onPressed: connectable
                                        ? () => _openLink('listen')
                                        : null,
                                    icon: const Icon(
                                      Icons.hearing_outlined,
                                      size: 17,
                                    ),
                                    label: const Text(
                                      'Tunggu sambungan',
                                      maxLines: 1,
                                      style: TextStyle(fontSize: 13),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                flex: 5,
                                child: SizedBox(
                                  height: 46,
                                  child: FilledButton.icon(
                                    style: FilledButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                      ),
                                    ),
                                    onPressed: connectable
                                        ? () => _openLink('connect')
                                        : null,
                                    icon: const Icon(Icons.link, size: 17),
                                    label: const Text(
                                      'Sambungkan',
                                      maxLines: 1,
                                      style: TextStyle(fontSize: 13),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ] else
                          SizedBox(
                            width: double.infinity,
                            height: 44,
                            child: OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                foregroundColor: AppColors.iconRed,
                                side: const BorderSide(
                                  color: Color(0xFFFECACA),
                                ),
                              ),
                              onPressed: _sending ? null : _disconnect,
                              icon: const Icon(Icons.link_off, size: 18),
                              label: Text(
                                _link == _Link.connected
                                    ? 'Putus sambungan'
                                    : 'Batal',
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                if (_error != null)
                  Container(
                    margin: const EdgeInsets.only(top: 12),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 11,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEF2F2),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: const Color(0xFFFECACA)),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.error_outline,
                          size: 18,
                          color: AppColors.iconRed,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _error!,
                            style: const TextStyle(
                              fontSize: 13,
                              color: AppColors.iconRed,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                if (_link == _Link.connected && messages.isEmpty)
                  const Padding(
                    padding: EdgeInsets.only(top: 28),
                    child: Center(
                      child: Text(
                        'Sambungan siap. Tulis pesan untuk berkomunikasi tanpa sinyal.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 13,
                          color: AppColors.textMuted,
                        ),
                      ),
                    ),
                  ),
                for (final message in messages)
                  Align(
                    alignment: message.outgoing
                        ? Alignment.centerRight
                        : Alignment.centerLeft,
                    child: Container(
                      margin: const EdgeInsets.only(top: 10),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      constraints: const BoxConstraints(maxWidth: 300),
                      decoration: BoxDecoration(
                        color: message.outgoing
                            ? const Color(0xFFEFF6FF)
                            : AppColors.surfaceWhite,
                        borderRadius: BorderRadius.only(
                          topLeft: const Radius.circular(16),
                          topRight: const Radius.circular(16),
                          bottomLeft: Radius.circular(
                            message.outgoing ? 16 : 4,
                          ),
                          bottomRight: Radius.circular(
                            message.outgoing ? 4 : 16,
                          ),
                        ),
                        border: Border.all(
                          color: message.outgoing
                              ? const Color(0xFFBFDBFE)
                              : AppColors.divider,
                        ),
                      ),
                      child: SelectableText(
                        message.text,
                        style: const TextStyle(
                          fontSize: 14,
                          height: 1.35,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (_link == _Link.connected)
            Material(
              color: AppColors.surfaceWhite,
              elevation: 6,
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _draft,
                          maxLength: 500,
                          maxLines: 3,
                          minLines: 1,
                          enabled: !_sending,
                          textCapitalization: TextCapitalization.sentences,
                          decoration: InputDecoration(
                            hintText: 'Tulis pesan',
                            counterText: '',
                            filled: true,
                            fillColor: const Color(0xFFF1F5F9),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 10,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(22),
                              borderSide: BorderSide.none,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      IconButton.filled(
                        tooltip: 'Kirim pesan',
                        onPressed: _sending ? null : _send,
                        icon: const Icon(Icons.send_rounded, size: 20),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _BluetoothNote extends StatelessWidget {
  const _BluetoothNote();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      color: const Color(0xFFEFF6FF),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
      child: const Row(
        children: [
          Icon(
            Icons.bluetooth_connected,
            size: 16,
            color: AppColors.primaryBlue,
          ),
          SizedBox(width: 8),
          Expanded(
            child: Text(
              'Terhubung langsung antar perangkat yang dipasangkan tanpa kuota atau sinyal seluler.',
              style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
            ),
          ),
        ],
      ),
    );
  }
}

class _SetupCard extends StatelessWidget {
  const _SetupCard({
    required this.icon,
    required this.title,
    required this.body,
    this.action,
  });

  final IconData icon;
  final String title;
  final String body;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppColors.surfaceWhite,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: const Color(0xFFEFF6FF),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: AppColors.primaryBlue, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            body,
            style: const TextStyle(
              fontSize: 13.5,
              height: 1.4,
              color: AppColors.textSecondary,
            ),
          ),
          if (action != null) ...[
            const SizedBox(height: 14),
            SizedBox(width: double.infinity, height: 46, child: action!),
          ],
        ],
      ),
    );
  }
}

class _PeerSelectorTile extends StatelessWidget {
  const _PeerSelectorTile({required this.selectedName, required this.onTap});

  final String? selectedName;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final hasSelection = selectedName != null && selectedName!.isNotEmpty;
    return Material(
      color: const Color(0xFFF8FAFC),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: hasSelection ? AppColors.primaryBlue : AppColors.divider,
              width: hasSelection ? 1.4 : 1,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: hasSelection
                      ? const Color(0xFFEFF6FF)
                      : const Color(0xFFE2E8F0),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(
                  hasSelection
                      ? Icons.smartphone_rounded
                      : Icons.devices_other_rounded,
                  size: 20,
                  color: hasSelection
                      ? AppColors.primaryBlue
                      : AppColors.textSecondary,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Perangkat pasangan',
                      style: TextStyle(
                        fontSize: hasSelection ? 11.5 : 14,
                        fontWeight: hasSelection
                            ? FontWeight.w600
                            : FontWeight.w600,
                        color: hasSelection
                            ? AppColors.textMuted
                            : AppColors.textPrimary,
                      ),
                    ),
                    if (hasSelection) ...[
                      const SizedBox(height: 2),
                      Text(
                        selectedName!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ] else ...[
                      const SizedBox(height: 2),
                      const Text(
                        'Ketuk untuk memilih HP terpasang',
                        style: TextStyle(
                          fontSize: 12,
                          color: AppColors.textMuted,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const Icon(
                Icons.keyboard_arrow_down_rounded,
                color: AppColors.textSecondary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PeerPickerSheet extends StatelessWidget {
  const _PeerPickerSheet({required this.devices, required this.selectedId});

  final Map<String, String> devices;
  final String? selectedId;

  @override
  Widget build(BuildContext context) {
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(18, 0, 18, 18 + bottomPad),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Pilih Perangkat Pasangan',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              'Pilih HP yang sudah dipasangkan lewat Bluetooth perangkat.',
              style: TextStyle(fontSize: 12.5, color: AppColors.textMuted),
            ),
            const SizedBox(height: 14),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 320),
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: devices.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (ctx, i) {
                  final entry = devices.entries.elementAt(i);
                  final selected = entry.key == selectedId;
                  return Material(
                    color: selected
                        ? const Color(0xFFEFF6FF)
                        : const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(14),
                    child: InkWell(
                      onTap: () => Navigator.of(ctx).pop(entry.key),
                      borderRadius: BorderRadius.circular(14),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: selected
                                ? AppColors.primaryBlue
                                : AppColors.divider,
                            width: selected ? 1.4 : 1,
                          ),
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 36,
                              height: 36,
                              decoration: BoxDecoration(
                                color: selected
                                    ? AppColors.primaryBlue
                                    : const Color(0xFFE2E8F0),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Icon(
                                Icons.bluetooth_rounded,
                                size: 19,
                                color: selected
                                    ? Colors.white
                                    : AppColors.textSecondary,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                entry.value,
                                style: TextStyle(
                                  fontSize: 14.5,
                                  fontWeight: selected
                                      ? FontWeight.w700
                                      : FontWeight.w600,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                            ),
                            if (selected)
                              const Icon(
                                Icons.check_circle_rounded,
                                color: AppColors.primaryBlue,
                                size: 20,
                              ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
