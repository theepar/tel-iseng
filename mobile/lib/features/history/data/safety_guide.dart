import '../../hazard/models/hazard_summary.dart';

const noRecommendation =
    'MAGMA tidak menyertakan rekomendasi untuk kejadian ini.';

const landslideGuide =
    'Panduan umum tanah longsor, diringkas dari BNPB (bukan khusus kejadian ini):\n'
    'Sebelum\n'
    '- Waspadai hujan lebat dan ikuti informasi cuaca.\n'
    '- Siapkan makanan, minuman, senter, baterai, uang tunai, dan obat pribadi.\n'
    '- Segera mengungsi bila petugas memerintahkan.\n'
    'Saat terjadi\n'
    '- Di dalam rumah dan terdengar gemuruh: keluar ke tempat lapang.\n'
    '- Di luar: cari tempat lapang dan awasi lereng yang longsor.\n'
    'Sesudah\n'
    '- Jangan langsung pulang, longsor susulan bisa terjadi.\n'
    '- Bila membantu evakuasi, pakai sepatu pelindung dan pastikan pijakan kokoh.\n'
    'Sumber: bnpb.go.id/berita/tanah-longsor-1';

String recommendationSection(HazardKind kind, String recommendation) {
  final trimmed = recommendation.trim();
  if (trimmed.isNotEmpty) {
    if (RegExp(
      r'^(?:K\s*esimpulan|R\s*ekomendasi)\b',
      caseSensitive: false,
    ).hasMatch(trimmed)) {
      return trimmed;
    }
    return 'Rekomendasi:\n$trimmed';
  }
  return kind == HazardKind.landslide
      ? '$noRecommendation\n\n$landslideGuide'
      : noRecommendation;
}

final _amplitude = RegExp(
  r'amplitudo maksimum\s*(\d+(?:[.,]\d+)?)',
  caseSensitive: false,
);

String withoutRepeatedAmplitude(String detail) {
  final seen = <String>{};
  return detail
      .split('\n')
      .where((line) {
        final values = _amplitude.allMatches(line).map((m) => m[1]!).toList();
        if (values.isEmpty) return true;
        final repeated = values.every(seen.contains);
        seen.addAll(values);
        return !repeated;
      })
      .join('\n');
}
