# Tel-Iseng

Proyek **MAGMA API Hack 2026** untuk evakuasi, permintaan bantuan, dan koordinasi posko saat terjadi bencana geologi di Indonesia.

## Cara kerja

Rancangan Android memakai Nearby untuk meneruskan SOS saat internet putus. Saat salah satu HP mendapat internet, perangkat itu bisa mengirim ringkasan SOS ke VPS dan mengambil daftar posko terbaru. Koordinat persis warga dan data kelompok rentan tetap di perangkat dan paket SOS.

```mermaid
flowchart LR
    Warga["Android warga · rencana"] <-->|"SOS via Nearby"| Relawan["Android relawan · rencana"]
    Warga -->|"Sinkron saat online"| API["VPS · Go API"]
    Relawan -->|"Sinkron saat online"| API
    API --> DB[("SQLite")]
    API --> MAGMA["PVMBG / MAGMA Indonesia"]
```

## Status proyek

| Bagian | Status |
| --- | --- |
| **Backend** | Bisa dijalankan lokal dengan Go 1.27 dan SQLite. Ada paket wilayah, autentikasi perangkat, kelompok, posko komunitas, ringkasan SOS, dan Swagger. |
| **Posko** | Anggota kelompok mengajukan titik dan daftar kebutuhan. Operator menerbitkan titik ke paket wilayah. Kelompok bisa mengarsipkannya saat posko tutup. |
| **MAGMA** | Proxy dan cache sudah ada. Akses data dibatasi ke perangkat yang disetujui. Integrasi dengan respons live masih perlu diverifikasi. |
| **Android** | Flutter masih tahap rencana di repo ini. Cakupannya peta dan rute offline, SOS via Nearby dengan cadangan SMS, pesan status, serta prioritas dan penanganan SOS oleh relawan. |

Demo memakai data simulasi dari wilayah contoh `magelang-sleman`. Backend menghitung satu SOS per UUID meski beberapa HP mengirim ringkasannya.

## Jalankan backend

Dari root repo, buat `.env` jika belum ada. Gunakan Go 1.27.

```powershell
cd backend
if (-not (Test-Path -LiteralPath .env)) {
    Copy-Item -LiteralPath .env.example -Destination .env
}
go run ./cmd/server keygen
```

Salin `DATA_KEY` dan `SIGNING_KEY` dari keluaran perintah ke `.env`, lalu jalankan server.

```powershell
go run ./cmd/server serve
```

Buka [Swagger](http://localhost:8090/swagger) untuk kode HTTP dan skema respons. Simpan kredensial MAGMA di `.env` backend dan jauhkan file itu dari Git. Pengaturan MAGMA dan penandatanganan request dijelaskan di [README backend](backend/README.md).

## Rilis VPS

Buat paket Linux dari direktori `backend/` dengan `./scripts/build-release.ps1 -Architecture amd64`. Untuk VPS ARM, pilih `arm64`.

Kirim arsip dan checksum dari `backend/dist/`. Arsip berisi binary dan data wilayah. Simpan `.env` dan database di VPS. [Panduan deploy VPS dan Docker](backend/README.md#deployment-vps)

## Struktur repo

| Direktori | Isi |
| --- | --- |
| [backend/](backend) | API Go, migrasi SQLite, dan data wilayah. |
| [mobile/](mobile) | Lokasi klien Flutter. |
| [docs/](docs) | [Catatan desain dan risiko aplikasi offline](docs/PITFALLS.md). |

Sumber data geologi **PVMBG / MAGMA Indonesia**. Data peta © OpenStreetMap contributors.
