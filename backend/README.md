# Backend Tel-Iseng

Backend Go untuk aplikasi mitigasi bencana Tel-Iseng. API menyediakan paket wilayah, kelompok, forum kelompok dan forum publik, posko komunitas, ringkasan SOS, dan data PVMBG / MAGMA Indonesia.

Server produksi: `https://tel-iseng.my.id` di belakang Cloudflare. Cek [status](https://tel-iseng.my.id/healthz) atau buka [Swagger](https://tel-iseng.my.id/swagger).

Mau langsung menjalankan? Lihat [Menjalankan lokal](#menjalankan-lokal). Cukup Docker, tanpa Go.

Aplikasi hanya punya satu peran, yaitu **pengguna** (perangkat anonim). Tidak ada login, admin, atau peran relawan. Akses dibatasi oleh tanda tangan perangkat dan keanggotaan kelompok. Status bahaya dan peringatan terbuka untuk semua perangkat. Hanya laporan VAR rinci yang dibatasi ke daftar perangkat tim. Pengelola server merawat data lewat CLI di VPS, bukan lewat API.

## Arsitektur

```mermaid
flowchart LR
    App["Aplikasi Android"] -->|"HTTPS saat online"| Routes
    Peer["HP lain dengan Tel-Iseng"] <-->|"Nearby saat offline"| App
    Operator["Pengelola server"] -->|"CLI publikasi posko"| Community

    subgraph VPS["VPS Tel-Iseng"]
        Routes["Routes dan middleware"] --> Controllers["Controllers dan respons JSON"]
        Controllers --> Features["Modul wilayah, kelompok, forum publik, dan perangkat"]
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
| Batas API | Body maksimal 64 KiB (lebih dari itu `400 bad_body`). Batas umum 240 permintaan/menit/IP. Pendaftaran perangkat 60 per jam per IP. Unduhan tile dikecualikan dari batas umum. |
| Paket rilis | Linux `amd64` atau `arm64`. Arsip memuat binary dan data wilayah. |
| Dokumentasi | Swagger UI di `/swagger`. Spesifikasi OpenAPI 3.0.3 di `/swagger/openapi.json`. |

### Struktur kode

| Lokasi | Tanggung jawab |
| --- | --- |
| [cmd/server/](cmd/server) | Menjalankan server dan perintah CLI pengelola server. |
| [internal/routes/](internal/routes) | Pendaftaran route, middleware, dan tes integrasi HTTP. |
| [internal/controllers/](internal/controllers) | Validasi permintaan HTTP, pemanggilan modul, dan respons JSON. |
| [internal/groups/](internal/groups), [internal/region/](internal/region), [internal/community/](internal/community) | Model dan aturan bisnis kelompok, paket wilayah, posko, serta SOS. |
| [internal/forum/](internal/forum) | Forum publik: pembuatan, penutupan, pesan tersegel, cursor, dan pembersihan otomatis. |
| [internal/auth/](internal/auth), [internal/alerts/](internal/alerts), [internal/magma/](internal/magma) | Identitas perangkat, peringatan bertanda tangan, serta integrasi MAGMA. |
| [internal/store/migrations/](internal/store/migrations) | Skema dan migrasi SQLite. |

## Fitur

### Paket wilayah

`GET /api/pack/{slug}` mengirim metadata wilayah, posko, rute evakuasi, dan kontak darurat. Saat sinkronisasi, sertakan versi yang tersimpan lewat `?since=<data_version>`. Jika versinya sama, server menjawab HTTP `200` dengan `{"changed":false,"data_version":"..."}`.

`GET /tiles/{slug}.mbtiles` mendukung header `Range` untuk melanjutkan unduhan. Buat file MBTiles dengan [tools/tiles](../tools/tiles/README.md), lalu taruh di `data/tiles/<slug>.mbtiles`. Tile tidak ikut dihitung di `data_version`, jadi klien mendeteksi file baru lewat perubahan `tiles_size_bytes`. Wilayah contoh `magelang-sleman` memakai data simulasi.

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
- `forums` (forum publik) juga publik dan memakai cursor yang sama dengan `GET /api/regions/{slug}/forums`: `items` (forum terbuka yang baru atau berubah), `removed` (forum yang ditutup atau kedaluwarsa), `reset`, dan `more`. Cursor adalah nomor perubahan berupa angka. Cursor kosong, lebih lama dari 3 hari, atau tidak dikenal server menghasilkan daftar lengkap dengan `reset: true`. Pesan baru tidak mengubah cursor, jadi sync tetap `204` dan murah. Pakai `GET /api/forums/{id}/messages` untuk isi pesan. Flag `mine` selalu `false` di sync karena sync tidak memakai tanda tangan. Lihat [Forum publik](#forum-publik).
- Sync tidak memerlukan tanda tangan. HP yang belum terdaftar atau jamnya salah tetap mendapat semua bagian.

Respons teks di atas 512 byte dikompresi gzip bila klien mengirim `Accept-Encoding: gzip`. Respons kecil dan `/tiles/` dikirim apa adanya.

HP hanya memanggil backend ini, tidak pernah MAGMA atau sumber lain secara langsung. Backend mengambil data sekali untuk semua perangkat, dan sync hanya membaca salinan di server.

### Zona bahaya dan penutupan jalan

**Zona bahaya tetap** dibaca dari `data/regions/<slug>/hazard_zones.geojson` (opsional) dan dikirim di paket sebagai `hazard_zones`. Isinya `FeatureCollection` berisi `Polygon` dengan properti `id`, `name`, `kind` (`krb3`, `krb2`, `krb1`, `lahar`, `landslide`, `tsunami`, `other`), `hazard_type`, dan `notes`. Semua titik harus di dalam bbox wilayah dan totalnya paling banyak 2000 titik. Sederhanakan bentuk besar, misalnya dengan `mapshaper -simplify`, agar paket tetap kecil. Radius bahaya yang berubah mengikuti status gunung api datang dari bagian `magma`, bukan dari file ini. Zona contoh di `magelang-sleman` adalah data simulasi, bukan peta KRB resmi.

**Penutupan jalan** dilaporkan warga lewat `POST /api/regions/{slug}/closures` dengan `{"lat","lng","kind"}`. Jenisnya `blocked`, `flood`, `landslide`, `lahar`, atau `debris`.

- Laporan dalam radius 50 m dari laporan aktif dengan jenis sama dihitung sebagai konfirmasi, bukan laporan baru.
- Penutupan baru tampil setelah 2 perangkat berbeda mengonfirmasi. Laporan yang belum terkonfirmasi hilang setelah 2 jam.
- `POST /api/regions/{slug}/closures/{closure}/votes` dengan `{"blocked":true}` memperpanjang penutupan 12 jam. Dengan `{"blocked":false}`, penutupan dihapus setelah 2 perangkat menyatakan jalan sudah dibuka.
- Penutupan yang tidak dikonfirmasi ulang kedaluwarsa setelah 12 jam. Server membersihkannya saat ada permintaan, tanpa job latar belakang.
- Batas laporan dan suara: 20 per jam per perangkat dan 60 per jam per IP.
- `GET /api/regions/{slug}/closures?since=<cursor>` dan bagian `closures` di sync mengirim `items` (aktif, baru atau berubah) dan `removed` (ID yang dihapus). Dengan `reset: true`, ganti seluruh daftar lokal. Ini terjadi pada cursor kosong atau cursor yang lebih lama dari 3 hari.

Batasan: perangkat didaftarkan sendiri, jadi satu orang bisa membuat beberapa perangkat untuk memalsukan konfirmasi. Batas per IP mengurangi risiko ini, tetapi tidak menghapusnya. Tampilkan penutupan sebagai laporan warga, bukan informasi resmi.

### Kelompok dan posko komunitas

Perangkat terdaftar dapat membuat kelompok, misalnya untuk keluarga. Tidak ada admin. Untuk bergabung, perangkat baru wajib memakai kode kelompok atau voucher dari anggota. Anggota yang bertemu langsung dapat membuat voucher saat offline, lalu perangkat baru mengirimkannya saat online.

**Kode undangan** terdiri dari 6 karakter dari `ABCDEFGHJKLMNPQRSTUVWXYZ23456789` (32 simbol, tanpa `I`, `O`, `0`, `1`). Input tidak peka huruf besar-kecil, dan spasi serta tanda hubung diabaikan. Ada dua mode, yang terlihat di `code_mode` pada objek kelompok:

- `rotating` (bawaan): kode berganti setiap 10 menit. Kode periode sekarang dan sebelumnya diterima, jadi satu kode berlaku 10 sampai 20 menit. `GET /api/groups/{id}/invite` mengembalikan `code` dan `valid_until`. HP juga bisa menghitung kode sendiri secara offline dari `secret` ([rumusnya](#tanda-tangan-perangkat)).
- `fixed`: kelompok memakai kode pilihan sendiri, tanpa kedaluwarsa. Isi `code` saat `POST /api/groups`, atau ganti kapan saja lewat `PUT /api/groups/{id}/code` (`{"code":"ABC234"}`). Kode kosong atau `{"mode":"rotating"}` mengembalikan kode berputar. Semua anggota boleh mengubahnya. Kode tetap disimpan tersegel (AES-GCM dengan `DATA_KEY`), tidak pernah ada di objek kelompok atau riwayat, dan `invite` tidak memuat `valid_until`. Kelompok berkode tetap tidak menerima kode berputar.

Format kode yang salah di `POST /api/groups` atau `PUT /api/groups/{id}/code` dijawab `400 invalid_code_format`, dan kelompok tidak dibuat. Perubahan kode tercatat di riwayat sebagai `code_change` (pelaku saja, tanpa isi kode). Permintaan yang tidak mengubah apa pun tidak dicatat.

Undangan **nyala secara bawaan**. Anggota mana pun bisa mematikannya lewat `PUT /api/groups/{id}/invites`. Saat mati, kode dan voucher ditolak di kedua mode (`403 invites_disabled`) sampai undangan dinyalakan lagi. Anggota yang sudah bergabung tetap dijawab `200`. Kelompok yang tidak dikenal, atau undangan nyala dengan kode yang salah atau salah panjang, dijawab `403 invalid_code`. Kelompok yang dikenal dengan undangan mati dijawab `403 invites_disabled` apa pun kodenya, jadi jawaban ini juga menunjukkan bahwa kelompok itu ada.

**Batas percobaan gabung** (`429 rate_limited` dengan `Retry-After`): 10 per 10 menit per perangkat, 30 per 10 menit per IP, dan 200 percobaan **gagal** (`invalid_code` atau `invalid_voucher`) per 10 menit per `group_id` untuk semua perangkat. Gabung yang berhasil tidak memakai jatah kelompok. Dengan dua kode berlaku dari 32^6 (sekitar 1,07 miliar) kemungkinan, penebak paling banyak punya peluang sekitar 3,7 per 10 juta per periode, dan sekitar 27 per sejuta per hari untuk kode tetap. Batasan: orang yang sudah tahu `group_id` masih bisa menghabiskan jatah 200 percobaan gagal itu dan menghalangi anggota baru untuk sementara, tetapi ia perlu banyak IP dan perangkat (tiap IP dibatasi 30 percobaan per 10 menit). `group_id` sulit ditebak, tetapi tidak rahasia.

**Batas ubah setelan** (`PUT /api/groups/{id}/code`, `PUT /api/groups/{id}/invites`, `PATCH /api/groups/{id}/me`): 20 per 10 menit per perangkat dan 10 per 10 menit per perangkat dalam satu kelompok, dijawab `429 rate_limited`. Setiap percobaan dihitung. Batas ini menjaga riwayat kelompok dari banjir peristiwa `code_change`, `invites_on`, `invites_off`, dan `rename`.

**Nama tampilan dan nama kelompok** memakai aturan teks yang sama dengan forum publik: karakter kontrol, penimpa arah bidi, spasi lebar nol, dan karakter pengisi tak terlihat ditolak (`400 invalid_name`), spasi berlebih dipadatkan, dan nama yang diisi wajib memuat karakter yang terlihat.

**Mengeluarkan anggota** (`POST /api/groups/{id}/kick/{device}`) memakai suara dari anggota yang **lebih lama bergabung** daripada target. Urutan memakai `joined_at`, dan bila sama, urutan masuk ke kelompok. Suara yang dibutuhkan adalah `min(2, jumlah anggota yang lebih lama dari target)`, dihitung per target, dan `needed` di respons mengikuti target itu. Suara hanya dihitung dari anggota yang masih lebih lama daripada target, dan kedaluwarsa setelah 30 menit. Contoh: di kelompok dua orang, anggota yang lebih baru cukup butuh 1 suara dari anggota tertua. Di kelompok tiga orang, anggota kedua butuh 1 suara (dari yang pertama) dan anggota ketiga butuh 2 suara (dari yang pertama dan kedua).

- Anggota yang lebih baru tidak bisa mengeluarkan anggota yang lebih lama (`403 voter_not_older`).
- **Batasan: anggota paling lama tidak bisa dikeluarkan lewat suara** (`403 nobody_older`, dicek lebih dulu), karena tidak ada yang lebih lama untuk memilih. Ini harga dari kelompok tanpa admin. Bila anggota tertua bermasalah, anggota lain hanya bisa keluar dan membuat kelompok baru.
- Mengeluarkan diri sendiri dijawab `400 cannot_kick_self`, dan target yang bukan anggota `404 target_not_member`.
- Setelah anggota dikeluarkan, `secret` diganti dan `secret_version` naik. Kelompok berkode tetap kembali ke kode berputar, karena anggota yang dikeluarkan masih tahu kode tetapnya. Keluar sendiri lewat `leave` tidak mengubah mode kode.

Anggota aktif dapat mengajukan posko atau titik kumpul dengan **judul, tipe, dan koordinat**. Alamat, kapasitas, deskripsi, dan daftar kebutuhan bersifat opsional. Koordinat harus berada di wilayah yang dipilih. Simpan `request_id` yang sama saat mengulang pengiriman usulan.

```mermaid
stateDiagram-v2
    [*] --> Pending: Anggota mengajukan titik
    Pending --> Published: Pengelola server meninjau dan menerbitkan
    Pending --> Archived: Anggota membatalkan usulan
    Published --> Archived: Anggota menutup titik
    Archived --> [*]
```

Paket publik menampilkan titik yang terbit dengan `source: "community"`. Anggota bisa memperbarui deskripsi, kapasitas, dan kebutuhan. Setelah sinkronisasi, titik yang diarsipkan hanya terlihat di daftar kelompok. Klien dapat memakai koordinat titik sebagai tujuan dan menampilkan rute evakuasi yang tersedia.

### Forum kelompok terenkripsi

Ini forum keluarga: setiap kelompok punya forum obrolan tertutup dengan enkripsi end-to-end, terpisah dari [Forum publik](#forum-publik). Server hanya menyimpan ciphertext dan salinan kunci yang terbungkus untuk tiap anggota. Server tidak pernah memegang kunci obrolan, jadi isi pesan tetap rahasia walau database bocor atau pesan diteruskan lewat HP lain.

1. Setiap HP membuat kunci X25519 dan mendaftarkannya ke `PUT /api/devices/me/enc-key` dengan tanda tangan kunci identitas.
2. Kunci grup berlaku per **epoch**. Epoch sama dengan `secret_version` dan naik setiap ada anggota yang keluar atau dikeluarkan, sehingga anggota lama tidak bisa membaca pesan baru.
3. Anggota pertama yang online di epoch baru membuat kunci grup acak lalu mengunggah salinan terbungkus ke `POST /api/groups/{id}/keys`. Setelah itu hanya pemegang kunci yang boleh membungkus untuk anggota lain. `GET /api/groups/{id}/keys` menampilkan anggota yang belum punya salinan.
4. Pesan dikirim ke `POST /api/groups/{id}/messages` sebagai ciphertext. `client_id` mencegah pesan ganda saat dikirim ulang. Pesan disimpan 30 hari.

### Forum publik

Forum terbuka per wilayah untuk koordinasi warga, misalnya di sekitar posko atau titik kumpul. Tidak ada peran relawan atau admin. Siapa pun boleh membaca tanpa tanda tangan. Perangkat terdaftar boleh membuat forum dan menulis. Forum langsung tampil, tanpa peninjauan.

**Keamanan: tidak terenkripsi end-to-end.** Isi pesan disegel di database (AES-GCM dengan `DATA_KEY`, terikat ke ID forum, perangkat pengirim, dan `client_id`), jadi salinan database tidak menampakkan teks. Tetapi server dan setiap pembaca API bisa membacanya. Judul, deskripsi, dan alamat forum tersimpan sebagai teks biasa. Jangan menulis data sensitif di forum ini.

| Endpoint | Akses | Fungsi |
| --- | --- | --- |
| `GET /api/regions/{slug}/forums?since=<cursor>` | Publik. Tanda tangan opsional hanya untuk `mine`. | Daftar forum terbuka. |
| `POST /api/regions/{slug}/forums` | Tanda tangan | Buat forum: `title`, `lat`, `lng`, opsional `description`, `address`, `request_id`. Balasan `201`. |
| `POST /api/forums/{id}/close` | Tanda tangan, hanya pembuat | Tutup forum. Tanpa body. |
| `GET /api/forums/{id}/messages?after=<id>&limit=<n>` | Publik | Baca pesan dari yang terlama. |
| `POST /api/forums/{id}/messages` | Tanda tangan | Kirim pesan: `client_id`, `text`, opsional `display_name`. Balasan `201`. |

**Objek forum:** `id`, `region`, `title`, `description`, `address`, `lat`, `lng`, `status` (`open` atau `closed`), `created_at`, `updated_at` (berubah saat dibuat atau ditutup, tidak karena pesan), `message_count`, dan `mine`. ID perangkat pembuat tidak pernah dikirim. `mine` bernilai `true` hanya bila peminta bertanda tangan adalah pembuatnya (di respons buat dan tutup, serta di daftar bila ada header tanda tangan yang valid). Tanda tangan yang salah di GET publik diabaikan, bukan ditolak. `mine` selalu `false` tanpa tanda tangan dan di sync.

**Aturan isi:**

- Judul 3-80 karakter dan wajib memuat minimal satu huruf atau angka. Deskripsi paling banyak 500 karakter (baris baru boleh), alamat paling banyak 160 karakter, keduanya wajib memuat karakter yang terlihat bila diisi. Panjang dihitung per karakter, bukan byte. Spasi berlebih dipadatkan.
- Pesan 1-500 karakter dan wajib memuat minimal satu karakter yang terlihat (emoji saja boleh). Semua karakter kontrol ditolak, termasuk baris baru dan tab, begitu juga pemisah baris U+2028 dan U+2029, jadi pesan hanya satu baris. Spasi berlebih dipadatkan seperti di judul. `display_name` opsional, paling banyak 24 karakter, bawaannya `Warga-XXXX` dari 4 karakter pertama ID perangkat.
- Karakter format tak terlihat (penimpa arah bidi, spasi lebar nol), pemisah baris, dan karakter pengisi tak terlihat (U+2800 braille kosong, U+3164, U+115F, U+1160, U+FFA0) ditolak di semua kolom. ZWJ untuk emoji boleh.
- `lat` dan `lng` wajib berada di dalam bbox wilayah (`400 out_of_region`). Koordinat yang kosong dianggap 0,0 sehingga ditolak.
- `request_id` (forum) dan `client_id` (pesan) berisi 8-64 karakter `A-Za-z0-9_-`. Dengan nilai yang sama dari perangkat yang sama, server mengembalikan hasil pertama dengan `201` tanpa menambah apa pun, walau isinya berbeda atau forum sudah tertutup. Pakai ini untuk mengulang kiriman saat sinyal putus.
- Setiap pesan menampilkan `name` dan `tag`, yaitu 4 karakter pertama ID perangkat pengirim dalam huruf besar.

**Daftar dan cursor.** Pola yang sama dengan penutupan jalan: `{"cursor","reset","items","removed","more"}` atau `204` bila tidak ada perubahan (juga `204` bila server belum pernah punya forum). `since` yang tidak valid dijawab `400 bad_cursor` dan wilayah yang tidak dikenal `404 region_not_found`. Cursor kosong, lebih lama dari 3 hari, atau lebih besar dari cursor tertinggi server menghasilkan daftar lengkap (paling banyak 500 forum) dengan `reset: true`. Halaman perubahan berisi 200 baris, dan `more: true` berarti panggil lagi dengan cursor baru. Forum yang ditutup dilaporkan di `removed` selama 3 hari. Pesan baru tidak mengubah cursor, jadi `message_count` hanya akurat saat item dikirim. Bagian yang sama ikut di [sync](#sinkronisasi-ringan) lewat `forums=<cursor>`.

**Membaca pesan.** `after` bawaannya 0 (nilai tidak valid `400 bad_cursor`), `limit` bawaannya 50 dan nilai di atas 100 dipotong ke 100 (0, negatif, atau bukan angka `400 bad_limit`). Balasannya `{"items":[{"id","name","tag","text","created_at"}],"more"}`. Forum tertutup tetap bisa dibaca sebagai arsip sampai 30 hari setelah ditutup, lalu `404 forum_not_found`. Pesan yang lebih lama dari 30 hari disembunyikan.

**Menulis dan menutup.**

- Forum yang ditutup (oleh pembuat, otomatis, atau sepi 7 hari) menolak pesan baru dengan `409 forum_closed`, termasuk dari pembuatnya.
- Menutup forum selain milik sendiri dijawab `403 not_forum_owner`. Menutup forum yang sudah tertutup dijawab `200` tanpa perubahan.
- Teks yang sama (tanpa peduli huruf besar atau kecil) dari perangkat yang sama dalam 10 detik dijawab `429 duplicate_text` dengan `Retry-After: 10`.

**Batas.**

| Batas | Nilai |
| --- | --- |
| Forum terbuka per perangkat | 3 (`409 too_many_open_forums`) |
| Forum terbuka per wilayah | 200. Bila penuh, forum terbuka yang paling lama sepi (minimal 24 jam) ditutup untuk memberi tempat. Bila tidak ada, `409 region_forum_limit`. |
| Buat forum | 10 per jam per perangkat, 30 per jam per IP |
| Kirim pesan | 20 per menit per perangkat, 120 per menit per IP, 3000 per hari per IP |
| Pesan per forum, pesan di seluruh server | 1000 dan 100000. Pesan terlama dihapus lebih dulu. |
| Daftarkan perangkat | 60 per jam per IP (`429 rate_limited`) |
| Baca pesan dan daftar | Hanya batas umum 240 per menit per IP |
| Halaman pesan | 50 bawaan, 100 maksimal |
| Halaman perubahan, daftar lengkap | 200 baris, 500 forum |

Setiap percobaan menghitung ke batas buat dan kirim, termasuk yang tidak valid dan pengulangan dengan `request_id` atau `client_id` yang sama. Batas dicek sebelum body dibaca. Jawaban `429 rate_limited` membawa `Retry-After`.

**Pembersihan.** Tanpa job latar belakang: sapuan berjalan di dalam permintaan tulis dan baca daftar atau sync, paling sering sekali per 15 detik. Forum tanpa aktivitas selama 7 hari ditutup otomatis. Yang dihitung sebagai aktivitas hanya pesan dari perangkat selain pembuat yang sudah terdaftar minimal 1 jam. Pesan dari pembuat atau dari perangkat yang lebih baru tetap tersimpan, tetapi tidak memperpanjang umur forum. Batas pesan per forum dan per server ditegakkan saat pesan dikirim dan saat sapuan. Forum tertutup dihapus 30 hari setelah ditutup, beserta pesannya. Pesan dihapus 30 hari setelah dibuat. Pembacaan juga memfilter batas waktu ini, jadi hasilnya benar walau sapuan belum jalan.

**Batasan yang perlu diketahui.**

- **Tidak ada moderasi.** Tidak ada peran admin atau relawan. Isi yang menyesatkan atau kasar tidak bisa dihapus, kecuali pembuat forum menutupnya.
- Perangkat didaftarkan sendiri. Seseorang dengan banyak perangkat bisa mengirim spam lewat batas per perangkat, dan batas per IP (termasuk 60 pendaftaran per jam per IP) hanya mengurangi risikonya. Satu pihak juga bisa memegang 3 forum per perangkat. Bila penyerang memenuhi 200 forum terbuka satu wilayah, forum yang sudah sepi 24 jam digantikan oleh forum baru, dan forum yang hanya dihidupkan pembuatnya atau perangkat baru tidak diperpanjang. Penyerang yang sabar dengan banyak perangkat berumur lebih dari 1 jam masih bisa menjaga forumnya tetap hidup, dan tidak ada jalur laporan penyalahgunaan.
- Pesan terlihat oleh siapa pun beserta 4 karakter ID perangkat pengirimnya, dan server dapat membacanya.
- Batas laju dan penyaring teks kembar disimpan di memori. Batas reset saat server restart dan hanya berlaku untuk satu instance. Batas per IP bergantung pada `TRUST_PROXY` yang benar di belakang Cloudflare atau reverse proxy. Bila salah, server hanya melihat IP proxy.
- Klien yang memakai sync tidak menerima `mine`. Simpan ID forum dari respons buat, atau pakai GET daftar bertanda tangan.

### Ringkasan SOS

Begitu mendapat internet, HP bisa mengirim UUID SOS ke VPS. Server menghitung setiap UUID sekali, meski beberapa HP mengirimkannya, dan menyimpan wilayah serta waktu penerimaan. Koordinat persis warga dan data kelompok rentan tetap di perangkat dan paket SOS.

Ringkasan publik menghitung SOS yang masuk dalam 24 jam terakhir. Di klien, tampilkan konfirmasi unggahan dan konfirmasi relawan secara terpisah.

### MAGMA dan peringatan

Backend mengambil status gunung api, kejadian letusan, gempa dan potensi tsunami, serta gerakan tanah. Poll status berjalan tiap 3 menit secara bawaan. Permintaan status membaca snapshot SQLite. Cache VAR per gunung berlaku 10 menit. Respons dapat memuat `partial: true` saat salah satu sumber gagal atau `stale: true` saat snapshot sudah melewati masa segar. Data cache dan peringatan disimpan hingga 24 jam.

Set `MAGMA_BASE_URL=https://vsi.esdm.go.id/data` di environment backend. Jika sudah memiliki token, impor nilainya lewat stdin ke database yang dipakai backend. Dari direktori `backend/` di PowerShell:

```powershell
$magmaToken = Read-Host 'MAGMA bearer token' -AsSecureString
[System.Net.NetworkCredential]::new('', $magmaToken).Password | go run ./cmd/server magma-import-token
Remove-Variable magmaToken
```

Jika menjalankan backend dengan Docker, ganti `go run ./cmd/server magma-import-token` dengan `docker compose run --rm -T api magma-import-token` agar token masuk ke volume SQLite yang sama. SQLite menyimpan token sampai kedaluwarsa. Isi `MAGMA_APP_ID` dan `MAGMA_SECRET_KEY` di environment backend bila backend perlu login otomatis.

Backend memberi jarak minimal 5 detik antar-GET dan membatasi satu percobaan login per jam, termasuk saat percobaan gagal. Batas tersimpan di SQLite dan diperpanjang sesuai `Retry-After` saat menerima HTTP `429`. Gunakan satu backend aktif dan satu database persisten per kredensial. `server purge-magma` menghapus snapshot, VAR, dan peringatan. Token dan batas login tetap ada. [Koleksi MAGMA](https://documenter.getpostman.com/view/8106830/2sBY4Mu1rW)

Status bahaya (`GET /api/magma/status`) dan daftar peringatan (`GET /api/alerts`) publik, tanpa tanda tangan. Setiap HP hanya membaca salinan di server, jadi jumlah pengguna tidak menambah panggilan ke MAGMA. Peringatan tetap ditandatangani Ed25519; verifikasi dengan kunci dari `/api/alerts/public-key`. Laporan VAR rinci (`GET /api/magma/var/{code}`) tetap memakai tanda tangan dan hanya untuk perangkat di `MAGMA_ALLOWED_DEVICE_IDS`. Daftar kosong menolak semua perangkat untuk VAR. Pastikan ketentuan kredensial MAGMA mengizinkan data status ditampilkan ke publik.

## Menjalankan lokal

Cara utama memakai Docker Compose, jadi Go tidak perlu terpasang. Dari direktori `backend/`, buat `.env` jika belum ada.

```powershell
if (-not (Test-Path -LiteralPath .env)) {
    Copy-Item -LiteralPath .env.example -Destination .env
}

docker compose run --rm api keygen
```

Salin nilai `DATA_KEY` dan `SIGNING_KEY` dari output ke `.env`. Lalu jalankan server.

```powershell
docker compose up -d --build
docker compose logs -f api
```

| Perintah | Hasil |
| --- | --- |
| `docker compose run --rm api check-data` | Validasi data wilayah. |
| `docker compose run --rm api shelters pending` | Lihat usulan posko. |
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
| `DATA_KEY` | Wajib | Kunci penyegel rahasia kelompok, kode undangan tetap, dan isi pesan forum publik. Tanpa kunci yang sama, data itu tidak bisa dibuka lagi. |
| `SIGNING_KEY` | Wajib | Seed Ed25519 untuk menandatangani peringatan. |
| `MAGMA_BASE_URL` | Kosong | URL HTTPS upstream MAGMA. Isi `https://vsi.esdm.go.id/data` untuk mengaktifkan integrasi. |
| `MAGMA_APP_ID`, `MAGMA_SECRET_KEY` | Opsional | Kredensial untuk login otomatis setelah token tidak tersedia. Backend dapat memakai token yang diimpor tanpa kedua nilai ini. |
| `MAGMA_ALLOWED_DEVICE_IDS` | Kosong | ID perangkat yang boleh membaca laporan VAR rinci. Status dan peringatan publik. Pisahkan dengan koma. |
| `MAGMA_POLL_EVERY` | `3m` | Interval pembaruan MAGMA. Minimum `1m`. |
| `TRUST_PROXY` | `false` | Pakai `true` untuk reverse proxy yang terhubung lewat loopback. Atur proxy agar mengganti `X-Forwarded-For` dengan satu alamat IP klien. Batas per IP (gabung kelompok, forum publik) bergantung pada pengaturan ini. |

Simpan `.env` di luar Git. Pertahankan kedua kunci aplikasi saat mengganti binary pada instalasi yang sudah berjalan.

## Referensi API

Swagger memuat parameter, skema respons, dan kode HTTP untuk 40 operasi.

| Area | Endpoint utama | Akses |
| --- | --- | --- |
| Server | `GET /healthz` | Publik |
| Wilayah | `GET /api/regions`, `GET /api/pack/{slug}`, `GET /api/regions/{slug}/sync`, `GET /tiles/{file}` | Publik, termasuk semua bagian sync (pack, tiles, magma, alerts, closures, forums). |
| Penutupan jalan | `GET /api/regions/{slug}/closures`, `POST /api/regions/{slug}/closures`, `POST /api/regions/{slug}/closures/{closure}/votes` | Baca publik. Lapor dan suara memakai tanda tangan perangkat. |
| Bahaya | `GET /api/magma/status`, `GET /api/alerts`, `GET /api/magma/var/{code}` | Status dan peringatan publik. VAR untuk perangkat di `MAGMA_ALLOWED_DEVICE_IDS`. |
| Kunci peringatan | `GET /api/alerts/public-key` | Publik |
| Perangkat | `POST /api/devices/register` | Tanda tangan dengan kunci P-256 yang sedang didaftarkan. Dibatasi 60 per jam per IP. |
| Kelompok | `/api/groups` dan subroute bergabung, undangan, saklar undangan, `PUT /api/groups/{id}/code` (kode tetap atau berputar), anggota, `kick`, serta riwayat | Tanda tangan perangkat |
| Forum kelompok (keluarga, terenkripsi) | `PUT /api/devices/me/enc-key`, `GET/POST /api/groups/{id}/keys`, `GET/POST /api/groups/{id}/messages` | Tanda tangan perangkat dan keanggotaan |
| Forum publik | `GET/POST /api/regions/{slug}/forums`, `POST /api/forums/{id}/close`, `GET/POST /api/forums/{id}/messages` | Baca publik. Buat, tutup (hanya pembuat), dan kirim pesan memakai tanda tangan perangkat. |
| Posko | `GET/POST /api/groups/{id}/shelters`, `PUT /api/groups/{id}/shelters/{site}`, `POST /api/groups/{id}/shelters/{site}/archive` | Tanda tangan perangkat dan keanggotaan |
| SOS | `PUT /api/regions/{slug}/sos-summaries/{sos}` | Tanda tangan perangkat. Body kosong. |
| Ringkasan SOS | `GET /api/regions/{slug}/sos-summary` | Publik. Mengembalikan `received_last_24h`. |

| HTTP | Arti umum |
| --- | --- |
| `200`, `201`, `204` | Berhasil. `201` untuk kelompok baru. `204` tanpa body. |
| `206` | Sebagian file MBTiles berhasil dikirim sesuai `Range`. |
| `400` | Masukan tidak valid. Body lebih dari 64 KiB juga dijawab `400 bad_body`, server tidak pernah mengirim `413`. Contoh kode: `bad_body`, `bad_cursor`, `bad_limit`, `invalid_code_format`, `bad_forum`, `out_of_region`, `bad_message`. |
| `401`, `403` | `401` untuk tanda tangan atau identitas yang ditolak. `403` untuk akses VAR MAGMA yang ditolak, undangan dan voucher yang tidak valid, undangan yang dimatikan (`invites_disabled`), suara kick yang tidak sah (`nobody_older`, `voter_not_older`), atau menutup forum milik orang lain (`not_forum_owner`). |
| `404` | Wilayah, file, kelompok, posko, atau forum (`forum_not_found`) tidak ditemukan atau tidak dapat diakses. |
| `409` | Konflik seperti tanda tangan terulang, batas kelompok, UUID SOS milik wilayah lain, epoch kunci forum yang tidak dikenal, batas forum publik (`too_many_open_forums`, `region_forum_limit` bila tidak ada forum sepi yang bisa diganti), atau forum yang sudah tertutup (`forum_closed`). |
| `429` | Batas permintaan tercapai, atau teks forum kembar dalam 10 detik (`duplicate_text`). Ikuti header `Retry-After`. |
| `500`, `503` | Gagal diproses oleh server atau integrasi MAGMA sedang tidak tersedia. |

API mengirim kode seperti `{"error":"rate_limited"}`. Pakai nilai `error` untuk memilih pesan di klien.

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

Pisahkan baris dengan newline. Hash harus memakai byte body yang benar-benar dikirim. Untuk contoh implementasi lihat [auth.SignRequest](internal/auth/device.go).

Kode undangan berputar memakai rumus berikut. `secret` adalah `secret` kelompok yang sudah didekode dari Base64 (32 byte). Ambil enam kelompok 5 bit dari 30 bit terbawah empat byte pertama HMAC. Alfabetnya `ABCDEFGHJKLMNPQRSTUVWXYZ23456789`. Kode berlaku untuk periode sekarang dan sebelumnya.

```
window  = floor(unix / 600)
mac     = HMAC-SHA256(secret, uint64_be(window))
n       = uint32_be(mac[0:4])
code[i] = ALPHABET[(n >> (5 * (5 - i))) & 31]   untuk i = 0..5
```

Voucher offline memakai tanda tangan perangkat anggota atas pesan berikut. Perangkat baru harus mengunggah voucher dalam 72 jam. Voucher ditolak bila perangkat baru dikeluarkan dari kelompok setelah waktu `ts`.

```
tel-iseng-v1
join
<group id>
<new device id>
<unix ts>
```

Kunci enkripsi forum diikat ke identitas dengan tanda tangan ECDSA atas pesan berikut. Klien wajib memeriksa bahwa SHA-256 `pubkey` anggota menghasilkan `device_id` dan bahwa `enc_sig` valid sebelum membungkus kunci grup. Dengan begitu server tidak bisa menukar kunci.

```
tel-iseng-v1
enc-key
<device id>
<base64 enc_pub>
```

Format yang dipakai tes ([chat_test.go](internal/routes/chat_test.go)) dan disarankan untuk klien:

```
kek     = HKDF-SHA256(X25519(my_priv, their_pub), info = "tel-iseng-v1 group-key <group id> <epoch>")
wrapped = nonce(12) || AES-256-GCM(kek, group_key)
aad     = "tel-iseng-v1\nmsg\n<group id>\n<epoch>\n<sender>\n<client_id>"
message = AES-256-GCM(group_key, nonce, plaintext, aad)
```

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

Buat `.env` VPS dengan mengacu pada [daftar konfigurasi](#konfigurasi) sebelum menjalankan `serve`. Pakai `./server keygen` untuk instalasi baru. Gunakan HTTPS pada reverse proxy dan cek `GET /healthz` setelah proses aktif. Produksi memakai domain `tel-iseng.my.id` lewat Cloudflare, jadi cek `https://tel-iseng.my.id/healthz` setelah deploy.

| Perintah pengelola server | Hasil |
| --- | --- |
| `./server check-data` | Validasi JSON wilayah, titik, kontak, GeoJSON rute, dan zona bahaya. |
| `./server shelters pending` | Lihat usulan posko beserta detail untuk ditinjau. |
| `./server shelters publish <id>` | Terbitkan usulan ke paket wilayah. |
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

Tes mencakup verifikasi tanda tangan, undangan dan voucher, saklar undangan, kode 6 karakter (jendela 10 menit, kode tetap, normalisasi), aturan suara kick berdasarkan anggota yang lebih lama, batas percobaan gabung per perangkat, IP, dan kelompok, forum terenkripsi dan rotasi kunci, forum publik (validasi, idempotensi, cursor, pembersihan, pesan tersegel, batas laju), bagian forums di sync, publikasi dan pengarsipan posko, deduplikasi SOS, pembaruan versi paket, unduhan parsial MBTiles, sinkronisasi ringan dan gzip, zona bahaya, siklus penutupan jalan, respons sesuai OpenAPI, dan cache MAGMA dengan server tiruan.
