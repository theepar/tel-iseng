import 'package:latlong2/latlong.dart';

import '../models/models.dart';

String formatCoords(LatLng p) {
  final lat = p.latitude.abs().toStringAsFixed(4);
  final lng = p.longitude.abs().toStringAsFixed(4);
  return '$lat° ${p.latitude < 0 ? 'LS' : 'LU'}, $lng° ${p.longitude >= 0 ? 'BT' : 'BB'}';
}

String formatKm(double km) =>
    km < 1 ? '${(km * 1000).round()} m' : '${km.toStringAsFixed(1)} km';

DateTime _wib(DateTime t) => t.toUtc().add(const Duration(hours: 7));

String _two(int v) => v.toString().padLeft(2, '0');

String formatClock(DateTime t) {
  final w = _wib(t);
  return '${_two(w.hour)}:${_two(w.minute)} WIB';
}

const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'Mei',
  'Jun',
  'Jul',
  'Agu',
  'Sep',
  'Okt',
  'Nov',
  'Des',
];

final _dateOnly = RegExp(r'^\d{4}-\d{2}-\d{2}([ T]00:00:00(\.0+)?Z?)?$');

bool isDateOnly(String raw) => _dateOnly.hasMatch(raw.trim());

String formatDay(DateTime t, [DateTime? now]) {
  final w = _wib(t);
  final n = _wib(now ?? DateTime.now());
  final sameDay = w.year == n.year && w.month == n.month && w.day == n.day;
  return sameDay ? 'Hari ini' : '${w.day} ${_months[w.month - 1]} ${w.year}';
}

String formatDaysAgo(DateTime t, DateTime now) {
  final a = _wib(t);
  final b = _wib(now);
  final days = DateTime.utc(
    b.year,
    b.month,
    b.day,
  ).difference(DateTime.utc(a.year, a.month, a.day)).inDays;
  if (days <= 0) return 'Hari ini';
  return days == 1 ? 'Kemarin' : '$days hari lalu';
}

String formatDayClock(DateTime t, [DateTime? now]) {
  final w = _wib(t);
  final n = _wib(now ?? DateTime.now());
  final sameDay = w.year == n.year && w.month == n.month && w.day == n.day;
  final day = sameDay
      ? 'Hari ini'
      : '${w.day} ${_months[w.month - 1]} ${w.year}';
  return '$day ${_two(w.hour)}:${_two(w.minute)} WIB';
}

String formatRelativeShort(DateTime t, DateTime now) {
  final d = now.difference(t);
  if (d.inMinutes < 1) return 'Baru saja';
  if (d.inMinutes < 60) return '${d.inMinutes} mnt lalu';
  if (d.inHours < 24) return formatClock(t);
  return '${d.inDays} hari lalu';
}

String formatRelativeDayClock(DateTime t, DateTime now) {
  final d = now.difference(t);
  final clock = formatClock(t);
  if (d.inHours < 24 && _wib(t).day == _wib(now).day) {
    return 'Hari ini · $clock';
  }
  if (d.inDays < 1) return 'Kemarin · $clock';
  return '${d.inDays} hari lalu · $clock';
}

String formatAgo(DateTime t, [DateTime? now]) {
  final d = (now ?? DateTime.now()).difference(t);
  if (d.inMinutes < 1) return 'Baru saja';
  if (d.inMinutes < 60) return '${d.inMinutes} menit lalu';
  if (d.inHours < 24) return '${d.inHours} jam lalu';
  return '${d.inDays} hari lalu';
}

DateTime? parseMagmaTime(String raw) {
  var s = raw.trim();
  if (s.isEmpty) return null;
  final hasWib = s.toUpperCase().endsWith('WIB');
  if (hasWib) s = s.substring(0, s.length - 3).trim();
  s = s.replaceFirst(' ', 'T');
  final parsed = DateTime.tryParse(s);
  if (parsed == null) return null;
  if (parsed.isUtc || RegExp(r'(Z|[+-]\d\d:?\d\d)$').hasMatch(s)) return parsed;
  return DateTime.utc(
    parsed.year,
    parsed.month,
    parsed.day,
    parsed.hour,
    parsed.minute,
    parsed.second,
  ).subtract(const Duration(hours: 7));
}

String romanLevel(int level) => switch (level) {
  1 => 'I',
  2 => 'II',
  3 => 'III',
  4 => 'IV',
  _ => '$level',
};

String volcanoStatusLabel(int level, String status) {
  final name = status.isNotEmpty
      ? status
      : switch (level) {
          1 => 'Normal',
          2 => 'Waspada',
          3 => 'Siaga',
          4 => 'Awas',
          _ => '-',
        };
  return 'Level ${romanLevel(level)} ($name)';
}

String alertTitle(Alert a) => switch (a.kind) {
  'volcano_level' =>
    '${a.name.isEmpty ? a.code : a.name}: Level ${romanLevel(a.from)} → ${romanLevel(a.to)}',
  'eruption' => 'Erupsi ${a.name.isEmpty ? a.code : a.name}',
  'earthquake' =>
    'Gempa${a.magnitude == null ? '' : ' M ${a.magnitude!.toStringAsFixed(1)}'}',
  _ => 'Peringatan bencana',
};

String alertBody(Alert a) {
  final parts = <String>[
    if (a.kind == 'volcano_level') 'Status ${volcanoStatusLabel(a.to, '')}',
    if (a.radiusKm != null && a.radiusKm! > 0)
      'Radius bahaya ${a.radiusKm!.toStringAsFixed(1)} km',
    if (a.kind == 'earthquake')
      a.tsunami ? 'Berpotensi tsunami' : 'Tidak berpotensi tsunami',
    'Sumber: ${a.source.isEmpty ? 'MAGMA' : a.source}',
  ];
  return parts.join(' · ');
}

final _htmlBlockBreak = RegExp(
  r'<\s*(?:br\s*/?|/\s*(?:p|div|li|h[1-6]))\s*>',
  caseSensitive: false,
);
final _htmlTag = RegExp(r'<[^>]+>');
final _trailingSpacesBeforeNewline = RegExp(r'[ \t]*\n[ \t]*');
final _multiBlankLines = RegExp(r'\n{2,}');

String cleanHtmlText(String raw) {
  if (!raw.contains('<') && !raw.contains('&') && !raw.contains('\n')) {
    return raw.trim();
  }
  var text = raw.replaceAll(_htmlBlockBreak, '\n');
  text = text.replaceAll(_htmlTag, '');
  text = text
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&apos;', "'");
  text = text.replaceAll(_trailingSpacesBeforeNewline, '\n');
  text = text.replaceAll(_multiBlankLines, '\n');
  return text.trim();
}
