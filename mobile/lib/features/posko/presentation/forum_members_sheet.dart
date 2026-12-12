import 'dart:async';

import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import '../../../core/app_data.dart';
import '../../../core/location/location_service.dart';
import '../../../core/models/models.dart';
import '../../../core/platform/maps_launcher.dart';
import '../../../core/strings/app_strings.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/error_text.dart';
import '../../../core/utils/format.dart';
import '../../../core/motion/motion.dart';

class ForumMembersSheet extends StatefulWidget {
  const ForumMembersSheet({
    super.key,
    required this.forumId,
    required this.displayName,
    this.closed = false,
  });

  final String forumId;
  final String displayName;
  final bool closed;

  @override
  State<ForumMembersSheet> createState() => _ForumMembersSheetState();
}

class _ForumMembersSheetState extends State<ForumMembersSheet> {
  ForumMembers? _members;
  String _error = '';
  String _notice = '';
  bool _busy = false;

  AppData get _data => AppData.instance;

  bool get _sharing =>
      _members?.items.any((m) => m.mine && m.hasPoint) ?? false;

  @override
  void initState() {
    super.initState();
    unawaited(_open());
  }

  Future<void> _open() async {
    await _load();
    if (!mounted) return;
    if (_sharing && !widget.closed) await _share(true, quiet: true);
    if (await _data.location.refreshAccess() == LocationAccess.granted) {
      await _data.location.start();
      if (mounted) setState(() {});
    }
  }

  Future<void> _load() async {
    try {
      final members = await _data.forums.members(widget.forumId);
      if (!mounted) return;
      setState(() {
        _members = members;
        _error = '';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = apiErrorText(e));
    }
  }

  Future<void> _share(bool on, {bool quiet = false}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _notice = '';
    });
    try {
      LatLng? point;
      if (on) {
        await _data.location.request();
        point = _data.location.position;
        if (point == null) {
          if (!quiet) _note(AppStrings.forumNoPosition);
          return;
        }
      }
      await _data.forums.setPresence(
        widget.forumId,
        displayName: widget.displayName,
        point: point,
      );
      await _load();
    } catch (e) {
      if (!quiet) _note(apiErrorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openMaps(ForumMember m) async {
    if (!await showInGoogleMaps(m.lat!, m.lng!, label: m.name)) {
      _note(AppStrings.forumMapsFailed);
    }
  }

  void _note(String text) {
    if (mounted) setState(() => _notice = text);
  }

  @override
  Widget build(BuildContext context) {
    final members = _members;
    final items = members?.items ?? const <ForumMember>[];
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.75,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      AppStrings.forumMembers,
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                  if (members != null)
                    Text(
                      '${items.length}',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textMuted,
                      ),
                    ),
                ],
              ),
            ),
            if (!widget.closed)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: SwitchListTile(
                  key: Motion.toggleKey(_sharing),
                  contentPadding: EdgeInsets.zero,
                  title: const Text(AppStrings.forumShareLocation),
                  subtitle: const Text(AppStrings.forumShareWarning),
                  value: _sharing,
                  onChanged: _busy || members == null ? null : _share,
                ),
              ),
            if (_notice.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(
                  _notice,
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: AppColors.iconRed,
                  ),
                ),
              ),
            if (members != null && members.locationsHidden && !widget.closed)
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(
                  AppStrings.forumLocationsHidden,
                  style: TextStyle(fontSize: 12.5, color: AppColors.textMuted),
                ),
              ),
            const Divider(height: 1),
            if (_error.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Column(
                  children: [
                    Text(_error, textAlign: TextAlign.center),
                    TextButton(
                      onPressed: _load,
                      child: const Text(AppStrings.forumRetry),
                    ),
                  ],
                ),
              )
            else if (members == null)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: MotionSpinner()),
              )
            else if (items.isEmpty)
              const Padding(
                padding: EdgeInsets.all(20),
                child: Text(
                  AppStrings.forumNoMembers,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: AppColors.textMuted),
                ),
              )
            else
              Flexible(
                child: Scrollbar(
                  child: ListView.separated(
                    shrinkWrap: true,
                    padding: const EdgeInsets.fromLTRB(16, 4, 8, 12),
                    itemCount: items.length,
                    separatorBuilder: (_, _) =>
                        const Divider(height: 1, indent: 56),
                    itemBuilder: (context, i) => Reveal.item(
                      i,
                      ForumMemberTile(
                        member: items[i],
                        from: _data.location.position,
                        onOpenMaps: () => _openMaps(items[i]),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class ForumMemberTile extends StatelessWidget {
  const ForumMemberTile({
    super.key,
    required this.member,
    required this.from,
    required this.onOpenMaps,
  });

  final ForumMember member;
  final LatLng? from;
  final VoidCallback onOpenMaps;

  static DateTime _time(int seconds) =>
      DateTime.fromMillisecondsSinceEpoch(seconds * 1000);

  String _detail() {
    if (!member.hasPoint) {
      return '${AppStrings.forumLastSeen} ${formatAgo(_time(member.lastSeen))}';
    }
    final at = formatAgo(_time(member.locatedAt));
    final origin = from;
    if (member.mine || origin == null) {
      return '${AppStrings.forumLocatedAt} $at';
    }
    final meters = const Distance().as(
      LengthUnit.Meter,
      origin,
      LatLng(member.lat!, member.lng!),
    );
    return '${formatKm(meters / 1000)} ${AppStrings.forumFromYou} · $at';
  }

  @override
  Widget build(BuildContext context) {
    final label = member.mine
        ? '${member.name} (${AppStrings.forumYou})'
        : '${member.name} · ${member.tag}';
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: CircleAvatar(
        backgroundColor: member.hasPoint
            ? AppColors.primaryBlue
            : const Color(0xFFE2E8F0),
        foregroundColor: member.hasPoint ? Colors.white : AppColors.textMuted,
        child: Icon(
          member.hasPoint ? Icons.location_on : Icons.person_outline,
          size: 20,
        ),
      ),
      title: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(_detail()),
      trailing: member.hasPoint
          ? IconButton.filledTonal(
              tooltip: AppStrings.forumOpenMaps,
              onPressed: onOpenMaps,
              icon: const Icon(
                Icons.map_outlined,
                color: AppColors.primaryBlue,
              ),
            )
          : const Tooltip(
              message: AppStrings.forumNoLocation,
              child: Padding(
                padding: EdgeInsets.all(12),
                child: Icon(
                  Icons.location_off_outlined,
                  color: AppColors.textMuted,
                ),
              ),
            ),
    );
  }
}
