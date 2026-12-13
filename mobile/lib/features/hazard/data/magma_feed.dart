import '../../../core/app_data.dart';
import '../../../core/utils/format.dart';

enum MagmaKind {
  note,
  levels,
  stats,
  highlight,
  vona,
  report,
  press,
  cctv,
  seismogram,
}

class MagmaItem {
  const MagmaItem({
    required this.title,
    this.subtitle = '',
    this.body = '',
    this.imageUrl = '',
    this.link = '',
    this.route = '',
    this.kind = MagmaKind.note,
    this.headline = '',
    this.badge = '',
    this.time = '',
    this.level = 0,
    this.count = 0,
    this.names = const [],
    this.sections = const [],
    this.fields = const [],
  });

  final List<(String, String)> fields;

  final MagmaKind kind;
  final String headline;
  final String badge;
  final String time;
  final int level;
  final int count;
  final List<String> names;
  final List<(String, String)> sections;

  String get name => headline.isEmpty ? title : headline;

  final String title;
  final String subtitle;
  final String body;
  final String imageUrl;
  final String link;
  final String route;
}

enum MagmaSection {
  summary(['volcano-summary', 'statistics', 'highlights', 'esdm']),
  vona(['vona']),
  reports(['reports']),
  press(['press-releases']),
  cctv(['cctv']),
  seismograms(['seismograms']);

  const MagmaSection(this.feeds);

  final List<String> feeds;
}

class MagmaFeed {
  const MagmaFeed(this.items, {this.fetchedAt, this.stale = false});

  final List<MagmaItem> items;
  final DateTime? fetchedAt;
  final bool stale;
}

Map<String, dynamic> _map(Object? v) =>
    v is Map ? v.cast<String, dynamic>() : const {};

List<Map<String, dynamic>> _rows(Object? v) {
  final list = v is Map ? v['data'] : v;
  return list is List ? list.map(_map).toList() : const [];
}

String _text(Object? v) => switch (v) {
  null => '',
  List l => l.map(_text).where((t) => t.isNotEmpty).join('\n'),
  _ => '$v'.trim(),
};

const _fieldLabels = {
  'gempa_bumi.date': 'Tanggal',
  'issued': 'Waktu terbit (lokal)',
  'issued_utc': 'Waktu terbit (UTC)',
  'noticenumber': 'Nomor laporan',
  'volcano': 'Gunung api',
  'code_id': 'Kode gunung',
  'cu_code': 'Kode warna sekarang',
  'prev_code': 'Kode warna sebelumnya',
  'location': 'Lokasi',
  'vas': 'Ringkasan aktivitas (VAS)',
  'vch_summit': 'Tinggi abu dari puncak (VCH)',
  'vch_asl': 'Tinggi abu dari permukaan laut (VCH)',
  'vch_other': 'Keterangan abu lainnya',
  'description': 'Deskripsi',
  'remarks': 'Catatan',
  'gunung_api.code': 'Kode gunung',
  'gunung_api.nama': 'Gunung api',
  'gunung_api.deskripsi': 'Letak',
  'gunung_api.status': 'Tingkat aktivitas',
  'gunung_api.elevation': 'Ketinggian',
  'gunung_api.koordinat.latitude': 'Lintang',
  'gunung_api.koordinat.longitude': 'Bujur',
  'volcano_information.code': 'Kode gunung',
  'volcano_information.name': 'Nama gunung',
  'volcano_information.elevation': 'Ketinggian',
  'volcano_information.latitude': 'Lintang',
  'volcano_information.longitude': 'Bujur',
  'laporan_terakhir.tanggal': 'Tanggal laporan',
  'laporan_terakhir.noticenumber': 'Nomor laporan',
  'laporan_terakhir.dibuat_oleh': 'Dibuat oleh',
  'laporan_terakhir.visual.deskripsi': 'Visual',
  'laporan_terakhir.visual.lainnya': 'Visual lainnya',
  'laporan_terakhir.visual.foto': 'Foto',
  'laporan_terakhir.klimatologi.deskripsi': 'Klimatologi',
  'laporan_terakhir.gempa.deskripsi': 'Kegempaan',
  'laporan_terakhir.rekomendasi': 'Rekomendasi',
  'letter_number': 'Nomor surat',
  'title': 'Judul',
  'date': 'Tanggal',
  'volcano.code': 'Kode gunung',
  'volcano.name': 'Gunung api',
  'volcano_code': 'Kode gunung',
  'volcano_name': 'Gunung api',
  'station': 'Stasiun',
  'sensor': 'Sensor',
  'channel': 'Kanal',
  'network': 'Jaringan',
  'captured_at': 'Waktu gambar',
  'categories': 'Kategori',
  'tags': 'Tag',
};

String magmaFieldLabel(String path) {
  final parts = path.split('.');
  final index = parts.where((p) => int.tryParse(p) != null).join('.');
  final key = parts.where((p) => int.tryParse(p) == null).join('.');
  final label = _fieldLabels[key] ?? key;
  return index.isEmpty ? label : '$label $index';
}

