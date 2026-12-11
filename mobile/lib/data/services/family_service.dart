import 'package:flutter/foundation.dart';

import '../api/api_client.dart';
import '../models/models.dart';
import '../store/local_store.dart';

enum MemberStatus { safe, evacuating, checkIn }

class MemberState {
  const MemberState(this.status, this.updatedAt);

  final MemberStatus status;
  final DateTime updatedAt;

  Map<String, dynamic> toJson() => {
    's': status.name,
    't': updatedAt.millisecondsSinceEpoch,
  };

  static MemberState? fromJson(Object? j) {
    if (j is! Map) return null;
    final s = MemberStatus.values.where((v) => v.name == j['s']).firstOrNull;
    final t = j['t'];
    if (s == null || t is! num) return null;
    return MemberState(s, DateTime.fromMillisecondsSinceEpoch(t.toInt()));
  }
}

class FamilyInviteToken {
  const FamilyInviteToken(this.groupId, this.code);

  final String groupId;
  final String code;

  String get display => '${groupId.toUpperCase()}-$code';

  static FamilyInviteToken? parse(String raw) {
    final cleaned = raw.trim().replaceAll(RegExp(r'\s+'), '');
    final parts = cleaned.split(RegExp(r'[-:/]'));
    if (parts.length != 2) return null;
    final id = parts[0].toLowerCase();
    final code = parts[1].toUpperCase();
    if (!RegExp(r'^[a-z2-7]{10}$').hasMatch(id)) return null;
    if (!RegExp(r'^[A-Z0-9]{4,12}$').hasMatch(code)) return null;
    return FamilyInviteToken(id, code);
  }
}

class FamilyService extends ChangeNotifier {
  FamilyService(this._api, this._store, this.myDeviceId) {
    _load();
  }

  final ApiClient _api;
  final LocalStore _store;
  final String myDeviceId;

  Group? group;
  GroupInvite? invite;
  final Map<String, MemberState> _states = {};
  bool busy = false;
  String? lastError;

  bool get hasGroup => group != null;

  String get myDisplayName => _store.getString('family.display_name') ?? '';

  List<GroupMember> get otherMembers =>
      group?.members.where((m) => m.deviceId != myDeviceId).toList() ??
      const [];

  MemberState? stateOf(String deviceId) => _states[deviceId];

  MemberStatus get myStatus =>
      _states[myDeviceId]?.status ?? MemberStatus.checkIn;

  String? get shareToken {
    final g = group;
    final inv = invite;
    if (g == null || inv == null || inv.code.isEmpty) return null;
    return FamilyInviteToken(g.id, inv.code).display;
  }

  void _load() {
    final g = _store.getMap('family.group');
    if (g != null) group = Group.fromJson(g);
    final states = _store.getMap('family.states') ?? const {};
    states.forEach((k, v) {
      final s = MemberState.fromJson(v);
      if (s != null) _states[k] = s;
    });
  }

  Future<void> _saveGroup(Map<String, dynamic>? raw) async {
    if (raw == null) {
      group = null;
      invite = null;
      await _store.remove('family.group');
    } else {
      final copy = Map<String, dynamic>.of(raw)..remove('secret');
      group = Group.fromJson(raw);
      await _store.setJson('family.group', copy);
    }
  }

  Future<void> _saveStates() => _store.setJson('family.states', {
    for (final e in _states.entries) e.key: e.value.toJson(),
  });

