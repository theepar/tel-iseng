import '../../../core/network/api_client.dart';
import '../../../core/config.dart';
import '../../../core/models/models.dart';
import '../../sos/data/sos_service.dart';

class PoskoDraft {
  PoskoDraft({
    required this.name,
    required this.lat,
    required this.lng,
    this.type = 'posko',
    this.address = '',
    this.description = '',
    this.needs = '',
    this.capacity = 0,
    String? requestId,
  }) : requestId = requestId ?? SosService.newUuid();

  final String requestId;
  final String name;
  final String type;
  final double lat;
  final double lng;
  final String address;
  final String description;
  final String needs;
  final int capacity;

  Map<String, dynamic> toJson({required bool confirmHazard}) => {
    'request_id': requestId,
    'name': name.trim(),
    'type': type,
    'lat': lat,
    'lng': lng,
    if (address.trim().isNotEmpty) 'address': address.trim(),
    if (description.trim().isNotEmpty) 'description': description.trim(),
    if (needs.trim().isNotEmpty) 'needs': needs.trim(),
    if (capacity > 0) 'capacity': capacity,
    if (confirmHazard) 'confirm_hazard': true,
  };
}

class PoskoCreateResult {
  const PoskoCreateResult.created(CommunityPosko this.posko) : hazard = null;

  const PoskoCreateResult.needsConfirm(HazardCheck this.hazard) : posko = null;

  final CommunityPosko? posko;
  final HazardCheck? hazard;

  bool get needsConfirm => hazard != null;
}

class PoskoService {
  PoskoService(this._api, {this.regionSlug = AppConfig.defaultRegionSlug});

  final ApiClient _api;
  final String regionSlug;

  Future<HazardCheck> hazardCheck(double lat, double lng) async {
    final j = (await _api.get(
      '/api/regions/$regionSlug/hazard-check',
      query: {'lat': '$lat', 'lng': '$lng'},
    )).json;
    if (j is! Map) throw ApiException(0, 'bad_response');
    return HazardCheck.fromJson(j.cast<String, dynamic>());
  }

  Future<PoskoCreateResult> create(
    PoskoDraft draft, {
    bool confirmHazard = false,
  }) async {
    try {
      final j = (await _api.post(
        '/api/regions/$regionSlug/poskos',
        body: draft.toJson(confirmHazard: confirmHazard),
      )).json;
      if (j is! Map) throw ApiException(0, 'bad_response');
      return PoskoCreateResult.created(
        CommunityPosko.fromJson(j.cast<String, dynamic>()),
      );
    } on ApiException catch (e) {
      final body = e.body;
      if (e.code == 'inside_hazard_zone' && body is Map) {
        return PoskoCreateResult.needsConfirm(
          HazardCheck.fromJson({
            ...body.cast<String, dynamic>(),
            'inside_hazard': true,
          }),
        );
      }
      rethrow;
    }
  }

  Future<List<CommunityPosko>> mine() async {
    final j = (await _api.get('/api/poskos/mine', signed: true)).json;
    final list = j is Map ? (j['poskos'] as List?) ?? const [] : const [];
    return list
        .whereType<Map>()
        .map((e) => CommunityPosko.fromJson(e.cast<String, dynamic>()))
        .toList();
  }

  Future<CommunityPosko> update(
    String id, {
    String? description,
    String? needs,
    int? capacity,
  }) async {
    final j = (await _api.put(
      '/api/poskos/$id',
      body: {
        'description': ?description,
        'needs': ?needs,
        'capacity': ?capacity,
      },
    )).json;
    if (j is! Map) throw ApiException(0, 'bad_response');
    return CommunityPosko.fromJson(j.cast<String, dynamic>());
  }

  Future<CommunityPosko> archive(String id) async {
    final j = (await _api.post('/api/poskos/$id/archive')).json;
    if (j is! Map) throw ApiException(0, 'bad_response');
    return CommunityPosko.fromJson(j.cast<String, dynamic>());
  }
}
