import 'dart:async';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';

import '../../../core/strings/app_strings.dart';
import '../models/hazard_summary.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/motion/motion.dart';
import '../../../shared/widgets/map_card.dart';
import '../../../shared/widgets/freshness_badge.dart';
import '../../../shared/widgets/magma_attribution.dart';

class HazardInfoCard extends StatefulWidget {
  const HazardInfoCard({
    super.key,
    required this.summary,
    this.onSwipeDown,
    this.fetchedAt,
    this.stale = false,
    this.startMinimized = false,
  });

  final HazardSummary summary;
  final VoidCallback? onSwipeDown;
  final DateTime? fetchedAt;
  final bool stale;
  final bool startMinimized;

  @override
  State<HazardInfoCard> createState() => _HazardInfoCardState();
}

enum _CardStage { minimized, normal, expanded }

class _HazardInfoCardState extends State<HazardInfoCard> {
  late _CardStage _stage = widget.startMinimized
      ? _CardStage.minimized
      : _CardStage.normal;

  bool get _isExpanded => _stage == _CardStage.expanded;
  bool get _isMinimized => _stage == _CardStage.minimized;

  @override
  Widget build(BuildContext context) {
    final summary = widget.summary;
    final maxDetailsHeight = MediaQuery.sizeOf(context).height * 0.34;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _isMinimized
          ? () => setState(() => _stage = _CardStage.normal)
          : null,
      child: MapCardDrag(
        onExpand: _isExpanded
            ? null
            : () => setState(() {
                _stage = _isMinimized ? _CardStage.normal : _CardStage.expanded;
              }),
        onCollapse: _isMinimized
            ? null
            : () => setState(() {
                _stage = _isExpanded ? _CardStage.normal : _CardStage.minimized;
              }),
        onDismiss: widget.onSwipeDown,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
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
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => setState(() {
                      _stage = _isMinimized
                          ? _CardStage.normal
                          : _CardStage.minimized;
                    }),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const SizedBox(height: 10),
                        Center(
                          child: AnimatedContainer(
                            duration: Motion.selectionDuration,
                            curve: Curves.easeOutCubic,
                            width: _isMinimized
                                ? 36
                                : _isExpanded
                                ? 60
                                : 48,
                            height: 4,
                            decoration: BoxDecoration(
                              color: _isExpanded
                                  ? AppColors.primaryBlue
                                  : AppColors.dragHandle,
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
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
                  const SizedBox(height: 12),
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 16),
                    child: Divider(
                      height: 1,
                      thickness: 1,
                      color: AppColors.divider,
                    ),
                  ),
                  AnimatedPadding(
                    duration: Motion.selectionDuration,
                    curve: Curves.easeOutCubic,
                    padding: EdgeInsets.fromLTRB(
                      16,
                      12,
                      16,
                      _isMinimized ? 14 : 6,
                    ),
                    child: Text(
                      summary.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                  _CardSection(
                    visible: !_isMinimized,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxHeight: maxDetailsHeight),
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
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
                            const SizedBox(height: 8),
                            FreshnessBadge(
                              fetchedAt: widget.fetchedAt,
                              stale: widget.stale,
                            ),
                            const SizedBox(height: 4),
                            const MagmaAttribution(),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            _CardSection(
              visible: _isExpanded,
              child: Padding(
                padding: const EdgeInsets.only(top: 10),
                child: _SwipeFeltButton(
                  onConfirmed: () {
                    if (!mounted) return;
                    setState(() => _stage = _CardStage.normal);
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CardSection extends StatelessWidget {
  const _CardSection({required this.visible, required this.child});

  final bool visible;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(end: visible ? 1 : 0),
      duration: Motion.d(Duration(milliseconds: visible ? 240 : 180)),
      curve: Curves.easeOutCubic,
      child: child,
      builder: (context, progress, child) {
        if (progress == 0) return const SizedBox(width: double.infinity);
        return IgnorePointer(
          ignoring: !visible,
          child: ClipRect(
            child: Align(
              alignment: Alignment.topCenter,
              heightFactor: progress,
              child: Opacity(opacity: progress, child: child),
            ),
          ),
        );
      },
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
              fontSize: 12,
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
          child: Icon(icon, size: 16, color: iconColor),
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

class _SwipeFeltButton extends StatefulWidget {
  const _SwipeFeltButton({required this.onConfirmed});

  final VoidCallback onConfirmed;

  @override
  State<_SwipeFeltButton> createState() => _SwipeFeltButtonState();
}

class _SwipeFeltButtonState extends State<_SwipeFeltButton> {
  double _dragOffset = 0;
  bool _isDragging = false;
  bool _confirmed = false;
  Timer? _resetTimer;

  static const double _trackHeight = 48;
  static const double _thumbSize = 38;
  static const double _horizontalPadding = 5;

  @override
  void dispose() {
    _resetTimer?.cancel();
    super.dispose();
  }

  void _confirmSwipe(double maxOffset) {
    setState(() {
      _dragOffset = maxOffset;
      _isDragging = false;
      _confirmed = true;
    });
    _resetTimer?.cancel();
    _resetTimer = Timer(const Duration(milliseconds: 1100), () {
      if (!mounted) return;
      widget.onConfirmed();
    });
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxOffset =
            (constraints.maxWidth - _thumbSize - (_horizontalPadding * 2))
                .clamp(0.0, double.infinity);
        final progress = maxOffset == 0
            ? 0.0
            : (_dragOffset / maxOffset).clamp(0.0, 1.0);

        return SizedBox(
          width: double.infinity,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(26),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
              child: AnimatedContainer(
                duration: Motion.d(const Duration(milliseconds: 240)),
                curve: Curves.easeOutCubic,
                width: double.infinity,
                height: _trackHeight,
                decoration: BoxDecoration(
                  color: _confirmed
                      ? AppColors.primaryBlue.withValues(alpha: 0.85)
                      : Colors.white.withValues(alpha: 0.62),
                  borderRadius: BorderRadius.circular(26),
                  border: Border.all(
                    color: _confirmed
                        ? Colors.white.withValues(alpha: 0.7)
                        : Colors.white.withValues(alpha: 0.85),
                    width: 1.2,
                  ),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x18000000),
                      blurRadius: 14,
                      offset: Offset(0, 4),
                    ),
                  ],
                ),
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    AnimatedOpacity(
                      duration: Motion.d(const Duration(milliseconds: 200)),
                      opacity: _confirmed ? 1.0 : (1.0 - progress * 0.65),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 52),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (_confirmed) ...[
                              const Icon(
                                Icons.check_circle_outline,
                                size: 16,
                                color: Colors.white,
                              ),
                              const SizedBox(width: 6),
                            ],
                            Flexible(
                              child: Text(
                                _confirmed
                                    ? AppStrings.feltButtonConfirmed
                                    : AppStrings.feltButtonLabel,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                  color: _confirmed
                                      ? Colors.white
                                      : AppColors.textPrimary,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (!_confirmed)
                      AnimatedPositioned(
                        duration: _isDragging
                            ? Duration.zero
                            : Motion.d(const Duration(milliseconds: 220)),
                        curve: Curves.easeOutCubic,
                        left: _horizontalPadding + _dragOffset,
                        child: GestureDetector(
                          onHorizontalDragStart: (_) =>
                              setState(() => _isDragging = true),
                          onHorizontalDragUpdate: (details) {
                            setState(() {
                              _dragOffset = (_dragOffset + details.delta.dx)
                                  .clamp(0.0, maxOffset);
                            });
                          },
                          onHorizontalDragEnd: (_) {
                            if (_dragOffset >= maxOffset * 0.7) {
                              _confirmSwipe(maxOffset);
                            } else {
                              setState(() {
                                _dragOffset = 0;
                                _isDragging = false;
                              });
                            }
                          },
                          onHorizontalDragCancel: () => setState(() {
                            _dragOffset = 0;
                            _isDragging = false;
                          }),
                          child: Container(
                            width: _thumbSize,
                            height: _thumbSize,
                            decoration: const BoxDecoration(
                              color: AppColors.primaryBlue,
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.double_arrow_rounded,
                              size: 18,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
