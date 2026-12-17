# SIAGA

SIAGA (Sistem Informasi Ancaman dan Navigasi Garda Aman) membantu warga melihat bahaya geologi, mencari tujuan evakuasi, dan berkoordinasi lewat posko. Proyek ini dibuat untuk MAGMA API Hack 2026.

[Status server](https://tel-iseng.my.id/healthz) · [Swagger](https://tel-iseng.my.id/swagger) · [Dokumentasi pengumpulan](docs/HACKATHON.md)

**Video demo:** [Unduh siaga-demo.mp4 (rilis demo-v1)](https://github.com/theepar/tel-iseng_SIAGA/releases/download/demo-v1/siaga-demo.mp4)

## Skenario penggunaan

- **Periksa bahaya.** Beranda, riwayat, dan Info MAGMA menampilkan informasi resmi PVMBG lengkap dengan radius bahaya serta waktu pembaruan.
- **Cari tujuan evakuasi.** Valhalla menghitung rute evakuasi lengkap dengan pelacakan perjalanan (*Live Track* adaptif pada semua perangkat Android termasuk Samsung yang mendeteksi otomatis jalan kaki, sepeda, motor, maupun mobil serta menampilkan belokan berikutnya) dan mode peta mini (*Picture-in-Picture*). Peta wilayah yang sudah tersimpan tetap mendukung penjelajahan dan navigasi saat offline. Titik kumpul usulan perlu verifikasi lapangan.
- **Koordinasi di posko & chat sekitar.** Warga dapat membuat posko, mencatat kebutuhan, dan membaca forum publik secara real-time lewat WebSocket serta antrean lokal saat terputus. Fitur **Chat Sekitar Offline** mendukung komunikasi langsung antar perangkat melalui **Bluetooth Low Energy (BLE)**, **Wi-Fi Direct tanpa internet**, maupun Bluetooth klasik terpasang, terpisah dari forum posko.
- **Hubungi bantuan.** Panel SOS menampilkan kontak darurat dan menyiapkan draf SMS berisi koordinat GPS serta kondisi rombongan untuk segera dikirim tanpa paket data.

```mermaid
flowchart LR
    App["Flutter Android"] -->|"HTTPS dan WebSocket"| API["Backend Go"]
    App --> Local[("Paket wilayah dan peta lokal")]
    API --> DB[("SQLite")]
    API --> MAGMA["PVMBG / MAGMA Indonesia"]
    API --> Routes["Valhalla"]
```

## Status peta & Rilis v1.0.0

VPS (`https://tel-iseng.my.id`) menyajikan API, routing Valhalla, serta katalog peta vektor (`/tiles/vector.json`) untuk paket dasar **Indonesia** dan 7 wilayah pulau (**Jawa dan Bali**, **Sumatra**, **Kalimantan**, **Sulawesi**, **Nusa Tenggara**, **Maluku**, **Papua**). Aplikasi Android mendeteksi pulau lokasi saat ini secara otomatis dan menyediakan checklist unduhan pulau lainnya beserta progres langsung serta waktu pembaruan (`Diperbarui`).

APK rilis resmi **v1.0.0** (`1.0.0+1`) tersedia di [GitHub Releases](https://github.com/theepar/tel-iseng/releases/tag/v1.0.0). Panduan [pembuatan dan publikasi peta](tools/tiles/README.md#indonesia-vector-packs) mencakup arsip streaming dan paket wilayah.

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
