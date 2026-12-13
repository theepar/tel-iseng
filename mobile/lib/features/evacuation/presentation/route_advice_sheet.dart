import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/app_data.dart';
import '../../../core/utils/error_text.dart';
import '../../../core/utils/format.dart';
import '../../../core/models/models.dart';
import '../data/evac_tracker.dart';
import '../data/nav_session.dart';
import 'evacuation_navigation_screen.dart';
import '../../../core/location/location_service.dart';
import '../data/route_service.dart';
import '../../../core/strings/app_strings.dart';
import '../../posko/presentation/posko_editor_screen.dart';
import '../../posko/presentation/posko_forum_screen.dart';
import '../../../core/theme/app_theme.dart';
import 'evac_trip_card.dart';
import '../../../core/motion/motion.dart';

Future<void> showRouteAdviceSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    sheetAnimationStyle: Motion.instance.overlayStyle,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: AppColors.surfaceWhite,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (_) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.82,
      minChildSize: 0.5,
      maxChildSize: 0.95,
      builder: (context, controller) =>
          RouteAdviceSheet(scrollController: controller),
    ),
  );
}

class RouteAdviceSheet extends StatefulWidget {
  const RouteAdviceSheet({super.key, required this.scrollController});

  final ScrollController scrollController;

  @override
  State<RouteAdviceSheet> createState() => _RouteAdviceSheetState();
}

class _RouteAdviceSheetState extends State<RouteAdviceSheet> {
  static const _modes = [
    ('pedestrian', AppStrings.routeModeWalk, Icons.directions_walk),
    ('motorcycle', AppStrings.routeModeBike, Icons.two_wheeler),
    ('auto', AppStrings.routeModeCar, Icons.directions_car),
  ];

  String _mode = 'pedestrian';
  RouteAdvice? _advice;
  bool _loading = false;
  bool _cached = false;
  String _error = '';
  int _seq = 0;
  bool _hadGps = false;
  bool _starting = false;

  AppData get _data => AppData.instance;

  @override
  void initState() {
    super.initState();
    _hadGps = _data.hasGpsFix;
    _advice = _hadGps ? _data.routes.last : null;
    _data.addListener(_onData);
    unawaited(_load());
  }

  @override
  void dispose() {
    _data.removeListener(_onData);
    super.dispose();
  }

  void _onData() {
    if (!mounted) return;
    if (_hadGps != _data.hasGpsFix) {
      _hadGps = _data.hasGpsFix;
      unawaited(_load());
    } else {
      setState(() {});
    }
  }

