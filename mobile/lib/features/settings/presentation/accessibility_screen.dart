import 'package:flutter/material.dart';

import '../../../core/accessibility/accessibility.dart';
import '../../../core/motion/motion.dart';
import '../../../core/theme/app_theme.dart';
import '../../hazard/models/hazard_style.dart';
import '../../hazard/models/hazard_summary.dart';

class AccessibilityScreen extends StatelessWidget {
  const AccessibilityScreen({super.key});

  static const title = 'Aksesibilitas';

  static const _hazards = {
    HazardKind.volcano: 'Gunung api',
    HazardKind.earthquake: 'Gempa',
    HazardKind.landslide: 'Gerakan tanah',
    HazardKind.tsunami: 'Tsunami',
  };

  @override
  Widget build(BuildContext context) {
    final a11y = Accessibility.instance;
    final motion = Motion.instance;
    return Scaffold(
      appBar: AppBar(title: const Text(title)),
      body: ListenableBuilder(
        listenable: Listenable.merge([a11y, motion]),
        builder: (context, _) => ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
          children: [
            const _Heading('Penglihatan (rabun, penglihatan rendah)'),
            const Text('Ukuran teks'),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                for (final size in TextSize.values)
                  ChoiceChip(
                    label: Text(size.label),
                    selected: a11y.textSize == size,
                    onSelected: (_) => a11y.setTextSize(size),
                  ),
              ],
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Teks tebal'),
              value: a11y.boldText,
              onChanged: a11y.setBoldText,
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Kontras tinggi'),
              subtitle: const Text('Warna teks dan peta lebih tegas'),
              value: a11y.highContrast,
              onChanged: a11y.setHighContrast,
            ),
            const _Heading('Buta warna'),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Warna ramah buta warna'),
              subtitle: const Text(
                'Palet Okabe-Ito untuk ikon bencana dan level gunung api',
              ),
              value: a11y.colorSafe,
              onChanged: a11y.setColorSafe,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 16,
              runSpacing: 8,
              children: [
                for (final entry in _hazards.entries)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(entry.key.icon, color: entry.key.color),
                      const SizedBox(width: 6),
                      Text(entry.value),
                    ],
                  ),
              ],
            ),
            const _Heading('Gerak dan sentuhan'),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Tombol lebih besar'),
              subtitle: const Text(
                'Area sentuh lebih luas untuk tangan gemetar',
              ),
              value: a11y.largeTargets,
              onChanged: a11y.setLargeTargets,
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Kurangi animasi'),
              subtitle: const Text('Untuk yang mudah pusing oleh gerakan'),
              value: !motion.preference,
              onChanged: (value) => motion.setEnabled(!value),
            ),
            const _Heading('Tunanetra'),
            const Text(
              'Aktifkan TalkBack di Pengaturan Android > Aksesibilitas. '
              'Ukuran teks dan teks tebal dari sistem juga diikuti aplikasi ini.',
              style: TextStyle(color: AppColors.textSecondary),
            ),
          ],
        ),
      ),
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 18, bottom: 8),
    child: Semantics(
      header: true,
      child: Text(
        text,
        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
      ),
    ),
  );
}
