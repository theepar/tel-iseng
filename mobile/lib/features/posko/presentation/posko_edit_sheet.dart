import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/models/models.dart';
import '../../../core/motion/motion.dart';
import '../../../core/strings/app_strings.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/needs.dart';

typedef PoskoEdit = ({String needs, String description, int capacity});

class PoskoEditSheet extends StatefulWidget {
  const PoskoEditSheet({super.key, required this.posko});

  final CommunityPosko posko;

  @override
  State<PoskoEditSheet> createState() => _PoskoEditSheetState();
}

class _Need {
  _Need(this.item);

  NeedItem item;
}

class _PoskoEditSheetState extends State<PoskoEditSheet> {
  late final List<_Need> _needs = [
    for (final item in parseNeeds(widget.posko.needs)) _Need(item),
  ];
  final _input = TextEditingController();
  final _inputFocus = FocusNode();
  late final _description = TextEditingController(
    text: widget.posko.description,
  );
  late final _capacity = TextEditingController(
    text: widget.posko.capacity > 0 ? '${widget.posko.capacity}' : '',
  );
  bool _tooLong = false;

  @override
  void dispose() {
    _input.dispose();
    _inputFocus.dispose();
    _description.dispose();
    _capacity.dispose();
    super.dispose();
  }

  List<_Need> _typed() => [
    for (final item in parseNeeds(_input.text)) _Need(item),
  ];

  String _encode(List<_Need> needs) {
    final text = encodeNeeds([for (final n in needs) n.item]);
    final original = widget.posko.needs;
    return text == encodeNeeds(parseNeeds(original)) ? original : text;
  }

  bool _fits(List<_Need> needs) =>
      _encode(needs).runes.length <= maxNeedsLength;

  void _change(VoidCallback change) => setState(() {
    _tooLong = false;
    change();
  });

  void _add() {
    final added = _typed();
    if (added.isEmpty) {
      _inputFocus.unfocus();
      return;
    }
    if (!_fits([..._needs, ...added])) {
      setState(() => _tooLong = true);
      return;
    }
    _change(() {
      _needs.addAll(added);
      _input.clear();
    });
  }

  void _save() {
    final needs = [..._needs, ..._typed()];
    if (!_fits(needs)) {
      setState(() => _tooLong = true);
      return;
    }
    Navigator.pop<PoskoEdit>(context, (
      needs: _encode(needs),
      description: _description.text.trim(),
      capacity: int.tryParse(_capacity.text) ?? 0,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final done = _needs.where((n) => n.item.done).length;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.85,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _header(),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 10, 20, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _label(
                        AppStrings.poskoNeedsLabel,
                        _needs.isEmpty
                            ? null
                            : '$done/${_needs.length} ${AppStrings.poskoNeedsDone}',
                      ),
                      if (_needs.isNotEmpty) ...[
                        _list(),
                        const SizedBox(height: 10),
                      ],
                      TextField(
                        controller: _input,
                        focusNode: _inputFocus,
                        style: const TextStyle(fontSize: 14),
                        textInputAction: TextInputAction.done,
                        onEditingComplete: _add,
                        inputFormatters: [
                          LengthLimitingTextInputFormatter(200),
                        ],
                        decoration: _decoration(
                          hint: AppStrings.poskoNeedAdd,
                          suffix: IconButton(
                            tooltip: AppStrings.poskoNeedAddShort,
                            onPressed: _add,
                            icon: const Icon(
                              Icons.add_circle,
                              color: AppColors.primaryBlue,
                            ),
                          ),
                        ),
                      ),
                      if (_tooLong)
                        const Padding(
                          padding: EdgeInsets.only(top: 6),
                          child: Text(
                            AppStrings.poskoNeedsTooLong,
                            style: TextStyle(
                              fontSize: 12.5,
                              color: AppColors.iconRed,
                            ),
                          ),
                        ),
                      const SizedBox(height: 20),
                      _label(AppStrings.editorDescriptionLabel),
                      TextField(
                        controller: _description,
                        style: const TextStyle(fontSize: 14, height: 1.4),
                        minLines: 2,
                        maxLines: 5,
                        maxLength: 1000,
                        textCapitalization: TextCapitalization.sentences,
                        buildCounter: _counter,
                        decoration: _decoration(),
                      ),
                      const SizedBox(height: 20),
                      _label(AppStrings.editorCapacityLabel),
                      TextField(
                        controller: _capacity,
                        style: const TextStyle(fontSize: 14),
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                          LengthLimitingTextInputFormatter(6),
                        ],
                        decoration: _decoration(),
                      ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 14),
                child: SizedBox(
                  width: double.infinity,
                  height: 50,
                  child: FilledButton(
                    onPressed: _save,
                    child: const Text(AppStrings.save),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header() => Padding(
    padding: const EdgeInsets.fromLTRB(20, 0, 8, 0),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                AppStrings.poskoEditNeeds,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textPrimary,
                ),
              ),
              Text(
                widget.posko.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 13,
                  color: AppColors.textMuted,
                ),
              ),
            ],
          ),
        ),
        IconButton(
          tooltip: AppStrings.close,
          onPressed: () => Navigator.pop(context),
          icon: const Icon(Icons.close),
        ),
      ],
    ),
  );

  Widget _label(String text, [String? trailing]) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Row(
      children: [
        Expanded(
          child: Text(
            text,
            style: const TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
              color: AppColors.textPrimary,
            ),
          ),
        ),
        if (trailing != null)
          Text(
            trailing,
            style: const TextStyle(fontSize: 12.5, color: AppColors.textMuted),
          ),
      ],
    ),
  );

  Widget _list() => Material(
    color: Colors.transparent,
    clipBehavior: Clip.antiAlias,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(14),
      side: const BorderSide(color: AppColors.divider),
    ),
    child: Column(
      children: [
        for (final (i, need) in _needs.indexed) ...[
          if (i > 0) const Divider(height: 1, color: AppColors.divider),
          _row(need),
        ],
      ],
    ),
  );

  Widget _row(_Need need) {
    final done = need.item.done;
    void toggle() => _change(() => need.item = need.item.toggled(!done));
    return InkWell(
      key: ObjectKey(need),
      onTap: toggle,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Row(
          children: [
            Checkbox(
              key: Motion.toggleKey((need, done)),
              value: done,
              onChanged: (_) => toggle(),
            ),
            Expanded(
              child: Text(
                need.item.label,
                style: TextStyle(
                  fontSize: 14,
                  color: done ? AppColors.textMuted : AppColors.textPrimary,
                  decoration: done ? TextDecoration.lineThrough : null,
                ),
              ),
            ),
            IconButton(
              tooltip: AppStrings.poskoNeedRemove,
              onPressed: () => _change(() => _needs.remove(need)),
              icon: const Icon(
                Icons.delete_outline,
                size: 20,
                color: AppColors.navInactive,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget? _counter(
    BuildContext context, {
    required int currentLength,
    required bool isFocused,
    required int? maxLength,
  }) => currentLength < 800
      ? null
      : Text(
          '$currentLength/$maxLength',
          style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
        );

  InputDecoration _decoration({String? hint, Widget? suffix}) {
    OutlineInputBorder border(Color color, [double width = 1]) =>
        OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: color, width: width),
        );
    return InputDecoration(
      hintText: hint,
      hintStyle: const TextStyle(fontSize: 14, color: AppColors.navInactive),
      suffixIcon: suffix,
      filled: true,
      fillColor: const Color(0xFFF8FAFC),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      border: border(AppColors.divider),
      enabledBorder: border(AppColors.divider),
      focusedBorder: border(AppColors.primaryBlue, 1.5),
    );
  }
}
