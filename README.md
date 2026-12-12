# SIAGA

**SIAGA** (Sistem Informasi Ancaman dan Navigasi Garda Aman) adalah proyek **MAGMA API Hack 2026** untuk evakuasi, permintaan bantuan, dan koordinasi posko saat terjadi bencana geologi di Indonesia.

## Fitur

- **Rute evakuasi offline** ke titik kumpul atau posko terdekat. Peta, posko, rute, dan kontak darurat tersimpan di HP.
- **SOS tanpa internet** lewat jaringan antar-HP (Nearby). SMS menjadi cadangan bila ada sinyal seluler.
- **Forum per posko**, otomatis dibuat untuk setiap posko, terbuka untuk semua pengguna tanpa perlu gabung, dan realtime lewat WebSocket. Warga langsung tahu posko mana, di daerah mana, dan butuh apa, lalu bisa langsung mengobrol. Pesannya tidak dienkripsi. Tanpa internet, pesan diteruskan antar-HP dan diunggah saat ada sinyal.
- **Buat posko sendiri**: siapa pun bisa membuat posko atau titik kumpul beserta daftar kebutuhan. Di luar zona bahaya posko langsung terbit. Di dalam zona bahaya, pengguna diberi peringatan dan diminta yakin dulu.
- **Saran rute ke posko terdekat** yang menghindari zona bahaya dan jalan tertutup, memakai ketinggian untuk memilih tempat yang lebih aman. Bila belum ada posko, aplikasi menyarankan titik aman untuk membuat posko baru. Dihitung dengan aturan tetap, tanpa AI.
- **Status bahaya dari PVMBG / MAGMA Indonesia**: gunung api, letusan, gempa dan potensi tsunami, serta gerakan tanah. Peringatan ditandatangani server agar tidak bisa dipalsukan saat diteruskan antar-HP.

Backend untuk fitur ini sudah ada. Aplikasi Android belum dibuat, lihat [Status proyek](#status-proyek).

## Peran dan akses

Aplikasi hanya punya **satu peran: pengguna**. Tidak ada login, admin, atau akun relawan.

| Hal | Aturan |
| --- | --- |
| Identitas | HP membuat kunci sendiri saat pertama dibuka. Pengguna cukup mengisi nama tampilan. |
| Forum posko | Satu forum per posko, dibuat dan ditutup otomatis oleh server. Siapa pun boleh membaca. Perangkat terdaftar boleh menulis, tanpa PIN, tanpa relawan, dan tanpa harus bergabung. Pesan tidak dienkripsi. Tidak ada moderator. |

Tidak ada kelompok keluarga di aplikasi maupun server. Pengelola server (VPS) hanya merawat data wilayah lewat CLI. Itu bukan peran di aplikasi.

## Cara kerja

HP meneruskan SOS lewat Nearby saat internet putus. Saat salah satu HP mendapat internet, perangkat itu mengirim ringkasan SOS ke VPS dan mengambil data posko terbaru. Koordinat persis warga tetap di perangkat dan paket SOS.

```mermaid
flowchart LR
    HP1["HP pengguna · rencana"] <-->|"SOS via Nearby"| HP2["HP pengguna lain · rencana"]
    HP1 -->|"Sinkron saat online"| API["VPS · Go API"]
    HP2 -->|"Sinkron saat online"| API
    API --> DB[("SQLite")]
    API --> MAGMA["PVMBG / MAGMA Indonesia"]
```

## Status proyek

| Bagian | Status |
| --- | --- |
| **Backend** | Siap dijalankan dengan Docker Compose atau Go 1.27. Ada paket wilayah, identitas perangkat, forum posko realtime (WebSocket), pembuatan posko dengan peringatan zona bahaya, saran rute (Valhalla), ringkasan SOS, peringatan bertanda tangan, dan Swagger. |
| **MAGMA** | Proxy dan cache sudah ada. Data MAGMA hanya untuk perangkat tim (NDA). Pemetaan field ke respons live masih perlu diverifikasi. |
| **Android** | Belum dibuat. Rencananya Flutter, dengan peta dan rute offline, SOS via Nearby dan cadangan SMS, pesan status, serta antrean prioritas SOS. Aturan wajibnya ada di [mobile/README.md](mobile/README.md). |

Wilayah `magelang-sleman` memuat kontak resmi. Data simulasi peta hanya tersedia sebagai fixture pengujian.

## Jalankan backend

Cara termudah memakai Docker. Go tidak perlu terpasang.

```sh
cd backend
cp .env.example .env
docker compose run --rm api keygen
```

Salin `SIGNING_KEY` dari keluaran perintah ke `.env`, lalu jalankan server.

```sh
docker compose up -d --build
```

Buka [Swagger](http://localhost:8090/swagger) untuk melihat semua endpoint. Bila Docker terpasang di WSL, jalankan perintah di atas dari shell WSL. Cara tanpa Docker, deploy ke VPS, dan pengaturan MAGMA ada di [README backend](backend/README.md).

Simpan kredensial MAGMA hanya di `backend/.env`. File itu tidak masuk Git.

## Struktur repo

| Direktori | Isi |
| --- | --- |
| [backend/](backend) | API Go, migrasi SQLite, data wilayah, dan konfigurasi Docker. |
| [mobile/](mobile) | Tempat aplikasi Flutter, beserta aturan aplikasi offline yang wajib diikuti. |
| [tools/tiles/](tools/tiles) | Skrip Python (tanpa dependensi) untuk membuat MBTiles peta offline per wilayah dari ekstrak OSM sendiri. |

Sumber data geologi **PVMBG / MAGMA Indonesia**. Data peta © OpenStreetMap contributors.
