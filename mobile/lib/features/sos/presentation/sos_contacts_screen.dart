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

  @override
  void dispose() {
    _myName.dispose();
    super.dispose();
  }

  void _say(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showNotice(SnackBar(content: Text(text)));
  }

  Future<void> _save(SosContact contact, {String? replacing}) async {
    final saved = await widget.contacts.save(contact, replacing: replacing);
    if (!saved) _say(AppStrings.sosContactsFull);
    if (mounted) setState(() {});
  }

  Future<void> _edit([SosContact? current]) async {
    final entered = await showDialog<SosContact>(
      context: context,
      builder: (_) => _ContactDialog(current: current),
    );
    if (entered != null) await _save(entered, replacing: current?.phone);
  }

  Future<void> _fromPhonebook() async {
    final picked = await widget.pick();
    if (picked == null) return;
    final phone = normalizePhone(picked.phone);
    if (phone == null) return _say(AppStrings.sosContactBadPhone);
    await _save(SosContact(name: picked.name, phone: phone));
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
            child: const Text(AppStrings.sosContactRemoveConfirm),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await widget.contacts.remove(contact.phone);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final list = widget.contacts.all;
    return Scaffold(
      appBar: AppBar(title: const Text(AppStrings.sosContactsTitle)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
        children: Reveal.list([
          TextField(
            controller: _myName,
            maxLength: 30,
            decoration: const InputDecoration(
              labelText: AppStrings.sosMyName,
              counterText: '',
            ),
            onChanged: widget.contacts.setMyName,
          ),
          const SizedBox(height: 16),
          if (list.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Text(
                AppStrings.sosContactsEmpty,
                textAlign: TextAlign.center,
                style: TextStyle(color: AppColors.textSecondary),
              ),
            ),
          for (final c in list)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(c.name),
              subtitle: Text(c.phone),
              onTap: () => _edit(c),
              trailing: IconButton(
                tooltip: AppStrings.sosContactRemove,
                icon: const Icon(Icons.delete_outline),
                onPressed: () => _remove(c),
              ),
            ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _fromPhonebook,
            icon: const Icon(Icons.contacts_outlined, size: 18),
            label: const Text(AppStrings.sosContactPick),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _edit,
            icon: const Icon(Icons.add, size: 18),
            label: const Text(AppStrings.sosContactAdd),
          ),
          const SizedBox(height: 16),
          const Text(
            AppStrings.sosContactsPrivacy,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12.5, color: AppColors.textMuted),
          ),
        ]),
      ),
    );
  }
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
            decoration: const InputDecoration(
              labelText: AppStrings.sosContactName,
            ),
          ),
          TextField(
            controller: _phone,
            keyboardType: TextInputType.phone,
            decoration: InputDecoration(
              labelText: AppStrings.sosContactPhone,
              errorText: _error,
            ),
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