List<(String, String)> magmaFields(Object? raw, [String path = '']) {
  String at(Object key) => path.isEmpty ? '$key' : '$path.$key';
  if (raw is Map) {
    return [for (final e in raw.entries) ...magmaFields(e.value, at(e.key))];
  }
  if (raw is List && raw.any((v) => v is Map || v is List)) {
    return [for (final (i, v) in raw.indexed) ...magmaFields(v, at(i + 1))];
  }
  final text = _text(raw);
  return text.isEmpty ? const [] : [(path, text)];
}

String _when(Object? v) {
  final raw = _text(v);
  final at = parseMagmaTime(raw);
  if (at == null) return raw;
  return isDateOnly(raw) ? formatDay(at) : formatDayClock(at);
}

String _join(List<String> parts, [String separator = ' · ']) =>
    parts.where((p) => p.isNotEmpty).join(separator);

List<MagmaItem> parseMagmaFeed(String name, Object? data) {
  switch (name) {
    case 'vona':
      return [
        for (final v in _rows(data))
          MagmaItem(
            kind: MagmaKind.vona,
            fields: magmaFields(v),
            headline: _text(v['volcano']),
            badge: _text(v['cu_code']),
            title: _join([_text(v['volcano']), _text(v['cu_code'])]),
            subtitle: _when(v['issued_utc'] ?? v['issued']),
            body: _join([_text(v['description']), _text(v['remarks'])], '\n'),
            link: _text(_map(v['share'])['url']),
          ),
      ];
    case 'reports':
      return [
        for (final r in _rows(data))
          () {
            final volcano = _map(r['gunung_api']);
            final report = _map(r['laporan_terakhir']);
            final level = int.tryParse(_text(volcano['status'])) ?? 0;
            return MagmaItem(
              kind: MagmaKind.report,
              level: level,
              fields: magmaFields(r),
              imageUrl: _text(_map(report['visual'])['foto']),
              sections: [
                for (final (label, value) in [
                  ('Visual', _map(report['visual'])['deskripsi']),
                  ('Visual lainnya', _map(report['visual'])['lainnya']),
                  ('Klimatologi', _map(report['klimatologi'])['deskripsi']),
                  ('Kegempaan', _map(report['gempa'])['deskripsi']),
                  ('Rekomendasi', report['rekomendasi']),
                ])
                  if (_text(value).isNotEmpty) (label, _text(value)),
              ],
              title: _text(volcano['nama']),
              subtitle: _join([
                if (level > 0) 'Level ${romanLevel(level)}',
                _when(report['tanggal']),
              ]),
              body: _join([
                _text(_map(report['visual'])['deskripsi']),
                _text(_map(report['gempa'])['deskripsi']),
                _text(report['rekomendasi']),
              ], '\n\n'),
              link: _text(_map(r['share'])['url']),
            );
          }(),
      ];
    case 'press-releases':
      return [
        for (final p in _rows(data))
          MagmaItem(
            kind: MagmaKind.press,
            fields: magmaFields(p),
            badge: _text(_map(p['volcano'])['name']),
            time: _when(p['date']),
            title: _text(p['title']),
            subtitle: _join([
              _when(p['date']),
              _text(_map(p['volcano'])['name']),
            ]),
            imageUrl: _text(p['thumbnail']),
            link: _text(p['detail_url']),
            route: _text(p['route']),
          ),
      ];
    case 'cctv':
      return [
        for (final c in _rows(data))
          MagmaItem(
            kind: MagmaKind.cctv,
            fields: magmaFields(c),
            title: _text(c['volcano_name']),
            subtitle: _join([_when(c['captured_at']), _text(c['station'])]),
            imageUrl: ((c['urls'] as List?)?.firstOrNull ?? '').toString(),
          ),
      ];
    case 'seismograms':
      return [
        for (final s in _rows(data))
          MagmaItem(
            kind: MagmaKind.seismogram,
            fields: magmaFields(s),
            title: _text(s['volcano_name']),
            subtitle: _join([_text(s['station']), _text(s['channel'])]),
            imageUrl: _text(_map(s['preview'])['url']),
          ),
      ];
    case 'highlights':
      const titles = {
        'lapsus': 'Laporan khusus',
        'gerakan-tanah': 'Gerakan tanah',
        'analisis-geologi': 'Analisis geologi',
      };
      return [
        for (final entry in titles.entries)
          if (_map(_map(data)[entry.key]).isNotEmpty)
            MagmaItem(
              kind: MagmaKind.highlight,
              fields: magmaFields(_map(data)[entry.key]),
              badge: entry.key,
              title: entry.value,
              subtitle: _when(_map(_map(data)[entry.key])['date']),
              body: _text(_map(_map(data)[entry.key])['context']),
              link: _text(_map(_map(data)[entry.key])['url']),
            ),
      ];
    case 'esdm':
      final quake = _map(_map(data)['gempa_bumi']);
      final volcanoes = _map(_map(data)['gunung_api']);
      return [
        if (quake.isNotEmpty)
          MagmaItem(
            kind: MagmaKind.highlight,
            badge: 'gempa-bumi',
            title: 'Gempa bumi',
            subtitle: _when(quake['date']),
            body: _text(quake['lokasi']),
            link: _text(quake['url']),
            fields: magmaFields(quake, 'gempa_bumi'),
          ),
        if (volcanoes.isNotEmpty)
          MagmaItem(
            title: 'Daftar gunung api (ESDM)',
            fields: magmaFields(volcanoes),
          ),
      ];
    case 'statistics':
      final s = _map(data);
      if (s.isEmpty) return const [];
      return [
        MagmaItem(
          kind: MagmaKind.stats,
          sections: [
            ('Aktivitas (VAR)', _text(s['var'])),
            ('Letusan (VEN)', _text(s['ven'])),
            ('VONA', _text(s['vona'])),
          ],
          title: 'Statistik MAGMA',
          body:
              'Aktivitas: ${_text(s['var'])}\nLetusan: ${_text(s['ven'])}\nVONA: ${_text(s['vona'])}',
        ),
      ];
    case 'volcano-summary':
      final levels = _map(data)['latest'];
      return [
        for (final l in _rows(levels))
          MagmaItem(
            kind: MagmaKind.levels,
            headline: _text(l['status']),
            level: int.tryParse(_text(l['level'])) ?? 0,
            count: int.tryParse(_text(l['jumlah'])) ?? 0,
            names: [
              for (final n in (l['daftar_gunungapi'] as List?) ?? const [])
                '$n',
            ],
            title: _join([_text(l['status']), '${_text(l['jumlah'])} gunung']),
            body: ((l['daftar_gunungapi'] as List?) ?? const []).join(', '),
          ),
      ];
  }
  return const [];
}

