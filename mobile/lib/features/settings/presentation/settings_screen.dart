import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/app_data.dart';
import '../../../core/models/models.dart';
import '../../../core/network/api_client.dart';
import '../../../core/notifications/simulation_schedule.dart';
import '../../../core/utils/format.dart';
import '../../../core/strings/app_strings.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/motion/motion.dart';
import '../../../core/tiles/offline_tiles.dart';
import '../../../core/tiles/tile_policy.dart';
import 'usage_guide_screen.dart';
import 'accessibility_screen.dart';

class _EmergencyContact {
  const _EmergencyContact({
    required this.name,
    required this.category,
    required this.phone,
    required this.supportsSmsSos,
    required this.icon,
    required this.iconColor,
    required this.iconBg,
  });

  final String name;
  final String category;
  final String phone;
  final bool supportsSmsSos;
  final IconData icon;
  final Color iconColor;
  final Color iconBg;
}

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, this.embedded = false});

  final bool embedded;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final TextEditingController _checklistController = TextEditingController();
  int _selectedTab = 0;
  bool _preciseLocationEnabled = true;

  static _EmergencyContact _fromInfo(EmergencyContactInfo c) =>
      switch (c.type) {
        'bpbd' => _EmergencyContact(
          name: c.name,
          category: 'BPBD',
          phone: c.phone,
          supportsSmsSos: c.smsSos,
          icon: Icons.support_agent,
          iconColor: AppColors.primaryBlue,
          iconBg: const Color(0xFFE0F0FF),
        ),
        'sar' => _EmergencyContact(
          name: c.name,
          category: 'SAR',
          phone: c.phone,
          supportsSmsSos: c.smsSos,
          icon: Icons.health_and_safety,
          iconColor: AppColors.iconRed,
          iconBg: const Color(0xFFFFF1F2),
        ),
        'health' => _EmergencyContact(
          name: c.name,
          category: 'Kesehatan',
          phone: c.phone,
          supportsSmsSos: c.smsSos,
          icon: Icons.local_hospital_outlined,
          iconColor: const Color(0xFF16A34A),
          iconBg: const Color(0xFFDCFCE7),
        ),
        _ => _EmergencyContact(
          name: c.name,
          category: c.type == 'police' ? 'Kepolisian' : c.type.toUpperCase(),
          phone: c.phone,
          supportsSmsSos: c.smsSos,
          icon: Icons.local_police_outlined,
          iconColor: const Color(0xFF1E293B),
          iconBg: const Color(0xFFF1F5F9),
        ),
      };

  List<_EmergencyContact> get _emergencyContacts =>
      AppData.instance.contacts.map(_fromInfo).toList();

  @override
  void initState() {
    super.initState();
    final store = AppData.instance.store;
    _preciseLocationEnabled = AppData.instance.useGps;
    final saved = store.getJson('settings.checklist');
    if (saved is List) {
      _checklist
        ..clear()
        ..addAll([
          for (final item in saved.whereType<Map>())
            (label: '${item['label'] ?? ''}', checked: item['checked'] == true),
        ]);
    }
    _savedChecklist = List.of(_checklist);
  }

  List<({String label, bool checked})> _savedChecklist = const [];

  @override
  void setState(VoidCallback fn) {
    final wasPrecise = _preciseLocationEnabled;
    super.setState(fn);
    final store = AppData.instance.store;
    if (!_sameChecklist(_savedChecklist, _checklist)) {
      _savedChecklist = List.of(_checklist);
      store.setJson('settings.checklist', [
        for (final item in _checklist)
          {'label': item.label, 'checked': item.checked},
      ]);
    }
    if (wasPrecise != _preciseLocationEnabled) {
      AppData.instance.setUseGps(_preciseLocationEnabled);
    }
  }

  static bool _sameChecklist(
    List<({String label, bool checked})> a,
    List<({String label, bool checked})> b,
  ) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  final List<({String label, bool checked})> _checklist = [
    (label: 'Air minum 3 hari & makanan tahan lama', checked: true),
    (label: 'Masker N95 & kacamata pelindung abu', checked: true),
    (label: 'Senter, baterai cadangan & powerbank', checked: false),
    (label: 'Kotak P3K & obat-obatan pribadi', checked: false),
    (label: 'Dokumen penting dalam plastik kedap air', checked: false),
    (label: 'Uang tunai & peluit darurat', checked: false),
  ];

  @override
  void dispose() {
    _checklistController.dispose();
    super.dispose();
  }

  void _addChecklistItem() {
    final text = _checklistController.text.trim();
    if (text.isEmpty) return;
    setState(() {
      _checklist.add((label: text, checked: false));
      _checklistController.clear();
    });
    _showSnack(AppStrings.settingsChecklistAdded(text));
  }

  void _removeChecklistItem(int index) {
    final item = _checklist[index];
    setState(() => _checklist.removeAt(index));
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showNotice(
        SnackBar(
          content: Text(
            AppStrings.settingsChecklistRemoved(item.label),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          action: SnackBarAction(
            label: AppStrings.settingsChecklistUndo,
            onPressed: () {
              if (!mounted) return;
              final position = index.clamp(0, _checklist.length);
              setState(() => _checklist.insert(position, item));
            },
          ),
        ),
      );
  }

  void _showSnack(String message) {
    ScaffoldMessenger.of(context).showNotice(
      SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
    );
  }

  Future<bool> _confirmAction({
    required String title,
    required String message,
    String confirmLabel = AppStrings.settingsConfirmContinue,
    bool isDestructive = false,
  }) async {
    final confirmed = await showDialog<bool>(
      context: context,
      animationStyle: Motion.instance.overlayStyle,
      builder: (context) {
        return AlertDialog(
          backgroundColor: AppColors.surfaceWhite,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          title: Text(
            title,
            style: const TextStyle(
              fontSize: 16.5,
              fontWeight: FontWeight.w700,
              color: AppColors.textPrimary,
            ),
          ),
          content: Text(
            message,
            style: const TextStyle(
              fontSize: 13.5,
              height: 1.4,
              color: AppColors.textSecondary,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text(
                AppStrings.settingsConfirmCancel,
                style: TextStyle(color: AppColors.textSecondary),
              ),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: isDestructive
                    ? AppColors.iconRed
                    : AppColors.primaryBlue,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(
                confirmLabel,
                style: const TextStyle(color: Colors.white),
              ),
            ),
          ],
        );
      },
    );
    return confirmed ?? false;
  }

  Future<void> _confirmTestAlarm() async {
    final ok = await _confirmAction(
      title: 'Uji Simulasi Alarm Darurat',
      message: 'Perangkat akan membunyikan sirine keras dan getaran pola SOS sampai notifikasinya Anda buka atau geser.',
    );
    if (!mounted || !ok) return;
    final notifications = AppData.instance.notifications;
    final allowed = await notifications.requestPermission();
    if (!mounted) return;
    if (!allowed) {
      _showSnack(AppStrings.settingsTestAlarmDenied);
      return;
    }
    await notifications.alarm(
      id: 1,
      title: 'Uji Alarm ${AppStrings.appName}',
      body: 'Ini simulasi, bukan peringatan bencana. Buka atau geser notifikasi ini untuk menghentikan sirine.',
    );
    if (!mounted) return;
    _showSnack(AppStrings.settingsTestAlarmMsg);
  }

  Future<void> _confirmPurgeMagma() async {
    final ok = await _confirmAction(
      title: AppStrings.settingsPurgeMagma,
      message: 'Semua cache status gunung api, VAR, dan peringatan MAGMA lokal akan dihapus dari perangkat. Lanjutkan?',
      confirmLabel: AppStrings.settingsConfirmDelete,
      isDestructive: true,
    );
    if (!mounted || !ok) return;
    await AppData.instance.purgeMagmaCache();
    if (!mounted) return;
    _showSnack(AppStrings.settingsPurgeMagmaDone);
  }

  bool _deletingAccount = false;

  Future<void> _confirmDeleteAccount() async {
    if (_deletingAccount) return;
    final ok = await _confirmAction(
      title: AppStrings.settingsDeleteAccount,
      message: AppStrings.settingsDeleteAccountConfirm,
      confirmLabel: AppStrings.settingsConfirmDelete,
      isDestructive: true,
    );
    if (!mounted || !ok) return;
    _deletingAccount = true;
    try {
      final result = await AppData.instance.deleteAccount();
      if (!mounted) return;
      _showSnack(
        AppStrings.settingsDeleteAccountDone(result.transferred, result.closed),
      );
    } on ApiException {
      if (!mounted) return;
      _showSnack(AppStrings.settingsDeleteAccountFailed);
    } finally {
      _deletingAccount = false;
    }
  }

  void _openNearestRadiusSheet() {
    const presets = [5, 10, 15, 25, 50, 100];
    var selectedKm = AppData.instance.nearestRadiusKm.clamp(5, 100);
    showModalBottomSheet<void>(
      context: context,
      sheetAnimationStyle: Motion.instance.overlayStyle,
      backgroundColor: AppColors.surfaceWhite,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            void updateKm(int km) {
              setModalState(() => selectedKm = km);
              AppData.instance.setNearestRadiusKm(km);
            }

            return SafeArea(
              top: false,
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 40,
                        height: 4,
                        decoration: BoxDecoration(
                          color: AppColors.dragHandle,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            AppStrings.settingsNearestRadiusTitle,
                            style: TextStyle(
                              fontSize: 16.5,
                              fontWeight: FontWeight.w700,
                              color: AppColors.textPrimary,
                            ),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFE0F0FF),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            '≤ $selectedKm km',
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: AppColors.primaryBlue,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      AppStrings.settingsNearestRadiusSheetDesc,
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.4,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Slider(
                      min: 5,
                      max: 100,
                      divisions: 19,
                      activeColor: AppColors.primaryBlue,
                      value: selectedKm.toDouble(),
                      label: '$selectedKm km',
                      onChanged: (v) => updateKm(v.round()),
                    ),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final km in presets)
                          ChoiceChip(
                            label: Text('$km km'),
                            selected: selectedKm == km,
                            selectedColor: AppColors.primaryBlue,
                            labelStyle: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: selectedKm == km
                                  ? Colors.white
                                  : AppColors.textPrimary,
                            ),
                            onSelected: (_) => updateKm(km),
                          ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      height: 44,
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: AppColors.primaryBlue,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Text(
                          AppStrings.close,
                          style: TextStyle(color: Colors.white),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  void _openLocationPermissionSheet() {
    showModalBottomSheet<void>(
      context: context,
      sheetAnimationStyle: Motion.instance.overlayStyle,
      backgroundColor: AppColors.surfaceWhite,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            return SafeArea(
              top: false,
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 40,
                        height: 4,
                        decoration: BoxDecoration(
                          color: AppColors.dragHandle,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      'Izin Lokasi Presisi',
                      style: TextStyle(
                        fontSize: 16.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'Digunakan untuk menghitung jarak aman GPS dan menentukan rute evakuasi terdekat. Pada HP Xiaomi, Oppo, Vivo, Realme, dan Infinix, atur penggunaan baterai ke Tanpa Pembatasan.',
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.4,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 14),
                    _SwitchSettingRow(
                      title: 'Aktifkan GPS Presisi Tinggi',
                      subtitle:
                          'Hanya menyimpan posisi terakhir, tanpa riwayat.',
                      value: _preciseLocationEnabled,
                      onChanged: (v) {
                        setModalState(() => _preciseLocationEnabled = v);
                        setState(() => _preciseLocationEnabled = v);
                      },
                    ),
                    const SizedBox(height: 14),
                    SizedBox(
                      width: double.infinity,
                      height: 44,
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: AppColors.primaryBlue,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Text(
                          AppStrings.close,
                          style: TextStyle(color: Colors.white),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  void _openOfflineMapsSheet() {
    final data = AppData.instance;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (context) => SafeArea(
        top: false,
        child: ListenableBuilder(
          listenable: data,
          builder: (context, _) {
            final downloading =
                data.baseTiles.state == OfflineTilesState.downloading ||
                data.tiles.state == OfflineTilesState.downloading;
            return ListView(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
              shrinkWrap: true,
              children: [
                Text(
                  'Peta offline',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Peta dasar Indonesia'),
                  subtitle: Text(
                    _offlineMapStatus(data.baseTiles, data.baseTilesSizeBytes),
                  ),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Peta detail Magelang-Sleman'),
                  subtitle: Text(
                    _offlineMapStatus(data.tiles, data.tilesSizeBytes),
                  ),
                ),
                DropdownButtonFormField<TileNetwork>(
                  initialValue: data.tileNetwork,
                  decoration: const InputDecoration(
                    labelText: 'Unduhan di atas 25 MB',
                  ),
                  items: const [
                    DropdownMenuItem(
                      value: TileNetwork.ask,
                      child: Text('Tanya saat pakai data seluler'),
                    ),
                    DropdownMenuItem(
                      value: TileNetwork.wifiOnly,
                      child: Text('Wi-Fi saja'),
                    ),
                    DropdownMenuItem(
                      value: TileNetwork.anyNetwork,
                      child: Text('Semua jaringan'),
                    ),
                  ],
                  onChanged: (value) {
                    if (value != null) data.setTileNetwork(value);
                  },
                ),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed:
                      !downloading &&
                          data.online &&
                          (_needsMapDownload(
                                data.baseTiles,
                                data.baseTilesSizeBytes,
                              ) ||
                              _needsMapDownload(
                                data.tiles,
                                data.tilesSizeBytes,
                              ))
                      ? data.downloadTilesNow
                      : null,
                  child: const Text('Unduh sekarang'),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  bool _needsMapDownload(OfflineTiles tiles, int size) =>
      size > 0 &&
      (tiles.state != OfflineTilesState.ready || tiles.hold != TileHold.none);

  String _offlineMapStatus(OfflineTiles tiles, int size) {
    final mb = size > 0
        ? ' · ${(size / (1024 * 1024)).toStringAsFixed(1)} MB'
        : '';
    if (tiles.hold == TileHold.needsChoice)
      return 'Menunggu izin data seluler$mb';
    if (tiles.hold == TileHold.waitingForWifi) return 'Menunggu Wi-Fi$mb';
    return switch (tiles.state) {
      OfflineTilesState.ready => 'Tersedia offline$mb',
      OfflineTilesState.downloading =>
        'Mengunduh ${((tiles.progress ?? 0) * 100).round()}%$mb',
      OfflineTilesState.paused => 'Unduhan terjeda$mb',
      OfflineTilesState.none =>
        size > 0 ? 'Belum diunduh$mb' : 'Paket belum tersedia',
    };
  }

  Future<void> _openScheduleSheet() async {
    final data = AppData.instance;
    var selection = data.simulationSchedule;
    final result = await showModalBottomSheet<SimulationSchedule>(
      context: context,
      sheetAnimationStyle: Motion.instance.overlayStyle,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: AppColors.surfaceWhite,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) => StatefulBuilder(
        builder: (context, update) => SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Jadwal simulasi evakuasi',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: AppStrings.close,
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close_rounded, size: 22),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                RadioGroup<SimulationSchedule>(
                  groupValue: selection,
                  onChanged: (value) {
                    if (value != null) update(() => selection = value);
                  },
                  child: Column(
                    children: [
                      for (final option in SimulationSchedule.values)
                        _ScheduleOption(
                          option: option,
                          selected: selection == option,
                        ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 4, bottom: 16),
                  child: Text(
                    switch (selection.nextAfter(DateTime.now())) {
                      null => 'Tidak ada pengingat simulasi otomatis.',
                      final next =>
                        'Simulasi berikutnya sekitar ${formatDayClock(next)}.',
                    },
                    style: const TextStyle(
                      fontSize: 13,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ),
                FilledButton(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(50),
                    backgroundColor: const Color(0xFF0067CC),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onPressed:
                      selection == data.simulationSchedule &&
                          (selection == SimulationSchedule.off ||
                              data.simulationIssue == null)
                      ? null
                      : () => Navigator.pop(context, selection),
                  child: const Text('Simpan jadwal'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (!mounted || result == null) return;
    final issue = await data.saveSimulation(result);
    if (!mounted) return;
    final confirmation = result == SimulationSchedule.off
        ? 'Pengingat simulasi dinonaktifkan.'
        : 'Pengingat simulasi aktif.';
    _showSnack(issue?.message ?? confirmation);
  }

  Future<void> _confirmContactAction(_EmergencyContact contact) async {
    final ok = await _confirmAction(
      title: 'Hubungi ${contact.name}?',
      message:
          'Salin nomor ${contact.phone} untuk panggilan darurat${contact.supportsSmsSos ? ' atau SMS SOS' : ''}?',
      confirmLabel: 'Salin Nomor',
    );
    if (!mounted || !ok) return;
    await Clipboard.setData(ClipboardData(text: contact.phone));
    if (!mounted) return;
    _showSnack('Nomor ${contact.phone} disalin.');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF4F6F9),
      appBar: AppBar(
        backgroundColor: AppColors.surfaceWhite,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        automaticallyImplyLeading: false,
        leading: widget.embedded
            ? null
            : IconButton(
                icon: const Icon(
                  Icons.arrow_back,
                  color: AppColors.textPrimary,
                ),
                onPressed: () => Navigator.of(context).pop(),
              ),
        titleSpacing: widget.embedded ? 16 : 0,
        title: const Text(
          AppStrings.settingsPageTitle,
          style: TextStyle(
            fontSize: 21,
            fontWeight: FontWeight.w800,
            color: AppColors.textPrimary,
          ),
        ),
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1, thickness: 1, color: AppColors.divider),
        ),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: Reveal.list([
            _QuickActionTile(
              icon: Icons.accessibility_new,
              title: AccessibilityScreen.title,
              subtitle: 'Ukuran teks, buta warna, kontras, tombol besar',
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const AccessibilityScreen(),
                ),
              ),
            ),
            const SizedBox(height: 12),
            _QuickActionTile(
              icon: Icons.menu_book_rounded,
              title: UsageGuideScreen.title,
              subtitle: 'Peta, posko, dan pengaturan alarm',
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const UsageGuideScreen(),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(5),
              decoration: BoxDecoration(
                color: AppColors.surfaceWhite,
                borderRadius: BorderRadius.circular(26),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x0A0F172A),
                    blurRadius: 12,
                    offset: Offset(0, 3),
                  ),
                ],
              ),
              child: Row(
                children: [
                  Expanded(
                    child: _SegmentedTab(
                      label: AppStrings.settingsTabAlarm,
                      selected: _selectedTab == 0,
                      onTap: () => setState(() => _selectedTab = 0),
                    ),
                  ),
                  Expanded(
                    child: _SegmentedTab(
                      label: AppStrings.settingsTabChecklist,
                      selected: _selectedTab == 1,
                      onTap: () => setState(() => _selectedTab = 1),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Reveal(
              key: ValueKey(_selectedTab),
              offset: 8,
              child: _selectedTab == 0
                  ? _buildAlarmTab()
                  : _buildChecklistTab(),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _buildAlarmTab() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: AppColors.surfaceWhite,
            borderRadius: BorderRadius.circular(22),
            boxShadow: const [
              BoxShadow(
                color: Color(0x0B0F172A),
                blurRadius: 16,
                offset: Offset(0, 4),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFF1F2),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(
                      Icons.notifications_active,
                      size: 20,
                      color: AppColors.iconRed,
                    ),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          AppStrings.settingsAlarmTitle,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        SizedBox(height: 3),
                        Text(
                          AppStrings.settingsAlarmDesc,
                          style: TextStyle(
                            fontSize: 12,
                            height: 1.35,
                            color: AppColors.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              const Text(
                AppStrings.settingsSirenAuto,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textPrimary,
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                AppStrings.settingsSirenAutoDesc,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.4,
                  color: AppColors.textSecondary,
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                AppStrings.settingsSirenLimits,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.4,
                  color: AppColors.textMuted,
                ),
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                height: 46,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.primaryBlue,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onPressed: _confirmTestAlarm,
                  icon: const Icon(
                    Icons.campaign,
                    size: 19,
                    color: Colors.white,
                  ),
                  label: const Text(
                    AppStrings.settingsTestAlarm,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        const Text(
          AppStrings.settingsQuickSection,
          style: TextStyle(
            fontSize: 15.5,
            fontWeight: FontWeight.w700,
            color: AppColors.textPrimary,
          ),
        ),
        const SizedBox(height: 12),
        _QuickActionTile(
          icon: Icons.my_location,
          title: 'Izin Lokasi Presisi',
          subtitle: _preciseLocationEnabled
              ? 'GPS Akurat aktif untuk Estimasi Jarak Aman'
              : 'GPS presisi nonaktif',
          onTap: _openLocationPermissionSheet,
        ),
        const SizedBox(height: 10),
        ListenableBuilder(
          listenable: AppData.instance,
          builder: (context, _) => _QuickActionTile(
            icon: Icons.radar,
            title: AppStrings.settingsNearestRadiusTitle,
            subtitle: AppStrings.settingsNearestRadiusSubtitle(
              AppData.instance.nearestRadiusKm,
            ),
            onTap: _openNearestRadiusSheet,
          ),
        ),
        const SizedBox(height: 10),
        if (!kIsWeb) ...[
          _QuickActionTile(
            icon: Icons.map_outlined,
            title: 'Peta offline',
            subtitle: 'Lihat status dan jaringan unduhan',
            onTap: _openOfflineMapsSheet,
          ),
          const SizedBox(height: 10),
        ],
        ListenableBuilder(
          listenable: AppData.instance,
          builder: (context, _) {
            final data = AppData.instance;
            final schedule = data.simulationSchedule;
            return _QuickActionTile(
              icon: Icons.event_repeat,
              title: 'Jadwal Simulasi Evakuasi Berkala',
              subtitle: schedule == SimulationSchedule.off
                  ? schedule.label
                  : data.simulationIssue?.message ?? schedule.label,
              onTap: _openScheduleSheet,
            );
          },
        ),
        const SizedBox(height: 10),
        ListenableBuilder(
          listenable: Motion.instance,
          builder: (context, _) => Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppColors.surfaceWhite,
              borderRadius: BorderRadius.circular(18),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x080F172A),
                  blurRadius: 12,
                  offset: Offset(0, 3),
                ),
              ],
            ),
            child: _SwitchSettingRow(
              title: AppStrings.settingsAnimationsTitle,
              subtitle: !Motion.instance.preference
                  ? AppStrings.settingsAnimationsOff
                  : Motion.instance.enabled
                  ? AppStrings.settingsAnimationsOn
                  : AppStrings.settingsAnimationsSystemOff,
              value: Motion.instance.preference,
              onChanged: Motion.instance.setEnabled,
            ),
          ),
        ),
        const SizedBox(height: 10),
        _QuickActionTile(
          icon: Icons.delete_outline,
          iconColor: AppColors.iconRed,
          iconBg: const Color(0xFFFFF1F2),
          title: AppStrings.settingsPurgeMagma,
          subtitle: AppStrings.settingsPurgeMagmaDesc,
          onTap: _confirmPurgeMagma,
        ),
        const SizedBox(height: 10),
        _QuickActionTile(
          icon: Icons.person_remove_outlined,
          iconColor: AppColors.iconRed,
          iconBg: const Color(0xFFFFF1F2),
          title: AppStrings.settingsDeleteAccount,
          subtitle: AppStrings.settingsDeleteAccountDesc,
          onTap: _confirmDeleteAccount,
        ),
        const SizedBox(height: 22),
        ListenableBuilder(
          listenable: AppData.instance,
          builder: (context, child) => _CallCenterDarkBox(
            contacts: _emergencyContacts,
            onContactTap: _confirmContactAction,
          ),
        ),
      ],
    );
  }

  Widget _buildChecklistTab() {
    final completedCount = _checklist.where((item) => item.checked).length;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surfaceWhite,
        borderRadius: BorderRadius.circular(22),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0B0F172A),
            blurRadius: 16,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Expanded(
                child: Text(
                  AppStrings.settingsChecklistTitle,
                  style: TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              AnimatedSwitcher(
                duration: Motion.d(const Duration(milliseconds: 180)),
                child: Text(
                  '$completedCount/${_checklist.length} siap',
                  key: ValueKey((completedCount, _checklist.length)),
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.primaryBlue,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: MotionProgressBar(
              value: _checklist.isEmpty
                  ? 0
                  : completedCount / _checklist.length,
              minHeight: 7,
              backgroundColor: const Color(0xFFF1F5F9),
              valueColor: const AlwaysStoppedAnimation<Color>(
                AppColors.primaryBlue,
              ),
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _checklistController,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _addChecklistItem(),
                  decoration: InputDecoration(
                    hintText: AppStrings.settingsChecklistHint,
                    hintStyle: const TextStyle(
                      fontSize: 13,
                      color: AppColors.textMuted,
                    ),
                    filled: true,
                    fillColor: const Color(0xFFF3F4F6),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Semantics(
                button: true,
                label: AppStrings.settingsChecklistAddLabel,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.primaryBlue,
                    minimumSize: const Size(46, 46),
                    padding: EdgeInsets.zero,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  onPressed: _addChecklistItem,
                  child: const Icon(Icons.add, color: Colors.white, size: 22),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (_checklist.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text(
                AppStrings.settingsChecklistEmpty,
                style: TextStyle(color: AppColors.textSecondary),
              ),
            ),
          Material(
            color: Colors.transparent,
            child: Column(
              children: [
                for (var i = 0; i < _checklist.length; i++)
                  Row(
                    children: [
                      Expanded(
                        child: CheckboxListTile(
                          key: Motion.toggleKey((i, _checklist[i].checked)),
                          contentPadding: EdgeInsets.zero,
                          activeColor: AppColors.primaryBlue,
                          value: _checklist[i].checked,
                          onChanged: (value) {
                            if (value == null) return;
                            setState(() {
                              _checklist[i] = (
                                label: _checklist[i].label,
                                checked: value,
                              );
                            });
                          },
                          title: Text(
                            _checklist[i].label,
                            style: TextStyle(
                              fontSize: 13.5,
                              color: AppColors.textPrimary,
                              decoration: _checklist[i].checked
                                  ? TextDecoration.lineThrough
                                  : null,
                            ),
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: AppStrings.settingsChecklistRemove(
                          _checklist[i].label,
                        ),
                        onPressed: () => _removeChecklistItem(i),
                        icon: const Icon(Icons.delete_outline, size: 21),
                        color: AppColors.textSecondary,
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ScheduleOption extends StatelessWidget {
  const _ScheduleOption({required this.option, required this.selected});

  final SimulationSchedule option;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    const accent = Color(0xFF0067CC);
    final radius = BorderRadius.circular(14);
    return AnimatedContainer(
      duration: Motion.selectionDuration,
      curve: Curves.easeOutCubic,
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: selected ? const Color(0xFFEDF6FF) : AppColors.surfaceWhite,
        border: Border.all(color: selected ? accent : AppColors.divider),
        borderRadius: radius,
      ),
      child: Material(
        type: MaterialType.transparency,
        child: RadioListTile<SimulationSchedule>(
          key: Motion.toggleKey((option, selected)),
          value: option,
          selected: selected,
          activeColor: accent,
          shape: RoundedRectangleBorder(borderRadius: radius),
          contentPadding: const EdgeInsets.only(left: 4, right: 16),
          title: Text(
            option.label,
            style: TextStyle(
              fontSize: 14,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected ? accent : AppColors.textPrimary,
            ),
          ),
        ),
      ),
    );
  }
}

class _SegmentedTab extends StatelessWidget {
  const _SegmentedTab({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? AppColors.primaryBlue : Colors.transparent,
      animationDuration: Motion.selectionDuration,
      borderRadius: BorderRadius.circular(22),
      child: PressableInkWell(
        borderRadius: BorderRadius.circular(22),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: selected ? Colors.white : AppColors.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}

class _SwitchSettingRow extends StatelessWidget {
  const _SwitchSettingRow({
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                subtitle,
                style: const TextStyle(
                  fontSize: 12,
                  height: 1.35,
                  color: AppColors.textMuted,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        Switch(
          key: Motion.toggleKey(value),
          value: value,
          activeThumbColor: Colors.white,
          activeTrackColor: AppColors.primaryBlue,
          onChanged: onChanged,
        ),
      ],
    );
  }
}

class _QuickActionTile extends StatelessWidget {
  const _QuickActionTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.iconColor = AppColors.primaryBlue,
    this.iconBg = const Color(0xFFE0F0FF),
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final Color iconColor;
  final Color iconBg;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surfaceWhite,
        borderRadius: BorderRadius.circular(18),
        boxShadow: const [
          BoxShadow(
            color: Color(0x080F172A),
            blurRadius: 12,
            offset: Offset(0, 3),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(18),
        child: PressableInkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
            child: Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: iconBg,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(icon, size: 18, color: iconColor),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                const Icon(
                  Icons.chevron_right,
                  size: 20,
                  color: AppColors.navInactive,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CallCenterDarkBox extends StatelessWidget {
  const _CallCenterDarkBox({
    required this.contacts,
    required this.onContactTap,
  });

  final List<_EmergencyContact> contacts;
  final ValueChanged<_EmergencyContact> onContactTap;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF0A1628),
        borderRadius: BorderRadius.circular(20),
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
                  color: AppColors.primaryBlue,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(Icons.call, size: 20, color: Colors.white),
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      AppStrings.settingsEmergencyContactsTitle,
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                    SizedBox(height: 2),
                    Text(
                      AppStrings.settingsEmergencyContactsSubtitle,
                      style: TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          for (var i = 0; i < contacts.length; i++) ...[
            Material(
              color: Colors.white.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(12),
              child: PressableInkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => onContactTap(contacts[i]),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          contacts[i].name,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: Colors.white,
                          ),
                        ),
                      ),
                      Text(
                        contacts[i].phone,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: AppColors.primaryBlue,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (i < contacts.length - 1) const SizedBox(height: 8),
          ],
        ],
      ),
    );
  }
}
