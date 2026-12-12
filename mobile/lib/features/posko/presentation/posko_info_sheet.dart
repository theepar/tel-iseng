import 'dart:async';

import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import '../../../core/app_data.dart';
import '../../../core/models/models.dart';
import '../../../core/platform/maps_launcher.dart';
import '../../../core/strings/app_strings.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/error_text.dart';
import '../../../core/utils/needs.dart';
import '../../../core/motion/motion.dart';

class PoskoInfoSheet extends StatefulWidget {
  const PoskoInfoSheet({
    super.key,
    required this.forumId,
    required this.title,
    required this.onMembers,
    this.address = '',
    this.needs = '',
    this.closed = false,
    this.onNeedsChanged,
  });

  final String forumId;
  final String title;
  final String address;
  final String needs;
  final bool closed;
  final VoidCallback onMembers;
  final ValueChanged<String>? onNeedsChanged;

  @override
  State<PoskoInfoSheet> createState() => _PoskoInfoSheetState();
}

class _PoskoInfoSheetState extends State<PoskoInfoSheet> {
  CommunityPosko? _mine;
  String _description = '';
  String _address = '';
  LatLng? _point;
  List<NeedItem> _needs = const [];
  String _notice = '';
  bool _saving = false;

  AppData get _data => AppData.instance;

  bool get _owner => !widget.closed && (_mine?.published ?? false);

  @override
  void initState() {
    super.initState();
    final forum = _data.poskoForums
        .where((f) => f.id == widget.forumId)
        .firstOrNull;
    _description = forum?.description ?? '';
    _address = forum?.address ?? widget.address;
    _point = forum?.point;
    _needs = parseNeeds(forum?.needs ?? widget.needs);
    unawaited(_loadMine());
  }

  Future<void> _loadMine() async {
    try {
      final mine = (await _data.poskos.mine())
          .where((p) => p.forumId == widget.forumId)
          .firstOrNull;
      if (mine == null || !mounted) return;
      setState(() {
        _mine = mine;
        _apply(mine);
      });
    } catch (e) {
      debugPrint('posko ownership unavailable: $e');
    }
  }

  void _apply(CommunityPosko posko) {
    _description = posko.description;
    _point = posko.point;
    if (posko.address.isNotEmpty) _address = posko.address;
    _needs = parseNeeds(posko.needs);
  }

  Future<void> _save({String? description, List<NeedItem>? needs}) async {
    final mine = _mine;
    if (mine == null || _saving) return;
    final text = encodeNeeds(needs ?? _needs);
    if (text.runes.length > maxNeedsLength) {
      setState(() => _notice = AppStrings.poskoNeedsTooLong);
      return;
    }
    final previousNeeds = _needs;
    final previousDescription = _description;
    setState(() {
      _saving = true;
      _notice = '';
      _needs = needs ?? _needs;
      _description = description ?? _description;
    });
    try {
      final saved = await _data.poskos.update(
        mine.id,
        description: description ?? previousDescription,
        needs: text,
        capacity: mine.capacity,
      );
      widget.onNeedsChanged?.call(saved.needs);
      unawaited(_data.refresh());
      if (!mounted) return;
      setState(() {
        _mine = saved;
        _apply(saved);
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _needs = previousNeeds;
        _description = previousDescription;
        _notice = apiErrorText(e);
      });
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<String?> _ask(
    String title,
    String initial, {
    required int maxLength,
    int maxLines = 1,
  }) async {
    final controller = TextEditingController(text: initial);
    final result = await showDialog<String>(
      context: context,
      animationStyle: Motion.instance.overlayStyle,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: maxLength,
          minLines: 1,
          maxLines: maxLines,
          textCapitalization: TextCapitalization.sentences,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text(AppStrings.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text(AppStrings.save),
          ),
        ],
      ),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => controller.dispose());
    return result;
  }

  Future<void> _editDescription() async {
    final text = await _ask(
      AppStrings.poskoDescription,
      _description,
      maxLength: 1000,
      maxLines: 6,
    );
    if (text != null && mounted) await _save(description: text);
  }

