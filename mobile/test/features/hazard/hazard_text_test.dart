import 'package:flutter_test/flutter_test.dart';
import 'package:tel_iseng/features/hazard/data/hazard_text.dart';

void main() {
  test('area names from MAGMA titles become readable', () {
    expect(prettyArea('M5.4 MELONGUANE-SULUT'), 'Melonguane, Sulawesi Utara');
    expect(
      prettyArea('M5.7 KAB-SUKABUMI-JABAR'),
      'Kabupaten Sukabumi, Jawa Barat',
    );
    expect(prettyArea('M6.1 KODI-SUMBABARATDAYA-NTT'), contains('Barat Daya'));
    expect(
      prettyArea('98 km BaratDaya MELONGUANE-SULUT'),
      '98 km Barat Daya Melonguane, Sulawesi Utara',
    );
    expect(prettyArea('KABUPATEN GARUT'), 'Kabupaten Garut');
    expect(prettyArea('Karangasem, Bali'), 'Karangasem, Bali');
  });

  test('advice is split into headings, numbered items and paragraphs', () {
    final blocks = parseAdvice(
      'Rekomendasi\n1. Jauhi sungai. 2. Pakai masker.\n- Tetap tenang\n'
      'Data pemantauan menunjukkan suplai magma masih berlangsung.',
    );

    expect(blocks.map((b) => b.kind), [
      AdviceKind.heading,
      AdviceKind.item,
      AdviceKind.item,
      AdviceKind.item,
      AdviceKind.text,
    ]);
    expect(blocks[2].marker, '2');
    expect(blocks[2].text, 'Pakai masker.');
    expect(
      parseAdvice(
        'Kesimpulan dan Rekomendasi Kesimpulan Berdasarkan hasil penelaahan lahan.',
      ).map((b) => b.kind),
      [AdviceKind.heading, AdviceKind.heading, AdviceKind.text],
    );
    final fixed = parseAdvice(
      'Kesimpulan dan R ekomendasi Teknis Kesimpulan Berdasarkan hasil analisis lapangan.',
    );
    expect(fixed.map((b) => b.kind), [
      AdviceKind.heading,
      AdviceKind.heading,
      AdviceKind.text,
    ]);
    expect(fixed.first.text, 'Kesimpulan dan Rekomendasi Teknis');
  });
}