  Future<T?> _guard<T>(Future<T> Function() action) async {
    busy = true;
    lastError = null;
    notifyListeners();
    try {
      return await action();
    } on ApiException catch (e) {
      lastError = e.code;
      return null;
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> refresh() async {
    final g = group;
    await _guard(() async {
      if (g == null) {
        final list = (await _api.get('/api/groups', signed: true)).json;
        final groups = list is Map
            ? (list['groups'] as List?) ?? const []
            : const [];
        final first = groups.whereType<Map>().firstOrNull;
        if (first == null) return;
        final id = first['id'];
        if (id is! String) return;
        await _loadGroup(id);
      } else {
        await _loadGroup(g.id);
      }
      await _loadInvite();
    });
  }

  Future<void> _loadGroup(String id) async {
    try {
      final j = (await _api.get('/api/groups/$id', signed: true)).json;
      if (j is Map) await _saveGroup(j.cast<String, dynamic>());
    } on ApiException catch (e) {
      if (e.statusCode == 404 || e.statusCode == 403) {
        await _saveGroup(null);
        return;
      }
      rethrow;
    }
  }

  Future<void> _loadInvite() async {
    final g = group;
    if (g == null) return;
    try {
      final j = (await _api.get(
        '/api/groups/${g.id}/invite',
        signed: true,
      )).json;
      if (j is Map) invite = GroupInvite.fromJson(j.cast<String, dynamic>());
    } on ApiException catch (e) {
      if (e.statusCode != 403 && e.statusCode != 409) rethrow;
      invite = null;
    }
  }

  Future<bool> create({
    required String familyName,
    required String displayName,
  }) async {
    final ok = await _guard(() async {
      final j = (await _api.post(
        '/api/groups',
        body: {'name': familyName.trim(), 'display_name': displayName.trim()},
      )).json;
      if (j is! Map) return false;
      await _store.setString('family.display_name', displayName.trim());
      await _saveGroup(j.cast<String, dynamic>());
      await _loadInvite();
      return true;
    });
    return ok ?? false;
  }

  Future<bool> join({
    required String token,
    required String displayName,
  }) async {
    final parsed = FamilyInviteToken.parse(token);
    if (parsed == null) {
      lastError = 'bad_token';
      notifyListeners();
      return false;
    }
    final previous = group;
    final ok = await _guard(() async {
      final j = (await _api.post(
        '/api/groups/join',
        body: {
          'group_id': parsed.groupId,
          'code': parsed.code,
          'display_name': displayName.trim(),
        },
      )).json;
      if (j is! Map) return false;
      await _store.setString('family.display_name', displayName.trim());
      await _saveGroup(j.cast<String, dynamic>());
      if (previous != null &&
          previous.id != group?.id &&
          previous.members.length <= 1) {
        try {
          await _api.post('/api/groups/${previous.id}/leave');
        } on ApiException catch (e) {
          debugPrint('leave previous group failed: $e');
        }
      }
      await _loadInvite();
      return true;
    });
    return ok ?? false;
  }

  Future<bool> rename(String displayName) async {
    final g = group;
    if (g == null) return false;
    final ok = await _guard(() async {
      await _api.patch(
        '/api/groups/${g.id}/me',
        body: {'display_name': displayName.trim()},
      );
      await _store.setString('family.display_name', displayName.trim());
      await _loadGroup(g.id);
      return true;
    });
    return ok ?? false;
  }

  Future<bool> setInvitesEnabled(bool enabled) async {
    final g = group;
    if (g == null) return false;
    final ok = await _guard(() async {
      await _api.put('/api/groups/${g.id}/invites', body: {'enabled': enabled});
      await _loadGroup(g.id);
      await _loadInvite();
      return true;
    });
    return ok ?? false;
  }

  Future<bool> setFixedCode(String? code) async {
    final g = group;
    if (g == null) return false;
    final ok = await _guard(() async {
      await _api.put(
        '/api/groups/${g.id}/code',
        body: code == null
            ? {'mode': 'rotating'}
            : {'mode': 'fixed', 'code': code.toUpperCase()},
      );
      await _loadInvite();
      return true;
    });
    return ok ?? false;
  }

  Future<bool> kick(String deviceId) async {
    final g = group;
    if (g == null) return false;
    final ok = await _guard(() async {
      await _api.post('/api/groups/${g.id}/kick/$deviceId');
      await _loadGroup(g.id);
      return true;
    });
    return ok ?? false;
  }

  Future<bool> leave() async {
    final g = group;
    if (g == null) return false;
    final ok = await _guard(() async {
      await _api.post('/api/groups/${g.id}/leave');
      await _saveGroup(null);
      return true;
    });
    return ok ?? false;
  }

  Future<List<Map<String, dynamic>>> events({int after = 0}) async {
    final g = group;
    if (g == null) return const [];
    final res = await _guard(() async {
      final j = (await _api.get(
        '/api/groups/${g.id}/events',
        query: {'after': '$after'},
        signed: true,
      )).json;
      final list = j is Map ? (j['events'] as List?) ?? const [] : const [];
      return list
          .whereType<Map>()
          .map((e) => e.cast<String, dynamic>())
          .toList();
    });
    return res ?? const [];
  }

  Future<void> setStatus(String deviceId, MemberStatus status) async {
    _states[deviceId] = MemberState(status, DateTime.now());
    await _saveStates();
    notifyListeners();
  }

  Future<void> setMyStatus(MemberStatus status) =>
      setStatus(myDeviceId, status);
}
