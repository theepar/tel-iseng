import 'dart:async';

import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import '../../../core/app_data.dart';
import '../../../core/utils/error_text.dart';
import '../../../core/utils/format.dart';
import '../../../core/models/models.dart';
import '../../../core/strings/app_strings.dart';
import '../../../core/motion/motion.dart';
import '../../../core/theme/app_theme.dart';
import '../../evacuation/presentation/evac_trip_card.dart';
import 'posko_editor_screen.dart';
import 'posko_forum_screen.dart';

class PoskoScreen extends StatefulWidget {
  const PoskoScreen({super.key});

  @override
  State<PoskoScreen> createState() => _PoskoScreenState();
}

class _PoskoScreenState extends State<PoskoScreen> {
  List<CommunityPosko> _mine = const [];

  AppData get _data => AppData.instance;

  @override
  void initState() {
    super.initState();
    _data.addListener(_onDataChanged);
    unawaited(_loadMine());
  }

  @override
  void dispose() {
    _data.removeListener(_onDataChanged);
    super.dispose();
  }

  void _onDataChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _loadMine() async {
    try {
      final list = await _data.poskos.mine();
      if (!mounted) return;
      setState(() {
        _mine = list.where((p) => p.published).toList();
      });
    } catch (e) {
      debugPrint('mine poskos: $e');
    }
  }

  Future<void> _create() async {
    final posko = await Navigator.of(context).push<CommunityPosko>(
      MaterialPageRoute(builder: (_) => const PoskoEditorScreen()),
    );
    if (posko == null || !mounted) return;
    ScaffoldMessenger.of(context)
        .showNotice(const SnackBar(content: Text(AppStrings.editorCreated)));
    await _loadMine();
    if (!mounted) return;
    _openForum(
      forumId: posko.forumId,
      title: posko.name,
      subtitle: posko.address,
      needs: posko.needs,
    );
  }

