import 'package:latlong2/latlong.dart';

import '../utils/format.dart';

double _d(Object? v, [double fallback = 0]) =>
    v is num ? v.toDouble() : fallback;
double? _dn(Object? v) => v is num ? v.toDouble() : null;
int _i(Object? v, [int fallback = 0]) => v is num ? v.toInt() : fallback;
String _s(Object? v) => v is String ? v : '';
List<Map<String, dynamic>> _list(Object? v) => v is List
    ? v.whereType<Map>().map((e) => e.cast<String, dynamic>()).toList()
    : const [];

bool _isSampleName(String name) => name.toLowerCase().endsWith(' (dummy)');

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

  bool? contains(LatLng point) {
    if (bbox.length != 4) return null;
    return point.longitude >= bbox[0] &&
        point.latitude >= bbox[1] &&
        point.longitude <= bbox[2] &&
        point.latitude <= bbox[3];
  }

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
    shelters: _list(j['shelters'])
        .map(Shelter.fromJson)
        .where((shelter) => !_isSampleName(shelter.name))
        .toList(),
    routes: _list(j['routes'])
        .map(EvacRoute.fromJson)
        .where((route) => !_isSampleName(route.name))
        .toList(),
    contacts: _list(j['contacts']).map(EmergencyContactInfo.fromJson).toList(),
    hazardZones: _list(j['hazard_zones'])
        .map(HazardZone.fromJson)
        .where((zone) => !_isSampleName(zone.name))
        .toList(),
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
      rekomendasi: cleanHtmlText(_s(j['rekomendasi'])),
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
      rekomendasi: cleanHtmlText(_s(j['rekomendasi'])),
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

bool inIndonesia(LatLng point) =>
    point.longitude >= 94.5 &&
    point.latitude >= -11.5 &&
    point.longitude <= 141.5 &&
    point.latitude <= 6.5;

int closureLevelFor(int confirmations, int clears) {
  final net = confirmations - clears;
  if (net >= 5) return 3;
  if (net >= 2) return 2;
  return 1;
}

class RoadClosure {
  const RoadClosure({
    required this.id,
    required this.kind,
    required this.point,
    required this.state,
    required this.confirmations,
    this.clears = 0,
    int? level,
    this.createdAt = 0,
    required this.updatedAt,
    required this.expiresAt,
  }) : _level = level;

  final String id;
  final String kind;
  final LatLng point;
  final String state;
  final int confirmations;
  final int clears;
  final int? _level;
  final int createdAt;
  final int updatedAt;
  final int expiresAt;

  int get level {
    final l = _level;
    return l != null && l >= 1 && l <= 3
        ? l
        : closureLevelFor(confirmations, clears);
  }

  factory RoadClosure.fromJson(Map<String, dynamic> j) => RoadClosure(
    id: _s(j['id']),
    kind: _s(j['kind']),
    point: LatLng(_d(j['lat']), _d(j['lng'])),
    state: _s(j['state']),
    confirmations: _i(j['confirmations']),
    clears: _i(j['clears']),
    level: _i(j['level']),
    createdAt: _i(j['created_at']),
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
    this.replyTo,
  });

  final int id;
  final String name;
  final String tag;
  final String text;
  final int createdAt;
  final ForumQuote? replyTo;

  factory ForumMessage.fromJson(Map<String, dynamic> j) => ForumMessage(
    id: _i(j['id']),
    name: _s(j['name']),
    tag: _s(j['tag']),
    text: _s(j['text']),
    createdAt: _i(j['created_at']),
    replyTo: j['reply_to'] is Map
        ? ForumQuote.fromJson((j['reply_to'] as Map).cast<String, dynamic>())
        : null,
  );
}

class ForumQuote {
  const ForumQuote({required this.id, required this.name, required this.text});

  final int id;
  final String name;
  final String text;

  factory ForumQuote.fromJson(Map<String, dynamic> j) =>
      ForumQuote(id: _i(j['id']), name: _s(j['name']), text: _s(j['text']));
}

class ForumMember {
  const ForumMember({
    required this.name,
    required this.tag,
    required this.mine,
    required this.lastSeen,
    this.lat,
    this.lng,
    this.locatedAt = 0,
  });

  final String name;
  final String tag;
  final bool mine;
  final int lastSeen;
  final double? lat;
  final double? lng;
  final int locatedAt;

