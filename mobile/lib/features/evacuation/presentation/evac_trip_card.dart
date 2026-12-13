import 'package:flutter/material.dart';

import '../data/evac_tracker.dart';
import '../data/nav_session.dart';
import 'evacuation_navigation_screen.dart';
import '../../../core/strings/app_strings.dart';
import '../../posko/presentation/posko_forum_screen.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/motion/motion.dart';

String evacStageLabel(EvacStage stage) => switch (stage) {
  EvacStage.start => AppStrings.tripStageStart,
  EvacStage.enRoute => AppStrings.tripStageEnRoute,
  EvacStage.half => AppStrings.tripStageHalf,
  EvacStage.near => AppStrings.tripStageNear,
  EvacStage.arrived => AppStrings.tripStageArrived,
};

String evacEtaLabel(double seconds) {
  if (seconds < 60) return AppStrings.tripEtaUnderMinute;
  final minutes = (seconds / 60).ceil();
  if (minutes < 60) return '$minutes ${AppStrings.tripUnitMinute}';
  return '${minutes ~/ 60} ${AppStrings.tripUnitHour} '
      '${minutes % 60} ${AppStrings.tripUnitMinute}';
}

String evacDistanceLabel(double meters) {
  final m = meters < 0 ? 0.0 : meters;
  if (m < 100) return '${(m / 5).round() * 5} m';
  if (m < 1000) return '${(m / 10).round() * 10} m';
  return '${(m / 1000).toStringAsFixed(1)} km';
}

String evacRemainingLabel(EvacTripState t) =>
    '${evacDistanceLabel(t.remainingM)} ${AppStrings.tripRemainingEta} '
    '${evacEtaLabel(t.etaS)}';

String evacErrorLabel(String code) => switch (code) {
  'no_location_permission' => AppStrings.tripNeedLocation,
  _ => AppStrings.tripStartFailed,
};

class EvacTripCard extends StatelessWidget {
  const EvacTripCard({super.key, this.tracker});

  final EvacTracker? tracker;

  @override
  Widget build(BuildContext context) {
    final source = tracker ?? EvacTracker.instance;
    return ListenableBuilder(
      listenable: source,
      builder: (context, _) {
        final trip = source.trip;
        if (trip == null) {
          if (source.lastError.isEmpty) return const SizedBox.shrink();
          return Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: _ErrorCard(tracker: source),
          );
        }
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: _Card(trip: trip, tracker: source),
        );
      },
    );
  }
}

class _ErrorCard extends StatelessWidget {
  const _ErrorCard({required this.tracker});

  final EvacTracker tracker;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surfaceWhite,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.iconRed, width: 1.4),
      ),
      child: Row(
        children: [
          const Icon(Icons.error_outline, size: 20, color: AppColors.iconRed),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              evacErrorLabel(tracker.lastError),
              style: const TextStyle(
                fontSize: 13,
                height: 1.3,
                color: AppColors.textPrimary,
              ),
            ),
          ),
          TextButton(
            onPressed: tracker.clearError,
            child: const Text(AppStrings.tripDismiss),
          ),
        ],
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.trip, required this.tracker});

  final EvacTripState trip;
  final EvacTracker tracker;

  String get _status {
    if (trip.arrived) return AppStrings.tripArrivedBody;
    if (trip.rerouting) return AppStrings.tripRerouting;
    if (!trip.gpsOn) return AppStrings.tripGpsOff;
    if (!trip.hasFix) return AppStrings.tripSearchingGps;
    return evacRemainingLabel(trip);
  }

  @override
  Widget build(BuildContext context) {
    final arrived = trip.arrived;
    final accent = arrived ? const Color(0xFF047857) : AppColors.primaryBlue;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surfaceWhite,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: accent, width: 1.4),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0B0F172A),
            blurRadius: 12,
            offset: Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                arrived ? Icons.check_circle : Icons.navigation,
                size: 18,
                color: accent,
              ),
              const SizedBox(width: 6),
              Text(
                arrived
                    ? AppStrings.tripArrivedTitle
                    : AppStrings.tripActiveTitle,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w800,
                  color: accent,
                ),
              ),
              const Spacer(),
              Text(
                evacStageLabel(trip.stage),
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textMuted,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            trip.destName,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            _status,
            style: const TextStyle(
              fontSize: 13,
              height: 1.3,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: MotionProgressBar(
              value: trip.hasFix || arrived ? trip.progress : null,
              minHeight: 8,
              backgroundColor: const Color(0xFFE5EDF8),
              valueColor: AlwaysStoppedAnimation<Color>(accent),
            ),
          ),
          if (!arrived && tracker.route != null) ...[
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    settings: const RouteSettings(
                      name: EvacuationNavigationScreen.routeName,
                    ),
                    builder: (_) => EvacuationNavigationScreen(
                      route: NavRoute.fromOption(
                        tracker.route!,
                        mode: trip.mode,
                      ),
                    ),
                  ),
                ),
                icon: const Icon(Icons.map_outlined, size: 18),
                label: const Text(AppStrings.activeNavShowRoute),
              ),
            ),
          ],
          const SizedBox(height: 8),
          Row(
            children: [
              if (!arrived)
                const Expanded(
                  child: Text(
                    '${AppStrings.tripLiveHint} ${AppStrings.tripRerouteNote}',
                    style: TextStyle(fontSize: 12, color: AppColors.textMuted),
                  ),
                )
              else
                const Spacer(),
              if (arrived && trip.forumId.isNotEmpty)
                TextButton.icon(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => PoskoForumScreen(
                        forumId: trip.forumId,
                        title: trip.destName,
                      ),
                    ),
                  ),
                  icon: const Icon(Icons.forum_outlined, size: 18),
                  label: const Text(AppStrings.tripOpenForum),
                ),
              if (arrived)
                TextButton(
                  onPressed: tracker.dismissArrived,
                  child: const Text(AppStrings.tripDismiss),
                )
              else
                TextButton.icon(
                  style: TextButton.styleFrom(
                    foregroundColor: AppColors.iconRed,
                  ),
                  onPressed: tracker.stop,
                  icon: const Icon(Icons.stop_circle_outlined, size: 18),
                  label: const Text(AppStrings.tripStop),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
