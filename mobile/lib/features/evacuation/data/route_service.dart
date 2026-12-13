import 'package:latlong2/latlong.dart';

import '../../../core/network/api_client.dart';
import '../../../core/config.dart';
import '../../../core/models/models.dart';
import '../../../core/storage/local_store.dart';

class EvacProfile {
  const EvacProfile({this.people, this.needs = const {}});

  static const allowedNeeds = [
    'accessible',
    'water',
    'toilet',
    'kitchen',
    'power',
    'medical',
  ];
  static const int maxPeople = 500;

  final int? people;
  final Set<String> needs;

  bool get isEmpty => people == null && needs.isEmpty;

  EvacProfile copyWith({
    int? people,
    bool clearPeople = false,
    Set<String>? needs,
  }) => EvacProfile(
    people: clearPeople ? null : (people ?? this.people),
    needs: needs ?? this.needs,
  );

  Map<String, dynamic> toJson() => {
    'people': ?people,
    'needs': [
      for (final n in allowedNeeds)
        if (needs.contains(n)) n,
    ],
  };

  factory EvacProfile.fromJson(Map<String, dynamic>? j) {
    if (j == null) return const EvacProfile();
    final p = j['people'];
    final n = j['needs'];
    return EvacProfile(
      people: p is num ? p.toInt() : null,
      needs: n is List
          ? n.whereType<String>().where(allowedNeeds.contains).toSet()
          : const {},
    );
  }

  @override
  bool operator ==(Object other) =>
      other is EvacProfile &&
      other.people == people &&
      other.needs.length == needs.length &&
      other.needs.containsAll(needs);

  @override
  int get hashCode => Object.hash(people, Object.hashAllUnordered(needs));
}

class RouteService {
  RouteService(
    this._api,
    this._store, {
    this.regionSlug = AppConfig.defaultRegionSlug,
  }) {
    final cached = _store.getMap(_key);
    final at = _store.getInt('$_key.at');
    if (cached != null && at > 0) {
      last = RouteAdvice.fromJson(
        cached,
        fetchedAt: DateTime.fromMillisecondsSinceEpoch(at * 1000),
      );
    }
  }

  final ApiClient _api;
  final LocalStore _store;
  final String regionSlug;
  RouteAdvice? last;

  static const _profileKey = 'profile.evac';

  String get _key => 'route_advice.$regionSlug';

  EvacProfile get profile => EvacProfile.fromJson(_store.getMap(_profileKey));

  Future<void> saveProfile(EvacProfile profile) =>
      _store.setJson(_profileKey, profile.toJson());

  static Map<String, String> buildQuery(
    LatLng from, {
    String mode = 'auto',
    int limit = 3,
    EvacProfile profile = const EvacProfile(),
    double? heading,
  }) {
    final people = profile.people;
    final needs = [
      for (final n in EvacProfile.allowedNeeds)
        if (profile.needs.contains(n)) n,
    ];
    return {
      'lat': from.latitude.toStringAsFixed(6),
      'lng': from.longitude.toStringAsFixed(6),
      'mode': mode,
      'limit': '${limit.clamp(1, 5)}',
      if (people != null && people > 0)
        'people': '${people.clamp(1, EvacProfile.maxPeople)}',
      if (needs.isNotEmpty) 'needs': needs.join(','),
      if (heading != null && heading.isFinite)
        'heading': (heading % 360).toStringAsFixed(1),
    };
  }

  Future<RouteAdvice> routeTo(
    LatLng from,
    LatLng to, {
    String name = '',
    String mode = 'auto',
  }) async {
    final j = (await _api.get(
      '/api/regions/$regionSlug/route-advice',
      query: {
        ...buildQuery(from, mode: mode, limit: 1),
        'to':
            '${to.latitude.toStringAsFixed(6)},${to.longitude.toStringAsFixed(6)}',
        if (name.isNotEmpty) 'name': name,
      },
    )).json;
    if (j is! Map) throw ApiException(0, 'bad_response');
    return RouteAdvice.fromJson(
      j.cast<String, dynamic>(),
      fetchedAt: DateTime.now(),
    );
  }

  Future<RouteAdvice> advice(
    LatLng from, {
    String mode = 'auto',
    int limit = 3,
    EvacProfile? profile,
    double? heading,
  }) async {
    final j = (await _api.get(
      '/api/regions/$regionSlug/route-advice',
      query: buildQuery(
        from,
        mode: mode,
        limit: limit,
        profile: profile ?? this.profile,
        heading: heading,
      ),
    )).json;
    if (j is! Map) throw ApiException(0, 'bad_response');
    final raw = j.cast<String, dynamic>();
    final now = DateTime.now();
    last = RouteAdvice.fromJson(raw, fetchedAt: now);
    await _store.setJson(_key, raw);
    await _store.setInt('$_key.at', now.millisecondsSinceEpoch ~/ 1000);
    return last!;
  }
}
