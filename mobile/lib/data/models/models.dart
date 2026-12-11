import 'package:latlong2/latlong.dart';

double _d(Object? v, [double fallback = 0]) =>
    v is num ? v.toDouble() : fallback;
double? _dn(Object? v) => v is num ? v.toDouble() : null;
int _i(Object? v, [int fallback = 0]) => v is num ? v.toInt() : fallback;
String _s(Object? v) => v is String ? v : '';
List<Map<String, dynamic>> _list(Object? v) => v is List
    ? v.whereType<Map>().map((e) => e.cast<String, dynamic>()).toList()
    : const [];

class Region {
  const Region({
    required this.slug,
    required this.name,
    required this.bbox,
    required this.center,
    required this.dataVersion,
    required this.tilesUrl,
    required this.tilesSizeBytes,
    required this.minZoom,
    required this.maxZoom,
    required this.volcanoCodes,
  });

  final String slug;
  final String name;
  final List<double> bbox;
  final LatLng center;
  final String dataVersion;
  final String tilesUrl;
  final int tilesSizeBytes;
  final int minZoom;
  final int maxZoom;
  final List<String> volcanoCodes;

  factory Region.fromJson(Map<String, dynamic> j) {
    final c = (j['center'] as List?) ?? const [110.4, -7.6];
    return Region(
      slug: _s(j['slug']),
      name: _s(j['name']),
      bbox: ((j['bbox'] as List?) ?? const []).map((e) => _d(e)).toList(),
      center: LatLng(
        _d(c.length > 1 ? c[1] : null),
        _d(c.isNotEmpty ? c[0] : null),
      ),
      dataVersion: _s(j['data_version']),
      tilesUrl: _s(j['tiles_url']),
      tilesSizeBytes: _i(j['tiles_size_bytes']),
      minZoom: _i(j['min_zoom'], 10),
      maxZoom: _i(j['max_zoom'], 16),
      volcanoCodes: ((j['volcano_codes'] as List?) ?? const [])
          .whereType<String>()
          .toList(),
    );
  }
}

class Shelter {
  const Shelter({
    required this.id,
    required this.name,
    required this.type,
    required this.point,
    required this.capacity,
    required this.facilities,
    required this.address,
    required this.contactPhone,
    required this.active,
    required this.source,
    required this.description,
    required this.needs,
  });

  final String id;
  final String name;

  final String type;
  final LatLng point;
  final int capacity;
  final List<String> facilities;
  final String address;
  final String contactPhone;
  final bool active;
  final String source;
  final String description;
  final String needs;

  factory Shelter.fromJson(Map<String, dynamic> j) => Shelter(
    id: _s(j['id']),
    name: _s(j['name']),
    type: _s(j['type']),
    point: LatLng(_d(j['lat']), _d(j['lng'])),
    capacity: _i(j['capacity']),
    facilities: ((j['facilities'] as List?) ?? const [])
        .whereType<String>()
        .toList(),
    address: _s(j['address']),
    contactPhone: _s(j['contact_phone']),
    active: j['active'] != false,
    source: _s(j['source']),
    description: _s(j['description']),
    needs: _s(j['needs']),
  );
}

class EvacRoute {
  const EvacRoute({
    required this.id,
    required this.name,
    required this.toShelter,
    required this.notes,
    required this.hazardTypes,
    required this.active,
    required this.points,
    required this.distanceM,
    required this.estWalkMin,
  });

  final String id;
  final String name;
  final String toShelter;
  final String notes;
  final List<String> hazardTypes;
  final bool active;
  final List<LatLng> points;
  final int distanceM;
  final int estWalkMin;

  factory EvacRoute.fromJson(Map<String, dynamic> j) {
    final coords =
        ((j['geometry'] as Map?)?['coordinates'] as List?) ?? const [];
    return EvacRoute(
      id: _s(j['id']),
      name: _s(j['name']),
      toShelter: _s(j['to_shelter']),
      notes: _s(j['notes']),
      hazardTypes: ((j['hazard_types'] as List?) ?? const [])
          .whereType<String>()
          .toList(),
      active: j['active'] != false,
      points: [
        for (final c in coords)
          if (c is List && c.length >= 2) LatLng(_d(c[1]), _d(c[0])),
      ],
      distanceM: _i(j['distance_m']),
      estWalkMin: _i(j['est_walk_min']),
    );
  }
}

