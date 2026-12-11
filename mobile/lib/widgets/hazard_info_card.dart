import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../l10n/app_strings.dart';
import '../models/hazard_summary.dart';
import '../theme/app_theme.dart';

class HazardInfoCard extends StatefulWidget {
  const HazardInfoCard({
    super.key,
    required this.summary,
  });

  final HazardSummary summary;

  @override
  State<HazardInfoCard> createState() => _HazardInfoCardState();
}

class _HazardInfoCardState extends State<HazardInfoCard> {
  bool _isExpanded = false;
  double _dragDeltaY = 0;

  void _handleDragUpdate(DragUpdateDetails details) {
    _dragDeltaY += details.delta.dy;
  }

  void _handleDragEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    if (velocity < -150 || _dragDeltaY < -24) {
      if (!_isExpanded) setState(() => _isExpanded = true);
    } else if (velocity > 150 || _dragDeltaY > 24) {
      if (_isExpanded) setState(() => _isExpanded = false);
    }
    _dragDeltaY = 0;
  }

  void _toggleExpanded() {
    setState(() => _isExpanded = !_isExpanded);
  }

  @override
  Widget build(BuildContext context) {
    final summary = widget.summary;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onVerticalDragStart: (_) => _dragDeltaY = 0,
      onVerticalDragUpdate: _handleDragUpdate,
      onVerticalDragEnd: _handleDragEnd,
      onTap: _toggleExpanded,
      child: Container(
        decoration: BoxDecoration(
          color: AppColors.surfaceWhite,
          borderRadius: BorderRadius.circular(24),
          boxShadow: const [
            BoxShadow(
              color: AppColors.shadow,
              blurRadius: 18,
              offset: Offset(0, 6),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 10),
            Center(
              child: Container(
                width: 44,
                height: 3.5,
                decoration: BoxDecoration(
                  color: AppColors.dragHandle,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: IntrinsicHeight(
                child: Row(
                  children: [
                    Expanded(
                      child: _MetricSlot(
                        label: AppStrings.metricTimeLabel,
                        icon: const Icon(
                          Icons.access_time,
                          color: AppColors.iconBlue,
                          size: 24,
                        ),
                        value: summary.timeValue,
                      ),
                    ),
                    const VerticalDivider(
                      width: 1,
                      thickness: 1,
                      color: AppColors.divider,
                    ),
                    Expanded(
                      child: _MetricSlot(
                        label: AppStrings.metricScaleLabel,
                        icon: const SizedBox(
                          width: 24,
                          height: 24,
                          child: CustomPaint(
                            painter: _SeismicPulsePainter(
                              color: AppColors.iconRed,
                            ),
                          ),
                        ),
                        value: summary.scaleValue,
                      ),
                    ),
                    const VerticalDivider(
                      width: 1,
                      thickness: 1,
                      color: AppColors.divider,
                    ),
                    Expanded(
                      child: _MetricSlot(
                        label: AppStrings.metricDistanceLabel,
                        icon: Transform.rotate(
                          angle: -math.pi / 4,
                          child: const Icon(
                            Icons.straighten,
                            color: AppColors.iconAmber,
                            size: 24,
                          ),
                        ),
                        value: summary.distanceValue,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),
            AnimatedSize(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: _isExpanded
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 16),
                          child: Divider(
                            height: 1,
                            thickness: 1,
                            color: AppColors.divider,
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                summary.name,
                                style: const TextStyle(
                                  fontSize: 15.5,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 6),
                              _DetailRow(
                                icon: Icons.location_on_outlined,
                                iconColor: AppColors.iconAmber,
                                text: summary.regionLabel,
                              ),
                              const SizedBox(height: 4),
                              _DetailRow(
                                icon: Icons.language,
                                iconColor: AppColors.iconBlue,
                                text: summary.coordsAndUpdated,
                              ),
                              const SizedBox(height: 4),
                              _DetailRow(
                                icon: Icons.error_outline,
                                iconColor: AppColors.iconRed,
                                text: summary.advisoryText,
                              ),
                            ],
                          ),
                        ),
                      ],
                    )
                  : const SizedBox.shrink(),
            ),
          ],
        ),
      ),
    );
  }
}

class _MetricSlot extends StatelessWidget {
  const _MetricSlot({
    required this.label,
    required this.icon,
    required this.value,
  });

  final String label;
  final Widget icon;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          icon,
          const SizedBox(height: 6),
          Text(
            value,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w500,
              color: AppColors.textMuted,
            ),
          ),
        ],
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({
    required this.icon,
    required this.iconColor,
    required this.text,
  });

  final IconData icon;
  final Color iconColor;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1.5),
          child: Icon(
            icon,
            size: 16,
            color: iconColor,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(
              fontSize: 12,
              height: 1.38,
              color: AppColors.textSecondary,
            ),
          ),
        ),
      ],
    );
  }
}

class _SeismicPulsePainter extends CustomPainter {
  const _SeismicPulsePainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2.0
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final midY = size.height * 0.55;
    final path = Path()
      ..moveTo(0, midY)
      ..lineTo(size.width * 0.24, midY)
      ..lineTo(size.width * 0.36, size.height * 0.2)
      ..lineTo(size.width * 0.52, size.height * 0.88)
      ..lineTo(size.width * 0.68, size.height * 0.42)
      ..lineTo(size.width * 0.78, midY)
      ..lineTo(size.width, midY);

    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _SeismicPulsePainter oldDelegate) {
    return oldDelegate.color != color;
  }
}
