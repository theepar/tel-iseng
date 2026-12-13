import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/app_theme.dart';

enum _Link { idle, connecting, listening, connected }

enum _Transport { ble, wifi, classic }

class _NearbyPeer {
  const _NearbyPeer({
    required this.id,
    required this.name,
    required this.transport,
    this.rssi,
  });

  final String id;
  final String name;
  final _Transport transport;
  final int? rssi;

  static _NearbyPeer? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final name = raw['name'];
    if (id is! String || name is! String) return null;
    final transport = switch (raw['transport']) {
      'ble' => _Transport.ble,
      'wifi' => _Transport.wifi,
      _ when id.startsWith('ble:') => _Transport.ble,
      _ when id.startsWith('wifi:') => _Transport.wifi,
      _ => _Transport.classic,
    };
    final rssi = raw['rssi'] is int ? raw['rssi'] as int : null;
    return _NearbyPeer(id: id, name: name, transport: transport, rssi: rssi);
  }
}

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
  Map<String, _NearbyPeer> _devices = const {};
  String? _peer;
  String? _error;
  bool _loaded = false;
  bool _supported = false;
  bool _allowed = false;
  bool _enabled = false;
  bool _wifiSupported = false;
  bool _wifiEnabled = false;
  bool _scanning = false;
  bool _sending = false;
  _Link _link = _Link.idle;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _subscription = _events.receiveBroadcastStream().listen(
      _onEvent,
      onError: (Object _) =>
          _showError('Sambungan perangkat sekitar terputus.'),
    );
    unawaited(_refresh());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_refresh());
  }

  Map<String, _NearbyPeer> _parseDevices(Object? rawList) {
    final items = rawList is List ? rawList : const [];
    final out = <String, _NearbyPeer>{};
    for (final raw in items) {
      final parsed = _NearbyPeer.tryParse(raw);
      if (parsed != null) out[parsed.id] = parsed;
    }
    return out;
  }

  Future<void> _refresh() async {
    try {
      final info = await _methods.invokeMapMethod<Object?, Object?>('status');
      if (info == null || !mounted) return;
      final parsed = _parseDevices(info['devices']);
      setState(() {
        _loaded = true;
        _supported = info['supported'] == true;
        _allowed = info['allowed'] == true;
        _enabled = info['enabled'] == true;
        _wifiSupported = info['wifiSupported'] == true;
        _wifiEnabled = info['wifiEnabled'] == true;
        _scanning = info['scanning'] == true;
        _devices = parsed;
        if (!_devices.containsKey(_peer)) _peer = null;
      });
    } on MissingPluginException {
      if (mounted) setState(() => _loaded = true);
    } on PlatformException {
      if (mounted) setState(() => _loaded = true);
      _showError('Perangkat sekitar belum bisa dibuka. Coba lagi.');
    }
  }

  Future<void> _requestPermission() async {
    try {
      final granted = await _methods.invokeMethod<bool>('permission');
      if (granted != true) {
        _showError('Izinkan Perangkat sekitar & Wi-Fi di pengaturan aplikasi.');
      }
      await _refresh();
    } on PlatformException {
      _showError('Izin perangkat sekitar belum tersedia.');
    }
  }

  Future<void> _openSettings() async {
    try {
      await _methods.invokeMethod<void>('settings');
    } on PlatformException {
      _showError('Buka pengaturan Bluetooth dari menu perangkat.');
    }
  }

  Future<void> _openWifiSettings() async {
    try {
      await _methods.invokeMethod<void>('wifiSettings');
    } on PlatformException {
      _showError('Buka pengaturan Wi-Fi dari menu perangkat.');
    }
  }

  Future<void> _toggleScan() async {
    if (!_allowed || !_enabled || _link != _Link.idle) return;
    try {
      final next = !_scanning;
      final active = await _methods.invokeMethod<bool>('scan', {
        'enabled': next,
      });
      if (mounted) setState(() => _scanning = active == true);
    } on MissingPluginException {
      if (mounted) setState(() => _scanning = false);
    } on PlatformException {
      _showError('Pemindaian perangkat belum bisa dijalankan.');
    }
  }

  Future<void> _pickPeer() async {
    if (_devices.isEmpty || _link != _Link.idle) return;
    final picked = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useRootNavigator: true,
      showDragHandle: true,
      backgroundColor: AppColors.surfaceWhite,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => _PeerPickerSheet(
        devices: _devices,
        selectedId: _peer,
        scanning: _scanning,
        onScan: _toggleScan,
      ),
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
        'Perangkat belum bisa disambungkan. Periksa Bluetooth/Wi-Fi Direct di kedua HP.',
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
      case 'devices':
        final parsed = _parseDevices(event['devices']);
        setState(() {
          _devices = parsed;
          if (_peer != null && !_devices.containsKey(_peer)) {
            _peer = null;
          }
        });
      case 'scan_stopped':
        setState(() => _scanning = false);
      case 'listening':
        setState(() => _link = _Link.listening);
      case 'connected':
        setState(() {
          _link = _Link.connected;
          _scanning = false;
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
    final activePeer = _peer == null ? null : _devices[_peer];
    final connectable = _peer != null && _link == _Link.idle;
    final status = switch (_link) {
      _Link.idle => 'Pilih perangkat',
      _Link.connecting => 'Membuka sambungan…',
      _Link.listening => 'Menunggu. Ketuk Sambungkan di HP satunya.',
      _Link.connected => 'Terhubung ke ${activePeer?.name ?? 'perangkat'}',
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
              'Chat Sekitar Offline',
              style: TextStyle(
                fontSize: 16.5,
                fontWeight: FontWeight.w800,
                color: AppColors.textPrimary,
              ),
            ),
            Text(
              'Bluetooth BLE, Klasik & Wi-Fi Direct tanpa internet',
              style: TextStyle(fontSize: 11.5, color: AppColors.textMuted),
            ),
          ],
        ),
        actions: [
          if (_supported && _wifiSupported)
            IconButton(
              tooltip: 'Pengaturan Wi-Fi',
              onPressed: _openWifiSettings,
              icon: Icon(
                _wifiEnabled ? Icons.wifi_tethering : Icons.wifi_off_outlined,
                color: _wifiEnabled
                    ? AppColors.primaryBlue
                    : AppColors.textMuted,
              ),
            ),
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
          const _NearbyNote(),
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
                    title: 'Koneksi sekitar tidak tersedia',
                    body: 'Perangkat ini tidak mendukung Bluetooth maupun Wi-Fi Direct.',
                  ),
                if (_supported && !_allowed)
                  _SetupCard(
                    icon: Icons.security_outlined,
                    title: 'Izin perangkat sekitar diperlukan',
                    body: 'Berikan izin agar SIAGA bisa memindai HP sekitar via Bluetooth BLE maupun Wi-Fi Direct.',
                    action: FilledButton.icon(
                      onPressed: _requestPermission,
                      icon: const Icon(Icons.check_circle_outline, size: 18),
                      label: const Text('Izinkan perangkat sekitar'),
                    ),
                  ),
                if (_allowed && !_enabled)
                  _SetupCard(
                    icon: Icons.bluetooth_disabled_outlined,
                    title: 'Bluetooth / Wi-Fi belum aktif',
                    body: 'Aktifkan Bluetooth atau Wi-Fi di perangkat untuk menyambung tanpa internet.',
                    action: Row(
                      children: [
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: _openSettings,
                            icon: const Icon(Icons.bluetooth, size: 18),
                            label: const Text('Bluetooth'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: _openWifiSettings,
                            icon: const Icon(Icons.wifi, size: 18),
                            label: const Text('Wi-Fi'),
                          ),
                        ),
                      ],
                    ),
                  ),
                if (_allowed && _enabled && _devices.isEmpty)
                  _SetupCard(
                    icon: Icons.sensors_rounded,
                    title: 'Belum ada perangkat terdeteksi',
                    body: 'Pindai perangkat BLE & Wi-Fi Direct sekitar langsung dari sini, atau pilih perangkat yang sudah dipasangkan.',
                    action: Row(
                      children: [
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: _toggleScan,
                            icon: Icon(
                              _scanning
                                  ? Icons.stop_rounded
                                  : Icons.sensors_rounded,
                              size: 18,
                            ),
                            label: Text(
                              _scanning ? 'Hentikan pindai' : 'Pindai sekitar',
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: _openSettings,
                            icon: const Icon(
                              Icons.settings_bluetooth,
                              size: 18,
                            ),
                            label: const Text('Pasangkan'),
                          ),
                        ),
                      ],
                    ),
                  ),
                if (_allowed && _enabled && _devices.isNotEmpty)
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
                            Expanded(
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: Container(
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
                                            ? Icons.link_rounded
                                            : Icons.sensors_rounded,
                                        size: 15,
                                        color: statusColor,
                                      ),
                                      const SizedBox(width: 6),
                                      Flexible(
                                        child: Text(
                                          status,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w700,
                                            color: statusColor,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            if (_link == _Link.idle) ...[
                              const SizedBox(width: 8),
                              TextButton.icon(
                                style: TextButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                  ),
                                  minimumSize: const Size(0, 32),
                                ),
                                onPressed: _toggleScan,
                                icon: Icon(
                                  _scanning
                                      ? Icons.stop_circle_outlined
                                      : Icons.sensors_rounded,
                                  size: 16,
                                ),
                                label: Text(
                                  _scanning ? 'Memindai…' : 'Pindai',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 14),
                        if (_link == _Link.idle) ...[
                          _PeerSelectorTile(
                            peer: activePeer,
                            totalPeers: _devices.length,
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
                      constraints: const BoxConstraints(maxWidth: 280),
                      decoration: BoxDecoration(
                        color: message.outgoing
                            ? AppColors.primaryBlue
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
                        border: message.outgoing
                            ? null
                            : Border.all(color: AppColors.divider),
                      ),
                      child: Text(
                        message.text,
                        style: TextStyle(
                          fontSize: 14,
                          height: 1.35,
                          color: message.outgoing
                              ? Colors.white
                              : AppColors.textPrimary,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (_link == _Link.connected)
            Container(
              decoration: const BoxDecoration(
                color: AppColors.surfaceWhite,
                border: Border(top: BorderSide(color: AppColors.divider)),
              ),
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

class _NearbyNote extends StatelessWidget {
  const _NearbyNote();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      color: const Color(0xFFEFF6FF),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
      child: const Row(
        children: [
          Icon(Icons.sensors_rounded, size: 16, color: AppColors.primaryBlue),
          SizedBox(width: 8),
          Expanded(
            child: Text(
              'Mendukung Bluetooth Low Energy (BLE), Wi-Fi Direct tanpa internet, dan Bluetooth terpasang.',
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
          if (action != null) ...[const SizedBox(height: 14), action!],
        ],
      ),
    );
  }
}

class _PeerSelectorTile extends StatelessWidget {
  const _PeerSelectorTile({
    required this.peer,
    required this.totalPeers,
    required this.onTap,
  });

  final _NearbyPeer? peer;
  final int totalPeers;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final hasSelection = peer != null;
    final badge = switch (peer?.transport) {
      _Transport.ble => ('BLE', AppColors.primaryBlue, const Color(0xFFEFF6FF)),
      _Transport.wifi => (
        'Wi-Fi Direct',
        const Color(0xFF047857),
        const Color(0xFFECFDF5),
      ),
      _Transport.classic => (
        'Terpasang',
        AppColors.textSecondary,
        const Color(0xFFF1F5F9),
      ),
      null => null,
    };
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
                  switch (peer?.transport) {
                    _Transport.wifi => Icons.wifi_tethering_rounded,
                    _Transport.ble => Icons.bluetooth_searching_rounded,
                    _ => Icons.smartphone_rounded,
                  },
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
                    Row(
                      children: [
                        Text(
                          'Perangkat pasangan',
                          style: TextStyle(
                            fontSize: hasSelection ? 11.5 : 14,
                            fontWeight: FontWeight.w600,
                            color: hasSelection
                                ? AppColors.textMuted
                                : AppColors.textPrimary,
                          ),
                        ),
                        if (badge != null) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: badge.$3,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              badge.$1,
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: badge.$2,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      hasSelection
                          ? peer!.name
                          : 'Ketuk untuk memilih ($totalPeers ditemukan)',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: hasSelection ? 14.5 : 12,
                        fontWeight: hasSelection
                            ? FontWeight.w700
                            : FontWeight.w500,
                        color: hasSelection
                            ? AppColors.textPrimary
                            : AppColors.textMuted,
                      ),
                    ),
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

class _PeerPickerSheet extends StatefulWidget {
  const _PeerPickerSheet({
    required this.devices,
    required this.selectedId,
    required this.scanning,
    required this.onScan,
  });

  final Map<String, _NearbyPeer> devices;
  final String? selectedId;
  final bool scanning;
  final VoidCallback onScan;

  @override
  State<_PeerPickerSheet> createState() => _PeerPickerSheetState();
}

class _PeerPickerSheetState extends State<_PeerPickerSheet> {
  _Transport? _filter;

  @override
  Widget build(BuildContext context) {
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final filtered = widget.devices.values
        .where((p) => _filter == null || p.transport == _filter)
        .toList();

    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(18, 0, 18, 18 + bottomPad),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Pilih Perangkat Sekitar',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      SizedBox(height: 3),
                      Text(
                        'Tersedia lewat BLE, Wi-Fi Direct, maupun Bluetooth terpasang.',
                        style: TextStyle(
                          fontSize: 12,
                          color: AppColors.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                TextButton.icon(
                  onPressed: widget.onScan,
                  icon: Icon(
                    widget.scanning
                        ? Icons.stop_rounded
                        : Icons.sensors_rounded,
                    size: 16,
                  ),
                  label: Text(widget.scanning ? 'Stop' : 'Pindai'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final item in <(String, _Transport?)>[
                    ('Semua', null),
                    ('BLE', _Transport.ble),
                    ('Wi-Fi Direct', _Transport.wifi),
                    ('Terpasang', _Transport.classic),
                  ])
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(item.$1),
                        selected: _filter == item.$2,
                        selectedColor: const Color(0xFFEFF6FF),
                        side: BorderSide(
                          color: _filter == item.$2
                              ? AppColors.primaryBlue
                              : AppColors.divider,
                        ),
                        labelStyle: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: _filter == item.$2
                              ? AppColors.primaryBlue
                              : AppColors.textSecondary,
                        ),
                        onSelected: (_) => setState(() => _filter = item.$2),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 320),
              child: filtered.isEmpty
                  ? const Padding(
                      padding: EdgeInsets.symmetric(vertical: 28),
                      child: Center(
                        child: Text(
                          'Tidak ada perangkat pada filter ini.',
                          style: TextStyle(
                            fontSize: 13,
                            color: AppColors.textMuted,
                          ),
                        ),
                      ),
                    )
                  : ListView.separated(
                      shrinkWrap: true,
                      itemCount: filtered.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 8),
                      itemBuilder: (ctx, i) {
                        final peer = filtered[i];
                        final selected = peer.id == widget.selectedId;
                        final (
                          tLabel,
                          tFg,
                          tBg,
                          tIcon,
                        ) = switch (peer.transport) {
                          _Transport.ble => (
                            peer.rssi != null
                                ? 'BLE · ${peer.rssi} dBm'
                                : 'BLE',
                            AppColors.primaryBlue,
                            const Color(0xFFEFF6FF),
                            Icons.bluetooth_searching_rounded,
                          ),
                          _Transport.wifi => (
                            'Wi-Fi Direct',
                            const Color(0xFF047857),
                            const Color(0xFFECFDF5),
                            Icons.wifi_tethering_rounded,
                          ),
                          _Transport.classic => (
                            'Terpasang',
                            AppColors.textSecondary,
                            const Color(0xFFF1F5F9),
                            Icons.bluetooth_rounded,
                          ),
                        };
                        return Material(
                          color: selected
                              ? const Color(0xFFEFF6FF)
                              : const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(14),
                          child: InkWell(
                            onTap: () => Navigator.of(ctx).pop(peer.id),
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
                                      tIcon,
                                      size: 19,
                                      color: selected
                                          ? Colors.white
                                          : AppColors.textSecondary,
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          peer.name,
                                          style: TextStyle(
                                            fontSize: 14.5,
                                            fontWeight: selected
                                                ? FontWeight.w700
                                                : FontWeight.w600,
                                            color: AppColors.textPrimary,
                                          ),
                                        ),
                                        const SizedBox(height: 3),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 7,
                                            vertical: 2,
                                          ),
                                          decoration: BoxDecoration(
                                            color: tBg,
                                            borderRadius: BorderRadius.circular(
                                              6,
                                            ),
                                          ),
                                          child: Text(
                                            tLabel,
                                            style: TextStyle(
                                              fontSize: 10.5,
                                              fontWeight: FontWeight.w700,
                                              color: tFg,
                                            ),
                                          ),
                                        ),
                                      ],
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
