import 'package:flutter/material.dart';

import '../../../core/accessibility/accessibility.dart';
import '../../../core/motion/motion.dart';
import '../../../core/theme/app_theme.dart';
import '../../hazard/data/magma_map.dart';
import '../../hazard/models/hazard_style.dart';
import '../../hazard/models/hazard_summary.dart';

const _line = Color(0xFFE8EDF3);

class _Profile {
  const _Profile(this.label, this.icon, this.isOn, this.set);

  final String label;
  final IconData icon;
  final bool Function() isOn;
  final Future<void> Function(bool on) set;
}

List<_Profile> _profiles() {
  final a11y = Accessibility.instance;
  final motion = Motion.instance;
  return [
    _Profile(
      'Penglihatan rendah',
      Icons.zoom_in,
      () =>
          a11y.textSize == TextSize.extraLarge &&
          a11y.boldText &&
          a11y.highContrast,
      (on) async {
        await a11y.setTextSize(on ? TextSize.extraLarge : TextSize.normal);
        await a11y.setBoldText(on);
        await a11y.setHighContrast(on);
      },
    ),
    _Profile(
      'Sulit beda warna',
      Icons.palette_outlined,
      () => a11y.colorSafe,
      a11y.setColorSafe,
    ),
    _Profile(
      'Tangan gemetar',
      Icons.touch_app_outlined,
      () => a11y.largeTargets,
      a11y.setLargeTargets,
    ),
    _Profile(
      'Mudah pusing',
      Icons.motion_photos_off_outlined,
      () => !motion.preference,
      (on) => motion.setEnabled(!on),
    ),
  ];
}

int _activeCount() {
  final a11y = Accessibility.instance;
  return [
    a11y.textSize != TextSize.normal,
    a11y.boldText,
    a11y.highContrast,
    a11y.colorSafe,
    a11y.largeTargets,
    !Motion.instance.preference,
  ].where((on) => on).length;
}

Future<void> _reset() async {
  final a11y = Accessibility.instance;
  await a11y.setTextSize(TextSize.normal);
  await a11y.setBoldText(false);
  await a11y.setHighContrast(false);
  await a11y.setColorSafe(false);
  await a11y.setLargeTargets(false);
  await Motion.instance.setEnabled(true);
}

class AccessibilityScreen extends StatelessWidget {
  const AccessibilityScreen({super.key});

  static const title = 'Aksesibilitas';

  @override
  Widget build(BuildContext context) {
    final a11y = Accessibility.instance;
    final motion = Motion.instance;
    return Scaffold(
      backgroundColor: const Color(0xFFF4F6F9),
      appBar: AppBar(
        backgroundColor: AppColors.surfaceWhite,
        surfaceTintColor: Colors.transparent,
        titleSpacing: 0,
        title: const Text(
          title,
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
        ),
      ),
      body: ListenableBuilder(
        listenable: Listenable.merge([a11y, motion]),
        builder: (context, _) {
          final active = _activeCount();
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
            children: Reveal.list([
              const _Preview(),
              _Section(
                icon: Icons.visibility_outlined,
                title: 'Penglihatan',
                children: [
                  const Text(
                    'Ukuran teks',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      for (final size in TextSize.values) ...[
                        if (size.index > 0) const SizedBox(width: 8),
                        Expanded(child: _SizeTile(size: size)),
                      ],
                    ],
                  ),
                  _Toggle(
                    title: 'Teks tebal',
                    subtitle: 'Huruf lebih mudah dibaca',
                    value: a11y.boldText,
                    onChanged: a11y.setBoldText,
                  ),
                  _Toggle(
                    title: 'Kontras tinggi',
                    subtitle: 'Warna teks dan peta lebih tegas',
                    value: a11y.highContrast,
                    onChanged: a11y.setHighContrast,
                  ),
                ],
              ),
              _Section(
                icon: Icons.bolt_outlined,
                title: 'Profil cepat',
                children: [
                  const Text(
                    'Satu ketukan menyalakan beberapa pengaturan sekaligus.',
                    style: TextStyle(color: AppColors.textSecondary),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final profile in _profiles())
                        FilterChip(
                          avatar: profile.isOn()
                              ? null
                              : Icon(profile.icon, size: 18),
                          label: Text(profile.label),
                          selected: profile.isOn(),
                          chipAnimationStyle: Motion.chipStyle,
                          onSelected: profile.set,
                        ),
                    ],
                  ),
                ],
              ),
              _Section(
                icon: Icons.palette_outlined,
                title: 'Buta warna',
                children: [
                  _Toggle(
                    title: 'Warna ramah buta warna',
                    subtitle: 'Palet Okabe-Ito untuk ikon bencana dan level gunung api',
                    value: a11y.colorSafe,
                    onChanged: a11y.setColorSafe,
                  ),
                ],
              ),
              _Section(
                icon: Icons.pan_tool_alt_outlined,
                title: 'Gerak dan sentuhan',
                children: [
                  _Toggle(
                    title: 'Tombol lebih besar',
                    subtitle: 'Area sentuh lebih luas untuk tangan gemetar',
                    value: a11y.largeTargets,
                    onChanged: a11y.setLargeTargets,
                  ),
                  _Toggle(
                    title: 'Kurangi animasi',
                    subtitle: 'Untuk yang mudah pusing oleh gerakan',
                    value: !motion.preference,
                    onChanged: (value) => motion.setEnabled(!value),
                  ),
                ],
              ),
              const _Section(
                icon: Icons.hearing_outlined,
                title: 'Tunanetra',
                children: [
                  _Step(1, 'Buka Pengaturan Android, pilih Aksesibilitas.'),
                  _Step(2, 'Pilih TalkBack, lalu aktifkan.'),
                  _Step(
                    3,
                    'Kembali ke aplikasi. Ukuran dan ketebalan teks dari '
                    'sistem juga diikuti.',
                  ),
                ],
              ),
              AnimatedSwitcher(
                duration: Motion.selectionDuration,
                child: active == 0
                    ? const SizedBox(width: double.infinity)
                    : OutlinedButton.icon(
                        key: const ValueKey('reset'),
                        onPressed: _reset,
                        icon: const Icon(Icons.restart_alt),
                        label: Text('Kembalikan ke awal ($active aktif)'),
                      ),
              ),
            ]),
          );
        },
      ),
    );
  }
}

