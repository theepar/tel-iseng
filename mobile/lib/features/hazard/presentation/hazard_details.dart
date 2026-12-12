import 'package:flutter/material.dart';

import '../../../core/strings/app_strings.dart';
import '../../../core/theme/app_theme.dart';
import '../data/hazard_text.dart';
import '../data/magma_map.dart';
import '../models/hazard_summary.dart';

String hazardArea(HazardSummary summary) => summary.area.isNotEmpty
    ? summary.area
    : MagmaMapStore.areaNear(summary.center);

Color _toneFor(String label) {
  final text = label.toLowerCase();
  if (text.startsWith('tidak')) return const Color(0xFF047857);
  if (text.contains('awas') ||
      text.contains('siaga') ||
      text.contains('tsunami') ||
      text.contains('erupsi')) {
    return AppColors.iconRed;
  }
  if (text.contains('waspada')) return const Color(0xFFB45309);
  if (text.contains('normal')) return const Color(0xFF047857);
  return AppColors.primaryBlue;
}

class HazardDetails extends StatelessWidget {
  const HazardDetails({super.key, required this.summary});

  final HazardSummary summary;

  @override
  Widget build(BuildContext context) {
    final area = hazardArea(summary);
    final labels = [
      for (final label in summary.regionLabel.split(' · '))
        if (label.trim().isNotEmpty &&
            label != summary.distanceValue &&
            prettyArea(label).toLowerCase() != area.toLowerCase())
          prettyArea(label),
    ];
    final blocks = parseAdvice(summary.advisoryText);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (labels.isNotEmpty) ...[
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [for (final label in labels) _Chip(label: label)],
          ),
          const SizedBox(height: 10),
        ],
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AppColors.divider),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(
                Icons.location_on,
                size: 20,
                color: AppColors.iconAmber,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (area.isNotEmpty) ...[
                      Text(
                        area,
                        style: const TextStyle(
                          fontSize: 14.5,
                          height: 1.3,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 3),
                    ],
                    Text(
                      summary.coordsAndUpdated,
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (blocks.isNotEmpty) ...[
          const SizedBox(height: 14),
          const Text(
            AppStrings.hazardAdviceTitle,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w800,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 8),
          for (final block in blocks) _Advice(block: block),
        ],
      ],
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final tone = _toneFor(label);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: tone.withValues(alpha: 0.11),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: tone,
        ),
      ),
    );
  }
}

class _Advice extends StatelessWidget {
  const _Advice({required this.block});

  final AdviceBlock block;

  static const _body = TextStyle(
    fontSize: 13,
    height: 1.45,
    color: AppColors.textSecondary,
  );

  @override
  Widget build(BuildContext context) {
    if (block.kind == AdviceKind.heading) {
      return Padding(
        padding: const EdgeInsets.only(top: 4, bottom: 6),
        child: Text(
          block.text,
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: AppColors.textPrimary,
          ),
        ),
      );
    }
    if (block.kind == AdviceKind.text) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(block.text, style: _body),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 26,
            child: block.marker.isEmpty
                ? const Padding(
                    padding: EdgeInsets.only(top: 7, left: 6),
                    child: Align(
                      alignment: Alignment.topLeft,
                      child: Icon(
                        Icons.circle,
                        size: 6,
                        color: AppColors.primaryBlue,
                      ),
                    ),
                  )
                : Align(
                    alignment: Alignment.topLeft,
                    child: Container(
                      width: 19,
                      height: 19,
                      alignment: Alignment.center,
                      decoration: const BoxDecoration(
                        color: Color(0xFFE0EEFF),
                        shape: BoxShape.circle,
                      ),
                      child: Text(
                        block.marker,
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: AppColors.primaryBlue,
                        ),
                      ),
                    ),
                  ),
          ),
          Expanded(child: Text(block.text, style: _body)),
        ],
      ),
    );
  }
}
