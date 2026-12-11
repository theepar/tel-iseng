import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/app_data.dart';
import '../data/format.dart';
import '../data/services/family_service.dart';
import '../l10n/app_strings.dart';
import '../theme/app_theme.dart';

enum FamilyMemberStatus { safe, evacuating, checkIn }

class _FamilyMember {
  const _FamilyMember({
    this.deviceId,
    required this.initial,
    required this.name,
    required this.lastUpdated,
    required this.location,
    required this.distance,
    required this.status,
  });

  final String? deviceId;
  final String initial;
  final String name;
  final String lastUpdated;
  final String location;
  final String distance;
  final FamilyMemberStatus status;

  _FamilyMember copyWith({
    FamilyMemberStatus? status,
    String? lastUpdated,
  }) {
    return _FamilyMember(
      deviceId: deviceId,
      initial: initial,
      name: name,
      lastUpdated: lastUpdated ?? this.lastUpdated,
      location: location,
      distance: distance,
      status: status ?? this.status,
    );
  }
}

class FamilyScreen extends StatefulWidget {
  const FamilyScreen({super.key});

  @override
  State<FamilyScreen> createState() => _FamilyScreenState();
}

class _FamilyScreenState extends State<FamilyScreen> {
  @override
  void initState() {
    super.initState();
    AppData.instance.addListener(_onDataChanged);
  }

  @override
  void dispose() {
    AppData.instance.removeListener(_onDataChanged);
    super.dispose();
  }

  void _onDataChanged() {
    if (mounted) setState(() {});
  }

  bool get _live => AppData.instance.isLive;

  FamilyService get _family => AppData.instance.family;

  static FamilyMemberStatus _fromService(MemberStatus s) =>
      FamilyMemberStatus.values.byName(s.name);

  static MemberStatus _toService(FamilyMemberStatus s) =>
      MemberStatus.values.byName(s.name);

  List<_FamilyMember> get _members {
    if (!_live) return _demoMembers;
    return [
      for (final m in _family.otherMembers)
        () {
          final state = _family.stateOf(m.deviceId);
          final name = m.displayName.isEmpty ? 'Anggota' : m.displayName;
          return _FamilyMember(
            deviceId: m.deviceId,
            initial: name.characters.first.toUpperCase(),
            name: name,
            lastUpdated: state != null
                ? formatAgo(state.updatedAt)
                : 'Bergabung ${formatAgo(DateTime.fromMillisecondsSinceEpoch(m.joinedAt * 1000))}',
            location: 'Lokasi tidak dibagikan',
            distance: '-',
            status: _fromService(state?.status ?? MemberStatus.checkIn),
          );
        }(),
    ];
  }

  final List<_FamilyMember> _demoMembers = [
    const _FamilyMember(
      initial: 'S',
      name: 'Sari Wulandari',
      lastUpdated: '2 menit lalu',
      location: 'GOR Pakem – Posko Medis',
      distance: '11.2 km',
      status: FamilyMemberStatus.safe,
    ),
    const _FamilyMember(
      initial: 'H',
      name: 'Hendra Pratama',
      lastUpdated: '5 menit lalu',
      location: 'Jl. Kaliurang KM 15 (Rute Hijau)',
      distance: '8.6 km',
      status: FamilyMemberStatus.evacuating,
    ),
    const _FamilyMember(
      initial: 'N',
      name: 'Nadia Kusuma',
      lastUpdated: '12 menit lalu',
      location: 'Universitas Islam Indonesia',
      distance: '5.4 km',
      status: FamilyMemberStatus.safe,
    ),
  ];

  // Includes user as the 4th member in the summary card (1 check-in by default)
  FamilyMemberStatus _demoMyStatus = FamilyMemberStatus.checkIn;
  String _demoInviteCode = 'K7M2P9';

  FamilyMemberStatus get _myStatus =>
      _live ? _fromService(_family.myStatus) : _demoMyStatus;

  set _myStatus(FamilyMemberStatus value) {
    if (_live) {
      _family.setMyStatus(_toService(value));
    } else {
      _demoMyStatus = value;
    }
  }

  String get _inviteCode =>
      _live ? (_family.shareToken ?? '------') : _demoInviteCode;

  set _inviteCode(String value) {
    if (!_live) _demoInviteCode = value;
  }

