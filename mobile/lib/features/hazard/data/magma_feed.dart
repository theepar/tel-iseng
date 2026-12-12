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
  });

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
  summary(['volcano-summary', 'statistics', 'highlights']),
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
              sections: [
                for (final (label, value) in [
                  ('Visual', _map(report['visual'])['deskripsi']),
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
              badge: entry.key,
              title: entry.value,
              subtitle: _when(_map(_map(data)[entry.key])['date']),
              body: _text(_map(_map(data)[entry.key])['context']),
              link: _text(_map(_map(data)[entry.key])['url']),
            ),
      ];
    case 'statistics':
      final s = _map(data);
      if (s.isEmpty) return const [];
      return [
        MagmaItem(
          kind: MagmaKind.stats,
          sections: [
            ('Aktivitas', _text(s['var'])),
            ('Letusan', _text(s['ven'])),
            ('VONA', _text(s['vona'])),
          ],
          title: 'Laporan hari ini',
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

MagmaFeed savedMagmaFeed(MagmaSection section) =>
    _build(section, (name) => AppData.instance.store.getMap(_key(name)));

Future<MagmaFeed> fetchMagmaFeed(MagmaSection section) async {
  final data = AppData.instance;
  Object? failure;
  for (final name in section.feeds) {
    try {
      final body = (await data.api.get('/api/magma/feed/$name')).json;
      if (body is Map<String, dynamic>) {
        await data.store.setJson(_key(name), body);
      }
    } catch (e) {
      failure = e;
    }
  }
  final feed = savedMagmaFeed(section);
  if (failure != null && feed.items.isEmpty) throw failure;
  return failure == null
      ? feed
      : MagmaFeed(feed.items, fetchedAt: feed.fetchedAt, stale: true);
}

Future<String> fetchPressText(String route) async {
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
  return _text(_map(data.store.getMap(key)?['data'])['content']);
}