  Future<void> _load() async {
    final seq = ++_seq;
    final origin = _data.gpsPosition;
    if (origin == null) {
      setState(() {
        _advice = null;
        _loading = false;
        _cached = false;
        _error = AppStrings.tripNeedLocation;
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      final advice = await _data.routes.advice(origin, mode: _mode, limit: 5);
      if (!mounted || seq != _seq) return;
      setState(() {
        _advice = advice;
        _cached = false;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || seq != _seq) return;
      setState(() {
        _loading = false;
        _cached = _advice != null;
        _error = apiErrorText(e);
      });
    }
  }

  Future<void> _saveProfile(EvacProfile profile) async {
    await _data.setEvacProfile(profile);
    if (mounted) await _load();
  }

  Future<void> _start(RouteOption option) async {
    if (_starting) return;
    _starting = true;
    try {
      await _startTrip(option);
    } finally {
      _starting = false;
    }
  }

  Future<void> _startTrip(RouteOption option) async {
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    final tracker = EvacTracker.instance;
    final access = await _data.location.request();
    if (access != LocationAccess.granted) {
      messenger.showNotice(
        SnackBar(
          content: const Text(AppStrings.tripNeedLocation),
          action: SnackBarAction(
            label: AppStrings.tripOpenSettings,
            onPressed: () => access == LocationAccess.serviceOff
                ? _data.location.openLocationSettings()
                : _data.location.openSettings(),
          ),
        ),
      );
      return;
    }
    await _data.notifications.requestPermission();
    final result = await tracker.start(
      option: option,
      from: _data.userPosition,
      mode: _mode,
    );
    switch (result) {
      case EvacStartResult.ok:
        final caps = await tracker.capabilities();
        if (mounted) {
          navigator.pop();
          unawaited(
            navigator.push(
              MaterialPageRoute<void>(
                settings: const RouteSettings(
                  name: EvacuationNavigationScreen.routeName,
                ),
                builder: (_) => EvacuationNavigationScreen(
                  route: NavRoute.fromOption(option, mode: _mode),
                ),
              ),
            ),
          );
        }
        messenger.showNotice(
          const SnackBar(content: Text(AppStrings.tripStarted)),
        );
        if (caps != null && !caps.notificationsEnabled) {
          messenger.showNotice(
            SnackBar(
              content: const Text(AppStrings.tripNeedNotifications),
              duration: const Duration(seconds: 8),
              action: SnackBarAction(
                label: AppStrings.tripOpenSettings,
                onPressed: () => tracker.openSettings(),
              ),
            ),
          );
        } else if (caps != null && caps.needsPromotedHint) {
          messenger.showNotice(
            SnackBar(
              content: const Text(AppStrings.tripPromotedHint),
              duration: const Duration(seconds: 8),
              action: SnackBarAction(
                label: AppStrings.tripOpenSettings,
                onPressed: () => tracker.openSettings(page: 'promoted'),
              ),
            ),
          );
        }
      case EvacStartResult.noLocationPermission:
        messenger.showNotice(
          const SnackBar(content: Text(AppStrings.tripNeedLocation)),
        );
      case EvacStartResult.notificationsDisabled:
        messenger.showNotice(
          SnackBar(
            content: const Text(AppStrings.tripNeedNotifications),
            action: SnackBarAction(
              label: AppStrings.tripOpenSettings,
              onPressed: () => tracker.openSettings(),
            ),
          ),
        );
      case EvacStartResult.unsupported:
        messenger.showNotice(
          const SnackBar(content: Text(AppStrings.tripUnsupported)),
        );
      case EvacStartResult.failed:
        messenger.showNotice(
          const SnackBar(content: Text(AppStrings.tripStartFailed)),
        );
    }
  }

  void _openForum(RouteDestination d) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PoskoForumScreen(
          forumId: d.forumId,
          title: d.name,
          subtitle: d.address,
          needs: d.needs,
        ),
      ),
    );
  }

  Future<void> _createHere(RouteDestination d) async {
    final posko = await Navigator.of(context).push<CommunityPosko>(
      MaterialPageRoute(
        builder: (_) => PoskoEditorScreen(initialPoint: d.point),
      ),
    );
    if (posko != null && mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final advice = _advice;
    return ListView(
      controller: widget.scrollController,
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 28),
      children: Reveal.list([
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
        const SizedBox(height: 14),
        const Text(
          AppStrings.routeSheetTitle,
          style: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w800,
            color: AppColors.textPrimary,
          ),
        ),
        const SizedBox(height: 4),
        const Text(
          AppStrings.routeSheetSubtitle,
          style: TextStyle(
            fontSize: 12.5,
            height: 1.35,
            color: AppColors.textMuted,
          ),
        ),
        const SizedBox(height: 14),
        const EvacTripCard(),
        Wrap(
          spacing: 8,
          children: [
            for (final (value, label, icon) in _modes)
              ChoiceChip(
                chipAnimationStyle: Motion.chipStyle,
                avatar: Icon(
                  icon,
                  size: 17,
                  color: _mode == value
                      ? AppColors.surfaceWhite
                      : AppColors.textPrimary,
                ),
                label: Text(label),
                selected: _mode == value,
                onSelected: (_) {
                  if (_mode == value) return;
                  setState(() => _mode = value);
                  _load();
                },
              ),
          ],
        ),
        const SizedBox(height: 14),
        _ProfileEditor(profile: _data.evacProfile, onChanged: _saveProfile),
        const SizedBox(height: 14),
        ...[
          if (_loading && advice == null)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 28),
              child: Column(
                children: [
                  MotionSpinner(),
                  SizedBox(height: 10),
                  Text(
                    AppStrings.routeLoading,
                    style: TextStyle(color: AppColors.textMuted),
                  ),
                ],
              ),
            ),
          if (_error.isNotEmpty && advice == null) ...[
            _Notice(text: _error, danger: true),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: _load,
                child: const Text(AppStrings.routeRetry),
              ),
            ),
          ],
          if (_cached && advice != null)
            const _Notice(text: AppStrings.routeOfflineCached),
          if (advice != null) ..._results(advice),
        ],
      ]),
    );
  }

  List<Widget> _results(RouteAdvice advice) {
    final out = <Widget>[];
    if (_loading) {
      out.add(const MotionProgressBar(minHeight: 2));
      out.add(const SizedBox(height: 8));
    }
    for (final w in advice.warnings) {
      out.add(_Notice(text: w, warn: true));
      out.add(const SizedBox(height: 8));
    }
    final suggest = _data.hasHazardZoneData ? advice.suggestPosko : null;
    final options = advice.options.where(_data.canShowRoute).toList();
    if (options.isEmpty && suggest == null) {
      out.add(const _Notice(text: AppStrings.routeEmpty));
    }
    var firstPosko = true;
    for (final o in options) {
      final nearest = o.destination.type == 'posko' && firstPosko;
      if (o.destination.type == 'posko') firstPosko = false;
      out.add(
        _OptionCard(
          option: o,
          nearest: nearest,
          onForum: o.destination.forumId.isEmpty
              ? null
              : () => _openForum(o.destination),
          onStart: EvacTracker.instance.supported ? () => _start(o) : null,
        ),
      );
      out.add(const SizedBox(height: 10));
    }
    if (suggest != null) {
      out.add(
        _SuggestCard(
          option: suggest,
          onCreate: () => _createHere(suggest.destination),
        ),
      );
      out.add(const SizedBox(height: 10));
    }
    if (advice.disclaimer.isNotEmpty) {
      out.add(
        Text(
          advice.disclaimer,
          style: const TextStyle(
            fontSize: 12,
            height: 1.35,
            color: AppColors.textMuted,
          ),
        ),
      );
    }
    return out;
  }
}