String _key(String name) => 'magma.feed.$name';

MagmaFeed _build(
  MagmaSection section,
  Map<String, dynamic>? Function(String) read,
) {
  final items = <MagmaItem>[];
  DateTime? oldest;
  var stale = false;
  for (final name in section.feeds) {
    final doc = read(name);
    if (doc == null) continue;
    items.addAll(parseMagmaFeed(name, doc['data']));
    final at = DateTime.tryParse(_text(doc['fetched_at']));
    if (at != null && (oldest == null || at.isBefore(oldest))) oldest = at;
    stale = stale || doc['stale'] == true;
  }
  return MagmaFeed(items, fetchedAt: oldest, stale: stale);
}

MagmaFeed _withStatusFallback(
  AppData data,
  MagmaSection section,
  MagmaFeed feed,
) {
  final status = data.sync.magma;
  if (section != MagmaSection.summary ||
      feed.items.any((item) => item.kind == MagmaKind.levels) ||
      status == null ||
      status.volcanoes.isEmpty) {
    return feed;
  }
  final byLevel = <int, List<String>>{};
  for (final volcano in status.volcanoes) {
    if (volcano.level >= 1 && volcano.level <= 4 && volcano.name.isNotEmpty) {
      (byLevel[volcano.level] ??= []).add(volcano.name);
    }
  }
  if (byLevel.isEmpty) return feed;
  return MagmaFeed(
    [
      for (final level in [4, 3, 2, 1])
        if (byLevel[level] case final names?)
          MagmaItem(
            title: 'Level ${romanLevel(level)}',
            headline: volcanoStatusLabel(level, ''),
            kind: MagmaKind.levels,
            level: level,
            count: names.length,
            names: names,
          ),
      ...feed.items,
    ],
    fetchedAt: status.fetchedAt ?? feed.fetchedAt,
    stale: true,
  );
}

MagmaFeed savedMagmaFeed(MagmaSection section) {
  final data = AppData.instance;
  return _withStatusFallback(
    data,
    section,
    _build(section, (name) => data.store.getMap(_key(name))),
  );
}

Future<MagmaFeed> fetchMagmaFeed(MagmaSection section) async {
  final data = AppData.instance;
  Object? failure;
  final fresh = <String, Map<String, dynamic>>{};
  await Future.wait([
    for (final name in section.feeds)
      () async {
        try {
          final body = (await data.api.get('/api/magma/feed/$name')).json;
          if (body is Map<String, dynamic>) {
            fresh[name] = body;
            await data.store.setJson(_key(name), body);
          }
        } catch (e) {
          failure = e;
        }
      }(),
  ]);
  final built = _build(
    section,
    (name) => fresh[name] ?? data.store.getMap(_key(name)),
  );
  final feed = _withStatusFallback(data, section, built);
  final error = failure;
  if (error != null && feed.items.isEmpty) throw error;
  return error == null
      ? feed
      : MagmaFeed(feed.items, fetchedAt: feed.fetchedAt, stale: true);
}

Future<Map<String, dynamic>> fetchPressDetail(String route) async {
  final data = AppData.instance;
  final key = 'magma.press.$route';
  try {
    final body = (await data.api.get(
      '/api/magma/press/${Uri.encodeComponent(route)}',
    )).json;
    if (body is Map<String, dynamic>) await data.store.setJson(key, body);
  } catch (e) {
    if (data.store.getMap(key) == null) rethrow;
  }
  return _map(data.store.getMap(key)?['data']);
}
