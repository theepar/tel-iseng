import 'dart:ui';

import 'package:flutter/material.dart';

import '../l10n/app_strings.dart';
import '../theme/app_theme.dart';

class SwipeFeltButton extends StatefulWidget {
  const SwipeFeltButton({
    super.key,
    this.onConfirmed,
  });

  final VoidCallback? onConfirmed;

  @override
  State<SwipeFeltButton> createState() => _SwipeFeltButtonState();
}

class _SwipeFeltButtonState extends State<SwipeFeltButton> {
  double _dragOffset = 0;
  bool _confirmed = false;

  static const double _trackHeight = 52;
  static const double _thumbSize = 42;
  static const double _horizontalPadding = 5;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxOffset =
            (constraints.maxWidth - _thumbSize - (_horizontalPadding * 2))
                .clamp(0.0, double.infinity);
        final progress =
            maxOffset == 0 ? 0.0 : (_dragOffset / maxOffset).clamp(0.0, 1.0);

        return ClipRRect(
          borderRadius: BorderRadius.circular(28),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
            child: Container(
              height: _trackHeight,
              decoration: BoxDecoration(
                color: _confirmed
                    ? AppColors.primaryBlue.withValues(alpha: 0.78)
                    : Colors.white.withValues(alpha: 0.62),
                borderRadius: BorderRadius.circular(28),
                border: Border.all(
                  color: _confirmed
                      ? Colors.white.withValues(alpha: 0.65)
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
                  Opacity(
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
                                letterSpacing: 0.1,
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
                    Positioned(
                      left: _horizontalPadding + _dragOffset,
                      child: GestureDetector(
                        onHorizontalDragUpdate: (details) {
                          setState(() {
                            _dragOffset = (_dragOffset + details.delta.dx)
                                .clamp(0.0, maxOffset);
                          });
                        },
                        onHorizontalDragEnd: (_) {
                          if (_dragOffset >= maxOffset * 0.72) {
                            setState(() {
                              _dragOffset = maxOffset;
                              _confirmed = true;
                            });
                            widget.onConfirmed?.call();
                          } else {
                            setState(() => _dragOffset = 0);
                          }
                        },
                        child: Container(
                          width: _thumbSize,
                          height: _thumbSize,
                          decoration: BoxDecoration(
                            color: AppColors.primaryBlue.withValues(alpha: 0.9),
                            shape: BoxShape.circle,
                            boxShadow: const [
                              BoxShadow(
                                color: Color(0x2E0084FF),
                                blurRadius: 8,
                                offset: Offset(0, 2),
                              ),
                            ],
                          ),
                          child: const Icon(
                            Icons.double_arrow_rounded,
                            size: 20,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