  bool get hasPoint => lat != null && lng != null;

  factory ForumMember.fromJson(Map<String, dynamic> j) => ForumMember(
    name: _s(j['name']),
    tag: _s(j['tag']),
    mine: j['mine'] == true,
    lastSeen: _i(j['last_seen']),
    lat: (j['lat'] as num?)?.toDouble(),
    lng: (j['lng'] as num?)?.toDouble(),
    locatedAt: _i(j['located_at']),
  );
}

class ForumMembers {
  const ForumMembers(this.items, this.locationsHidden);

  final List<ForumMember> items;
  final bool locationsHidden;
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

class CommunityPosko {
  const CommunityPosko({
    required this.id,
    required this.regionSlug,
    required this.name,
    required this.type,
    required this.point,
    required this.address,
    required this.description,
    required this.needs,
    required this.capacity,
    required this.state,
    required this.updatedAt,
    this.serverForumId = '',
    this.inheritedAt = 0,
  });

  final String id;
  final String regionSlug;
  final String serverForumId;
  final String name;
  final String type;
  final LatLng point;
  final String address;
  final String description;
  final String needs;
  final int capacity;
  final String state;
  final int updatedAt;
  final int inheritedAt;

  bool get published => state == 'published';
  bool get inherited => inheritedAt > 0;

  String get forumId =>
      serverForumId.isNotEmpty ? serverForumId : '$regionSlug:$id';

  factory CommunityPosko.fromJson(Map<String, dynamic> j) => CommunityPosko(
    id: _s(j['id']),
    regionSlug: _s(j['region_slug']),
    name: _s(j['name']),
    type: _s(j['type']),
    point: LatLng(_d(j['lat']), _d(j['lng'])),
    address: _s(j['address']),
    description: _s(j['description']),
    needs: _s(j['needs']),
    capacity: _i(j['capacity']),
    state: _s(j['state']),
    updatedAt: _i(j['updated_at']),
    serverForumId: _s(j['forum_id']),
    inheritedAt: _i(j['inherited_at']),
  );
}

class AccountDeletion {
  const AccountDeletion({this.transferred = 0, this.closed = 0});

  final int transferred;
  final int closed;

  factory AccountDeletion.fromJson(Object? json) {
    final j = json is Map ? json : const {};
    return AccountDeletion(
      transferred: _i(j['poskos_transferred']),
      closed: _i(j['poskos_closed']),
    );
  }
}

class HazardHit {
  const HazardHit({required this.kind, required this.name});

  final String kind;
  final String name;

  factory HazardHit.fromJson(Map<String, dynamic> j) =>
      HazardHit(kind: _s(j['kind']), name: _s(j['name']));
}

class HazardCheck {
  const HazardCheck({
    required this.insideHazard,
    required this.hazards,
    required this.message,
  });

  final bool insideHazard;
  final List<HazardHit> hazards;
  final String message;

  factory HazardCheck.fromJson(Map<String, dynamic> j) => HazardCheck(
    insideHazard: j['inside_hazard'] == true,
    hazards: _list(j['hazards']).map(HazardHit.fromJson).toList(),
    message: _s(j['message']),
  );
}

class RouteDestination {
  const RouteDestination({
    required this.id,
    required this.name,
    required this.type,
    required this.address,
    required this.point,
    required this.capacity,
    required this.needs,
    required this.elevationM,
    required this.forumId,
  });

  final String id;
  final String name;
  final String type;
  final String address;
  final LatLng point;
  final int capacity;
  final String needs;
  final double? elevationM;
  final String forumId;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'type': type,
    'address': address,
    'lat': point.latitude,
    'lng': point.longitude,
    'capacity': capacity,
    'needs': needs,
    'elevation_m': elevationM,
    'forum_id': forumId,
  };

  factory RouteDestination.fromJson(Map<String, dynamic> j) => RouteDestination(
    id: _s(j['id']),
    name: _s(j['name']),
    type: _s(j['type']),
    address: _s(j['address']),
    point: LatLng(_d(j['lat']), _d(j['lng'])),
    capacity: _i(j['capacity']),
    needs: _s(j['needs']),
    elevationM: _dn(j['elevation_m']),
    forumId: _s(j['forum_id']),
  );
}