class EmergencyContactInfo {
  const EmergencyContactInfo({
    required this.id,
    required this.name,
    required this.type,
    required this.phone,
    required this.smsSos,
  });

  final String id;
  final String name;
  final String type;
  final String phone;
  final bool smsSos;

  factory EmergencyContactInfo.fromJson(Map<String, dynamic> j) =>
      EmergencyContactInfo(
        id: _s(j['id']),
        name: _s(j['name']),
        type: _s(j['type']),
        phone: _s(j['phone']),
        smsSos: j['sms_sos'] == true,
      );
}

class HazardZone {
  const HazardZone({
    required this.id,
    required this.name,
    required this.kind,
    required this.hazardType,
    required this.notes,
    required this.rings,
  });

  final String id;
  final String name;
  final String kind;
  final String hazardType;
  final String notes;

  final List<List<LatLng>> rings;

  factory HazardZone.fromJson(Map<String, dynamic> j) {
    final coords =
        ((j['geometry'] as Map?)?['coordinates'] as List?) ?? const [];
    return HazardZone(
      id: _s(j['id']),
      name: _s(j['name']),
      kind: _s(j['kind']),
      hazardType: _s(j['hazard_type']),
      notes: _s(j['notes']),
      rings: [
        for (final ring in coords)
          if (ring is List)
            [
              for (final c in ring)
                if (c is List && c.length >= 2) LatLng(_d(c[1]), _d(c[0])),
            ],
      ],
    );
  }
}

class RegionPack {
  const RegionPack({
    required this.dataVersion,
    required this.region,
    required this.shelters,
    required this.routes,
    required this.contacts,
    required this.hazardZones,
  });

  final String dataVersion;
  final Region? region;
  final List<Shelter> shelters;
  final List<EvacRoute> routes;
  final List<EmergencyContactInfo> contacts;
  final List<HazardZone> hazardZones;

  factory RegionPack.fromJson(Map<String, dynamic> j) => RegionPack(
    dataVersion: _s(j['data_version']),
    region: j['region'] is Map
        ? Region.fromJson((j['region'] as Map).cast())
        : null,
    shelters: _list(j['shelters']).map(Shelter.fromJson).toList(),
    routes: _list(j['routes']).map(EvacRoute.fromJson).toList(),
    contacts: _list(j['contacts']).map(EmergencyContactInfo.fromJson).toList(),
    hazardZones: _list(j['hazard_zones']).map(HazardZone.fromJson).toList(),
  );
}

class VolcanoLevel {
  const VolcanoLevel({
    required this.code,
    required this.name,
    required this.level,
    required this.status,
    required this.since,
    required this.rekomendasi,
    required this.point,
    required this.dangerRadiusKm,
  });

  final String code;
  final String name;
  final int level;
  final String status;
  final String since;
  final String rekomendasi;
  final LatLng? point;
  final double? dangerRadiusKm;

  factory VolcanoLevel.fromJson(Map<String, dynamic> j) {
    final lat = _dn(j['lat']);
    final lng = _dn(j['lng']);
    return VolcanoLevel(
      code: _s(j['code']),
      name: _s(j['name']),
      level: _i(j['level']),
      status: _s(j['status']),
      since: _s(j['since']),
      rekomendasi: _s(j['rekomendasi']),
      point: lat != null && lng != null ? LatLng(lat, lng) : null,
      dangerRadiusKm: _dn(j['danger_radius_km']),
    );
  }
}

class MagmaEvent {
  const MagmaEvent({
    required this.id,
    required this.datetime,
    required this.point,
    required this.rekomendasi,
    this.code = '',
    this.magnitude,
    this.depth = '',
    this.tsunami = false,
    this.area = '',
  });

