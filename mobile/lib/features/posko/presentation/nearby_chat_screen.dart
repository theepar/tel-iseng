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
    return Scaffold(
      appBar: AppBar(
        title: const Text('Chat Bluetooth'),
        actions: [
          if (_supported)
            IconButton(
              tooltip: 'Pengaturan Bluetooth',
              onPressed: _openSettings,
              icon: const Icon(Icons.bluetooth),
            ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                controller: _controller,
                padding: const EdgeInsets.fromLTRB(18, 12, 18, 16),
                children: [
                  if (!_loaded) const LinearProgressIndicator(),
                  if (_loaded && !_supported)
                    const Text('Bluetooth tidak tersedia di perangkat ini.'),
                  if (_supported && !_allowed)
                    FilledButton.tonal(
                      onPressed: _requestPermission,
                      child: const Text('Izinkan perangkat sekitar'),
                    ),
                  if (_allowed && !_enabled)
                    FilledButton.tonal(
                      onPressed: _openSettings,
                      child: const Text('Nyalakan Bluetooth'),
                    ),
                  if (_enabled && _devices.isEmpty) ...[
                    const Text(
                      'Pasangkan kedua HP dari pengaturan Bluetooth, lalu buka Chat Bluetooth di keduanya.',
                    ),
                    const SizedBox(height: 12),
                    FilledButton.tonal(
                      onPressed: _openSettings,
                      child: const Text('Pasangkan perangkat'),
                    ),
                  ],
                  if (_enabled && _devices.isNotEmpty) ...[
                    Text(status),
                    const SizedBox(height: 12),
                    if (_link == _Link.idle) ...[
                      DropdownButtonFormField<String>(
                        key: ValueKey(_peer),
                        initialValue: _peer,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Perangkat pasangan',
                        ),
                        items: [
                          for (final MapEntry(:key, :value) in _devices.entries)
                            DropdownMenuItem(value: key, child: Text(value)),
                        ],
                        onChanged: (value) => setState(() {
                          _peer = value;
                          _error = null;
                          _draft.clear();
                        }),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        children: [
                          FilledButton.tonal(
                            onPressed: connectable
                                ? () => _openLink('listen')
                                : null,
                            child: const Text('Tunggu sambungan'),
                          ),
                          FilledButton(
                            onPressed: connectable
                                ? () => _openLink('connect')
                                : null,
                            child: const Text('Sambungkan'),
                          ),
                        ],
                      ),
                    ] else
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton(
                          onPressed: _sending ? null : _disconnect,
                          child: Text(
                            _link == _Link.connected
                                ? 'Putus sambungan'
                                : 'Batal',
                          ),
                        ),
                      ),
                  ],
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Text(
                        _error!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                  for (final message in messages)
                    Align(
                      alignment: message.outgoing
                          ? Alignment.centerRight
                          : Alignment.centerLeft,
                      child: Container(
                        margin: const EdgeInsets.only(top: 8),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        constraints: const BoxConstraints(maxWidth: 320),
                        decoration: BoxDecoration(
                          color: message.outgoing
                              ? const Color(0xFFDCEEFF)
                              : AppColors.surfaceWhite,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: AppColors.divider),
                        ),
                        child: SelectableText(message.text),
                      ),
                    ),
                ],
              ),
            ),
            if (_link == _Link.connected)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 10, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _draft,
                        maxLength: 500,
                        maxLines: 3,
                        minLines: 1,
                        enabled: !_sending,
                        decoration: const InputDecoration(
                          hintText: 'Tulis pesan',
                          counterText: '',
                        ),
                      ),
                    ),
                    IconButton.filled(
                      tooltip: 'Kirim pesan',
                      onPressed: _sending ? null : _send,
                      icon: const Icon(Icons.send_rounded),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
