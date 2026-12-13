# SIAGA untuk MAGMA API Hack 2026

SIAGA membantu warga membaca informasi bahaya geologi, memilih tujuan evakuasi, dan berkoordinasi lewat posko. Jika internet putus, warga masih dapat membuka data yang tersimpan dan menyiapkan draf SMS bantuan.

## Rubrik dan bukti

Bobot berasal dari bagian 7 Peraturan MAGMA API Hackathon 2026. Ketentuan Teknis dan Keamanan memasukkan **7 poin dari total 100** untuk keamanan di dalam aspek teknis. [Peraturan dan Ketentuan MAGMA API Hackathon 2026](https://bit.ly/peraturanmagmaAPI2026)

| Aspek | Bobot | Bukti SIAGA | Batas verifikasi |
| --- | ---: | --- | --- |
| Relevansi dan dampak | 25% | Peta yang tersimpan, daftar titik kumpul, forum posko, kontak dan draf SMS SOS | Titik dari generator atau OpenStreetMap masih berupa usulan. Dampak pada evakuasi nyata belum diukur. |
| Inovasi solusi | 20% | Saran rute memakai zona bahaya, penutupan jalan, dan kebutuhan rombongan. Posko memiliki forum dan daftar kebutuhan. | Perhitungan baru membutuhkan backend. Bluetooth Android terpisah dari forum dan uji dua HP masih terbuka. |
| Integrasi MAGMA | 20% | Proxy MAGMA mengisi peta, riwayat, laporan, dan peringatan. Backend memakai cache, jeda permintaan, dan token yang disimpan. | Periksa cap waktu sebelum demo. `healthz` menunjukkan konfigurasi layanan, bukan kelengkapan setiap feed. |
| Implementasi dan keamanan | 20% | Go, Flutter, tes API, Swagger, tanda tangan perangkat P-256, peringatan Ed25519, dan pemindaian OSV | Jalankan demo dengan build yang sama dengan kode kiriman. PiP dan vektor perlu dibedakan antara hasil uji lokal dan fitur yang aktif di VPS. |
| Keberlanjutan | 15% | Pipeline data, pembaruan paket wilayah, Docker, dan panduan deploy. MBTiles dan SQLite berada di luar image. | Operasional masih perlu verifikasi titik kumpul, pembaruan data, dan keputusan retensi setelah akses kompetisi berakhir. |

Valhalla menghitung jalur dari jaringan jalan. Backend Go mengurutkan tujuan dengan aturan buatan tim. Model linear opsional (`RANKER=on`) memakai data simulasi untuk mengurutkan kandidat. Prioritas zona bahaya dan jenis tujuan tetap mengikuti aturan backend.

## Berkas pengumpulan

| Kebutuhan | Lokasi atau status |
| --- | --- |
| Kode sumber | [Repositori Tel-Iseng](https://github.com/theepar/tel-iseng) |
| Aplikasi yang dapat diuji | [Backend produksi](https://tel-iseng.my.id/healthz), [Swagger](https://tel-iseng.my.id/swagger), dan [langkah build Android](../mobile/README.md#menjalankan-aplikasi). APK final perlu dilampirkan atau dibagikan melalui tautan yang bisa dibuka juri. |
| Dokumentasi dan komponen | [Dokumen pengumpulan](https://docs.google.com/document/d/1F4GuOisJzmYo5F_gHT95kDu25_9ttP8yVlqD71mInuc/edit?usp=sharing), [README backend](../backend/README.md), `backend/go.mod`, `mobile/pubspec.lock`, dan [dependensi eksperimen ranking](../tools/ranking/requirements.txt). |
| Video demo singkat | Tautan video final belum tercantum di dokumen sumber. |
| Pemindaian dependensi | Lampiran `SIAGA-OSV-2026-12-13.json` memuat hasil OSV-Scanner 2.7.1. |

## Alur demo

1. Buka Beranda atau Info MAGMA. Tunjukkan sumber, cap waktu, dan penanda data lama bila ada.
2. Buka peta yang sudah disimpan dalam mode pesawat. Pilih area yang tercakup paket. Pada VPS versi `0af2aed`, katalog dan tile vektor masih mengembalikan HTTP `404`. Pakai raster tersimpan untuk demo produksi, atau backend lokal untuk demo vektor.
3. Aktifkan internet untuk menghitung rute. Tunjukkan cara aplikasi menangani zona bahaya atau penutupan jalan. Jelaskan rute yang tersedia saat offline.
4. Buat posko uji dan kirim pesan ke forum pada backend pengujian. Panel SOS cukup didemokan sampai layar draf. Gunakan kontak simulasi untuk menguji pengiriman.

## Uji dan audit dependensi

Pemindaian pada 13 Desember 2026 menemukan 0 kerentanan yang diketahui pada paket yang dianalisis. Jika dependensi berubah, jalankan kembali dari root repositori.

```sh
osv-scanner scan source -L backend/go.mod -L mobile/pubspec.lock -L tools/ranking/requirements.txt --format json --all-packages --output-file osv-results.json
```

Perintah ini memeriksa manifest dan lockfile yang disebutkan. Cakupannya berbeda dari audit kode, pemindaian image, tes APK, dan penilaian layanan eksternal. Catat tanggal, versi alat, paket yang diperiksa, dan temuan pada lampiran juri.

Data resmi berasal dari **MAGMA Indonesia, PVMBG**. SIAGA bukan kanal peringatan resmi PVMBG. Ikuti petunjuk instansi berwenang saat evakuasi. Data peta © OpenStreetMap contributors.