  Future<String?> _loadInviteCode() async {
    if (!_live) return null;
    if (!_family.hasGroup) {
      final name = _family.myDisplayName.isEmpty
          ? 'Saya'
          : _family.myDisplayName;
      await _family.create(familyName: 'Keluarga', displayName: name);
    } else if (_family.shareToken == null) {
      await _family.refresh();
    }
    return _family.shareToken;
  }

  String _familyErrorText(String? code) => switch (code) {
        'bad_token' => 'Kode tidak valid. Gunakan kode lengkap, misalnya ABCDE23456-K7M2P9.',
        'network' || 'timeout' => 'Tidak ada koneksi. Coba lagi saat ada sinyal.',
        'rate_limited' => 'Terlalu banyak percobaan. Tunggu beberapa menit.',
        _ => 'Gagal bergabung. Kode salah, kedaluwarsa, atau undangan ditutup.',
      };

  int get _safeCount =>
      _members.where((m) => m.status == FamilyMemberStatus.safe).length +
      (_myStatus == FamilyMemberStatus.safe ? 1 : 0);

  int get _evacuatingCount =>
      _members.where((m) => m.status == FamilyMemberStatus.evacuating).length +
      (_myStatus == FamilyMemberStatus.evacuating ? 1 : 0);

  int get _checkInCount =>
      _members.where((m) => m.status == FamilyMemberStatus.checkIn).length +
      (_myStatus == FamilyMemberStatus.checkIn ? 1 : 0);

