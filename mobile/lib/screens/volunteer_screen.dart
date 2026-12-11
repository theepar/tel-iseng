import 'package:flutter/material.dart';

import '../data/app_data.dart';
import '../l10n/app_strings.dart';
import '../theme/app_theme.dart';

class _VolunteerTask {
  const _VolunteerTask({
    required this.title,
    required this.location,
    required this.filledCount,
    required this.totalCount,
    required this.logistics,
    this.hazardTag,
    this.hazardIcon,
    this.hazardTagBg,
    this.hazardTagFg,
    this.priorityTag,
  });

  final String title;
  final String location;
  final int filledCount;
  final int totalCount;
  final List<String> logistics;
  final String? hazardTag;
  final IconData? hazardIcon;
  final Color? hazardTagBg;
  final Color? hazardTagFg;
  final String? priorityTag;
}

class VolunteerScreen extends StatefulWidget {
  const VolunteerScreen({super.key});

  @override
  State<VolunteerScreen> createState() => _VolunteerScreenState();
}

class _VolunteerScreenState extends State<VolunteerScreen> {
  int? _expandedIndex;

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

  static List<String> _splitNeeds(String needs) => needs
      .split(RegExp(r'[,;\n]'))
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty)
      .toList();

  List<_VolunteerTask> get _tasks {
    final data = AppData.instance;
    if (!data.isLive) return _demoTasks;
    final forums = data.poskoForums;
    if (forums.isNotEmpty) {
      return [
        for (final f in forums)
          _VolunteerTask(
            title: f.name,
            location: f.address.isEmpty ? f.description : f.address,
            filledCount: 0,
            totalCount: (data.shelterById(f.poskoId)?.capacity ?? 0).clamp(1, 1 << 20),
            logistics: _splitNeeds(f.needs),
            priorityTag: f.open ? 'Buka' : 'Ditutup',
          ),
      ];
    }
    return [
      for (final s in data.shelters.where((s) => s.type == 'posko'))
        _VolunteerTask(
          title: s.name,
          location: s.address,
          filledCount: 0,
          totalCount: s.capacity.clamp(1, 1 << 20),
          logistics: _splitNeeds(s.needs),
        ),
    ];
  }

  static const List<_VolunteerTask> _demoTasks = [
    _VolunteerTask(
      hazardTag: 'Gunung Api',
      hazardIcon: Icons.volcano,
      hazardTagBg: Color(0xFFFFF4E6),
      hazardTagFg: Color(0xFFD97706),
      priorityTag: 'Siaga',
      title: 'Distribusi Masker N95 & Logistik Posko',
      location: 'Barak Pengungsian Glagaharjo',
      filledCount: 14,
      totalCount: 20,
      logistics: ['Masker N95', 'Air Bersih', 'Obat Tetes Mata'],
    ),
    _VolunteerTask(
      hazardTag: 'Gempa',
      hazardIcon: Icons.waves,
      hazardTagBg: Color(0xFFE0F2FE),
      hazardTagFg: Color(0xFF0284C7),
      priorityTag: 'Prioritas',
      title: 'Asesmen Cepat Kerusakan & Tenda Terbuka',
      location: 'Stadion Maguwoharjo – Sektor Barat',
      filledCount: 8,
      totalCount: 15,
      logistics: ['Tenda Pleoton', 'Terpal', 'Penerangan Portabel'],
    ),
    _VolunteerTask(
      hazardTag: 'Longsor',
      hazardIcon: Icons.warning_rounded,
      hazardTagBg: Color(0xFFF1F5F9),
      hazardTagFg: Color(0xFF1E293B),
      priorityTag: 'Siaga',
      title: 'Pemantauan Retakan Lereng & Buka Akses Jalan',
      location: 'Perbukitan Menoreh – Jalur Samigaluh',
      filledCount: 6,
      totalCount: 12,
      logistics: ['Sekop & Cangkul', 'Tali Pengaman', 'HT / Radio Komunikasi'],
    ),
  ];

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      bottom: false,
      child: ColoredBox(
        color: const Color(0xFFF8FAFC),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                AppStrings.volunteerTitle,
                style: TextStyle(
                  fontSize: 21,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textPrimary,
                ),
              ),
              const SizedBox(height: 16),
              for (var i = 0; i < _tasks.length; i++) ...[
                _VolunteerTaskCard(
                  task: _tasks[i],
                  expanded: _expandedIndex == i,
                  onToggle: () {
                    setState(() {
                      _expandedIndex = _expandedIndex == i ? null : i;
                    });
                  },
                ),
                if (i < _tasks.length - 1) const SizedBox(height: 12),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _VolunteerTaskCard extends StatelessWidget {
  const _VolunteerTaskCard({
    required this.task,
    required this.expanded,
    required this.onToggle,
  });

  final _VolunteerTask task;
  final bool expanded;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final progress = (task.filledCount / task.totalCount).clamp(0.0, 1.0);

    return Container(
      decoration: BoxDecoration(
        color: AppColors.surfaceWhite,
        borderRadius: BorderRadius.circular(20),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0B0F172A),
            blurRadius: 16,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: onToggle,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (task.hazardTag != null) ...[
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: task.hazardTagBg,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              task.hazardIcon,
                              size: 14,
                              color: task.hazardTagFg,
                            ),
                            const SizedBox(width: 5),
                            Text(
                              task.hazardTag!,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: task.hazardTagFg,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (task.priorityTag != null) ...[
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF1F5F9),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Text(
                            task.priorityTag!,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ),
                      ],
                      const Spacer(),
                      Icon(
                        expanded
                            ? Icons.keyboard_arrow_up
                            : Icons.keyboard_arrow_down,
                        size: 22,
                        color: expanded
                            ? AppColors.primaryBlue
                            : AppColors.navInactive,
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                ],
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        task.title,
                        style: const TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w700,
                          height: 1.25,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                    if (task.hazardTag == null) ...[
                      const SizedBox(width: 8),
                      Icon(
                        expanded
                            ? Icons.keyboard_arrow_up
                            : Icons.keyboard_arrow_down,
                        size: 22,
                        color: expanded
                            ? AppColors.primaryBlue
                            : AppColors.navInactive,
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    const Icon(
                      Icons.location_on,
                      size: 15,
                      color: AppColors.navInactive,
                    ),
                    const SizedBox(width: 5),
                    Expanded(
                      child: Text(
                        task.location,
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: AppColors.textMuted,
                        ),
                      ),
                    ),
                  ],
                ),
                AnimatedSize(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.topCenter,
                  child: expanded
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const SizedBox(height: 12),
                            const Divider(
                              height: 1,
                              thickness: 1,
                              color: AppColors.divider,
                            ),
                            const SizedBox(height: 12),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                const Text(
                                  AppStrings.volunteerNeedLabel,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                                Text(
                                  '${task.filledCount}/${task.totalCount} orang',
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.primaryBlue,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(6),
                              child: LinearProgressIndicator(
                                value: progress,
                                minHeight: 7,
                                backgroundColor: const Color(0xFFF1F5F9),
                                valueColor: const AlwaysStoppedAnimation<Color>(
                                  AppColors.primaryBlue,
                                ),
                              ),
                            ),
                            const SizedBox(height: 14),
                            const Text(
                              AppStrings.volunteerLogisticsLabel,
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: AppColors.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 8),
                            for (final item in task.logistics) ...[
                              Padding(
                                padding: const EdgeInsets.only(bottom: 5),
                                child: Row(
                                  children: [
                                    Container(
                                      width: 6,
                                      height: 6,
                                      decoration: const BoxDecoration(
                                        color: AppColors.primaryBlue,
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                    const SizedBox(width: 9),
                                    Text(
                                      item,
                                      style: const TextStyle(
                                        fontSize: 13,
                                        color: AppColors.textPrimary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ],
                        )
                      : const SizedBox(width: double.infinity, height: 0),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