  final String id;
  final String datetime;
  final LatLng? point;
  final String rekomendasi;
  final String code;
  final double? magnitude;
  final String depth;
  final bool tsunami;
  final String area;

  factory MagmaEvent.fromJson(Map<String, dynamic> j) {
    final lat = _dn(j['lat']);
    final lng = _dn(j['lng']);
    return MagmaEvent(
      id: _s(j['id']),
      datetime: _s(j['datetime']),
      point: lat != null && lng != null ? LatLng(lat, lng) : null,
      rekomendasi: _s(j['rekomendasi']),
      code: _s(j['code']),
      magnitude: _dn(j['magnitude']),
      depth: _s(j['kedalaman']),
      tsunami: j['berpotensi_tsunami'] == true,
      area: _s(j['kabupaten_kota']),
    );
  }
}

class HazardStatus {
  const HazardStatus({
    required this.fetchedAt,
    required this.stale,
    required this.volcanoes,
    required this.eruption,
    required this.earthquake,
    required this.groundMovement,
  });

  final DateTime? fetchedAt;
  final bool stale;
  final List<VolcanoLevel> volcanoes;
  final MagmaEvent? eruption;
  final MagmaEvent? earthquake;
  final MagmaEvent? groundMovement;

  static MagmaEvent? _event(Object? v) =>
      v is Map ? MagmaEvent.fromJson(v.cast<String, dynamic>()) : null;

  factory HazardStatus.fromJson(Map<String, dynamic> j) => HazardStatus(
    fetchedAt: DateTime.tryParse(_s(j['fetched_at'])),
    stale: j['stale'] == true,
    volcanoes: _list(j['volcano_levels']).map(VolcanoLevel.fromJson).toList(),
    eruption: _event(j['latest_eruption']),
    earthquake: _event(j['latest_earthquake']),
    groundMovement: _event(j['latest_ground_movement']),
  );
}

class Alert {
  const Alert({
    required this.seq,
    required this.id,
    required this.kind,
    required this.ts,
    required this.exp,
    required this.code,
    required this.name,
    required this.from,
    required this.to,
    required this.radiusKm,
    required this.magnitude,
    required this.tsunami,
    required this.point,
    required this.source,
  });

  final int seq;
  final String id;

  final String kind;
  final int ts;
  final int exp;
  final String code;
  final String name;
  final int from;
  final int to;
  final double? radiusKm;
  final double? magnitude;
  final bool tsunami;
  final LatLng? point;
  final String source;

  factory Alert.fromPayload(int seq, Map<String, dynamic> j) {
    final lat = _dn(j['lat']);
    final lng = _dn(j['lng']);
    return Alert(
      seq: seq,
      id: _s(j['id']),
      kind: _s(j['kind']),
      ts: _i(j['ts']),
      exp: _i(j['exp']),
      code: _s(j['code']),
      name: _s(j['name']),
      from: _i(j['from']),
      to: _i(j['to']),
      radiusKm: _dn(j['radius_km']),
      magnitude: _dn(j['mag']),
      tsunami: j['tsunami'] == true,
      point: lat != null && lng != null ? LatLng(lat, lng) : null,
      source: _s(j['src']),
    );
  }
}

class RoadClosure {
  const RoadClosure({
    required this.id,
    required this.kind,
    required this.point,
    required this.state,
    required this.confirmations,
    required this.updatedAt,
    required this.expiresAt,
  });

  final String id;
  final String kind;
  final LatLng point;
  final String state;
  final int confirmations;
  final int updatedAt;
  final int expiresAt;

  factory RoadClosure.fromJson(Map<String, dynamic> j) => RoadClosure(
    id: _s(j['id']),
    kind: _s(j['kind']),
    point: LatLng(_d(j['lat']), _d(j['lng'])),
    state: _s(j['state']),
    confirmations: _i(j['confirmations']),
    updatedAt: _i(j['updated_at']),
    expiresAt: _i(j['expires_at']),
  );
}