class _ProfileEditor extends StatelessWidget {
  const _ProfileEditor({required this.profile, required this.onChanged});

  final EvacProfile profile;
  final ValueChanged<EvacProfile> onChanged;

  @override
  Widget build(BuildContext context) {
    final people = profile.people;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            AppStrings.routeProfileTitle,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w800,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              const Expanded(
                child: Text(
                  AppStrings.routeProfilePeople,
                  style: TextStyle(
                    fontSize: 13,
                    color: AppColors.textSecondary,
                  ),
                ),
              ),
              IconButton.outlined(
                visualDensity: VisualDensity.compact,
                onPressed: people == null
                    ? null
                    : () => onChanged(
                        people <= 1
                            ? profile.copyWith(clearPeople: true)
                            : profile.copyWith(people: people - 1),
                      ),
                icon: const Icon(Icons.remove, size: 18),
              ),
              SizedBox(
                width: 44,
                child: Text(
                  people == null ? '-' : '$people',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              IconButton.outlined(
                visualDensity: VisualDensity.compact,
                onPressed: (people ?? 0) >= EvacProfile.maxPeople
                    ? null
                    : () => onChanged(
                        profile.copyWith(people: (people ?? 0) + 1),
                      ),
                icon: const Icon(Icons.add, size: 18),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 0,
            children: [
              for (final need in EvacProfile.allowedNeeds)
                FilterChip(
                  chipAnimationStyle: Motion.chipStyle,
                  label: Text(needLabel(need)),
                  selected: profile.needs.contains(need),
                  visualDensity: VisualDensity.compact,
                  onSelected: (on) {
                    final next = {...profile.needs};
                    if (on) {
                      next.add(need);
                    } else {
                      next.remove(need);
                    }
                    onChanged(profile.copyWith(needs: next));
                  },
                ),
            ],
          ),
          const SizedBox(height: 4),
          const Text(
            AppStrings.routeProfileHint,
            style: TextStyle(fontSize: 12, color: AppColors.textMuted),
          ),
        ],
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({required this.text, this.warn = false, this.danger = false});

  final String text;
  final bool warn;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final fg = danger
        ? AppColors.iconRed
        : warn
        ? const Color(0xFFB45309)
        : AppColors.textSecondary;
    final bg = danger
        ? const Color(0xFFFEF2F2)
        : warn
        ? const Color(0xFFFFFBEB)
        : const Color(0xFFF1F5F9);
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 4),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        text,
        style: TextStyle(fontSize: 12.5, height: 1.35, color: fg),
      ),
    );
  }
}

class _OptionCard extends StatelessWidget {
  const _OptionCard({
    required this.option,
    required this.nearest,
    required this.onForum,
    required this.onStart,
  });

  final RouteOption option;
  final bool nearest;
  final VoidCallback? onForum;
  final VoidCallback? onStart;

