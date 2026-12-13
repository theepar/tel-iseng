import 'package:flutter/material.dart';

import '../../../core/motion/motion.dart';
import '../../../core/platform/sos_launcher.dart';
import '../../../core/strings/app_strings.dart';
import '../../../core/theme/app_theme.dart';
import '../data/sos_contacts.dart';

class SosContactsScreen extends StatefulWidget {
  const SosContactsScreen({
    super.key,
    required this.contacts,
    this.pick = pickPhoneContact,
  });

  final SosContacts contacts;
  final Future<({String name, String phone})?> Function() pick;

  @override
  State<SosContactsScreen> createState() => _SosContactsScreenState();
}

class _SosContactsScreenState extends State<SosContactsScreen> {
  late final _myName = TextEditingController(text: widget.contacts.myName);
  bool _picking = false;
  bool _saving = false;

  @override
  void dispose() {
    _myName.dispose();
    super.dispose();
  }

  void _say(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showNotice(SnackBar(content: Text(text)));
  }

  Future<void> _save(SosContact contact, {String? replacing}) async {
    if (!mounted || _saving) return;
    final alreadySaved = widget.contacts.all.any(
      (item) => item.phone == contact.phone,
    );
    setState(() => _saving = true);
    try {
      final saved = await widget.contacts.save(contact, replacing: replacing);
      _say(
        !saved
            ? AppStrings.sosContactsFull
            : (replacing != null || alreadySaved)
            ? AppStrings.sosContactUpdated
            : AppStrings.sosContactAdded,
      );
    } on Exception {
      _say(AppStrings.sosContactSaveFailed);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _edit([SosContact? current]) async {
    final entered = await showDialog<SosContact>(
      context: context,
      builder: (_) => _ContactDialog(current: current),
    );
    if (entered != null) await _save(entered, replacing: current?.phone);
  }

  Future<void> _fromPhonebook() async {
    setState(() => _picking = true);
    try {
      final picked = await widget.pick();
      if (picked == null) return;
      final phone = normalizePhone(picked.phone);
      if (phone == null) return _say(AppStrings.sosContactBadPhone);
      await _save(SosContact(name: picked.name, phone: phone));
    } on Exception {
      _say(AppStrings.sosContactPickFailed);
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _remove(SosContact contact) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text(AppStrings.sosContactRemove),
        content: Text('${contact.name} (${contact.phone})'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text(AppStrings.sosCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            child: const Text(AppStrings.sosContactRemoveConfirm),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _saving = true);
    try {
      await widget.contacts.remove(contact.phone);
      _say(AppStrings.sosContactRemoved);
    } on Exception {
      _say(AppStrings.sosContactRemoveFailed);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final contacts = widget.contacts.all;
    final theme = Theme.of(context);
    final busy = _picking || _saving;
    return Scaffold(
      backgroundColor: const Color(0xFFF5F7FA),
      appBar: AppBar(
        title: const Text(AppStrings.sosContactsTitle),
        backgroundColor: const Color(0xFFF5F7FA),
        surfaceTintColor: Colors.transparent,
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
            children: Reveal.list([
              const _ContactsIntro(),
              const SizedBox(height: 22),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      AppStrings.sosContactsRecipients,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  AnimatedSwitcher(
                    duration: Motion.d(const Duration(milliseconds: 180)),
                    child: Text(
                      AppStrings.sosContactsCapacity(
                        contacts.length,
                        maxSosContacts,
                      ),
                      key: ValueKey(contacts.length),
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              AnimatedSize(
                duration: Motion.d(const Duration(milliseconds: 200)),
                alignment: Alignment.topCenter,
                curve: Curves.easeOutCubic,
                child: Material(
                  color: AppColors.surfaceWhite,
                  clipBehavior: Clip.antiAlias,
                  shape: RoundedRectangleBorder(
                    side: const BorderSide(color: AppColors.divider),
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: Column(
                    children: [
                      if (contacts.isEmpty)
                        const Padding(
                          padding: EdgeInsets.all(18),
                          child: Row(
                            children: [
                              Icon(
                                Icons.person_add_alt_outlined,
                                color: AppColors.textSecondary,
                              ),
                              SizedBox(width: 12),
                              Expanded(
                                child: Text(AppStrings.sosContactsEmpty),
                              ),
                            ],
                          ),
                        ),
                      for (final (index, contact) in contacts.indexed) ...[
                        if (index > 0)
                          const Divider(height: 1, indent: 14, endIndent: 14),
                        ListTile(
                          key: ValueKey(contact.phone),
                          contentPadding: const EdgeInsets.only(
                            left: 14,
                            right: 4,
                          ),
                          minTileHeight: 64,
                          leading: const CircleAvatar(
                            backgroundColor: Color(0xFFEAF2FD),
                            foregroundColor: Color(0xFF075CAC),
                            child: Icon(Icons.person_outline, size: 20),
                          ),
                          title: Text(
                            contact.name,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          subtitle: Text(
                            contact.phone,
                            style: const TextStyle(
                              color: AppColors.textSecondary,
                            ),
                          ),
                          onTap: busy ? null : () => _edit(contact),
                          trailing: IconButton(
                            tooltip: AppStrings.sosContactRemove,
                            icon: const Icon(Icons.delete_outline, size: 21),
                            color: AppColors.textSecondary,
                            onPressed: busy ? null : () => _remove(contact),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 48),
                  backgroundColor: const Color(0xFF005FBA),
                  foregroundColor: AppColors.surfaceWhite,
                ),
                onPressed: busy ? null : _fromPhonebook,
                icon: const Icon(Icons.contacts_outlined, size: 20),
                label: Text(
                  _picking
                      ? AppStrings.sosContactPicking
                      : AppStrings.sosContactPick,
                ),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 48),
                  foregroundColor: const Color(0xFF075CAC),
                  side: const BorderSide(color: Color(0xFF9DB6D4)),
                ),
                onPressed: busy ? null : _edit,
                icon: const Icon(Icons.add, size: 20),
                label: const Text(AppStrings.sosContactAdd),
              ),
              const SizedBox(height: 24),
              TextField(
                controller: _myName,
                maxLength: 30,
                textCapitalization: TextCapitalization.words,
                textInputAction: TextInputAction.done,
                decoration: const InputDecoration(
                  labelText: AppStrings.sosMyName,
                  helperText: AppStrings.sosContactSenderHint,
                  counterText: '',
                  prefixIcon: Icon(Icons.badge_outlined),
                  filled: true,
                  fillColor: AppColors.surfaceWhite,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.all(Radius.circular(14)),
                  ),
                ),
                onChanged: widget.contacts.setMyName,
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

class _ContactsIntro extends StatelessWidget {
  const _ContactsIntro();

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: const Color(0xFFE8F1FD),
      borderRadius: BorderRadius.circular(18),
    ),
    child: const Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Icons.lock_outline, color: Color(0xFF075CAC), size: 21),
        SizedBox(width: 12),
        Expanded(
          child: Text(
            AppStrings.sosContactsPrivacy,
            style: TextStyle(color: Color(0xFF23496D), height: 1.45),
          ),
        ),
      ],
    ),
  );
}

class _ContactDialog extends StatefulWidget {
  const _ContactDialog({this.current});

  final SosContact? current;

  @override
  State<_ContactDialog> createState() => _ContactDialogState();
}

class _ContactDialogState extends State<_ContactDialog> {
  late final _name = TextEditingController(text: widget.current?.name);
  late final _phone = TextEditingController(text: widget.current?.phone);
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  void _submit() {
    final phone = normalizePhone(_phone.text);
    if (phone == null) {
      setState(() => _error = AppStrings.sosContactBadPhone);
      return;
    }
    final name = _name.text.trim();
    Navigator.pop(
      context,
      SosContact(name: name.isEmpty ? phone : name, phone: phone),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      title: Text(
        widget.current == null
            ? AppStrings.sosContactAdd
            : AppStrings.sosContactEdit,
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _name,
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.next,
            decoration: const InputDecoration(
              labelText: AppStrings.sosContactName,
              prefixIcon: Icon(Icons.person_outline),
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _phone,
            keyboardType: TextInputType.phone,
            decoration: InputDecoration(
              labelText: AppStrings.sosContactPhone,
              prefixIcon: const Icon(Icons.phone_outlined),
              border: const OutlineInputBorder(),
              errorText: _error,
            ),
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text(AppStrings.sosCancel),
        ),
        FilledButton(
          onPressed: _submit,
          child: const Text(AppStrings.sosContactSave),
        ),
      ],
    );
  }
}