  void _broadcastSafe() {
    setState(() => _myStatus = FamilyMemberStatus.safe);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(AppStrings.familyBroadcastSent),
        duration: Duration(seconds: 2),
      ),
    );
  }

  void _markMemberSafe(int index) {
    final deviceId = _members[index].deviceId;
    if (_live && deviceId != null) {
      _family.setStatus(deviceId, MemberStatus.safe);
      return;
    }
    setState(() {
      _members[index] = _members[index].copyWith(
        status: FamilyMemberStatus.safe,
        lastUpdated: 'Baru saja',
      );
    });
  }

  void _requestMemberCheck() {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(AppStrings.familyRequestCheckSent),
        duration: Duration(seconds: 2),
      ),
    );
  }

  void _openFamilyInfoSheet() {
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
                const Row(
                  children: [
                    Icon(
                      Icons.error_outline,
                      size: 20,
                      color: AppColors.primaryBlue,
                    ),
                    SizedBox(width: 8),
                    Text(
                      AppStrings.familyInfoTitle,
                      style: TextStyle(
                        fontSize: 16.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                const Text(
                  AppStrings.familyInfoBody,
                  style: TextStyle(
                    fontSize: 13.5,
                    height: 1.45,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 18),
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
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _openCodeSetupSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surfaceWhite,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => _FamilyCodeSetupSheet(
        inviteCode: _inviteCode,
        loadInviteCode: _live ? _loadInviteCode : null,
        onJoinedWithCode: (code, displayName) async {
          if (_live) {
            final messenger = ScaffoldMessenger.of(context);
            final ok = await _family.join(
              token: code,
              displayName: displayName.isEmpty ? 'Anggota Keluarga' : displayName,
            );
            messenger.showSnackBar(
              SnackBar(
                content: Text(
                  ok
                      ? AppStrings.familyJoinedSuccess
                      : _familyErrorText(_family.lastError),
                ),
                duration: const Duration(seconds: 3),
              ),
            );
            return;
          }
          setState(() {
            _inviteCode = code;
            if (displayName.isNotEmpty) {
              _members.add(
                _FamilyMember(
                  initial: displayName[0].toUpperCase(),
                  name: displayName,
                  lastUpdated: 'Baru bergabung',
                  location: 'Terhubung via kode $code',
                  distance: '0.1 km',
                  status: FamilyMemberStatus.checkIn,
                ),
              );
            }
          });
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(AppStrings.familyJoinedSuccess),
              duration: Duration(seconds: 2),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final totalMembers = _members.length + 1;

    return SafeArea(
      bottom: false,
      child: ColoredBox(
        color: const Color(0xFFF8FAFC),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 18, 16, 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text(
                          AppStrings.familyTitle,
                          style: TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Semantics(
                          button: true,
                          label: AppStrings.familyInfoSemanticLabel,
                          child: InkWell(
                            borderRadius: BorderRadius.circular(14),
                            onTap: _openFamilyInfoSheet,
                            child: const Padding(
                              padding: EdgeInsets.all(4),
                              child: Icon(
                                Icons.error_outline,
                                size: 19,
                                color: AppColors.textMuted,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: AppColors.primaryBlue,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(22),
                        ),
                      ),
                      onPressed: _openCodeSetupSheet,
                      icon: const Icon(
                        Icons.add,
                        size: 18,
                        color: Colors.white,
                      ),
                      label: const Text(
                        AppStrings.familyAddButton,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              _FamilyStatusCard(
                totalMembers: totalMembers,
                safeCount: _safeCount,
                evacuatingCount: _evacuatingCount,
                checkInCount: _checkInCount,
                onBroadcastSafe: _broadcastSafe,
              ),
              const SizedBox(height: 20),
              const Text(
                AppStrings.familyMembersTitle,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                ),
              ),
              const SizedBox(height: 12),
              for (var i = 0; i < _members.length; i++) ...[
                _FamilyMemberCard(
                  member: _members[i],
                  onRequestCheck: _requestMemberCheck,
                  onMarkSafe: () => _markMemberSafe(i),
                ),
                if (i < _members.length - 1) const SizedBox(height: 12),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _FamilyStatusCard extends StatelessWidget {
  const _FamilyStatusCard({
    required this.totalMembers,
    required this.safeCount,
    required this.evacuatingCount,
    required this.checkInCount,
    required this.onBroadcastSafe,
  });

  final int totalMembers;
  final int safeCount;
  final int evacuatingCount;
  final int checkInCount;
  final VoidCallback onBroadcastSafe;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppColors.surfaceWhite,
        borderRadius: BorderRadius.circular(24),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0D0F172A),
            blurRadius: 20,
            offset: Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                AppStrings.familyStatusBadge,
                style: TextStyle(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.people_outline,
                      size: 14,
                      color: AppColors.textSecondary,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      '$totalMembers anggota',
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: _StatusMetric(
                  icon: Icons.check,
                  iconColor: const Color(0xFF16A34A),
                  circleColor: const Color(0xFFDCFCE7),
                  count: '$safeCount Orang',
                  label: AppStrings.familyStatusSafe,
                ),
              ),
              Expanded(
                child: _StatusMetric(
                  icon: Icons.directions_walk,
                  iconColor: const Color(0xFF0284C7),
                  circleColor: const Color(0xFFE0F2FE),
                  count: '$evacuatingCount Orang',
                  label: AppStrings.familyStatusEvacuating,
                ),
              ),
              Expanded(
                child: _StatusMetric(
                  icon: Icons.help_outline,
                  iconColor: const Color(0xFFDC2626),
                  circleColor: const Color(0xFFFEE2E2),
                  count: '$checkInCount Orang',
                  label: AppStrings.familyStatusCheckIn,
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          SizedBox(
            width: double.infinity,
            height: 44,
            child: FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.primaryBlue,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              onPressed: onBroadcastSafe,
              icon: const Icon(
                Icons.verified_user,
                size: 18,
                color: Colors.white,
              ),
              label: const Text(
                AppStrings.familyBroadcastSafe,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StatusMetric extends StatelessWidget {
  const _StatusMetric({
    required this.icon,
    required this.iconColor,
    required this.circleColor,
    required this.count,
    required this.label,
  });

  final IconData icon;
  final Color iconColor;
  final Color circleColor;
  final String count;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: circleColor,
            shape: BoxShape.circle,
          ),
          child: Icon(icon, size: 18, color: iconColor),
        ),
        const SizedBox(height: 8),
        Text(
          count,
          style: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: AppColors.textPrimary,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: const TextStyle(
            fontSize: 11.5,
            color: AppColors.textMuted,
          ),
        ),
      ],
    );
  }
}

class _FamilyMemberCard extends StatelessWidget {
  const _FamilyMemberCard({
    required this.member,
    required this.onRequestCheck,
    required this.onMarkSafe,
  });

  final _FamilyMember member;
  final VoidCallback onRequestCheck;
  final VoidCallback onMarkSafe;

  @override
  Widget build(BuildContext context) {
    final isSafe = member.status == FamilyMemberStatus.safe;
    final avatarBg =
        isSafe ? const Color(0xFFDCFCE7) : const Color(0xFFE0F2FE);
    final avatarFg =
        isSafe ? const Color(0xFF16A34A) : const Color(0xFF0284C7);
    final badgeText = isSafe
        ? AppStrings.familyStatusSafe
        : member.status == FamilyMemberStatus.evacuating
            ? AppStrings.familyStatusHeadingPosko
            : AppStrings.familyStatusCheckIn;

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
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 21,
                backgroundColor: avatarBg,
                child: Text(
                  member.initial,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: avatarFg,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      member.name,
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      member.lastUpdated,
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: avatarBg,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  badgeText,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: avatarFg,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              const Icon(
                Icons.location_on,
                size: 16,
                color: AppColors.primaryBlue,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  member.location,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
              Text(
                member.distance,
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.textMuted,
                ),
              ),
            ],
          ),
          if (!isSafe) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 38,
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFFF1F5F9),
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onPressed: onRequestCheck,
                      icon: const Icon(
                        Icons.notifications_none,
                        size: 16,
                        color: AppColors.textSecondary,
                      ),
                      label: const Text(
                        AppStrings.familyRequestCheck,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: SizedBox(
                    height: 38,
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: AppColors.primaryBlue,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      onPressed: onMarkSafe,
                      icon: const Icon(
                        Icons.check,
                        size: 16,
                        color: Colors.white,
                      ),
                      label: const Text(
                        AppStrings.familyMarkSafe,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _FamilyCodeSetupSheet extends StatefulWidget {
  const _FamilyCodeSetupSheet({
    required this.inviteCode,
    required this.onJoinedWithCode,
    this.loadInviteCode,
  });

  final String inviteCode;
  final Future<String?> Function()? loadInviteCode;
  final void Function(String code, String displayName) onJoinedWithCode;

  @override
  State<_FamilyCodeSetupSheet> createState() => _FamilyCodeSetupSheetState();
}

class _FamilyCodeSetupSheetState extends State<_FamilyCodeSetupSheet> {
  final TextEditingController _codeController = TextEditingController();
  final TextEditingController _nameController = TextEditingController();
  bool _joinTab = true;
  late String _inviteCode = widget.inviteCode;

  Future<void> _openShareTab() async {
    setState(() => _joinTab = false);
    final loader = widget.loadInviteCode;
    if (loader == null) return;
    final code = await loader();
    if (mounted && code != null) setState(() => _inviteCode = code);
  }

  @override
  void dispose() {
    _codeController.dispose();
    _nameController.dispose();
    super.dispose();
  }

  void _submitJoin() {
    final code = _codeController.text.trim().toUpperCase();
    if (code.isEmpty) return;
    final name = _nameController.text.trim();
    Navigator.of(context).pop();
    widget.onJoinedWithCode(code, name);
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 20, 20, 24 + bottomInset),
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
              AppStrings.familyCodeSheetTitle,
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              AppStrings.familyCodeSheetSubtitle,
              style: TextStyle(
                fontSize: 12.5,
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: _SheetModeTab(
                    label: AppStrings.familyCodeTabJoin,
                    selected: _joinTab,
                    onTap: () => setState(() => _joinTab = true),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _SheetModeTab(
                    label: AppStrings.familyCodeTabShare,
                    selected: !_joinTab,
                    onTap: _openShareTab,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (_joinTab) ...[
              TextField(
                controller: _codeController,
                textCapitalization: TextCapitalization.characters,
                decoration: InputDecoration(
                  hintText: AppStrings.familyCodeHint,
                  filled: true,
                  fillColor: const Color(0xFFF3F4F6),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _nameController,
                decoration: InputDecoration(
                  hintText: AppStrings.familyDisplayNameHint,
                  filled: true,
                  fillColor: const Color(0xFFF3F4F6),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                height: 46,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.primaryBlue,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  onPressed: _submitJoin,
                  child: const Text(
                    AppStrings.familyJoinButton,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            ] else ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(vertical: 18),
                decoration: BoxDecoration(
                  color: const Color(0xFFF3F4F6),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(
                  _inviteCode,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 3,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
              const SizedBox(height: 10),
              const Text(
                AppStrings.familyShareNote,
                style: TextStyle(
                  fontSize: 12,
                  color: AppColors.textSecondary,
                ),
              ),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                height: 46,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.primaryBlue,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: _inviteCode));
                    Navigator.of(context).pop();
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text(AppStrings.familyCodeCopied),
                        duration: Duration(seconds: 2),
                      ),
                    );
                  },
                  icon: const Icon(Icons.copy, size: 18, color: Colors.white),
                  label: const Text(
                    AppStrings.familyCopyCode,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SheetModeTab extends StatelessWidget {
  const _SheetModeTab({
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
      color: selected ? AppColors.primaryBlue : const Color(0xFFF3F4F6),
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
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