  Future<void> _addNeed() async {
    final label = cleanNeedLabel(
      await _ask(AppStrings.poskoNeedAdd, '', maxLength: 80) ?? '',
    );
    if (label.isEmpty || !mounted) return;
    await _save(needs: [..._needs, NeedItem(label)]);
  }

  Widget _heading(String text, [Widget? action]) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 18, 12, 4),
    child: Row(
      children: [
        Expanded(
          child: Text(
            text,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w800,
              color: AppColors.primaryBlue,
            ),
          ),
        ),
        ?action,
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final done = _needs.where((n) => n.done).length;
    final point = _point;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.8,
        ),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.only(top: 18, bottom: 16),
          children: Reveal.list([
            const Center(
              child: CircleAvatar(
                radius: 30,
                backgroundColor: Color(0xFFDCFCE7),
                child: Icon(
                  Icons.home_work,
                  size: 30,
                  color: Color(0xFF15803D),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Text(
                widget.title,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textPrimary,
                ),
              ),
            ),
            const SizedBox(height: 4),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Text(
                [
                  widget.closed
                      ? AppStrings.poskoClosedLabel
                      : AppStrings.poskoOpenLabel,
                  if (_address.isNotEmpty) _address,
                ].join(' · '),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 12.5,
                  color: AppColors.textMuted,
                ),
              ),
            ),
            _heading(
              AppStrings.poskoDescription,
              _owner
                  ? TextButton(
                      onPressed: _saving ? null : _editDescription,
                      child: const Text(AppStrings.poskoEditShort),
                    )
                  : null,
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Text(
                _description.isEmpty
                    ? AppStrings.poskoNoDescription
                    : _description,
                style: const TextStyle(
                  fontSize: 13.5,
                  height: 1.4,
                  color: AppColors.textSecondary,
                ),
              ),
            ),
            _heading(
              _needs.isEmpty
                  ? AppStrings.poskoNeedsLabel
                  : '${AppStrings.poskoNeedsLabel} · $done/${_needs.length} ${AppStrings.poskoNeedsDone}',
              _owner
                  ? TextButton.icon(
                      onPressed: _saving ? null : _addNeed,
                      icon: const Icon(Icons.add, size: 18),
                      label: const Text(AppStrings.poskoNeedAddShort),
                    )
                  : null,
            ),
            if (_needs.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 20),
                child: Text(AppStrings.poskoNoNeeds),
              ),
            for (final (i, need) in _needs.indexed)
              CheckboxListTile(
                key: Motion.toggleKey((i, need.done)),
                dense: true,
                controlAffinity: ListTileControlAffinity.leading,
                value: need.done,
                onChanged: _owner && !_saving
                    ? (value) => _save(
                        needs: [..._needs]..[i] = need.toggled(value ?? false),
                      )
                    : null,
                title: Text(
                  need.label,
                  style: TextStyle(
                    fontSize: 14,
                    color: AppColors.textPrimary,
                    decoration: need.done ? TextDecoration.lineThrough : null,
                  ),
                ),
              ),
            if (_owner && _needs.isNotEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 20),
                child: Text(
                  AppStrings.poskoNeedsHint,
                  style: TextStyle(fontSize: 12, color: AppColors.textMuted),
                ),
              ),
            if (_notice.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
                child: Text(
                  _notice,
                  style: const TextStyle(color: AppColors.iconRed),
                ),
              ),
            const SizedBox(height: 14),
            ListTile(
              leading: const Icon(Icons.people_outline),
              title: const Text(AppStrings.forumMembers),
              onTap: widget.onMembers,
            ),
            if (point != null)
              ListTile(
                leading: const Icon(Icons.directions),
                title: const Text(AppStrings.shelterDirections),
                onTap: () async {
                  final ok = await openInGoogleMaps(
                    point.latitude,
                    point.longitude,
                  );
                  if (!ok && mounted) {
                    setState(() => _notice = AppStrings.shelterOpenFailed);
                  }
                },
              ),
          ]),
        ),
      ),
    );
  }
}
