import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../../core/app_data.dart';
import '../../../core/utils/error_text.dart';
import '../../../core/models/models.dart';
import '../data/posko_service.dart';
import '../../../core/strings/app_strings.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/map_compass.dart';
import '../../../core/motion/motion.dart';

class PoskoEditorScreen extends StatefulWidget {
  const PoskoEditorScreen({super.key, this.initialPoint});

  final LatLng? initialPoint;

  @override
  State<PoskoEditorScreen> createState() => _PoskoEditorScreenState();
}

enum _Zone { unknown, checking, safe, danger }

class _PoskoEditorScreenState extends State<PoskoEditorScreen>
    with SingleTickerProviderStateMixin {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _address = TextEditingController();
  final _needs = TextEditingController();
  final _description = TextEditingController();
  final _capacity = TextEditingController();
  final _mapController = MapController();
  late final _camera = MapCameraAnimator(_mapController, this);
  late final TileProvider _tileProvider = AppData.instance.tileProvider();
  late LatLng _point;
  _Zone _zone = _Zone.unknown;
  HazardCheck? _check;
  Timer? _debounce;
  int _checkSeq = 0;
  bool _submitting = false;
  String _error = '';
  PoskoDraft? _draft;

  AppData get _data => AppData.instance;

  @override
  void initState() {
    super.initState();
    _point = widget.initialPoint ?? _data.userPosition;
    _scheduleCheck(immediate: true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _mapController.move(_point, 15);
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _name.dispose();
    _address.dispose();
    _needs.dispose();
    _description.dispose();
    _capacity.dispose();
    _camera.dispose();
    _mapController.dispose();
    super.dispose();
  }

  void _scheduleCheck({bool immediate = false}) {
    _debounce?.cancel();
    setState(() => _zone = _Zone.checking);
    _debounce = Timer(
      immediate ? Duration.zero : const Duration(milliseconds: 500),
      _runCheck,
    );
  }

  Future<void> _runCheck() async {
    final seq = ++_checkSeq;
    try {
      final result = await _data.poskos.hazardCheck(
        _point.latitude,
        _point.longitude,
      );
      if (!mounted || seq != _checkSeq) return;
      setState(() {
        _check = result;
        _zone = !_data.hasHazardZoneData
            ? _Zone.unknown
            : result.insideHazard
            ? _Zone.danger
            : _Zone.safe;
      });
    } catch (_) {
      if (!mounted || seq != _checkSeq) return;
      setState(() => _zone = _Zone.unknown);
    }
  }

  void _moveTo(LatLng p) {
    setState(() {
      _point = p;
      _draft = null;
    });
    _scheduleCheck();
  }

  void _useMyLocation() {
    final p = _data.userPosition;
    _camera.moveTo(p, _mapController.camera.zoom);
    _moveTo(p);
  }

  PoskoDraft _buildDraft() {
    final existing = _draft;
    final capacity = int.tryParse(_capacity.text.trim()) ?? 0;
    final fresh = PoskoDraft(
      name: _name.text,
      lat: _point.latitude,
      lng: _point.longitude,
      address: _address.text,
      description: _description.text,
      needs: _needs.text,
      capacity: capacity,
      requestId: existing?.requestId,
    );
    _draft = fresh;
    return fresh;
  }

  Future<void> _submit() async {
    if (_submitting) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() {
      _submitting = true;
      _error = '';
    });
    final draft = _buildDraft();
    try {
      var result = await _data.poskos.create(draft);
      if (!mounted) return;
      if (result.needsConfirm) {
        final confirmed = await _confirmDanger(result.hazard!);
        if (!confirmed || !mounted) {
          setState(() => _submitting = false);
          return;
        }
        result = await _data.poskos.create(draft, confirmHazard: true);
      }
      final posko = result.posko;
      if (posko == null) {
        if (mounted) setState(() => _submitting = false);
        return;
      }
      unawaited(_data.refresh());
      if (!mounted) return;
      Navigator.pop(context, posko);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = apiErrorText(e);
      });
    }
  }

  Future<bool> _confirmDanger(HazardCheck hazard) async {
    final names = hazard.hazards
        .map((h) => h.name)
        .where((n) => n.isNotEmpty)
        .toSet()
        .toList();
    final result = await showDialog<bool>(
      context: context,
      animationStyle: Motion.instance.overlayStyle,
      builder: (ctx) => AlertDialog(
        icon: const Icon(
          Icons.warning_amber_rounded,
          color: AppColors.iconRed,
          size: 32,
        ),
        title: const Text(AppStrings.editorDangerDialogTitle),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              hazard.message.isEmpty
                  ? AppStrings.editorDangerHere
                  : hazard.message,
            ),
            if (names.isNotEmpty) ...[
              const SizedBox(height: 10),
              for (final n in names)
                Padding(
                  padding: const EdgeInsets.only(bottom: 3),
                  child: Text(
                    '• $n',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text(AppStrings.editorDangerDialogChange),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.iconRed),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text(AppStrings.editorDangerDialogConfirm),
          ),
        ],
      ),
    );
    return result ?? false;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        backgroundColor: AppColors.surfaceWhite,
        surfaceTintColor: Colors.transparent,
        title: const Text(
          AppStrings.editorTitle,
          style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18),
        ),
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
          children: [
            _section(AppStrings.editorLocationTitle),
            const SizedBox(height: 4),
            const Text(
              AppStrings.editorLocationHint,
              style: TextStyle(fontSize: 12.5, color: AppColors.textMuted),
            ),
            const SizedBox(height: 10),
            _map(),
            const SizedBox(height: 10),
            _zoneBanner(),
            const SizedBox(height: 18),
            TextFormField(
              controller: _name,
              maxLength: 100,
              textCapitalization: TextCapitalization.words,
              decoration: _decoration(
                AppStrings.editorNameLabel,
                hint: AppStrings.editorNameHint,
              ),
              validator: (v) {
                final t = (v ?? '').trim();
                if (t.isEmpty) return AppStrings.editorNameRequired;
                if (t.length > 100) return AppStrings.editorNameTooLong;
                return null;
              },
            ),
            const SizedBox(height: 6),
            TextFormField(
              controller: _address,
              maxLength: 200,
              decoration: _decoration(AppStrings.editorAddressLabel),
            ),
            const SizedBox(height: 6),
            TextFormField(
              controller: _needs,
              maxLength: 500,
              maxLines: 2,
              decoration: _decoration(
                AppStrings.editorNeedsLabel,
                hint: AppStrings.editorNeedsHint,
              ),
            ),
            const SizedBox(height: 6),
            TextFormField(
              controller: _description,
              maxLength: 1000,
              maxLines: 3,
              decoration: _decoration(AppStrings.editorDescriptionLabel),
            ),
            const SizedBox(height: 6),
            TextFormField(
              controller: _capacity,
              keyboardType: TextInputType.number,
              decoration: _decoration(AppStrings.editorCapacityLabel),
              validator: (v) {
                final t = (v ?? '').trim();
                if (t.isEmpty) return null;
                final n = int.tryParse(t);
                if (n == null || n < 0) return AppStrings.editorCapacityInvalid;
                return null;
              },
            ),
            if (_error.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                _error,
                style: const TextStyle(color: AppColors.iconRed, fontSize: 13),
              ),
            ],
            const SizedBox(height: 18),
            SizedBox(
              height: 50,
              child: FilledButton.icon(
                onPressed: _submitting ? null : _submit,
                icon: _submitting
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.campaign_outlined),
                label: const Text(AppStrings.editorSubmit),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _section(String text) => Text(
    text,
    style: const TextStyle(
      fontSize: 15,
      fontWeight: FontWeight.w800,
      color: AppColors.textPrimary,
    ),
  );

  InputDecoration _decoration(String label, {String? hint}) => InputDecoration(
    labelText: label,
    hintText: hint,
    filled: true,
    fillColor: AppColors.surfaceWhite,
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: const BorderSide(color: AppColors.divider),
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: const BorderSide(color: AppColors.divider),
    ),
  );

  Widget _map() {
    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: SizedBox(
        height: 240,
        child: Stack(
          children: [
            FlutterMap(
              mapController: _mapController,
              options: MapOptions(
                interactionOptions: MapCompass.interactions,
                initialCenter: _point,
                initialZoom: 15,
                minZoom: 8,
                maxZoom: 18,
                onTap: (_, p) => _moveTo(p),
              ),
              children: [
                TileLayer(
                  urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                  userAgentPackageName: 'id.teliseng.tel_iseng',
                  tileProvider: _tileProvider,
                ),
                MarkerLayer(
                  rotate: true,
                  markers: [
                    Marker(
                      point: _point,
                      width: 44,
                      height: 44,
                      alignment: Alignment.topCenter,
                      child: Icon(
                        Icons.location_on,
                        size: 44,
                        color: _zone == _Zone.danger
                            ? AppColors.iconRed
                            : AppColors.primaryBlue,
                      ),
                    ),
                  ],
                ),
              ],
            ),
            Positioned(
              top: 10,
              right: 10,
              child: MapCompass(mapController: _mapController),
            ),
            Positioned(
              right: 10,
              bottom: 10,
              child: Pressable(
                child: FloatingActionButton.small(
                  heroTag: null,
                  backgroundColor: AppColors.surfaceWhite,
                  foregroundColor: AppColors.primaryBlue,
                  onPressed: _useMyLocation,
                  tooltip: AppStrings.editorUseMyLocation,
                  child: const Icon(Icons.my_location),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _zoneBanner() {
    final (Color bg, Color fg, IconData icon, String text) = switch (_zone) {
      _Zone.checking => (
        const Color(0xFFF1F5F9),
        AppColors.textSecondary,
        Icons.hourglass_empty,
        AppStrings.editorChecking,
      ),
      _Zone.safe => (
        const Color(0xFFECFDF5),
        const Color(0xFF047857),
        Icons.check_circle_outline,
        AppStrings.editorSafeHere,
      ),
      _Zone.danger => (
        const Color(0xFFFEF2F2),
        AppColors.iconRed,
        Icons.warning_amber_rounded,
        (_check?.message.isNotEmpty ?? false)
            ? _check!.message
            : AppStrings.editorDangerHere,
      ),
      _Zone.unknown => (
        const Color(0xFFF1F5F9),
        AppColors.textMuted,
        Icons.info_outline,
        AppStrings.poskoOfflineNote,
      ),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: fg),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(fontSize: 12.5, color: fg, height: 1.35),
            ),
          ),
        ],
      ),
    );
  }
}