class RouteStep {
  const RouteStep({
    required this.kind,
    required this.instruction,
    required this.street,
    required this.distanceM,
    required this.index,
  });

  final String kind;
  final String instruction;
  final String street;
  final int distanceM;
  final int index;

  Map<String, dynamic> toJson() => {
    'kind': kind,
    'instruction': instruction,
    'street': street,
    'distance_m': distanceM,
    'index': index,
  };

  factory RouteStep.fromJson(Map<String, dynamic> j) => RouteStep(
    kind: _s(j['kind']),
    instruction: _s(j['instruction']),
    street: _s(j['street']),
    distanceM: _i(j['distance_m']),
    index: _i(j['index']),
  );
}

class RouteOption {
  const RouteOption({
    required this.rank,
    required this.destination,
    required this.distanceM,
    required this.durationS,
    required this.avoidsHazards,
    required this.reasons,
    required this.warnings,
    required this.points,
    this.steps = const [],
  });

  final int rank;
  final RouteDestination destination;
  final int distanceM;
  final int durationS;
  final bool avoidsHazards;
  final List<String> reasons;
  final List<String> warnings;
  final List<LatLng> points;
  final List<RouteStep> steps;

  static List<String> _strings(Object? v) =>
      v is List ? v.whereType<String>().toList() : const [];

  static final _restatesCard = RegExp(
    r'^(\d+ menit .+, [\d.,]+ km\.|Kapasitas \d+ orang\.|Kebutuhan posko: .+)$',
  );

  List<String> get insights =>
      reasons.where((r) => !_restatesCard.hasMatch(r)).toList();

  Map<String, dynamic> toJson() => {
    'rank': rank,
    'destination': destination.toJson(),
    'distance_m': distanceM,
    'duration_s': durationS,
    'avoids_hazards': avoidsHazards,
    'reasons': reasons,
    'warnings': warnings,
    'geometry': {
      'type': 'LineString',
      'coordinates': [
        for (final point in points) [point.longitude, point.latitude],
      ],
    },
    'steps': [for (final step in steps) step.toJson()],
  };

  factory RouteOption.fromJson(Map<String, dynamic> j) {
    final coords =
        ((j['geometry'] as Map?)?['coordinates'] as List?) ?? const [];
    return RouteOption(
      rank: _i(j['rank']),
      destination: RouteDestination.fromJson(
        (j['destination'] as Map?)?.cast<String, dynamic>() ?? const {},
      ),
      distanceM: _i(j['distance_m']),
      durationS: _i(j['duration_s']),
      avoidsHazards: j['avoids_hazards'] == true,
      reasons: _strings(j['reasons']),
      warnings: _strings(j['warnings']),
      points: [
        for (final c in coords)
          if (c is List && c.length >= 2) LatLng(_d(c[1]), _d(c[0])),
      ],
      steps: [
        for (final s in (j['steps'] as List?) ?? const [])
          if (s is Map) RouteStep.fromJson(s.cast<String, dynamic>()),
      ],
    );
  }
}

class RouteAdvice {
  const RouteAdvice({
    required this.mode,
    required this.origin,
    required this.options,
    required this.suggestPosko,
    required this.warnings,
    required this.disclaimer,
    required this.fetchedAt,
  });

  final String mode;
  final LatLng origin;
  final List<RouteOption> options;
  final RouteOption? suggestPosko;
  final List<String> warnings;
  final String disclaimer;
  final DateTime fetchedAt;

  RouteOption? get best => options.isEmpty ? null : options.first;

  factory RouteAdvice.fromJson(Map<String, dynamic> j, {DateTime? fetchedAt}) {
    final o = (j['origin'] as Map?)?.cast<String, dynamic>() ?? const {};
    final suggest = j['suggest_posko'];
    return RouteAdvice(
      mode: _s(j['mode']),
      origin: LatLng(_d(o['lat']), _d(o['lng'])),
      options: _list(j['options'])
          .map(RouteOption.fromJson)
          .where((option) => !_isSampleName(option.destination.name))
          .toList(),
      suggestPosko: suggest is Map
          ? RouteOption.fromJson(suggest.cast<String, dynamic>())
          : null,
      warnings: RouteOption._strings(j['warnings']),
      disclaimer: _s(j['disclaimer']),
      fetchedAt: fetchedAt ?? DateTime.now(),
    );
  }
}