  void _openForum({
    required String forumId,
    required String title,
    String subtitle = '',
    String needs = '',
    bool closed = false,
  }) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PoskoForumScreen(
          forumId: forumId,
          title: title,
          subtitle: subtitle,
          needs: needs,
          closed: closed,
        ),
      ),
    );
  }

  Future<void> _edit(CommunityPosko p) async {
    final edited =
        await showDialog<({String needs, String description, int capacity})>(
          context: context,
          animationStyle: Motion.instance.overlayStyle,
          builder: (ctx) => _EditPoskoDialog(posko: p),
        );
    if (edited == null || !mounted) return;
    try {
      await _data.poskos.update(
        p.id,
        needs: edited.needs,
        description: edited.description,
        capacity: edited.capacity,
      );
      unawaited(_data.refresh());
      await _loadMine();
      if (mounted) _toast(AppStrings.poskoSaved);
    } catch (e) {
      if (mounted) _toast(apiErrorText(e));
    }
  }

  Future<void> _close(CommunityPosko p) async {
    final ok = await showDialog<bool>(
      context: context,
      animationStyle: Motion.instance.overlayStyle,
      builder: (ctx) => AlertDialog(
        title: const Text(AppStrings.poskoCloseConfirmTitle),
        content: const Text(AppStrings.poskoCloseConfirmBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text(AppStrings.cancel),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.iconRed),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text(AppStrings.poskoCloseConfirmYes),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await _data.poskos.archive(p.id);
      unawaited(_data.refresh());
      await _loadMine();
      if (mounted) _toast(AppStrings.poskoClosedDone);
    } catch (e) {
      if (mounted) _toast(apiErrorText(e));
    }
  }

  void _toast(String text) {
    ScaffoldMessenger.of(context).showNotice(SnackBar(content: Text(text)));
  }

  double _km(LatLng a) =>
      const Distance().as(LengthUnit.Meter, _data.userPosition, a) / 1000.0;

  @override
  Widget build(BuildContext context) {
    final forums =
        [for (final f in _data.poskoForums) (forum: f, km: _km(f.point))]
          ..sort((a, b) {
            if (a.forum.open != b.forum.open) return a.forum.open ? -1 : 1;
            return a.km.compareTo(b.km);
          });
    final mineIds = {for (final p in _mine) p.id};
    final others = forums
        .where((e) => !mineIds.contains(e.forum.poskoId))
        .toList();

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        backgroundColor: AppColors.surfaceWhite,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        automaticallyImplyLeading: false,
        titleSpacing: 16,
        title: const Text(
          AppStrings.poskoTitle,
          style: TextStyle(
            fontSize: 21,
            fontWeight: FontWeight.w800,
            color: AppColors.textPrimary,
          ),
        ),
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1, thickness: 1, color: AppColors.divider),
        ),
      ),
      body: MotionRefresh(
        onRefresh: () async {
          await Future.wait([_data.refresh(), _loadMine()]);
        },
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
          children: [
            const Reveal(
              child: Text(
                AppStrings.poskoIntro,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.4,
                  color: AppColors.textMuted,
                ),
              ),
            ),
            const SizedBox(height: 14),
            const EvacTripCard(),
            Reveal(
              delay: const Duration(milliseconds: 60),
              child: SizedBox(
                height: 48,
                child: FilledButton.icon(
                  onPressed: _create,
                  icon: const Icon(Icons.add_location_alt_outlined),
                  label: const Text(AppStrings.poskoCreate),
                ),
              ),
            ),
            if (_mine.isNotEmpty) ...[
              const SizedBox(height: 22),
              const _Heading(AppStrings.poskoMineTitle),
              const SizedBox(height: 10),
              for (final p in _mine) ...[
                Reveal(
                  key: ValueKey('mine-${p.id}'),
                  child: _MineCard(
                    posko: p,
                    onOpen: () => _openForum(
                      forumId: p.forumId,
                      title: p.name,
                      subtitle: p.address,
                      needs: p.needs,
                    ),
                    onEdit: () => _edit(p),
                    onClose: () => _close(p),
                  ),
                ),
                const SizedBox(height: 10),
              ],
            ],
            const SizedBox(height: 22),
            const _Heading(AppStrings.poskoNearbyTitle),
            const SizedBox(height: 10),
            if (others.isEmpty && _mine.isEmpty)
              const Reveal(delay: Duration(milliseconds: 120), child: _Empty())
            else
              for (final (:forum, :km) in others) ...[
                Reveal(
                  key: ValueKey('forum-${forum.id}'),
                  child: _PoskoCard(
                    forum: forum,
                    km: km,
                    onTap: () => _openForum(
                      forumId: forum.id,
                      title: forum.name,
                      subtitle: forum.address,
                      needs: forum.needs,
                      closed: !forum.open,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
              ],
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
  Widget build(BuildContext context) => Text(
    text,
    style: const TextStyle(
      fontSize: 15,
      fontWeight: FontWeight.w800,
      color: AppColors.textPrimary,
    ),
  );
}

class _Empty extends StatelessWidget {
  const _Empty();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppColors.surfaceWhite,
        borderRadius: BorderRadius.circular(18),
      ),
      child: const Column(
        children: [
          Icon(Icons.groups_outlined, size: 36, color: AppColors.navInactive),
          SizedBox(height: 8),
          Text(
            AppStrings.poskoEmpty,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: AppColors.textPrimary,
            ),
          ),
          SizedBox(height: 4),
          Text(
            AppStrings.poskoEmptyHint,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12.5, color: AppColors.textMuted),
          ),
        ],
      ),
    );
  }
}

BoxDecoration _cardDecoration() => BoxDecoration(
  color: AppColors.surfaceWhite,
  borderRadius: BorderRadius.circular(20),
  boxShadow: const [
    BoxShadow(color: Color(0x0B0F172A), blurRadius: 16, offset: Offset(0, 4)),
  ],
);

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.open});

  final bool open;

  @override
  Widget build(BuildContext context) {
    final color = open ? const Color(0xFF047857) : AppColors.textMuted;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        open ? AppStrings.poskoOpenLabel : AppStrings.poskoClosedLabel,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}

