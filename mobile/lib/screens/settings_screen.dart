import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/app_data.dart';
import '../data/models/models.dart';
import '../data/services/family_service.dart';
import '../l10n/app_strings.dart';
import '../theme/app_theme.dart';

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
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final TextEditingController _checklistController = TextEditingController();
  int _selectedTab = 0; // 0 = Alarm & Modal, 1 = Checklist
  bool _bypassDnd = true;
  bool _flashAndVibrate = true;
  bool _preciseLocationEnabled = true;
  String _simulationSchedule = 'Belum dijadwalkan';

  static const _medical = _EmergencyContact(
    name: 'Layanan Medis / IGD',
    category: 'Kesehatan',
    phone: '119',
    supportsSmsSos: false,
    icon: Icons.local_hospital_outlined,
    iconColor: Color(0xFF16A34A),
    iconBg: Color(0xFFDCFCE7),
  );

  static _EmergencyContact _fromInfo(EmergencyContactInfo c) => switch (c.type) {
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

  List<_EmergencyContact> get _emergencyContacts {
    final data = AppData.instance;
    if (!data.isLive) return _demoContacts;
    return [...data.contacts.map(_fromInfo), _medical];
  }

  bool get _live => AppData.instance.isLive;

  @override
  void initState() {
    super.initState();
    if (!_live) return;
    final store = AppData.instance.store;
    _bypassDnd = store.getBool('settings.bypass_dnd', true);
    _flashAndVibrate = store.getBool('settings.flash_vibrate', true);
    _preciseLocationEnabled = AppData.instance.useGps;
    _simulationSchedule =
        store.getString('settings.simulation_schedule') ?? _simulationSchedule;
    final saved = store.getMapList('settings.checklist');
    if (saved.isNotEmpty) {
      _checklist
        ..clear()
        ..addAll([
          for (final item in saved)
            (label: '${item['label'] ?? ''}', checked: item['checked'] == true),
        ]);
    }
  }

  @override
  void setState(VoidCallback fn) {
    final wasPrecise = _preciseLocationEnabled;
    super.setState(fn);
    if (!_live) return;
    final store = AppData.instance.store;
    store.setBool('settings.bypass_dnd', _bypassDnd);
    store.setBool('settings.flash_vibrate', _flashAndVibrate);
    store.setString('settings.simulation_schedule', _simulationSchedule);
    store.setJson('settings.checklist', [
      for (final item in _checklist)
        {'label': item.label, 'checked': item.checked},
    ]);
    if (wasPrecise != _preciseLocationEnabled) {
      AppData.instance.setUseGps(_preciseLocationEnabled);
    }
  }

  static const List<_EmergencyContact> _demoContacts = [
    _EmergencyContact(
      name: 'BPBD Kabupaten',
      category: 'BPBD',
      phone: '0800-0000-0001',
      supportsSmsSos: true,
      icon: Icons.support_agent,
      iconColor: AppColors.primaryBlue,
      iconBg: Color(0xFFE0F0FF),
    ),
    _EmergencyContact(
      name: 'Basarnas Pos SAR',
      category: 'SAR',
      phone: '0800-0000-0002',
      supportsSmsSos: true,
      icon: Icons.health_and_safety,
      iconColor: AppColors.iconRed,
      iconBg: Color(0xFFFFF1F2),
    ),
    _EmergencyContact(
      name: 'Polsek Setempat',
      category: 'Kepolisian',
      phone: '0800-0000-0003',
      supportsSmsSos: false,
      icon: Icons.local_police_outlined,
      iconColor: Color(0xFF1E293B),
      iconBg: Color(0xFFF1F5F9),
    ),
    _EmergencyContact(
      name: 'Layanan Medis / IGD',
      category: 'Kesehatan',
      phone: '119',
      supportsSmsSos: false,
      icon: Icons.local_hospital_outlined,
      iconColor: Color(0xFF16A34A),
      iconBg: Color(0xFFDCFCE7),
    ),
  ];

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
  }

  void _showSnack(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        duration: const Duration(seconds: 2),
      ),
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
                backgroundColor:
                    isDestructive ? AppColors.iconRed : AppColors.primaryBlue,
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

  Future<void> _confirmBroadcastSafe() async {
    final ok = await _confirmAction(
      title: 'Konfirmasi Status "Saya Aman"',
      message:
          'Status aman beserta posisi terakhir Anda akan dikirim ke seluruh anggota Lingkar Keluarga.',
    );
    if (!mounted || !ok) return;
    if (_live) await AppData.instance.family.setMyStatus(MemberStatus.safe);
    if (!mounted) return;
    _showSnack(AppStrings.familyBroadcastSent);
  }

  Future<void> _confirmTestAlarm() async {
    final ok = await _confirmAction(
      title: 'Uji Simulasi Alarm Darurat',
      message:
          'Perangkat akan membunyikan sirine dan getaran pola SOS untuk menguji kesiapan alarm.',
    );
    if (!mounted || !ok) return;
    if (_live) {
      final notifications = AppData.instance.notifications;
      await notifications.requestPermission();
      await notifications.show(
        id: 1,
        title: 'Uji Alarm ${AppStrings.appName}',
        body: 'Ini simulasi. Notifikasi peringatan berfungsi.',
      );
    }
    if (!mounted) return;
    _showSnack(AppStrings.settingsTestAlarmMsg);
  }

  Future<void> _confirmPurgeMagma() async {
    final ok = await _confirmAction(
      title: AppStrings.settingsPurgeMagma,
      message:
          'Semua cache status gunung api, VAR, dan peringatan MAGMA lokal akan dihapus dari perangkat. Lanjutkan?',
      confirmLabel: AppStrings.settingsConfirmDelete,
      isDestructive: true,
    );
    if (!mounted || !ok) return;
    await AppData.instance.purgeMagmaCache();
    if (!mounted) return;
    _showSnack(AppStrings.settingsPurgeMagmaDone);
  }

  void _openLocationPermissionSheet() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.surfaceWhite,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            return SafeArea(
              top: false,
              child: Padding(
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
                      subtitle: 'Hanya menyimpan posisi terakhir, tanpa riwayat.',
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

  void _openBypassSirenSheet() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.surfaceWhite,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            return SafeArea(
              top: false,
              child: Padding(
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
                      'Konfigurasi Bypass Sirine',
                      style: TextStyle(
                        fontSize: 16.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 12),
                    _SwitchSettingRow(
                      title: AppStrings.settingsBypassDnd,
                      subtitle: AppStrings.settingsBypassDndDesc,
                      value: _bypassDnd,
                      onChanged: (v) {
                        setModalState(() => _bypassDnd = v);
                        setState(() => _bypassDnd = v);
                      },
                    ),
                    const SizedBox(height: 10),
                    _SwitchSettingRow(
                      title: AppStrings.settingsFlashSos,
                      subtitle: AppStrings.settingsFlashSosDesc,
                      value: _flashAndVibrate,
                      onChanged: (v) {
                        setModalState(() => _flashAndVibrate = v);
                        setState(() => _flashAndVibrate = v);
                      },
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

  void _openScheduleSheet() {
    const options = [
      'Belum dijadwalkan',
      'Setiap Minggu · 09:00 WIB',
      'Setiap Bulan · Tanggal 1',
    ];
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.surfaceWhite,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) {
        return SafeArea(
          top: false,
          child: Padding(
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
                  'Jadwal Simulasi Evakuasi Berkala',
                  style: TextStyle(
                    fontSize: 16.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 8),
                for (final option in options)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(option),
                    trailing: _simulationSchedule == option
                        ? const Icon(
                            Icons.check_circle,
                            color: AppColors.primaryBlue,
                          )
                        : null,
                    onTap: () async {
                      Navigator.of(context).pop();
                      final ok = await _confirmAction(
                        title: 'Ubah Jadwal Simulasi',
                        message:
                            'Terapkan jadwal simulasi evakuasi "$option"?',
                      );
                      if (!mounted || !ok) return;
                      setState(() => _simulationSchedule = option);
                    },
                  ),
              ],
            ),
          ),
        );
      },
    );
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
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: AppColors.textPrimary),
          onPressed: () => Navigator.of(context).pop(),
        ),
        titleSpacing: 0,
        title: const Text(
          AppStrings.settingsPageTitle,
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w700,
            color: AppColors.textPrimary,
          ),
        ),
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1, thickness: 1, color: AppColors.divider),
        ),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              AppStrings.settingsTitle,
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w800,
                color: AppColors.textPrimary,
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
            if (_selectedTab == 0)
              _buildAlarmTab()
            else
              _buildChecklistTab(),
          ],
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
              _SwitchSettingRow(
                title: AppStrings.settingsBypassDnd,
                subtitle: AppStrings.settingsBypassDndDesc,
                value: _bypassDnd,
                onChanged: (v) => setState(() => _bypassDnd = v),
              ),
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 10),
                child: Divider(height: 1, color: AppColors.divider),
              ),
              _SwitchSettingRow(
                title: AppStrings.settingsFlashSos,
                subtitle: AppStrings.settingsFlashSosDesc,
                value: _flashAndVibrate,
                onChanged: (v) => setState(() => _flashAndVibrate = v),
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
        _QuickActionTile(
          icon: Icons.notifications_none,
          title: 'Konfigurasi Bypass Sirine',
          subtitle: 'Pastikan notifikasi darurat tidak terlewat',
          onTap: _openBypassSirenSheet,
        ),
        const SizedBox(height: 10),
        _QuickActionTile(
          icon: Icons.verified_user,
          title: 'Laporkan Kondisi "Saya Aman"',
          subtitle: 'Kirim status aman ke kontak keluarga',
          onTap: _confirmBroadcastSafe,
        ),
        const SizedBox(height: 10),
        _QuickActionTile(
          icon: Icons.event_repeat,
          title: 'Jadwal Simulasi Evakuasi Berkala',
          subtitle: _simulationSchedule,
          onTap: _openScheduleSheet,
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
        const SizedBox(height: 22),
        _CallCenterDarkBox(
          contacts: _emergencyContacts,
          onContactTap: _confirmContactAction,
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
              const Text(
                AppStrings.settingsChecklistTitle,
                style: TextStyle(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                ),
              ),
              Text(
                '$completedCount/${_checklist.length} siap',
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: AppColors.primaryBlue,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: _checklist.isEmpty ? 0 : completedCount / _checklist.length,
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
          Material(
            color: Colors.transparent,
            child: Column(
              children: [
                for (var i = 0; i < _checklist.length; i++)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    activeColor: AppColors.primaryBlue,
                    value: _checklist[i].checked,
                    onChanged: (value) {
                      setState(() {
                        _checklist[i] = (
                          label: _checklist[i].label,
                          checked: value ?? false,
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
              ],
            ),
          ),
        ],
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
      borderRadius: BorderRadius.circular(22),
      child: InkWell(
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
        child: InkWell(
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
                          fontSize: 11.5,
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
                child: const Icon(
                  Icons.call,
                  size: 20,
                  color: Colors.white,
                ),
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
                      style: TextStyle(
                        fontSize: 11.5,
                        color: Color(0xFF94A3B8),
                      ),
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
              child: InkWell(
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