class PoskoForum {
  const PoskoForum({
    required this.id,
    required this.poskoId,
    required this.name,
    required this.address,
    required this.description,
    required this.needs,
    required this.point,
    required this.status,
    required this.messageCount,
    required this.updatedAt,
  });

  final String id;
  final String poskoId;
  final String name;
  final String address;
  final String description;
  final String needs;
  final LatLng point;
  final String status;
  final int messageCount;
  final int updatedAt;

  bool get open => status == 'open';

  factory PoskoForum.fromJson(Map<String, dynamic> j) => PoskoForum(
    id: _s(j['id']),
    poskoId: _s(j['posko_id']),
    name: _s(j['name']).isNotEmpty ? _s(j['name']) : _s(j['title']),
    address: _s(j['address']),
    description: _s(j['description']),
    needs: _s(j['needs']),
    point: LatLng(_d(j['lat']), _d(j['lng'])),
    status: _s(j['status']),
    messageCount: _i(j['message_count']),
    updatedAt: _i(j['updated_at']),
  );
}

class ForumMessage {
  const ForumMessage({
    required this.id,
    required this.name,
    required this.tag,
    required this.text,
    required this.createdAt,
  });

  final int id;
  final String name;
  final String tag;
  final String text;
  final int createdAt;

  factory ForumMessage.fromJson(Map<String, dynamic> j) => ForumMessage(
    id: _i(j['id']),
    name: _s(j['name']),
    tag: _s(j['tag']),
    text: _s(j['text']),
    createdAt: _i(j['created_at']),
  );
}

class GroupMember {
  const GroupMember({
    required this.deviceId,
    required this.displayName,
    required this.joinedAt,
  });

  final String deviceId;
  final String displayName;
  final int joinedAt;

  factory GroupMember.fromJson(Map<String, dynamic> j) => GroupMember(
    deviceId: _s(j['device_id']),
    displayName: _s(j['display_name']),
    joinedAt: _i(j['joined_at']),
  );
}

class Group {
  const Group({
    required this.id,
    required this.name,
    required this.secret,
    required this.secretVersion,
    required this.invitesEnabled,
    required this.codeMode,
    required this.createdAt,
    required this.members,
  });

  final String id;
  final String name;
  final String secret;
  final int secretVersion;
  final bool invitesEnabled;
  final String codeMode;
  final int createdAt;
  final List<GroupMember> members;

  factory Group.fromJson(Map<String, dynamic> j) => Group(
    id: _s(j['id']),
    name: _s(j['name']),
    secret: _s(j['secret']),
    secretVersion: _i(j['secret_version'], 1),
    invitesEnabled: j['invites_enabled'] != false,
    codeMode: _s(j['code_mode']).isEmpty ? 'rotating' : _s(j['code_mode']),
    createdAt: _i(j['created_at']),
    members: _list(j['members']).map(GroupMember.fromJson).toList(),
  );
}

class GroupInvite {
  const GroupInvite({
    required this.groupId,
    required this.code,
    required this.codeMode,
    required this.validUntil,
  });

  final String groupId;
  final String code;
  final String codeMode;
  final DateTime? validUntil;

  factory GroupInvite.fromJson(Map<String, dynamic> j) => GroupInvite(
    groupId: _s(j['group_id']),
    code: _s(j['code']),
    codeMode: _s(j['code_mode']),
    validUntil: DateTime.tryParse(_s(j['valid_until'])),
  );
}

class Delta<T> {
  const Delta({
    required this.cursor,
    required this.reset,
    required this.items,
    required this.removed,
    required this.more,
  });

  final int cursor;
  final bool reset;
  final List<T> items;
  final List<String> removed;
  final bool more;

  factory Delta.fromJson(
    Map<String, dynamic> j,
    T Function(Map<String, dynamic>) parse,
  ) => Delta(
    cursor: _i(j['cursor']),
    reset: j['reset'] == true,
    items: _list(j['items']).map(parse).toList(),
    removed: ((j['removed'] as List?) ?? const []).whereType<String>().toList(),
    more: j['more'] == true,
  );
}