  @override
  Widget build(BuildContext context) {
    final d = option.destination;
    final minutes = (option.durationS / 60).ceil();
    final isPosko = d.type == 'posko';
    final accent = isPosko ? AppColors.primaryBlue : AppColors.textSecondary;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surfaceWhite,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: nearest ? AppColors.primaryBlue : AppColors.divider,
          width: nearest ? 1.6 : 1,
        ),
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
              _Tag(
                text: poskoTypeLabel(d.type, nearest: nearest),
                color: accent,
              ),
              const SizedBox(width: 6),
              _Tag(
                text: option.avoidsHazards
                    ? AppStrings.routeAvoids
                    : AppStrings.routeCrossesHazard,
                color: option.avoidsHazards
                    ? const Color(0xFF047857)
                    : AppColors.iconRed,
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            d.name,
            style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: AppColors.textPrimary,
            ),
          ),
          if (d.address.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                d.address,
                style: const TextStyle(
                  fontSize: 12.5,
                  color: AppColors.textMuted,
                ),
              ),
            ),
          const SizedBox(height: 10),
          Row(
            children: [
              _Stat(icon: Icons.schedule, text: '$minutes mnt'),
              const SizedBox(width: 16),
              _Stat(
                icon: Icons.straighten,
                text: formatKm(option.distanceM / 1000.0),
              ),
              if (d.capacity > 0) ...[
                const SizedBox(width: 16),
                _Stat(icon: Icons.groups_outlined, text: '${d.capacity}'),
              ],
            ],
          ),
          if (d.needs.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final n in splitNeeds(d.needs)) NeedChip(label: n),
              ],
            ),
          ],
          for (final r in option.insights)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: _Line(
                icon: Icons.check_circle_outline,
                color: const Color(0xFF047857),
                text: r,
              ),
            ),
          for (final w in option.warnings)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: _Line(
                icon: Icons.warning_amber_rounded,
                color: const Color(0xFFB45309),
                text: w,
              ),
            ),
          if (onForum != null || onStart != null) ...[
            const SizedBox(height: 12),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              runSpacing: 8,
              children: [
                if (onForum != null)
                  FilledButton.tonalIcon(
                    onPressed: onForum,
                    icon: const Icon(Icons.forum_outlined, size: 18),
                    label: const Text(AppStrings.routeOpenForum),
                  ),
                if (onStart != null)
                  FilledButton.icon(
                    onPressed: onStart,
                    icon: const Icon(Icons.navigation, size: 18),
                    label: const Text(AppStrings.tripStart),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _SuggestCard extends StatelessWidget {
  const _SuggestCard({required this.option, required this.onCreate});

  final RouteOption option;
  final VoidCallback onCreate;

  @override
  Widget build(BuildContext context) {
    final minutes = (option.durationS / 60).ceil();
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFEFF6FF),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(
                Icons.add_location_alt_outlined,
                color: AppColors.primaryBlue,
              ),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  AppStrings.routeSuggestTitle,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          const Text(
            AppStrings.routeSuggestBody,
            style: TextStyle(
              fontSize: 12.5,
              height: 1.35,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              _Stat(icon: Icons.schedule, text: '$minutes mnt'),
              const SizedBox(width: 16),
              _Stat(
                icon: Icons.straighten,
                text: formatKm(option.distanceM / 1000.0),
              ),
            ],
          ),
          for (final r in option.insights)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: _Line(
                icon: Icons.check_circle_outline,
                color: const Color(0xFF047857),
                text: r,
              ),
            ),
          for (final w in option.warnings)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: _Line(
                icon: Icons.warning_amber_rounded,
                color: const Color(0xFFB45309),
                text: w,
              ),
            ),
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.icon(
              onPressed: onCreate,
              icon: const Icon(Icons.campaign_outlined, size: 18),
              label: const Text(AppStrings.routeSuggestAction),
            ),
          ),
        ],
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag({required this.text, required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 16, color: AppColors.navInactive),
        const SizedBox(width: 4),
        Text(
          text,
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: AppColors.textPrimary,
          ),
        ),
      ],
    );
  }
}

class _Line extends StatelessWidget {
  const _Line({required this.icon, required this.color, required this.text});

  final IconData icon;
  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 15, color: color),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            text,
            style: TextStyle(fontSize: 12.5, height: 1.3, color: color),
          ),
        ),
      ],
    );
  }
}
