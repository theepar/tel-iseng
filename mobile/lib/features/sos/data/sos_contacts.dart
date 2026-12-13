import '../../../core/storage/local_store.dart';

const maxSosContacts = 10;

String? normalizePhone(String raw) {
  var s = raw.replaceAll(RegExp(r'[\s\-().]'), '');
  if (s.startsWith('+')) {
    s = s.substring(1);
  } else if (s.startsWith('08')) {
    s = '62${s.substring(1)}';
  } else if (!s.startsWith('62')) {
    return null;
  }
  return RegExp(r'^[1-9]\d{8,14}$').hasMatch(s) ? '+$s' : null;
}

class SosContact {
  const SosContact({required this.name, required this.phone});

  final String name;
  final String phone;
}

class SosContacts {
  const SosContacts(this._store);

  final LocalStore _store;

  static const _listKey = 'sos.contacts';
  static const _nameKey = 'sos.my_name';

  List<SosContact> get all => [
    for (final c in _store.getMapList(_listKey))
      SosContact(name: '${c['name'] ?? ''}', phone: '${c['phone'] ?? ''}'),
  ];

  String get myName => _store.getString(_nameKey) ?? '';

  Future<void> setMyName(String name) =>
      _store.setString(_nameKey, name.trim());

  Future<bool> save(SosContact contact, {String? replacing}) async {
    final list = all;
    var at = list.indexWhere((c) => c.phone == (replacing ?? contact.phone));
    list.removeWhere((c) => c.phone == contact.phone || c.phone == replacing);
    if (list.length >= maxSosContacts) return false;
    if (at < 0 || at > list.length) at = list.length;
    list.insert(at, contact);
    await _write(list);
    return true;
  }

  Future<void> remove(String phone) =>
      _write(all.where((c) => c.phone != phone).toList());

  Future<void> _write(List<SosContact> list) => _store.setJson(_listKey, [
    for (final c in list) {'name': c.name, 'phone': c.phone},
  ]);
}
