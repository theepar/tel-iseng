# SIAGA

SIAGA (Sistem Informasi Ancaman dan Navigasi Garda Aman) membantu warga melihat bahaya geologi, mencari tujuan evakuasi, dan berkoordinasi lewat posko. Proyek ini dibuat untuk MAGMA API Hack 2026.

[Status server](https://tel-iseng.my.id/healthz) · [Swagger](https://tel-iseng.my.id/swagger) · [Dokumentasi pengumpulan](docs/HACKATHON.md)

## Skenario penggunaan

- **Periksa bahaya.** Beranda, riwayat, dan Info MAGMA menampilkan informasi PVMBG dengan waktu pembaruan.
- **Cari tujuan evakuasi.** Valhalla menghitung rute saat terhubung ke server, lengkap dengan pelacakan perjalanan (*Live Track* di notifikasi semua perangkat Android termasuk Samsung) dan mode peta mini (*Picture-in-Picture*). Peta yang sudah tersimpan dapat dibuka saat offline. Titik kumpul usulan perlu verifikasi lapangan.
- **Koordinasi di posko.** Warga dapat membuat posko, mencatat kebutuhan, dan membaca forum publik. Perangkat menandatangani perubahan dan pengiriman pesan. Forum memakai WebSocket dan antrean lokal saat koneksi terputus.
- **Hubungi bantuan.** Panel SOS menampilkan kontak dan menyiapkan draf SMS. Obrolan Bluetooth langsung tersedia pada build Android dengan tampilan seragam tema SIAGA dan memerlukan dua HP yang dipasangkan. Obrolan ini terpisah dari forum posko.

```mermaid
flowchart LR
    App["Flutter Android"] -->|"HTTPS dan WebSocket"| API["Backend Go"]
    App --> Local[("Paket wilayah dan peta lokal")]
    API --> DB[("SQLite")]
    API --> MAGMA["PVMBG / MAGMA Indonesia"]
    API --> Routes["Valhalla"]
```

## Status peta

VPS menyajikan API dan routing. Peta vektor tersedia di cabang pengembangan dan sudah diuji secara lokal. Endpoint katalog dan tile vektor belum tersedia di VPS. Panduan [pembuatan dan publikasi peta](tools/tiles/README.md#indonesia-vector-packs) mencakup arsip streaming dan paket wilayah.

## Mulai

Jalankan API dari direktori `backend/` melalui Go 1.27 atau Docker Compose. [Konfigurasi dan langkah menjalankan backend](backend/README.md#menjalankan-lokal)

Untuk Android, gunakan Flutter 3.50.1 dan Android SDK. Dari root repo:

```sh
cd mobile
flutter pub get
flutter run
```

Aplikasi memakai `https://tel-iseng.my.id` secara bawaan. Untuk menunjuk ke backend lokal, lihat [panduan klien](mobile/README.md#menjalankan-aplikasi).

## Isi repositori

| Komponen | Isi |
| --- | --- |
| [Backend](backend/README.md) | API, migrasi, kalkulasi rute, proxy MAGMA, deployment |
| [Mobile](mobile/README.md) | Flutter Android, modul Kotlin, penyimpanan dan peta offline |
| [Tiles](tools/tiles/README.md) | Pembuatan raster dan paket vektor MBTiles |
| [Dataset](tools/dataset/README.md) | Kolektor riset dan aturan penggunaan sumber |
| [Assembly](tools/assembly/README.md) | Penyaringan usulan titik kumpul |
| [Ranking](tools/ranking/README.md) | Eksperimen model dengan label simulasi |

[CI](.github/workflows/ci.yml) memeriksa Go, Flutter, dan perkakas Python. Penerbitan ke VPS dilakukan terpisah. Kredensial MAGMA berada di server.

Sumber informasi geologi **MAGMA Indonesia, PVMBG**. SIAGA bukan kanal peringatan resmi PVMBG. Data peta © OpenStreetMap contributors.
