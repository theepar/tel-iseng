# Penilaian pakar berpasangan

Status: **model ini belum punya satu pun label pakar.** `pairs.csv` adalah templat kosong. Sampai ada baris yang diisi, tidak ada pengawasan pakar sama sekali, dan semua label berasal dari simulator (`tools/ranking/ranking/simulator.py`) yang berisi asumsi.

## Untuk apa

Backend menyarankan posko, barak, atau titik kumpul kepada orang yang mengungsi dari erupsi Merapi. Kami ingin mengganti aturan tulisan tangan dengan model yang dilatih. Karena tidak ada catatan pengungsi nyata, kami minta penilaian ahli: dari dua tujuan, mana yang lebih tepat direkomendasikan.

## Siapa yang mengisi

Kami butuh orang yang paham evakuasi Merapi, dalam urutan manfaat:

1. Petugas BPBD (Sleman, DIY, Jawa Tengah) atau BPPTKG.
2. Relawan kebencanaan yang pernah bertugas di posko pengungsian.
3. Warga lereng Merapi yang pernah mengungsi.

Idealnya 3 penilai atau lebih mengisi salinan yang sama, agar kesepakatan antar penilai bisa diukur. Satu orang saja tetap berguna.

## Berapa lama

80 pasangan. Rata-rata sekitar satu menit per pasangan, jadi sekitar 60 sampai 90 menit. Boleh dicicil: baris yang kosong dilewati.

## Cara mengisi

1. Salin `pairs.csv` ke nama lain, misalnya `pairs_R01.csv`. Jangan ubah berkas asli.
2. Buka di Excel atau LibreOffice (berkas UTF-8). Setiap baris memuat satu skenario dan dua tujuan, A dan B, beserta fakta yang biasa dipertimbangkan petugas: waktu tempuh, jarak, apakah rute menghindari KRB III dan jalan tertutup, bagian jalur di dalam zona, kapasitas tercatat, fasilitas tercatat, ketinggian, jarak ke puncak, zona KRB, dan posisi terhadap zona bahaya.
3. Isi tiga kolom terakhir:

| Kolom | Isi yang boleh |
| --- | --- |
| `choice` | `A`, `B`, atau `EQUAL` (kedua tujuan sama baiknya atau sama buruknya) |
| `confidence` | angka bulat 1 sampai 5 (1 ragu-ragu, 5 sangat yakin) |
| `rater_id` | kode pendek Anda, misalnya `R01`. Huruf, angka, strip, atau garis bawah, paling panjang 24 karakter. Jangan pakai nama atau email |

4. Jangan ubah kolom lain, terutama `pair_id`, `scenario_id`, `a_cand_id`, dan `b_cand_id`. Pemuat menolak baris yang kolom terkuncinya berbeda dari templat.
5. Angka kapasitas ditandai belum terverifikasi dan banyak yang tertulis tidak diketahui. Itu memang keadaan datanya. Nilailah dengan fakta yang ada, seperti petugas di lapangan.
6. Zona bahaya pada skenario adalah radius dari puncak. Bentuk sebenarnya mengikuti lembah sungai, dan Anda boleh mempertimbangkannya, tetapi fakta di baris adalah yang kami pakai.

Pasangan dipilih dari tempat aturan lama backend dan simulator kami paling berbeda pendapat. Tidak ada petunjuk di berkas tentang siapa yang menang menurut simulator, supaya penilaian Anda tidak terpengaruh. Jangan menebak jawaban "yang benar". Kami ingin penilaian Anda.

## Memeriksa berkas

Dari `tools/ranking`:

```
py -3 -m ranking.expert_labels expert/pairs_R01.csv --template expert/pairs.csv
```

Perintah mencetak jumlah baris terisi, baris kosong, dan setiap kesalahan (pilihan di luar A/B/EQUAL, keyakinan di luar 1 sampai 5, kode penilai kosong atau berisi nama atau email, baris ganda untuk penilai yang sama, kolom terkuncinya berubah).

## Bagaimana baris yang terisi dipakai

- Hanya baris valid yang dipakai. Baris kosong diabaikan. Baris yang salah ditolak dan dilaporkan, tidak diperbaiki diam-diam.
- Setiap baris menjadi satu preferensi berpasangan: tujuan yang dipilih lebih baik daripada yang lain. `EQUAL` menjadi pasangan seri. `confidence` dibagi 5 menjadi bobot.
- Dipakai sebagai (a) tambahan target pelatihan pemeringkat berpasangan, dan (b) terutama untuk menguji model: persentase pasangan yang peringkat model dan penilai sepakat, dibandingkan dengan simulator dan aturan lama.
- Jika penilai tidak sepakat, perbedaan itu dicatat sebagai ketidakpastian, tidak dipaksa menjadi satu jawaban.
- 80 pasangan terlalu sedikit untuk melatih model sendirian. Ini cukup untuk memeriksa apakah simulator masuk akal dan mengoreksi asumsi terbesarnya.

## Privasi

Berkas tidak memuat data pribadi. Pakai kode penilai, bukan nama. Jangan tulis catatan bebas di kolom mana pun.
