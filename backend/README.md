# Backend SIAGA

Backend Go untuk aplikasi mitigasi bencana **SIAGA** (Sistem Informasi Ancaman dan Navigasi Garda Aman). API menyediakan paket wilayah, forum realtime per posko, pembuatan posko oleh warga, saran rute ke posko, ringkasan SOS, dan data PVMBG / MAGMA Indonesia. Nama repo, domain, dan layanan tetap `tel-iseng`.

Server produksi: `https://tel-iseng.my.id` di belakang Cloudflare. Cek [status](https://tel-iseng.my.id/healthz) atau buka [Swagger](https://tel-iseng.my.id/swagger).

Mau langsung menjalankan? Lihat [Menjalankan lokal](#menjalankan-lokal). Cukup Docker, tanpa Go.

Aplikasi hanya punya satu peran, yaitu **pengguna** (perangkat anonim). Tidak ada login, admin, atau peran relawan. Menulis data dibatasi oleh tanda tangan perangkat. Status bahaya dan peringatan terbuka untuk semua perangkat. Hanya laporan VAR rinci yang dibatasi ke daftar perangkat tim. Pengelola server merawat data lewat CLI di VPS, bukan lewat API.

## Arsitektur

```mermaid
flowchart LR
    App["Aplikasi Android"] -->|"HTTPS saat online"| Routes
    Peer["HP lain dengan SIAGA"] <-->|"Nearby saat offline"| App
    
    subgraph VPS["VPS SIAGA"]
        Routes["Routes dan middleware"] --> Controllers["Controllers dan respons JSON"]
        Controllers --> Features["Modul wilayah, forum posko, saran rute, dan perangkat"]
        Controllers --> Community["Modul posko dan ringkasan SOS"]
        Controllers --> Magma["Proxy MAGMA dan peringatan"]
        Features --> SQLite[("SQLite")]
        Features --> RegionFiles["Data wilayah dan MBTiles"]
        Community --> SQLite
        Magma --> SQLite
    end

    Magma -->|"Permintaan dari backend"| PVMBG["API PVMBG / MAGMA Indonesia"]
```

API dan penyimpanan sudah ada di backend. Klien Flutter masih perlu mengerjakan Nearby, pembacaan sinyal/BTS, dan sinkronisasi.

### Spesifikasi

| Komponen | Implementasi |
| --- | --- |
| Runtime | Go 1.27.0, `net/http`, satu binary statis |
| Database | SQLite via `modernc.org/sqlite`. Default `var/app.db`. Migrasi SQL tertanam dalam binary dan dijalankan saat database dibuka. |
| HTTP | Default port `8090`. Produksi melayani HTTPS di `https://tel-iseng.my.id` lewat Cloudflare. |
| Autentikasi perangkat | Identitas anonim dari kunci P-256. Permintaan privat memakai tanda tangan dan proteksi replay. |
| Peringatan | Payload JSON bertanda tangan Ed25519. |
| Batas API | Body maksimal 64 KiB (lebih dari itu `400 bad_body`). Batas umum 6000 permintaan/menit/IP sebagai penahan banjir. Pendaftaran perangkat 1000 per jam per IP. Bacaan penting (tile, paket, sync, peringatan, status MAGMA, cek zona bahaya, daftar wilayah, healthz) dikecualikan dari batas umum. |
| Paket rilis | Linux `amd64` atau `arm64`. Arsip memuat binary dan data wilayah. |
| Dokumentasi | Swagger UI di `/swagger`. Spesifikasi OpenAPI 3.0.3 di `/swagger/openapi.json`. |

### Struktur kode

| Lokasi | Tanggung jawab |
| --- | --- |
| [cmd/server/](cmd/server) | Menjalankan server dan perintah CLI pengelola server. |
| [internal/routes/](internal/routes) | Pendaftaran route, middleware, dan tes integrasi HTTP. |
| [internal/controllers/](internal/controllers) | Validasi permintaan HTTP, pemanggilan modul, dan respons JSON. |
| [internal/region/](internal/region), [internal/community/](internal/community), [internal/hazard/](internal/hazard) | Model dan aturan bisnis paket wilayah, posko buatan warga, geometri zona bahaya, serta SOS. |
| [internal/routing/](internal/routing) | Saran rute ke posko lewat Valhalla: kandidat, penilaian, dan titik aman. |
| [internal/wsock/](internal/wsock) | WebSocket minimal tanpa dependensi, untuk forum realtime. |
| [internal/forum/](internal/forum) | Forum posko: satu forum per posko yang dibuat dan ditutup otomatis, pesan teks biasa, cursor, dan pembersihan otomatis. |
| [internal/auth/](internal/auth), [internal/alerts/](internal/alerts), [internal/magma/](internal/magma) | Identitas perangkat, peringatan bertanda tangan, serta integrasi MAGMA. |
| [internal/store/migrations/](internal/store/migrations) | Skema dan migrasi SQLite. |

## Fitur

### Paket wilayah

`GET /api/pack/{slug}` mengirim metadata wilayah, posko, rute evakuasi, dan kontak darurat. Saat sinkronisasi, sertakan versi yang tersimpan lewat `?since=<data_version>`. Jika versinya sama, server menjawab HTTP `200` dengan `{"changed":false,"data_version":"..."}`.

`GET /tiles/{slug}.mbtiles` mendukung header `Range` untuk melanjutkan unduhan. Buat file MBTiles dengan [tools/tiles](../tools/tiles/README.md), lalu taruh di `data/tiles/<slug>.mbtiles`. Tile tidak ikut dihitung di `data_version`, jadi klien mendeteksi file baru lewat perubahan `tiles_size_bytes`.

### Sinkronisasi ringan

`GET /api/regions/{slug}/sync` mengecek semua bagian dalam satu permintaan. Pakai endpoint ini setiap kali HP mendapat sinyal lagi. Klien mengirim versi yang tersimpan:

```
GET https://tel-iseng.my.id/api/regions/magelang-sleman/sync?pack=<data_version>&tiles=<tiles.version>&magma=<magma.version>&alerts=<cursor>&closures=<cursor>&forums=<cursor>
```

- Server hanya mengirim bagian yang berubah. Bila tidak ada yang berubah, server menjawab `204` tanpa body.
- `pack` berisi paket lengkap. `tiles` hanya berisi versi, URL, dan ukuran. Unduh file MBTiles secara terpisah lewat Wi-Fi atau atas izin pengguna.
- `magma` (status bahaya) dan `alerts` terbuka untuk semua perangkat. Versi `magma` dihitung dari isi status saja, jadi poll baru dengan isi sama tidak dikirim ulang.
- `alerts` memakai cursor. Bila `more` bernilai `true`, sync lagi dengan cursor baru.
- `closures` bersifat publik dan memakai cursor. Lihat [Zona bahaya dan penutupan jalan](#zona-bahaya-dan-penutupan-jalan).
- `forums` (forum posko) juga publik dan memakai cursor yang sama dengan `GET /api/regions/{slug}/forums`: `items` (forum posko yang baru atau berubah), `removed` (forum yang ditutup), `reset`, dan `more`. Cursor adalah nomor perubahan berupa angka. Cursor kosong, lebih lama dari 3 hari, atau tidak dikenal server menghasilkan daftar lengkap dengan `reset: true`. Pesan baru tidak mengubah cursor, jadi sync tetap `204` dan murah. Pakai `GET /api/forums/{id}/messages` untuk isi pesan. Lihat [Forum posko](#forum-posko).
- Sync tidak memerlukan tanda tangan. HP yang belum terdaftar atau jamnya salah tetap mendapat semua bagian.

Respons teks di atas 512 byte dikompresi gzip bila klien mengirim `Accept-Encoding: gzip`. Respons kecil dan `/tiles/` dikirim apa adanya.

HP hanya memanggil backend ini, tidak pernah MAGMA atau sumber lain secara langsung. Backend mengambil data sekali untuk semua perangkat, dan sync hanya membaca salinan di server.

### Zona bahaya dan penutupan jalan

**Zona bahaya tetap** dibaca dari `data/regions/<slug>/hazard_zones.geojson` (opsional) dan dikirim di paket sebagai `hazard_zones`. Isinya `FeatureCollection` berisi `Polygon` dengan properti `id`, `name`, `kind` (`krb3`, `krb2`, `krb1`, `lahar`, `landslide`, `tsunami`, `other`), `hazard_type`, dan `notes`. Semua titik harus di dalam bbox wilayah dan totalnya paling banyak 2000 titik. Sederhanakan bentuk besar, misalnya dengan `mapshaper -simplify`, agar paket tetap kecil. Radius bahaya yang berubah mengikuti status gunung api datang dari bagian `magma`. Paket Magelang-Sleman menunggu data resmi untuk geometri KRB dan jalur statis. Titik kumpul di paket adalah usulan dari data OpenStreetMap (ODbL), di luar 10 km dari puncak Merapi (15 km di sisi selatan dan barat), dan belum diverifikasi petugas. Fixture simulasi berada di `internal/testdata/regions`. Saat zona belum tersedia, pemeriksaan bahaya mengembalikan `hazard_data_unavailable`.

Nomor telepon di paket Magelang-Sleman mengikuti layanan resmi. [BPBD Magelang](https://bpbd.magelangkab.go.id/), [BPBD Sleman](https://bpbd.slemankab.go.id/), [Basarnas](https://banten.basarnas.go.id/), [Polri](https://polri.go.id/kontak/call-center-110), [PSC 119](https://kemkes.go.id/id/layanan/psc-119).

**Penutupan jalan** dilaporkan warga lewat `POST /api/regions/{slug}/closures` dengan `{"lat","lng","kind"}`. Jenisnya `blocked`, `flood`, `landslide`, `lahar`, atau `debris`.

- Laporan dalam radius 50 m dari laporan aktif dengan jenis sama dihitung sebagai konfirmasi, bukan laporan baru.
- Daftar penutupan berlaku untuk seluruh Indonesia. Slug di URL tetap harus wilayah yang dikenal.
- Laporan langsung tampil di peta dan berlaku 24 jam sejak laporan pertama. Konfirmasi tidak memperpanjangnya.
- `level` dihitung dari setuju dikurangi tidak setuju: 1 baru (`pending`), 2 dikonfirmasi dan 3 untuk selisih 5 atau lebih (`active`). Saran rute hanya menghindari `active` di dalam wilayah.
- Posko juga diterima di seluruh Indonesia. Peta zona bahaya hanya ada untuk wilayah paket. Di luar paket, cek zona menjawab `hazard_data_unavailable`, dan saran rute menolak dengan `out_of_region`.
- Setiap penutupan memuat `confirmations` (setuju) dan `clears` (tidak setuju). Hanya jumlahnya yang dikirim, tanpa identitas pemberi suara.
- `POST /api/regions/{slug}/closures/{closure}/votes` dengan `{"blocked":true}` menambah konfirmasi. Dengan `{"blocked":false}`, penutupan dihapus setelah 2 perangkat menyatakan jalan sudah dibuka dan jumlahnya tidak kalah dari konfirmasi.
- Server membersihkan laporan kedaluwarsa saat ada permintaan, tanpa job latar belakang.
- Batas laporan dan suara: 20 per jam per perangkat dan 1000 per jam per IP.
- `GET /api/regions/{slug}/closures?since=<cursor>` dan bagian `closures` di sync mengirim `items` (pending dan aktif, baru atau berubah) dan `removed` (ID yang dihapus). Dengan `reset: true`, ganti seluruh daftar lokal. Ini terjadi pada cursor kosong atau cursor yang lebih lama dari 3 hari.

Batasan: perangkat didaftarkan sendiri, jadi satu orang bisa membuat beberapa perangkat untuk memalsukan konfirmasi. Batas per IP mengurangi risiko ini, tetapi tidak menghapusnya. Tampilkan penutupan sebagai laporan warga, bukan informasi resmi.

### Posko buatan warga

Tidak ada kelompok keluarga dan tidak ada persetujuan operator. Perangkat terdaftar membuat posko atau titik kumpul langsung, dan posko itu terbit saat itu juga di paket wilayah dengan `source: "community"`. Forum publiknya muncul otomatis.

| Endpoint | Akses | Fungsi |
| --- | --- | --- |
| `GET /api/regions/{slug}/hazard-check?lat=&lng=` | Publik | Apakah titik berada di dalam zona bahaya. Balasan `{"inside_hazard","hazards","message"}`. |
| `POST /api/regions/{slug}/poskos` | Tanda tangan | Buat posko. Body `ShelterProposal`, opsional `confirm_hazard`. |
| `GET /api/poskos/mine` | Tanda tangan | Posko buatan perangkat ini, termasuk yang ditutup. |
| `PUT /api/poskos/{id}` | Tanda tangan, pembuat | Ubah `description`, `needs`, `capacity`. |
| `POST /api/poskos/{id}/archive` | Tanda tangan, pembuat | Tutup posko. Forumnya ikut ditutup. |
| `DELETE /api/devices/me` | Tanda tangan | Hapus akun. Posko aktif pindah tangan atau ditutup. |

**Hapus akun.** Posko aktif diserahkan ke peserta forum paling awal: perangkat lain yang lebih dulu mengirim pesan atau membagikan lokasi di forum posko itu dan masih punya sisa jatah posko. Penerima langsung menjadi pemilik (`inherited_at` terisi) dan boleh menutupnya. Bila tidak ada peserta, atau itu titik kumpul tanpa forum, posko ditutup. Pesan forum tetap ada dengan nama `Akun dihapus` tanpa tag perangkat. Lokasi forum dan suara laporan jalan perangkat itu dihapus. Laporan jalan yang tidak punya konfirmasi lagi ikut berakhir.

**Peringatan zona bahaya.** Zona yang dicek: KRB III, KRB II, lahar, longsor, dan tsunami. Bila titik berada di dalam salah satunya, `POST` dijawab `409` dengan `{"error":"inside_hazard_zone","message","hazards":[{"kind","name"}]}` dan **tidak membuat apa pun**. Aplikasi menampilkan `message` dan bertanya apakah pengguna yakin. Bila ya, kirim ulang dengan `"confirm_hazard": true`. Di luar zona bahaya, posko langsung dibuat tanpa pertanyaan. Pemeriksaan ini hanya geometri zona resmi dan tidak mengubah atau memprediksi status gunung api.

Wajib: `request_id` (UUID buatan klien, aman diulang dan tidak membuat duplikat), `name`, `type` (`posko` atau `assembly_point`), `lat`, `lng` di dalam Indonesia. Opsional: `address`, `description`, `needs`, `capacity`. Satu perangkat paling banyak punya 10 posko aktif (`409 posko_limit`). Batas buat: 5 per jam per perangkat dan 300 per jam per IP.

Respons pembuatan, ubah, tutup, dan `mine` memuat `forum_id` untuk posko bertipe `posko`. Forum langsung bisa dibaca, ditulis, dan dibuka lewat WebSocket begitu posko dibuat, tanpa menunggu sinkron. Penutupan juga langsung menutup forum.

Pembuat dikenali dari perangkat penanda tangan, tanpa akun. Hanya perangkat itu yang bisa mengubah dan menutup posko. Posko dari migrasi lama dimiliki perangkat pembuat kelompoknya dulu.

### Forum posko

Setiap posko otomatis punya satu forum terbuka. Tidak ada forum keluarga atau forum lain, dan pesannya **tidak dienkripsi**: tersimpan sebagai teks biasa dan bisa dibaca siapa saja. Forum membawa nama posko, alamat, titik di peta, dan kebutuhan posko (`needs`), jadi warga langsung tahu posko mana, di daerah mana, dan perlu apa, lalu bisa langsung mengobrol. Siapa pun boleh membaca tanpa tanda tangan. Perangkat terdaftar boleh menulis. Tidak ada peran relawan atau admin.

**Forum dibuat dan ditutup oleh server.** Posko adalah titik di paket wilayah dengan `type` `posko` dan `active: true`, baik data resmi maupun usulan warga yang sudah terbit (lihat [Posko buatan warga](#posko-buatan-warga)). Server membaca daftar posko paling sering tiap 5 detik. Posko baru mendapat forum baru. Nama, alamat, titik, deskripsi, atau kebutuhan yang berubah diperbarui di forum dan dikirim sebagai perubahan. Posko yang diarsipkan atau hilang menutup forumnya, dan posko yang kembali membuka forum yang sama. Titik kumpul, barak, dan puskesmas tidak punya forum.

| Endpoint | Akses | Fungsi |
| --- | --- | --- |
| `GET /api/regions/{slug}/forums?since=<cursor>` | Publik | Daftar forum posko. |
| `GET /api/forums/{id}/messages?after=<id>&limit=<n>` | Publik | Baca pesan dari yang terlama. |
| `GET /api/forums/{id}/ws?after=<id>` | Publik | WebSocket: pesan masuk dikirim langsung ke semua pembaca. |
| `PUT /api/forums/name` | Tanda tangan | Ganti nama di semua pesan milik perangkat ini: `display_name`. Balasan `204`. |
| `POST /api/forums/{id}/messages` | Tanda tangan | Kirim pesan: `client_id`, `text`, opsional `display_name` dan `reply_to` (ID pesan yang dibalas). Balasan `201`. |
| `GET /api/forums/{id}/members` | Tanda tangan | Daftar orang yang menulis atau berbagi lokasi di forum. |
| `PUT /api/forums/{id}/presence` | Tanda tangan | Bagikan lokasi (`share: true`, `lat`, `lng`) atau hentikan (`share: false`). Balasan `204`. |

**Objek forum:** `id` (`<slug wilayah>:<posko_id>`), `region`, `posko_id`, `name`, `address`, `description`, `needs`, `lat`, `lng`, `status` (`open` atau `closed`), `created_at`, `updated_at` (berubah saat posko berubah atau forum ditutup, tidak karena pesan), dan `message_count`.

**Realtime lewat WebSocket.** Buka `wss://<host>/api/forums/{id}/ws?after=<id pesan terakhir>`. Tanpa tanda tangan, karena forum bisa dibaca siapa saja. Server mengirim teks JSON: pesan lama setelah `after` (paling banyak 300), lalu `{"type":"ready","more":false}`, lalu `{"type":"message","message":{...}}` untuk tiap pesan baru. Saat seorang pengirim ganti nama, server mengirim `{"type":"renamed","name":"...","ids":[...]}` berisi ID pesan yang namanya berubah. Nama mengikuti perangkat: ganti nama atau mengirim dengan `display_name` baru juga mengubah pesan lama. `more: true` berarti masih ada pesan lama, ambil lewat `GET /messages?after=`. Saat posko ditutup server mengirim `{"type":"closed"}` lalu menutup koneksi. Server mengirim ping tiap 25 detik. Bila koneksi putus atau server menutup dengan kode 1013 (klien terlalu lambat), sambung lagi dengan `after` terbaru. Menulis tetap lewat `POST /messages`. Batas: 2000 koneksi per IP, 2000 sambungan baru per menit per IP, 3000 koneksi di seluruh server (`503 realtime_busy`). Permintaan biasa ke URL ini dijawab `426 upgrade_required`.

**Tanpa sinyal.** Server tidak membawa Bluetooth atau WiFi. Aplikasi menyimpan pesan di HP, meneruskannya ke HP terdekat lewat Nearby, lalu mengunggahnya dengan `client_id` yang sama saat ada internet. Karena `client_id` idempoten, pesan yang diunggah dua kali hanya tercatat sekali.

**Aturan pesan:**

- Pesan 1-500 karakter dan wajib memuat minimal satu karakter yang terlihat (emoji saja boleh). Semua karakter kontrol ditolak, termasuk baris baru dan tab, begitu juga pemisah baris U+2028 dan U+2029, jadi pesan hanya satu baris. Spasi berlebih dipadatkan. `display_name` opsional, paling banyak 24 karakter, bawaannya `Warga-XXXX` dari 4 karakter pertama ID perangkat.
- Karakter format tak terlihat (penimpa arah bidi, spasi lebar nol), pemisah baris, dan karakter pengisi tak terlihat (U+2800 braille kosong, U+3164, U+115F, U+1160, U+FFA0) ditolak. ZWJ untuk emoji boleh.
- `client_id` berisi 8-64 karakter `A-Za-z0-9_-`. Dengan nilai yang sama dari perangkat yang sama, server mengembalikan pesan pertama dengan `201` tanpa menambah apa pun, walau isinya berbeda atau forum sudah tertutup. Pakai ini untuk mengulang kiriman saat sinyal putus.
- Setiap pesan menampilkan `name` dan `tag`, yaitu 4 karakter pertama ID perangkat pengirim dalam huruf besar.
- Teks yang sama (tanpa peduli huruf besar atau kecil) dari perangkat yang sama dalam 10 detik dijawab `429 duplicate_text` dengan `Retry-After: 10`.
- Forum yang ditutup menolak pesan baru dengan `409 forum_closed`. Forum yang tidak dikenal dijawab `404 forum_not_found`.

**Balas pesan.** Pesan yang membalas membawa `reply_to`: `{"id","name","tag","text"}` dengan teks dipotong sampai 120 karakter. `reply_to` yang menunjuk forum lain atau pesan yang sudah terhapus diabaikan.

**Berbagi lokasi.** Sukarela, mati sampai pengguna menyalakannya. Server menyimpan satu titik terakhir per perangkat per forum dan menghapusnya 6 jam setelah diperbarui. Lokasi hanya dikirim ke perangkat yang sudah menulis atau berbagi di forum itu. Ini bukan perlindungan kuat: forum terbuka, jadi siapa pun bisa ikut lalu melihatnya.

**Daftar dan cursor.** Pola yang sama dengan penutupan jalan: `{"cursor","reset","items","removed","more"}` atau `204` bila tidak ada perubahan (juga `204` bila wilayah belum punya posko). `since` yang tidak valid dijawab `400 bad_cursor` dan wilayah yang tidak dikenal `404 region_not_found`. Cursor kosong, lebih lama dari 3 hari, atau lebih besar dari cursor tertinggi server menghasilkan daftar lengkap (paling banyak 500 forum) dengan `reset: true`. Halaman perubahan berisi 200 baris, dan `more: true` berarti panggil lagi dengan cursor baru. Forum yang ditutup dilaporkan di `removed` selama 3 hari. Pesan baru tidak mengubah cursor, jadi `message_count` hanya akurat saat item dikirim.

**Membaca pesan.** `after` bawaannya 0 (nilai tidak valid `400 bad_cursor`), `limit` bawaannya 50 dan nilai di atas 100 dipotong ke 100 (0, negatif, atau bukan angka `400 bad_limit`). Balasannya `{"items":[{"id","name","tag","text","created_at"}],"more"}`. Forum tertutup tetap bisa dibaca sebagai arsip sampai 30 hari setelah ditutup, lalu `404 forum_not_found`. Pesan yang lebih lama dari 30 hari disembunyikan.

**Batas.**

| Batas | Nilai |
| --- | --- |
| Kirim pesan | 20 per menit per perangkat, 2000 per menit per IP |
| Pesan per forum, pesan di seluruh server | 1000 dan 100000. Pesan terlama dihapus lebih dulu. |
| Daftarkan perangkat | 1000 per jam per IP (`429 rate_limited`) |
| Baca pesan dan daftar | Hanya batas umum 6000 per menit per IP |
| Halaman pesan | 50 bawaan, 100 maksimal |
| Halaman perubahan, daftar lengkap | 200 baris, 500 forum |

Setiap percobaan menghitung ke batas kirim, termasuk yang tidak valid dan pengulangan dengan `client_id` yang sama. Batas dicek sebelum body dibaca. Jawaban `429 rate_limited` membawa `Retry-After`.

**Pembersihan.** Tanpa job latar belakang: sapuan berjalan di dalam permintaan tulis dan baca daftar atau sync, paling sering sekali per 15 detik. Forum tertutup dihapus 30 hari setelah ditutup, beserta pesannya. Pesan dihapus 30 hari setelah dibuat. Pembacaan juga memfilter batas waktu ini, jadi hasilnya benar walau sapuan belum jalan.

**Batasan yang perlu diketahui.**

- **Tidak ada moderasi.** Tidak ada peran admin atau relawan. Isi yang menyesatkan atau kasar tidak bisa dihapus.
- **Tidak ada enkripsi.** Pesan terlihat oleh siapa pun beserta 4 karakter ID perangkat pengirimnya, dan server dapat membacanya. Jangan menulis data sensitif di forum.
- Perangkat didaftarkan sendiri. Seseorang dengan banyak perangkat bisa mengirim spam lewat batas per perangkat, dan batas per IP (termasuk 1000 pendaftaran per jam per IP) hanya mengurangi risikonya. Tidak ada jalur laporan penyalahgunaan.
- Batas laju dan penyaring teks kembar disimpan di memori. Batas reset saat server restart dan hanya berlaku untuk satu instance. Batas per IP bergantung pada `TRUST_PROXY` atau `TRUSTED_PROXIES` yang benar di belakang Cloudflare atau reverse proxy. Bila salah, server hanya melihat IP proxy dan batas per IP berlaku untuk semua pengguna sekaligus.
- Batas utama dihitung per perangkat (setiap perangkat terdaftar paling banyak 120 permintaan bertanda tangan per menit, ditambah batas per fitur). Batas per IP sengaja longgar karena operator seluler memakai CGNAT: satu IP publik bisa dipakai ratusan ponsel sekaligus saat bencana. Tidak ada batas per sidik jari, karena sidik jari jaringan dan header membuat satu kawasan berbagi satu kuota.
- Obrolan keluarga tidak ada. Satu-satunya obrolan adalah forum publik per posko. Status anggota keluarga (aman, menuju posko, lapor) tidak punya endpoint dan tetap di perangkat.

### Saran rute

`GET /api/regions/{slug}/route-advice?lat=&lng=&mode=&limit=&people=&needs=&heading=` (publik, 600 per menit per IP) menghitung rute dari posisi pengguna ke tujuan yang aman. `mode` adalah `auto` (bawaan), `motorcycle`, atau `pedestrian`. `limit` 1-5, bawaannya 3. `people`, `needs`, dan `heading` opsional (lihat di bawah). Fitur ini aktif bila `VALHALLA_URL` diisi, bila tidak dijawab `503 routing_unavailable`.

Cara kerja, tanpa AI:

1. **Kandidat.** Paling banyak 5 posko aktif terdekat, ditambah 4 titik pengungsian atau titik kumpul terdekat. Titik yang berada di dalam zona bahaya dibuang.
2. **Matriks satu-ke-banyak.** Satu panggilan Valhalla (A* dua arah) menghitung waktu tempuh ke semua kandidat sambil menghindari zona bahaya (KRB III, lahar, longsor, tsunami) dan jalan yang dilaporkan tertutup. Bila kurang dari `limit` kandidat terjangkau, server mengulang tanpa pengecualian. Rute itu diberi `avoids_hazards: false`, penalti 120 menit, dan peringatan.
3. **Skor.** `menit tempuh + penalti bahaya + 3 bila titik kumpul - bonus ketinggian + penalti kapasitas + penalti fasilitas + penalti arah`. Skor lebih kecil lebih baik. Bonus ketinggian dibatasi, dari data SRTM lewat Valhalla `/height`. **Urutan akhir:** rute yang menghindari zona bahaya lebih dulu, lalu posko, lalu titik pengungsian dan titik kumpul, masing-masing menurut skor. Posko jadi yang pertama walau titik lain lebih dekat, dan batas `limit` dipotong setelah diurutkan. Kapasitas dan fasilitas yang kurang tidak memindahkan posko ke bawah titik lain; keduanya hanya mengubah urutan di antara posko dan muncul sebagai peringatan. Tiga penalti terakhir nol bila parameternya tidak dikirim, sehingga hasilnya sama seperti tanpa parameter itu.
4. **Rute lengkap** hanya diambil untuk `limit` teratas, dengan geometri `LineString` `[lng, lat]`, alasan, dan peringatan dalam bahasa Indonesia dari templat tetap.

**Parameter opsional.** Semuanya hanya mengubah skor, alasan, dan peringatan. Nilai yang tidak valid dijawab `400` dengan kode di tabel.

| Parameter | Nilai | Efek pada skor (menit) | Teks |
| --- | --- | --- | --- |
| `people` | bilangan bulat 1-500, jumlah orang dalam rombongan | Bila kapasitas tujuan diketahui (lebih dari 0) dan kurang dari `people`: `+ 30 * (1 - kapasitas / people)`. Kapasitas sama dengan `people` tidak dihukum. Kapasitas 0 (belum diketahui) tidak dihukum. | Kurang: peringatan "Kapasitas N orang mungkin tidak cukup untuk P orang." Muat: alasan "Muat untuk P orang." Tidak diketahui: peringatan "Kapasitas belum diketahui." |
| `needs` | daftar dipisah koma dari `accessible`, `water`, `toilet`, `kitchen`, `power`, `medical`. Besar kecil huruf dan spasi di sekitar item diabaikan, duplikat dibuang, paling banyak 6 item berbeda | Tiap fasilitas yang tidak ada di daftar fasilitas tujuan: `+ 25` untuk `accessible` dan `medical`, `+ 6` untuk yang lain. Pencocokan tidak membedakan besar kecil huruf. **Daftar fasilitas kosong dianggap belum diketahui, bukan kurang**: tidak ada penalti, seperti kapasitas 0. Ini berlaku untuk posko usulan warga, yang tidak punya daftar fasilitas. | Cocok: alasan "Fasilitas sesuai kebutuhan: a, b." Tidak ada: peringatan "Tidak tersedia: x, y." Daftar kosong: peringatan "Fasilitas belum diketahui." |
| `heading` | derajat dari utara, 0-360 (360 dianggap 0), arah jalan atau arah kompas. Hilangkan bila diam | `selisih` adalah sudut 0-180 derajat antara arah ke tujuan (bearing dari posisi) dan `heading`. `+ 8 * clamp((selisih - 60) / 120, 0, 1)`. Selisih sampai 60 derajat tidak dihukum. Tujuan kurang dari 30 m dari posisi tidak dihukum dan tidak diberi peringatan, karena arahnya tidak berarti. | Selisih lebih dari 120 derajat: peringatan "Tujuan ada di belakang arah jalanmu." |

Satu peringatan tingkat saran (`warnings` di luar `options`) muncul bila `heading` dikirim dan sebagian tepi salah satu zona bahaya (KRB III, lahar, longsor, tsunami) berada dalam 3 km dan dalam 45 derajat dari arah jalan: "Arah jalanmu menuju zona bahaya, sekitar X km di depan." Jaraknya diukur ke tepi zona terdekat yang ada di depan, bukan ke titik tengahnya, karena satu zona bisa selebar 10 km. Bila posisimu sudah di dalam zona bahaya, hanya peringatan yang sudah ada yang tampil. Titik aman yang disarankan (`suggest_posko`) tidak dihitung dengan ketiga parameter ini.

Kode error: `bad_people` (bukan bilangan bulat 1-500), `bad_needs` (item kosong atau tidak dikenal, atau parameter `needs` kosong), `bad_heading` (bukan angka 0-360). Nilai kosong untuk `people` dan `heading` dianggap tidak dikirim, seperti `limit`. Konstanta ada di bagian atas `internal/routing/advisor.go`: `CapacityShortfallMaxMin` 30, `MissingCriticalPenaltyMin` 25, `MissingNeedPenaltyMin` 6, `HeadingMaxPenaltyMin` 8, `HeadingFreeDiffDeg` 60, `HeadingRampDeg` 120, `HeadingBehindDiffDeg` 120, `HeadingHazardKm` 3, `HeadingHazardConeDeg` 45, `HeadingMinDistanceM` 30, `MaxPeople` 500, `MaxNeeds` 6. Skor dihitung oleh satu fungsi murni, `Evaluate(Features)` di `internal/routing/rank.go`, supaya pemeringkat hasil latihan bisa menggantikannya kelak.

**Privasi.** Profil kebutuhan (`needs`), jumlah orang (`people`), arah (`heading`), dan posisi (`lat`, `lng`) hanya dipakai untuk satu perhitungan dan tidak disimpan. Server tidak mencatatnya: log hanya memuat metode, pola rute, status, dan lama permintaan, dan tes `TestRouteAdviceNeverLogsLocationOrProfile` memastikan nilai itu tidak muncul di log. Profil kebutuhan disimpan di HP (pengaturan) dan dikirim per permintaan. Respons berisi `Cache-Control: no-store`. Valhalla di VPS sendiri menerima posisi untuk menghitung rute, tanpa pihak ketiga.

**Belum ada posko.** Bila tidak ada posko yang bisa dituju, `suggest_posko` berisi titik aman terdekat. Server mengambil sampel 10 arah pada jarak 1,5, 3, 6, dan 10 km, membuang titik di luar wilayah atau di dalam zona bahaya (KRB III, KRB II, lahar, longsor, tsunami), lalu memilih yang paling cepat dijangkau dan sedikit lebih tinggi. Titik itu bertipe `safe_point` dan juga menjadi opsi bila tidak ada tujuan lain. Aplikasi bisa menawarkan "buat posko di sini" lewat `POST /api/regions/{slug}/poskos`.

**Di dalam zona bahaya dan belum ada posko.** Bila posisimu sudah di dalam zona bahaya (KRB III, lahar, longsor, tsunami) dan tidak ada posko yang bisa dituju, tujuan pertama adalah keluar dari zona itu, baru mencari posko. Respons memuat `exit_first: true`, dan opsi pertama (`rank` 1) adalah titik keluar bertipe `safe_point` dengan `destination.id` `exit-point`: titik terdekat di luar semua zona bahaya (termasuk KRB II), dengan jarak sekitar 250 m dari tepi zona. Server mengambil sampel 16 arah pada jarak 0,3 sampai 12 km, menyimpan dua titik terdekat yang lolos per arah, lalu memilih yang paling cepat dijangkau dan sedikit lebih tinggi. Rute keluar hanya menghindari jalan yang dilaporkan tertutup, bukan zona bahaya, karena titik awalnya ada di dalam zona. Opsi lain (titik pengungsian dan titik kumpul di luar zona) menyusul sebagai langkah berikutnya dan jumlahnya tetap tidak melebihi `limit`. `suggest_posko` tetap ada untuk dipakai setelah sampai di titik aman, dan peringatannya berubah menjadi "Setelah kamu aman, ...". Bila ada posko yang bisa dituju, atau posisimu di luar zona bahaya, aturan ini tidak berlaku: posko tetap didahulukan dan `exit_first` tidak muncul.

**Se-Indonesia.** Posisi di mana saja di Indonesia diterima. Di luar paket wilayah, zona yang dihindari hanya radius gunung api berstatus Waspada ke atas dari MAGMA, dan tujuan tambahan diambil dari `data/national/evac_points.json.gz` (titik dari OpenStreetMap, belum diverifikasi), paling jauh 50 km. `to=lat,lng&name=` meminta rute langsung ke satu tujuan. `GET /api/evac-points?lat=&lng=&radius_km=&limit=` mengembalikan titik di sekitar posisi. Berkas itu dibuat ulang dengan `tools/national/build_points.py`. Peta rute Valhalla harus mencakup Indonesia.

Saran ini bukan status gunung api dan tidak memprediksinya. Status resmi tetap dari MAGMA/PVMBG, dan respons memuat `disclaimer`. Valhalla adalah perangkat lunak sumber terbuka (MIT) dan dipasang di VPS sendiri, tanpa API berbayar.

### Ringkasan SOS

Begitu mendapat internet, HP bisa mengirim UUID SOS ke VPS. Server menghitung setiap UUID sekali, meski beberapa HP mengirimkannya, dan menyimpan wilayah serta waktu penerimaan. Koordinat persis warga tetap di perangkat dan paket SOS.

Ringkasan publik menghitung SOS yang masuk dalam 24 jam terakhir. Di klien, tampilkan konfirmasi unggahan dan konfirmasi relawan secara terpisah.

### MAGMA dan peringatan

`GET /api/magma/map` (publik) mengembalikan semua gunung api, gerakan tanah, gempa, dan letusan yang tersimpan di SQLite. Backend menambah halaman lama sedikit demi sedikit tiap 10 menit dan menyimpannya 365 hari, jadi HP tidak pernah menambah panggilan ke MAGMA. Data lama ditandai `stale`.

`GET /api/magma/history` (publik) mengembalikan riwayat dengan detail: semua gempa dan gerakan tanah yang disediakan MAGMA, plus letusan 90 hari terakhir. Kejadian tanpa koordinat yang valid tetap ada dengan `lat` dan `lng` kosong. `GET /api/magma/map` hanya mengirim 75 titik terbaru per jenis.

`GET /api/magma/feed/{name}` (publik) mengembalikan salinan `vona`, `reports`, `press-releases`, `cctv`, `seismograms`, `highlights`, `statistics`, `volcano-summary`, atau `esdm`, diperbarui tiap 30 menit. `GET /api/magma/hazard-at?lat=&lng=` mengembalikan zona bahaya di satu titik, disimpan per sel sekitar 110 m, dengan jarak minimal 3 detik antar panggilan ke MAGMA.

Backend mengambil status gunung api, kejadian letusan, gempa dan potensi tsunami, serta gerakan tanah. Poll status berjalan tiap 3 menit secara bawaan. Permintaan status membaca snapshot SQLite. Cache VAR per gunung berlaku 10 menit. Respons dapat memuat `partial: true` saat salah satu sumber gagal atau `stale: true` saat snapshot sudah melewati masa segar. Status terakhir, data peta, feed, dan siaran pers disimpan hingga 365 hari dan ditandai `stale` setelah lewat masa segar, jadi tetap terbaca saat MAGMA tidak bisa diakses. Peringatan berlaku 24 jam.

Set `MAGMA_BASE_URL=https://vsi.esdm.go.id/data` di environment backend. Jika sudah memiliki token, impor nilainya lewat stdin ke database yang dipakai backend. Dari direktori `backend/` di PowerShell:

```powershell
$magmaToken = Read-Host 'MAGMA bearer token' -AsSecureString
[System.Net.NetworkCredential]::new('', $magmaToken).Password | go run ./cmd/server magma-import-token
Remove-Variable magmaToken
```

Jika menjalankan backend dengan Docker, ganti `go run ./cmd/server magma-import-token` dengan `docker compose run --rm -T api magma-import-token` agar token masuk ke volume SQLite yang sama. SQLite menyimpan token sampai kedaluwarsa. Isi `MAGMA_APP_ID` dan `MAGMA_SECRET_KEY` di environment backend bila backend perlu login otomatis.

Backend memberi jarak minimal 5 detik antar-GET dan membatasi satu percobaan login per jam, termasuk saat percobaan gagal. Batas tersimpan di SQLite dan diperpanjang sesuai `Retry-After` saat menerima HTTP `429`. Gunakan satu backend aktif dan satu database persisten per kredensial. `server purge-magma` menghapus snapshot, VAR, dan peringatan. Token dan batas login tetap ada. [Koleksi MAGMA](https://documenter.getpostman.com/view/8106830/2sBY4Mu1rW)

Status bahaya (`GET /api/magma/status`) dan daftar peringatan (`GET /api/alerts`) publik, tanpa tanda tangan. Setiap HP hanya membaca salinan di server, jadi jumlah pengguna tidak menambah panggilan ke MAGMA. Peringatan tetap ditandatangani Ed25519; verifikasi dengan kunci dari `/api/alerts/public-key`. Laporan VAR rinci (`GET /api/magma/var/{code}`) tetap memakai tanda tangan dan hanya untuk perangkat di `MAGMA_ALLOWED_DEVICE_IDS`. Daftar kosong menolak semua perangkat untuk VAR. Pastikan ketentuan kredensial MAGMA mengizinkan data status ditampilkan ke publik.

## Notifikasi push FCM

Isi `FCM_PROJECT_ID=tel-iseng` di environment backend dan sediakan [Application Default Credentials](https://cloud.google.com/docs/authentication/application-default-credentials) dengan izin `cloudmessaging.messages.create` pada proyek Firebase tersebut. Bila memakai file kredensial, simpan di luar repositori dan arahkan `GOOGLE_APPLICATION_CREDENTIALS` ke lokasi yang dapat dibaca service. Untuk Docker, isi `FCM_CREDENTIALS_FILE` dengan path file di host. `compose.yaml` me-mount file itu read-only ke `/run/secrets/fcm.json` dan mengisi `GOOGLE_APPLICATION_CREDENTIALS` otomatis.

Setelah peringatan tersimpan, backend segera mengirim wake data-only berprioritas tinggi ke topik `region-<slug>` wilayah yang dipublikasikan. Android menyinkronkan dan memverifikasi tanda tangan Ed25519 sebelum menampilkan peringatan. Backend menyimpan cursor pengiriman di SQLite dan mencoba ulang wake yang gagal selama peringatan masih berlaku. Deteksi peringatan baru mengikuti `MAGMA_POLL_EVERY`. Sinkronisasi berkala tetap tersedia. [FCM HTTP v1](https://firebase.google.com/docs/cloud-messaging/send/v1-api)

## Menjalankan lokal

Cara utama memakai Docker Compose, jadi Go tidak perlu terpasang. Dari direktori `backend/`, buat `.env` jika belum ada.

```powershell
if (-not (Test-Path -LiteralPath .env)) {
    Copy-Item -LiteralPath .env.example -Destination .env
}

docker compose run --rm api keygen
```

Salin nilai `SIGNING_KEY` dari output ke `.env`. Lalu jalankan server.

```powershell
docker compose up -d --build
docker compose logs -f api
```

| Perintah | Hasil |
| --- | --- |
| `docker compose run --rm api check-data` | Validasi data wilayah. |
| `docker compose run --rm api purge-magma` | Hapus cache MAGMA dan peringatan. |
| `docker compose --profile test run --rm test` | Jalankan `go vet` dan `go test` di dalam container. |
| `docker compose down` | Hentikan server. Data SQLite tetap ada di volume `db`. |

Container berjalan read-only sebagai user nonroot, dengan batas memori 128 MB. SQLite tersimpan di volume `db`. MBTiles dibaca dari `data/tiles/` secara read-only. Pemeriksaan kesehatan memakai `server healthcheck`, karena image distroless tidak punya shell atau curl.

Jika Docker terpasang di WSL, jalankan perintah `docker compose` dari shell WSL, misalnya `cd /mnt/c/Users/<user>/Downloads/tel-iseng/backend`. API tetap bisa dibuka dari Windows di `http://localhost:8090`.

Tanpa Docker, jalankan perintah yang sama dengan Go 1.27, misalnya `go run ./cmd/server keygen` lalu `go run ./cmd/server serve`.

Buka [Swagger lokal](http://localhost:8090/swagger) atau cek [status server](http://localhost:8090/healthz). Untuk produksi, pakai [Swagger](https://tel-iseng.my.id/swagger) dan [status](https://tel-iseng.my.id/healthz) di `tel-iseng.my.id`. Swagger memuat aset versi tetap dari jsDelivr. [Spesifikasi JSON](internal/controllers/swagger/openapi.json) tersedia di repo dan ikut tertanam di binary.

### Konfigurasi

| Variabel | Nilai awal | Fungsi |
| --- | --- | --- |
| `ADDR` | `:8090` | Alamat bind HTTP. Pakai `127.0.0.1:8090` bila reverse proxy berjalan di host yang sama. |
| `DB_PATH` | `var/app.db` | File database. Arahkan ke penyimpanan persisten di VPS. |
| `DATA_DIR` | `data` | Direktori paket wilayah dan tile. |
| `SIGNING_KEY` | Wajib | Seed Ed25519 untuk menandatangani peringatan. |
| `MAGMA_BASE_URL` | Kosong | URL HTTPS upstream MAGMA. Isi `https://vsi.esdm.go.id/data` untuk mengaktifkan integrasi. |
| `MAGMA_APP_ID`, `MAGMA_SECRET_KEY` | Opsional | Kredensial untuk login otomatis setelah token tidak tersedia. Backend dapat memakai token yang diimpor tanpa kedua nilai ini. |
| `MAGMA_ALLOWED_DEVICE_IDS` | Kosong | ID perangkat yang boleh membaca laporan VAR rinci. Status dan peringatan publik. Pisahkan dengan koma. |
| `RANKER` | Kosong | Isi `on` untuk mengurutkan saran rute dengan model linear dari `tools/ranking`. Rute bebas bahaya dan posko tetap didahulukan. Model dilatih dari simulasi, bukan data pengungsi nyata. |
| `MAGMA_POLL_EVERY` | `3m` | Interval pembaruan MAGMA. Minimum `1m`. |
| `FCM_PROJECT_ID` | Kosong | Proyek Firebase untuk push peringatan Android. |
| `GOOGLE_APPLICATION_CREDENTIALS` | Opsional | Path file ADC jika runtime memerlukan file kredensial. |
| `VALHALLA_URL` | Kosong | URL dasar Valhalla (`http://host:8002`) untuk saran rute. Kosong menonaktifkan `route-advice`. |
| `TRUST_PROXY` | `false` | Pakai `true` untuk reverse proxy yang terhubung lewat loopback. Atur proxy agar mengganti `X-Forwarded-For` dengan satu alamat IP klien. Batas per IP (forum publik, koneksi realtime, pembuatan posko) bergantung pada pengaturan ini. |
| `TRUSTED_PROXIES` | kosong | Daftar IP atau CIDR proxy tepercaya, dipisah koma, misalnya alamat tempat cloudflared terhubung. Dari peer ini server membaca `CF-Connecting-IP`, lalu hop paling kanan yang tidak tepercaya di `X-Forwarded-For`. Dari peer lain kedua header diabaikan. |

Simpan `.env` di luar Git. Pertahankan `SIGNING_KEY` saat mengganti binary pada instalasi yang sudah berjalan. `DATA_KEY` lama di `.env` tidak dipakai lagi dan boleh dihapus.

## Referensi API

Swagger memuat parameter, skema respons, dan kode HTTP untuk 25 operasi.

| Area | Endpoint utama | Akses |
| --- | --- | --- |
| Server | `GET /healthz` | Publik |
| Wilayah | `GET /api/regions`, `GET /api/pack/{slug}`, `GET /api/regions/{slug}/sync`, `GET /tiles/{file}` | Publik, termasuk semua bagian sync (pack, tiles, magma, alerts, closures, forums). |
| Penutupan jalan | `GET /api/regions/{slug}/closures`, `POST /api/regions/{slug}/closures`, `POST /api/regions/{slug}/closures/{closure}/votes` | Baca publik. Lapor dan suara memakai tanda tangan perangkat. |
| Bahaya | `GET /api/magma/status`, `GET /api/alerts`, `GET /api/magma/var/{code}` | Status dan peringatan publik. VAR untuk perangkat di `MAGMA_ALLOWED_DEVICE_IDS`. |
| Kunci peringatan | `GET /api/alerts/public-key` | Publik |
| Perangkat | `POST /api/devices/register`, `DELETE /api/devices/me` | Daftar: tanda tangan dengan kunci P-256 yang sedang didaftarkan, dibatasi 1000 per jam per IP. Hapus akun: tanda tangan perangkat. |
| Saran rute | `GET /api/regions/{slug}/route-advice` | Publik |
| Forum posko | `GET /api/regions/{slug}/forums`, `GET/POST /api/forums/{id}/messages`, `GET /api/forums/{id}/ws` | Baca publik. Kirim pesan memakai tanda tangan perangkat. Forum dibuat server per posko. |
| Posko | `GET /api/regions/{slug}/hazard-check` (publik), `POST /api/regions/{slug}/poskos`, `GET /api/poskos/mine`, `PUT /api/poskos/{id}`, `POST /api/poskos/{id}/archive` | Cek bahaya publik. Lainnya tanda tangan perangkat. |
| SOS | `PUT /api/regions/{slug}/sos-summaries/{sos}` | Tanda tangan perangkat. Body kosong. |
| Ringkasan SOS | `GET /api/regions/{slug}/sos-summary` | Publik. Mengembalikan `received_last_24h`. |

| HTTP | Arti umum |
| --- | --- |
| `200`, `201`, `204` | Berhasil. `201` untuk pesan forum baru. `204` tanpa body. |
| `206` | Sebagian file MBTiles berhasil dikirim sesuai `Range`. |
| `400` | Masukan tidak valid. Body lebih dari 64 KiB juga dijawab `400 bad_body`, server tidak pernah mengirim `413`. Contoh kode: `bad_body`, `bad_cursor`, `bad_limit`, `out_of_region`, `bad_location`, `bad_message`. |
| `401`, `403` | `401` untuk tanda tangan atau identitas yang ditolak. `403` untuk akses VAR MAGMA yang ditolak. |
| `404` | Wilayah, file, posko, atau forum (`forum_not_found`) tidak ditemukan atau tidak dapat diakses. |
| `409` | Konflik seperti tanda tangan terulang, titik di zona bahaya yang belum dikonfirmasi (`inside_hazard_zone`), batas posko per perangkat (`posko_limit`), UUID SOS milik wilayah lain, atau forum posko yang sudah tertutup (`forum_closed`). |
| `429` | Batas permintaan tercapai, atau teks forum kembar dalam 10 detik (`duplicate_text`). Ikuti header `Retry-After`. |
| `426` | Permintaan ke `/ws` bukan WebSocket. |
| `500`, `503` | Gagal diproses oleh server, MAGMA atau mesin rute tidak tersedia, atau koneksi realtime penuh. |

API mengirim kode seperti `{"error":"rate_limited"}`. Pakai nilai `error` untuk memilih pesan di klien.

**CORS.** Semua jalur menjawab `Access-Control-Allow-Origin: *`, dan preflight `OPTIONS` dijawab `204` dengan header tanda tangan (`X-Device-Id`, `X-Timestamp`, `X-Signature`) diizinkan. Tidak ada cookie atau kredensial, jadi `*` aman. Ini membuat Flutter web dan Swagger dari origin lain bisa memanggil API. WebSocket tidak terkena CORS.

### Tanda tangan perangkat

Di Android, buat kunci EC P-256 di Android Keystore. Saat registrasi, kirim `{"public_key":"<base64>"}` yang berisi public key SPKI DER atau SEC1. Sertakan tiga header berikut pada permintaan bertanda tangan.

| Header | Nilai |
| --- | --- |
| `X-Device-Id` | 16 karakter pertama base32 lowercase dari SHA-256 public key uncompressed. |
| `X-Timestamp` | UNIX timestamp dalam detik. Toleransi server ±5 menit. |
| `X-Signature` | Base64 dari tanda tangan ASN.1 DER ECDSA-SHA256 atas pesan berikut. |

```
tel-iseng-v1
<METHOD>
<path?query>
<timestamp>
<device id>
<hex SHA-256 of body>
```

Pisahkan baris dengan newline. Hash harus memakai byte body yang benar-benar dikirim. Tanda tangan yang sama hanya diterima sekali (`409 replayed`). ECDSA deterministik (RFC 6979) menghasilkan tanda tangan identik untuk permintaan identik dalam detik yang sama, jadi klien yang mengulang permintaan harus memakai nonce acak, atau timestamp baru. Untuk contoh implementasi lihat [auth.SignRequest](internal/auth/device.go).

Peringatan memakai `payload` berupa JSON dalam Base64 dan `sig` berupa tanda tangan Ed25519 atas byte JSON asli. Bundel public key Ed25519 yang tepercaya ke aplikasi dan verifikasi tanda tangan sebelum membaca isi peringatan. [Implementasi verifikasi](internal/alerts/alerts.go)

## Deployment VPS

### Deploy sekali jalan dari PC

`scripts/deploy.ps1` membangun backend di PC ini, mengirimnya ke server, lalu mengganti rilis yang berjalan. Server tidak perlu Go atau akses ke repo. Dari direktori `backend/` di PowerShell:

```powershell
./scripts/deploy.ps1
```

Urutannya:

1. Menolak work tree yang belum di-commit, lalu `git pull --rebase origin main`.
2. Menjalankan `go vet` dan `go test`.
3. Membangun paket Linux dengan versi commit, yang tampil di `GET /healthz`.
4. Mengirim paket lewat SSH (hanya kunci, tanpa kata sandi), lalu mengecek SHA-256 dan data wilayah di server.
5. Menghentikan layanan, mencadangkan `var/` ke `var.bak-<waktu>`, mengarahkan `current` ke rilis baru, lalu menyalakannya lagi. Bila `/healthz` gagal dalam 10 detik, skrip kembali ke rilis sebelumnya.
6. Menyisakan rilis aktif dan satu rilis sebelumnya, dua cadangan database terbaru, dan mengosongkan `inbox/`.

Opsi: `-NoPull`, `-SkipTests`, `-Server <host ssh>` (bawaan `homelab`), `-AppDir` (bawaan `.local/share/tel-iseng`), `-Service` (bawaan `tel-iseng`), `-KeepReleases`, `-KeepBackups`. Skrip memakai `tar` bawaan Windows karena `tar` dari Git for Windows gagal membuat arsip.

### Siapkan paket rilis

Dari direktori `backend/` di Windows, buat paket sesuai arsitektur VPS.

```powershell
./scripts/build-release.ps1 -Architecture amd64
```

Pakai `arm64` untuk VPS berbasis ARM. Kirim hanya arsip `dist/tel-iseng-linux-amd64.tar.gz` dan file `.sha256` ke VPS. Arsip berisi binary `server` dan data wilayah. Siapkan `.env` dan SQLite di VPS. Unggah tile secara terpisah ke `data/tiles/` jika diperlukan.

### Jalankan di VPS

```sh
sha256sum -c tel-iseng-linux-amd64.tar.gz.sha256
tar -xzf tel-iseng-linux-amd64.tar.gz
chmod +x server
./server check-data
./server serve
```

Buat `.env` VPS dengan mengacu pada [daftar konfigurasi](#konfigurasi) sebelum menjalankan `serve`. Pakai `./server keygen` untuk instalasi baru. Isi `VALHALLA_URL` bila saran rute dipakai. Gunakan HTTPS pada reverse proxy dan cek `GET /healthz` setelah proses aktif. Produksi memakai domain `tel-iseng.my.id` lewat Cloudflare, jadi cek `https://tel-iseng.my.id/healthz` setelah deploy.

| Perintah pengelola server | Hasil |
| --- | --- |
| `./server check-data` | Validasi JSON wilayah, titik, kontak, GeoJSON rute, dan zona bahaya. |
| `./server purge-magma` | Hapus cache MAGMA dan peringatan yang tersimpan. |

### Docker di VPS

Caranya sama seperti di lokal. Salin folder `backend/` dan `.env` ke VPS, taruh MBTiles di `data/tiles/`, lalu jalankan:

```sh
docker compose up -d --build
```

Port bisa diganti, misalnya `PORT=9000 docker compose up -d`. Image distroless nonroot (UID `65532`) membawa binary dan data wilayah. Volume `db` baru otomatis bisa ditulis. Jika memakai bind mount atau volume lama, beri UID tersebut izin tulis.

## Data wilayah

File dasar ada di `data/regions/<slug>/`. Jalankan `server check-data` setiap kali data berubah. Versi paket menghitung perubahan data dasar dan titik komunitas yang sudah terbit.

| File | Isi |
| --- | --- |
| `region.json` | Slug, nama, bbox `[minLng, minLat, maxLng, maxLat]`, pusat `[lng, lat]`, kode gunung api, dan zoom. |
| `shelters.json` | Titik tipe `assembly_point`, `shelter`, `posko`, atau `health`. Fasilitas mencakup `water`, `toilet`, `medical`, `power`, `kitchen`, dan `accessible`. |
| `routes.geojson` | FeatureCollection berisi LineString. `to_shelter` harus merujuk titik yang sudah ada. Jarak dan estimasi waktu jalan dihitung saat data dimuat. |
| `contacts.json` | Kontak tipe `bpbd`, `sar`, `police`, `health`, atau `posko`. `sms_sos` menandai nomor cadangan SMS. |

## Pengujian

```sh
docker compose --profile test run --rm test
```

Tanpa Docker:

```sh
go test ./...
go vet ./...
go build ./...
```

Tes mencakup verifikasi tanda tangan, forum posko (satu forum per posko, mengikuti perubahan dan pengarsipan posko, validasi, idempotensi, cursor, pembersihan, pesan teks biasa, batas laju), bagian forums di sync, pembuatan posko langsung terbit dengan peringatan zona bahaya, cek zona bahaya, migrasi posko lama, WebSocket forum (riwayat, pesan langsung, lanjut dari cursor, batas koneksi, penutupan), saran rute dengan Valhalla tiruan (menghindari zona bahaya dan jalan tertutup, posko didahulukan, titik aman), deduplikasi SOS, pembaruan versi paket, unduhan parsial MBTiles, sinkronisasi ringan dan gzip, zona bahaya, siklus penutupan jalan, respons sesuai OpenAPI, dan cache MAGMA dengan server tiruan.