class _PoskoCard extends StatelessWidget {
  const _PoskoCard({
    required this.forum,
    required this.km,
    required this.onTap,
  });

  final PoskoForum forum;
  final double km;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final needs = splitNeeds(forum.needs);
    return Container(
      decoration: _cardDecoration(),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(20),
        child: PressableInkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    _StatusPill(open: forum.open),
                    const SizedBox(width: 8),
                    Text(
                      formatKm(km),
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.primaryBlue,
                      ),
                    ),
                    const Spacer(),
                    const Icon(
                      Icons.forum_outlined,
                      size: 18,
                      color: AppColors.navInactive,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      '${forum.messageCount} ${AppStrings.poskoMessagesSuffix}',
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.textMuted,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  forum.name,
                  style: const TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w700,
                    height: 1.25,
                    color: AppColors.textPrimary,
                  ),
                ),
                if (forum.address.isNotEmpty) ...[
                  const SizedBox(height: 5),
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
                          forum.address,
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: AppColors.textMuted,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
                if (needs.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [for (final n in needs) NeedChip(label: n)],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MineCard extends StatelessWidget {
  const _MineCard({
    required this.posko,
    required this.onOpen,
    required this.onEdit,
    required this.onClose,
  });

  final CommunityPosko posko;
  final VoidCallback onOpen;
  final VoidCallback onEdit;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final needs = splitNeeds(posko.needs);
    return Container(
      decoration: _cardDecoration(),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            posko.name,
            style: const TextStyle(
              fontSize: 15.5,
              fontWeight: FontWeight.w700,
              color: AppColors.textPrimary,
            ),
          ),
          if (posko.address.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                posko.address,
                style: const TextStyle(
                  fontSize: 12.5,
                  color: AppColors.textMuted,
                ),
              ),
            ),
          if (needs.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [for (final n in needs) NeedChip(label: n)],
            ),
          ],
          const SizedBox(height: 10),
          Wrap(
            spacing: 4,
            children: [
              TextButton.icon(
                onPressed: onOpen,
                icon: const Icon(Icons.forum_outlined, size: 18),
                label: const Text(AppStrings.routeOpenForum),
              ),
              TextButton.icon(
                onPressed: onEdit,
                icon: const Icon(Icons.edit_outlined, size: 18),
                label: const Text(AppStrings.poskoEditNeeds),
              ),
              TextButton.icon(
                style: TextButton.styleFrom(foregroundColor: AppColors.iconRed),
                onPressed: onClose,
                icon: const Icon(Icons.lock_outline, size: 18),
                label: const Text(AppStrings.poskoClose),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _EditPoskoDialog extends StatefulWidget {
  const _EditPoskoDialog({required this.posko});

  final CommunityPosko posko;

  @override
  State<_EditPoskoDialog> createState() => _EditPoskoDialogState();
}

class _EditPoskoDialogState extends State<_EditPoskoDialog> {
  late final TextEditingController _needs = TextEditingController(
    text: widget.posko.needs,
  );
  late final TextEditingController _description = TextEditingController(
    text: widget.posko.description,
  );
  late final TextEditingController _capacity = TextEditingController(
    text: widget.posko.capacity > 0 ? '${widget.posko.capacity}' : '',
  );

  @override
  void dispose() {
    _needs.dispose();
    _description.dispose();
    _capacity.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text(AppStrings.poskoEditNeeds),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _needs,
              maxLength: 500,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: AppStrings.editorNeedsLabel,
                hintText: AppStrings.editorNeedsHint,
              ),
            ),
            TextField(
              controller: _description,
              maxLength: 1000,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: AppStrings.editorDescriptionLabel,
              ),
            ),
            TextField(
              controller: _capacity,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: AppStrings.editorCapacityLabel,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text(AppStrings.cancel),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, (
            needs: _needs.text.trim(),
            description: _description.text.trim(),
            capacity: int.tryParse(_capacity.text.trim()) ?? 0,
          )),
          child: const Text(AppStrings.save),
        ),
      ],
    );
  }
}
