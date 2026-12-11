# Tel-Iseng

Proyek **MAGMA API Hack 2026** untuk evakuasi, permintaan bantuan, dan koordinasi posko saat terjadi bencana geologi di Indonesia.

## Fitur

- **Rute evakuasi offline** ke titik kumpul atau posko terdekat. Peta, posko, rute, dan kontak darurat tersimpan di HP.
- **SOS tanpa internet** lewat jaringan antar-HP (Nearby). SMS menjadi cadangan bila ada sinyal seluler.
- **Kelompok keluarga** untuk berbagi status dan lokasi antar-anggota. Setiap kelompok punya **forum obrolan terenkripsi end-to-end**. Server hanya menyimpan pesan teracak dan tidak bisa membacanya.
- **Forum publik** per wilayah, terbuka untuk semua pengguna. Warga bisa membuat forum dan saling bertukar kabar tanpa harus masuk kelompok. Pesannya tidak terenkripsi end-to-end.
- **Posko komunitas**: anggota kelompok bisa mengusulkan titik kumpul atau posko beserta daftar kebutuhan.
- **Status bahaya dari PVMBG / MAGMA Indonesia**: gunung api, letusan, gempa dan potensi tsunami, serta gerakan tanah. Peringatan ditandatangani server agar tidak bisa dipalsukan saat diteruskan antar-HP.

Backend untuk fitur ini sudah ada. Aplikasi Android belum dibuat, lihat [Status proyek](#status-proyek).

## Peran dan akses

Aplikasi hanya punya **satu peran: pengguna**. Tidak ada login, admin, atau akun relawan.

| Hal | Aturan |
| --- | --- |
| Identitas | HP membuat kunci sendiri saat pertama dibuka. Pengguna cukup mengisi nama tampilan. |
| Gabung kelompok keluarga | Perlu **kode kelompok** 6 karakter. Bawaannya kode berputar tiap 10 menit (berlaku 10 sampai 20 menit), dan kelompok boleh memakai **kode tetap** pilihan sendiri. Anggota mana pun bisa menunjukkan kodenya. Saat offline, anggota bisa memberi voucher langsung ke HP baru. |
| Menutup kelompok | Undangan nyala secara bawaan. Anggota mana pun bisa mematikannya. Saat mati, tidak ada yang bisa bergabung. |
| Mengeluarkan anggota | Hanya anggota yang **lebih lama bergabung** daripada target yang boleh memilih. Perlu dua suara, atau satu suara bila hanya ada satu anggota yang lebih lama. Anggota paling lama tidak bisa dikeluarkan lewat suara. |
| Forum publik | Terbuka untuk semua pengguna. Siapa pun boleh membaca. Perangkat terdaftar boleh membuat forum dan menulis, tanpa PIN, tanpa relawan, dan tanpa harus masuk kelompok. Tidak ada moderator. |

Pengelola server (VPS) hanya merawat data wilayah dan menerbitkan usulan posko lewat CLI. Itu bukan peran di aplikasi.

## Cara kerja

HP meneruskan SOS lewat Nearby saat internet putus. Saat salah satu HP mendapat internet, perangkat itu mengirim ringkasan SOS ke VPS dan mengambil data posko terbaru. Koordinat persis warga dan data kelompok rentan tetap di perangkat dan paket SOS.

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
| **Backend** | Siap dijalankan dengan Docker Compose atau Go 1.27. Ada paket wilayah, identitas perangkat, kelompok (kode 6 karakter, berputar atau tetap), forum kelompok terenkripsi, forum publik, posko komunitas, ringkasan SOS, peringatan bertanda tangan, dan Swagger. |
| **MAGMA** | Proxy dan cache sudah ada. Data MAGMA hanya untuk perangkat tim (NDA). Pemetaan field ke respons live masih perlu diverifikasi. |
| **Android** | Belum dibuat. Rencananya Flutter, dengan peta dan rute offline, SOS via Nearby dan cadangan SMS, pesan status, serta antrean prioritas SOS. Aturan wajibnya ada di [mobile/README.md](mobile/README.md). |

Demo memakai **data simulasi** dari wilayah contoh `magelang-sleman`.

## Jalankan backend

Cara termudah memakai Docker. Go tidak perlu terpasang.

```sh
cd backend
cp .env.example .env
docker compose run --rm api keygen
```

Salin `DATA_KEY` dan `SIGNING_KEY` dari keluaran perintah ke `.env`, lalu jalankan server.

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