class _Preview extends StatelessWidget {
  const _Preview();

  static const _hazards = {
    HazardKind.volcano: 'Gunung api',
    HazardKind.earthquake: 'Gempa',
    HazardKind.landslide: 'Gerakan tanah',
    HazardKind.tsunami: 'Tsunami',
  };

  static const _levels = {1: 'Normal', 2: 'Waspada', 3: 'Siaga', 4: 'Awas'};

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surfaceWhite,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.primaryBlue, width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Pratinjau langsung',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w800,
              color: AppColors.primaryBlue,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'Contoh tampilan ikon bencana dan level gunung api.',
            style: TextStyle(color: AppColors.textPrimary, height: 1.35),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 14,
            runSpacing: 6,
            children: [
              for (final entry in _hazards.entries)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(entry.key.icon, color: entry.key.color, size: 20),
                    const SizedBox(width: 5),
                    Text(entry.value, style: const TextStyle(fontSize: 12.5)),
                  ],
                ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final entry in _levels.entries)
                AnimatedContainer(
                  duration: Motion.selectionDuration,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: magmaLevelColor(entry.key),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    entry.value,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color:
                          magmaLevelColor(entry.key).computeLuminance() > 0.35
                          ? AppColors.textPrimary
                          : Colors.white,
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({
    required this.icon,
    required this.title,
    required this.children,
  });

  final IconData icon;
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: 12),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: _line),
    ),
    child: Material(
      color: AppColors.surfaceWhite,
      borderRadius: BorderRadius.circular(18),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(7),
                    decoration: BoxDecoration(
                      color: AppColors.primaryBlue.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(icon, size: 18, color: AppColors.primaryBlue),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      title,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            ...children,
          ],
        ),
      ),
    ),
  );
}

class _SizeTile extends StatelessWidget {
  const _SizeTile({required this.size});

  final TextSize size;

  @override
  Widget build(BuildContext context) {
    final selected = Accessibility.instance.textSize == size;
    final color = selected ? Colors.white : AppColors.textPrimary;
    return Semantics(
      button: true,
      selected: selected,
      child: PressableInkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => Accessibility.instance.setTextSize(size),
        child: AnimatedContainer(
          duration: Motion.selectionDuration,
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
          decoration: BoxDecoration(
            color: selected ? AppColors.primaryBlue : const Color(0xFFF1F5F9),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            children: [
              ExcludeSemantics(
                child: Text(
                  'A',
                  textScaler: TextScaler.noScaling,
                  style: TextStyle(
                    fontSize: 18 * size.factor,
                    fontWeight: FontWeight.w800,
                    color: color,
                  ),
                ),
              ),
              FittedBox(
                child: Text(
                  size.label,
                  style: TextStyle(fontSize: 12, color: color),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Toggle extends StatelessWidget {
  const _Toggle({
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
  Widget build(BuildContext context) => SwitchListTile(
    key: Motion.toggleKey((title, value)),
    contentPadding: EdgeInsets.zero,
    title: Text(title),
    subtitle: Text(subtitle),
    value: value,
    onChanged: onChanged,
  );
}

class _Step extends StatelessWidget {
  const _Step(this.number, this.text);

  final int number;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        CircleAvatar(
          radius: 11,
          backgroundColor: AppColors.primaryBlue,
          child: Text(
            '$number',
            textScaler: TextScaler.noScaling,
            style: const TextStyle(fontSize: 12, color: Colors.white),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(color: AppColors.textSecondary, height: 1.4),
          ),
        ),
      ],
    ),
  );
}
