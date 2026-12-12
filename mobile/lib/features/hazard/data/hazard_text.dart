const _provinces = {
  'SULUT': 'Sulawesi Utara',
  'SULTENG': 'Sulawesi Tengah',
  'SULTRA': 'Sulawesi Tenggara',
  'SULSEL': 'Sulawesi Selatan',
  'SULBAR': 'Sulawesi Barat',
  'SUMUT': 'Sumatera Utara',
  'SUMBAR': 'Sumatera Barat',
  'SUMSEL': 'Sumatera Selatan',
  'JABAR': 'Jawa Barat',
  'JATENG': 'Jawa Tengah',
  'JATIM': 'Jawa Timur',
  'KALBAR': 'Kalimantan Barat',
  'KALSEL': 'Kalimantan Selatan',
  'KALTENG': 'Kalimantan Tengah',
  'KALTIM': 'Kalimantan Timur',
  'KALTARA': 'Kalimantan Utara',
  'MALUT': 'Maluku Utara',
  'KEPRI': 'Kepulauan Riau',
  'BABEL': 'Bangka Belitung',
  'PAPUABRT': 'Papua Barat',
  'MALUKUBRTDAYA': 'Maluku Barat Daya',
  'DIY': 'DIY',
  'NTB': 'NTB',
  'NTT': 'NTT',
  'DKI': 'DKI',
};

const _shortWords = {
  'KAB': 'Kabupaten',
  'BRT': 'Barat',
  'BARATDAYA': 'Barat Daya',
  'BARATLAUT': 'Barat Laut',
  'TIMURLAUT': 'Timur Laut',
};

final _joined = RegExp(
  r'(?<=[A-Z]{3})(BARATDAYA|BARATLAUT|TIMURLAUT|TENGGARA|BAGIAN|SELATAN|TENGAH|BARAT|TIMUR|UTARA|JAYA)',
);
final _roman = RegExp(r'^[IVX]+$');
final _allCaps = RegExp(r'^[A-Z]{2,}$');
final _camel = RegExp(r'(?<=[a-z])(?=[A-Z])');
final _capsWord = RegExp(r'[A-Za-z]+');

String _titleWord(String word) {
  if (!_allCaps.hasMatch(word)) return word.replaceAll(_camel, ' ');
  final known = _provinces[word] ?? _shortWords[word];
  if (known != null) return known;
  if (_roman.hasMatch(word)) return word;
  final spaced = word.replaceAllMapped(_joined, (m) => ' ${m[1]}');
  if (spaced != word) return spaced.split(' ').map(_titleWord).join(' ');
  return '${word[0]}${word.substring(1).toLowerCase()}';
}

final _magnitudePrefix = RegExp(r'^M\s?\d+(\.\d+)?\s+');
final _hyphenCaps = RegExp(r'^[A-Z-]+$');

String prettyArea(String raw) {
  var text = raw.trim().replaceFirst(_magnitudePrefix, '');
  if (!text.contains(', ') && _hyphenCaps.hasMatch(text)) {
    final parts = <String>[];
    var prefix = '';
    for (final part in text.split('-')) {
      if (part == 'KAB' || part == 'KOTA') {
        prefix = '$part ';
      } else if (part.isNotEmpty) {
        parts.add('$prefix$part');
        prefix = '';
      }
    }
    text = parts.join(', ');
  }
  return text
      .replaceAll('-', ', ')
      .replaceAllMapped(_capsWord, (m) => _titleWord(m[0]!));
}

enum AdviceKind { heading, item, text }

typedef AdviceBlock = ({AdviceKind kind, String marker, String text});

final _inlineItem = RegExp(r'(?<=[.;:])\s+(?=(\d{1,2}\.|-)\s+[A-Z])');
final _brokenCapitalWord = RegExp(
  r'\b([RKBPGTMSDW])\s+(ekomendasi|esimpulan|erdasarkan|otensi|erakan|asyarakat|ingkat|ejadian|ilayah|ampak|umber|ewaspadai|imbauan|aspada|iaga|was|ormal)\b',
  caseSensitive: false,
);
final _multiSpace = RegExp(r'[ \t]{2,}');
final _runInHeading = RegExp(
  r'(Kesimpulan dan Rekomendasi(?:\s+Teknis)?|Kesimpulan|Rekomendasi(?:\s+Teknis)?)[ \t]+(?=(?:Kesimpulan|Rekomendasi|Berdasarkan)\b)',
);
final _numbered = RegExp(r'^(\d{1,2}|[a-z])[.)]\s+(.*)$');
final _bulleted = RegExp(r'^[-•*]\s+(.*)$');
final _sentenceEnd = RegExp(r'[.!?;,]$');

List<AdviceBlock> parseAdvice(String raw) {
  final out = <AdviceBlock>[];
  final cleaned = raw
      .replaceAllMapped(_brokenCapitalWord, (m) => '${m[1]}${m[2]}')
      .replaceAll(_multiSpace, ' ');
  final text = cleaned.replaceAllMapped(_runInHeading, (m) => '${m[1]}\n');
  for (final part in text.split('\n')) {
    for (var line in part.split(_inlineItem)) {
      line = line.trim();
      if (line.isEmpty) continue;
      final number = _numbered.firstMatch(line);
      final bullet = _bulleted.firstMatch(line);
      if (number != null) {
        out.add((kind: AdviceKind.item, marker: number[1]!, text: number[2]!));
      } else if (bullet != null) {
        out.add((kind: AdviceKind.item, marker: '', text: bullet[1]!));
      } else if (line.length <= 40 && !_sentenceEnd.hasMatch(line)) {
        out.add((kind: AdviceKind.heading, marker: '', text: line));
      } else {
        out.add((kind: AdviceKind.text, marker: '', text: line));
      }
    }
  }
  return out;
}
