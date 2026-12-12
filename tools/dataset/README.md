# Pengumpul dataset posko Tel-Iseng / SIAGA

Alat Python 3 (hanya library standar) untuk mengumpulkan data publik asli yang nanti dipakai melatih model peringkat posko, titik kumpul, dan barak pengungsian. Wilayah awal: `magelang-sleman`, bbox `[110.15, -7.85, 110.6, -7.35]` (lon_min, lat_min, lon_max, lat_max), gunung Merapi (kode MER).

Alat ini berjalan di Windows dan di homelab (`python3`, tanpa `pip`). Semua hasil masuk ke satu file SQLite. Folder `data/` dan `*.db` masuk `.gitignore` dan tidak boleh di-commit.

## Cara pakai

Jalankan dari folder `tools/dataset`:

```
python -m dataset check-terms
python -m dataset collect all --dry-run
python -m dataset collect sleman
python -m dataset collect usgs
python -m dataset collect bmkg
python -m dataset collect diy
python -m dataset collect osm --osm-pbf /jalur/ke/magelang-sleman.osm.pbf
python -m dataset stats
python -m dataset export-csv places --out places.csv
```

Perintah:

| Perintah | Fungsi |
| --- | --- |
| `collect <sumber\|all>` | Ambil data. Opsi: `--max-requests N` (default 200 per run), `--dry-run`, `--osm-pbf PATH` atau env `DATASET_OSM_PBF`, `--region`, `--bbox`, `--buffer-deg`, `--refresh`, `--offline` (hanya parse cache, tanpa jaringan), `--allow-restricted`, `--allow-host HOST` (menimpa daftar host terblokir untuk HOST itu saja), `--min-interval`, `--base-url SUMBER=URL` |
| `stats` | Jumlah baris per tabel dan sumber, waktu run terakhir, lisensi |
| `export-csv <tabel> [--out FILE]` | Ekspor tabel ke CSV (kolom `body` di `raw_fetch` tidak diekspor) |
| `check-terms` | Cetak lisensi dan atribusi yang harus tampil di aplikasi, plus daftar sumber yang diblokir |

Opsi global: `--db FILE` atau env `DATASET_DB` (default `tools/dataset/data/dataset.db`), `-v` untuk log.

`collect all` hanya menjalankan sumber yang boleh jalan: `osm` dilewati bila tidak ada `--osm-pbf`, dan sumber terbatas (`gvp`) dilewati tanpa `--allow-restricted`.

`--dry-run` tidak mengirim request apa pun (termasuk robots.txt). Perintah ini mencetak URL pertama tiap sumber dan menandai apakah sudah ada di cache. Permintaan lanjutan (halaman berikutnya) baru diketahui saat run sungguhan.

### Kode keluar

| Kode | Arti |
| --- | --- |
| 0 | Sukses |
| 1 | Galat umum (HTTP 4xx, batas volume terlampaui, parse gagal) |
| 2 | Salah pemakaian (argumen tidak valid) |
| 3 | Ditolak: robots.txt, sinyal `ai-train=no`, host di daftar terblokir, atau sumber terbatas tanpa `--allow-restricted` |
| 4 | Batas `--max-requests` tercapai. Respons dan baris yang sudah diambil tersimpan per halaman, jadi run berikutnya melanjutkan dari cache tanpa mengulang request |
| 5 | Host ditutup: circuit breaker terbuka (3 kegagalan beruntun) atau host masih diblokir dari run sebelumnya (`Retry-After` panjang) |
| 6 | Sumber belum dikonfigurasi (misalnya `osm` tanpa `--osm-pbf`) |

Untuk `collect all`, kode keluar adalah kode terbesar dari semua sumber.

## Sumber yang diimplementasikan

| Sumber | Isi | Tabel | Lisensi | Catatan |
| --- | --- | --- | --- | --- |
| `osm` | Titik assembly_point, shelter, sekolah, tempat ibadah, balai, rumah sakit, kantor pemerintah, stadion, lapangan, taman, dan sel jalan (jumlah dan panjang ruas per kelas jalan, sel 0,05 derajat) | `places`, `road_cells` | ODbL 1.0 | Membaca file PBF lokal, nol request eksternal |
| `sleman` | Geoportal Sleman (BPBD): barak pengungsian, titik kumpul, EWS, jalur evakuasi, KRB I/II/III Merapi | `places`, `hazard_zones` | Tidak dinyatakan pemilik | Jeda 3 detik, ambil sekali (snapshot 2020) |
| `diy` | Titik bencana 2025 BPBD DIY (ArcGIS FeatureServer, dipaging) | `events` | Tidak dinyatakan | Teks bebas dan jumlah personel tidak disimpan |
| `usgs` | Katalog gempa USGS ComCat (bbox + buffer, default 2 derajat, M2,5 ke atas, sejak 1900) | `events` | Domain publik | Cek `count` dulu, paging per tahun bila lebih dari satu halaman, tolak di atas 20000 |
| `bmkg` | Feed gempa BMKG: terbaru, M5,0+, dirasakan | `events` | Wajib kredit BMKG | Hanya jendela bergulir, jadi ini arsip maju: jalankan berkala. Dedup pada `DateTime`+`Coordinates` |
| `gvp` | Smithsonian GVP: titik gunung Merapi dan 112 catatan erupsi | `places`, `events` | Belum terverifikasi | TERBATAS, lihat di bawah |
| `elevation` | Tile SRTM 1 detik busur (`S08E110`, sekitar 12 MB gzip) dari AWS Terrain Tiles. Mengisi `places.elevation_m` bila kosong, dan menyimpan `dem_elevation_m` serta `dem_slope_deg` di `tags_json` | `places` (update) | Domain publik (NASA SRTM) | Jalankan setelah sumber yang mengisi `places`. Tile masuk cache `raw_fetch`, jadi run berikutnya tanpa request. SRTM adalah model permukaan: kanopi dan bangunan menambah beberapa meter |

### Sumber `elevation`

Satu tile 1x1 derajat dibaca dengan `dataset/dem.py` (hanya `struct`, interpolasi bilinear, nilai kosong -32768 menghasilkan `None`). Kemiringan dihitung dari selisih tengah pada jarak satu sel (sekitar 30 m). Nilai elevasi OSM (`ele`) tidak ditimpa, nilai DEM tetap dicatat di `tags_json.dem_elevation_m` untuk perbandingan. Run pertama: 270 tempat Sleman, tanpa yang di luar tile. Elevasi 167 sampai 1098 m, kemiringan rata-rata 4,3 derajat. Bunker Kaliadem berada di 1097 m, sesuai lereng selatan Merapi. Wilayah yang melewati batas tile (bbox di luar `S08E110`) mengunduh tile tambahan secara otomatis.

### Sumber `osm` dan PBF di homelab

Ekstrak PBF hasil Geofabrik ada di homelab (`~/.local/share/tel-iseng/valhalla/src/magelang-sleman.osm.pbf`, 71 MB, hanya baca). Cara paling aman dan tanpa request eksternal: salin folder `tools/dataset` ke homelab, lalu jalankan di sana:

```
nice -n 10 python3 -m dataset --db ~/dataset.db collect osm --osm-pbf ~/.local/share/tel-iseng/valhalla/src/magelang-sleman.osm.pbf
```

Pembaca PBF ditulis sendiri (`dataset/pbf.py`, hanya `zlib` dan `struct`). Perkiraan waktu beberapa menit dan memori kira-kira 200 MB. PBF harus bertanda `Sort.Type_then_ID`, kalau tidak, run ditolak. Posisi jalur (way) adalah rata-rata koordinat simpulnya. Relation tidak dibaca. Kapasitas diambil dari angka di depan teks (`200 orang` menjadi 200), dicatat dengan `capacity_source = osm:capacity`, `capacity_verified = 0`, dan satuannya tidak diketahui. Elevasi dari tag `ele` hanya diterima bila -10 sampai 4000 m (koma ribuan seperti `1,200` dibaca 1200), kapasitas bila di bawah 100000. Nilai di luar itu dibuang dan ditandai `ele_unparsed` atau `capacity_unparsed`. Tanggal snapshot PBF tidak diketahui (header tanpa timestamp replikasi).

Batas volume: `max_places` (50000) dan `max_road_cells` (10000). Bila terlampaui, run ditolak dan tidak ada yang ditulis.

### Sumber terbatas: `gvp`

`volcano.si.edu` menetapkan `Content-Signal: ai-train=no` dan reservasi hak UE. Dataset ini untuk melatih model, jadi `gvp` tidak jalan kecuali memakai `--allow-restricted`, dan sebaiknya setelah ada izin tertulis dari GVP. Host WFS (`webservices.volcano.si.edu`) tidak punya robots.txt, namun sinyal di host utama tetap dianggap berlaku. Baris yang tersimpan memuat lisensi `UNVERIFIED` di kolom `license`.

## Sumber yang tidak dipakai (diblokir atau belum disetujui)

Daftar ini juga dicetak oleh `check-terms`.

- `overpass-api.de`: robots.txt melarang `/api/` dan kebijakan pemakaian menolak aplikasi. Tidak diakses. Tidak perlu karena PBF lokal sudah cukup.
- `overpass.private.coffee`: backend rusak saat riset. Instans Overpass berkunci/berbayar: perlu daftar dan kunci, tidak dipakai.
- `api.open-meteo.com`: robots.txt `Disallow: /`. Elevasi diambil dari tile SRTM (sumber `elevation`).
- `dataonline.bmkg.go.id`: unduhan gempa historis perlu akun dan login. Tidak dicoba. `www.bmkg.go.id/api/*` dilarang robots.txt.
- Katalog PDF BMKG (gempa merusak 1821-2025, 49 MB, dan tsunami, 11 MB): perlu izin unduh eksplisit dari pengguna, ekstraksi tabel belum teruji.
- `magma.esdm.go.id`, `vsi.esdm.go.id`, `geoportal.esdm.go.id`: robots.txt `Disallow: /`. Data KRB resmi PVMBG, tingkat aktivitas, dan radius evakuasi diblokir. Jalur yang tersisa adalah surat permintaan resmi ke PVMBG/BPPTKG.
- `gis.bnpb.go.id`, `dibi.bnpb.go.id`, `data.bnpb.go.id`: `ai-train=no`. Perlu izin tertulis BNPB.
- `data.boyolali.go.id`, `geoportal.boyolali.go.id`: `ai-train=no`. Minta langsung ke BPBD Boyolali.
- `data.jatengprov.go.id`: sertifikat TLS dicabut, tidak dilewati. `tanahair.indonesia.go.id`: HTTP 403 untuk User-Agent kami, tidak dilewati.
- `geoportal.magelangkab.go.id`: tidak ada layer posko atau bahaya. Klaten: tidak ada daftar posko, dan XLSX kejadian bencana butuh unduhan yang disetujui pengguna dan Crawl-Delay 10 detik, jadi belum diambil.
- `data.slemankab.go.id` (CKAN) dan `data.go.id`: hanya statistik agregat tanpa koordinat, dan `/api/` dilarang.
- Feed cuaca CAP BMKG (`/alerts/nowcast`): tidak diimplementasikan, hanya peringatan aktif tanpa riwayat.

Data posko bernilai tinggi untuk Magelang, Klaten, dan Boyolali tidak ditemukan di sumber yang boleh diakses. Satu-satunya daftar barak berkoordinat dan berkapasitas adalah layer Sleman (52 barak, hanya 12 yang punya kapasitas). Model perlu penanganan kapasitas kosong (imputasi atau penanda).

## Aturan sopan (PoliteClient)

Semua request lewat `dataset/http.py`:

- User-Agent `tel-iseng-dataset/1.0 (disaster preparedness research; +https://tel-iseng.my.id)`, tanpa cookie, tanpa Referer, tanpa data pribadi. Env `DATASET_USER_AGENT` dapat menggantinya (harus satu baris dan memuat `tel-iseng`, mis. dengan tambahan kontak `+mailto:`).
- Jeda minimal 2 detik per host (CLI tidak mengizinkan di bawah itu), dihitung dari akhir respons sebelumnya. Waktu akhir request terakhir per host disimpan di tabel `host_state`, jadi jeda juga berlaku antar run yang dijalankan berurutan. Sumber dapat menaikkan jeda sesuai batas yang terdokumentasi (Sleman dan DIY 3 detik), dan `Crawl-delay` di robots.txt ikut dihormati.
- Batas total request per run (`--max-requests`). Retry, robots.txt, dan setiap lompatan redirect ikut dihitung.
- robots.txt dicek per host dan di-cache (juga di tabel `raw_fetch`, 24 jam). Path yang dilarang ditolak tanpa dikirim. Bila robots.txt 401/403/5xx/kosong/tidak terbaca, host dianggap terlarang total. 404 dianggap bebas. Baris `Content-Signal: ... ai-train=no` membuat host ditolak.
- Timeout 30 detik. Retry maksimum 3 kali untuk 429, 5xx, dan galat jaringan, dengan exponential backoff plus jitter. `Retry-After` dihormati. Bila lebih dari 300 detik, run berhenti dan host diblokir sampai waktu itu lewat (disimpan di `host_state.blocked_until`), juga untuk run berikutnya.
- Circuit breaker per host: setelah 3 kegagalan beruntun (setiap percobaan gagal dihitung), host ditutup selama 15 menit. Penutupan disimpan di `host_state`, jadi run baru langsung sesudahnya tidak menyentuh host itu (kode keluar 5).
- Daftar host terblokir (`BLOCKED_HOSTS` di `dataset/sources/__init__.py`, sama dengan daftar di atas) dicek pada setiap request dan setiap lompatan redirect. `--base-url` ke host itu ditolak (kode keluar 3) kecuali dengan `--allow-host HOST` yang eksplisit. Pencocokan memakai nama host persis.
- Conditional GET: `ETag` dan `Last-Modified` disimpan di `raw_fetch` dan dikirim sebagai `If-None-Match` dan `If-Modified-Since`. Jawaban 304 memakai body dari cache.
- Cache body dikunci oleh URL dan SHA-256 body. Respons yang masih segar (TTL per sumber, default 24 jam, BMKG 60 detik) tidak menyentuh jaringan sama sekali. `--refresh` memaksa validasi ulang.
- Redirect tidak diikuti otomatis. Tiap lompatan dicek ulang (robots, jeda, batas, daftar terblokir). Lompatan lintas host ditolak (`RedirectRefused`) kecuali host tujuan ada di `allowed_redirect_hosts` klien. Setiap lompatan lintas host (ditolak atau diizinkan) dicatat di `client.redirect_log` dan dicetak CLI ke stderr. Bila diizinkan, URL akhir disimpan di `raw_fetch.final_url` supaya asal data tidak tertukar. Lompatan https ke http ditolak. Maksimum 3 lompatan.
- Body maksimum 64 MB per respons, dihitung pada ukuran terkompresi dan juga setelah dekompresi gzip (bom gzip ditolak).
- `--offline` memakai cache saja dan menolak (`OfflineMiss`) URL yang belum pernah diambil. Berguna untuk mem-parse ulang setelah perbaikan parser tanpa request baru.

## Skema database

SQLite dalam mode WAL. Versi skema ada di tabel `meta` (`schema_version`). Semua upsert idempoten pada `(source, source_id)`, jadi menjalankan ulang tidak menggandakan baris.

| Tabel | Kolom |
| --- | --- |
| `raw_fetch` | id, source, url, fetched_at, status, etag, last_modified, sha256, body (BLOB), path, fetch_seq, final_url, redacted. Unik pada (url, sha256) |
| `places` | id, source, source_id, kind, role, name, lat, lng, elevation_m, capacity, capacity_unit, capacity_source, capacity_verified, facilities_json, address, tags_json, fetched_at, first_seen, snapshot_date, duplicate_of, license |
| `hazard_zones` | id, source, source_id, name, kind, geometry_json, props_json, fetched_at, license |
| `events` | id, source, source_id, type, hazard, start_ts, end_ts (epoch detik UTC), start_date, ts_precision, lat, lng, magnitude, mag_type, depth_km, region, props_json, event_group_id, fetched_at, license |
| `road_cells` | cell_id, lat, lng, highway_counts_json, fetched_at, source, license |
| `host_state` | host, blocked_until (epoch), reason, last_end (epoch) |
| `sources` | source, url, license, attribution, terms_note, last_run, rows |
| `meta` | key, value |

Kolom tambahan skema versi 2 (database lama dimigrasikan otomatis saat dibuka, termasuk menyensor ulang `raw_fetch`):

- `places.role`: peran kanonis `shelter` (barak, shelter), `assembly` (titik kumpul, assembly_point), `siren` (EWS), `facility` (sisanya, mis. sekolah). Pakai kolom ini, bukan `kind`, untuk memilih kandidat posko. EWS adalah sirene, bukan tempat berlindung.
- `places.first_seen` tidak berubah saat upsert ulang, `fetched_at` selalu diperbarui. `snapshot_date` adalah tahun atau tanggal data sumber (Sleman: `2020`), bukan tanggal pengambilan.
- `places.capacity_unit`, `capacity_source`, `capacity_verified`: kapasitas selalu belum terverifikasi (0). Di layer Sleman, 11 dari 12 nilai persis 300, jadi nilai itu cenderung angka bawaan, bukan hasil ukur. Anggap kapasitas sebagai data kosong untuk pelatihan, atau imputasi dengan penanda eksplisit.
- `places.duplicate_of`: id baris kanonis bila nama (tanpa beda huruf besar) dan koordinat (dibulatkan 5 desimal) sama dalam satu sumber. Saring `duplicate_of IS NULL` sebelum menghitung. Dua titik kumpul bernama `Dusun Ngentak` berkoordinat berbeda, jadi bukan duplikat.
- `events.hazard`: taksonomi bahaya bersama (`earthquake`, `flood`, `landslide`, `extreme_weather`, `fire`, `volcanic_eruption`, `explosion`, `structural_collapse`, `accident`, `drought`, `other`). `type` tetap berisi nilai sumber yang dinormalisasi (huruf kecil, garis bawah).
- `events.event_group_id`: gempa dari sumber berbeda dianggap kejadian yang sama bila selisih waktu paling lama 120 detik dan jarak paling jauh 100 km, satu baris per sumber per grup. Hitung kejadian dengan `COUNT(DISTINCT event_group_id)`, bukan `COUNT(*)`, agar gempa USGS dan BMKG tidak terhitung ganda.
- `events.mag_type`: jenis magnitudo (`mb`, `mww`, dst.). BMKG tidak menyebutkannya, jadi diisi `unspecified`, dan magnitudo BMKG dengan USGS tidak boleh dibandingkan langsung.
- `events.ts_precision` dan `start_date`: `second` (USGS, BMKG), `minute` (DIY dengan jam), `day` (DIY tanpa jam atau `00:00`, yang berarti jam tidak diketahui, 24,5% baris). Untuk `day`, `start_ts` hanyalah tengah malam WIB, jadi gunakan `start_date` (tanggal lokal WIB untuk DIY, UTC untuk USGS dan BMKG) dan jangan menurunkan tanggal UTC dari `start_ts`.
- `road_cells.license` dan `places.license` membawa pemberitahuan lisensi (ODbL untuk OSM) ke CSV.

Kolom `source_id` di `hazard_zones` dan `events`, serta `props_json` di `hazard_zones`, `path`, dan `fetch_seq` di `raw_fetch`, adalah tambahan dari rancangan awal agar upsert idempoten dan urutan cache stabil.

`kind` pada `places` antara lain: `assembly_point`, `shelter`, `barak`, `titik_kumpul`, `ews`, `community_centre`, `townhall`, `government_office`, `public_building`, `school`, `place_of_worship`, `hospital`, `clinic`, `stadium`, `sports_centre`, `pitch`, `park`, `volcano`. Objek OSM yang cocok dengan beberapa kategori disimpan sekali dengan kategori utama, sisanya di `tags_json.also_kinds`. Node dan way untuk lokasi yang sama belum didedup.

`kind` pada `hazard_zones`: `krb_1`, `krb_2`, `krb_3`, `evacuation_route`.

Poligon KRB bersarang, bukan saling lepas: titik di KRB III juga berada di dalam KRB II dan KRB I. Ambil zona terdalam (poligon dengan nomor tertinggi yang memuat titik). Dua dari 52 barak berada di dalam krb_2 dan krb_3 sekaligus. Peta KRB dari Sleman bisa terpotong di batas Kabupaten Sleman. Jangan menganggapnya mencakup lereng Magelang, Klaten, dan Boyolali sebelum diperiksa terhadap sumber PVMBG.

## Privasi

Tidak ada data pribadi yang disimpan. Filter di `store.py` membuang kunci seperti `phone`, `email`, `contact`, `website`, `penjaga`, `petugas`, serta nilai yang berbentuk email atau nomor telepon, sebelum menulis ke tabel, termasuk di `name` dan `address`. Layer EWS Sleman membuang kolom `penjaga` (nama orang). Layer DIY hanya menyimpan kolom whitelist. Isi mentah `raw_fetch.body` disensor dengan aturan yang sama sebelum disimpan (kunci terlarang dibuang, nilai berbentuk email atau telepon diganti `null`, dan kolom teks bebas DIY seperti `ket_detail`, `tindak_ljt`, `rekomendas`, `pngn_akhir`, `sdm_libat`, `keterangan`, `remark` dibuang). Kolom `redacted = 1` menandai baris yang disensor, dan `sha256` tetap hash dari body asli. Nama kolom itu masih muncul di metadata skema ArcGIS (daftar `fields`) tetapi tanpa isinya. Cadangan database yang dibuat sebelum migrasi ke versi 2 masih memuat body lama yang belum disensor: simpan di luar repo atau hapus. Ekspor CSV mengawali sel teks yang dimulai `=`, `+`, `-`, `@` dengan tanda petik tunggal agar tidak terbaca sebagai rumus. Penyaring ini bersifat jaring pengaman, bukan jaminan: nama tempat yang memuat nama orang tetap lolos, jadi periksa sebelum data dipublikasikan.

## Lisensi dan atribusi

`check-terms` mencetak kutipan yang harus tampil di aplikasi:

- OSM: `(c) OpenStreetMap contributors`, tersedia di bawah ODbL 1.0, tautan https://www.openstreetmap.org/copyright. Basis data turunan (dataset ini) harus dibagikan di bawah ODbL (share-alike). Karya yang dihasilkan (keluaran model, tampilan aplikasi) cukup atribusi. Pembacaan ini belum diverifikasi lewat halaman OSMF terpisah.
- BMKG: wajib mencantumkan BMKG sebagai sumber (kolom `license`: `No formal open licence, credit BMKG`). Batas resmi 60 request per menit per IP. Tidak ada lisensi terbuka formal: konfirmasi ke PPID BMKG sebelum dataset turunan dipublikasikan.
- USGS: domain publik, kredit dianjurkan.
- BPBD Sleman dan BPBD DIY: lisensi tidak dinyatakan. Dapatkan konfirmasi tertulis sebelum redistribusi atau publikasi model (kontak institusi BPBD Sleman: bpbd@slemankab.go.id).
- GVP: belum terverifikasi dan terbatas, lihat di atas.

## Tes

```
python -m unittest discover
```

Tes memakai server `http.server` lokal sebagai pengganti server asli, dan waktu palsu untuk jeda dan backoff, jadi tidak ada request keluar. Cakupan: jeda per host (dihitung dari akhir respons dan lintas run), `Retry-After` dan circuit breaker yang bertahan antar run, backoff, maksimum retry, robots.txt (larang, cache, crawl-delay, `ai-train=no`), circuit breaker, conditional GET 304, cache dan dedup hash, batas request, redirect lintas host (ditolak, diizinkan, ke host terblokir), daftar host terblokir, bom gzip, sensor `raw_fetch` dan migrasi skema, cache yang tetap tersimpan saat run gagal di tengah, upsert idempoten, ekspor CSV aman rumus, filter privasi, parser tiap sumber, pembaca PBF (file PBF kecil dibuat oleh `tests/pbf_builder.py`), dan CLI beserta kode keluarnya.

Fixture di `tests/fixtures` dipangkas dari respons asli hasil riset (nilai contoh BMKG, USGS Mertoyudan 2016, Barak Gayam, Titik Kumpul Ngandong 2, EWS Kalitengah Lor, erupsi Merapi 2006 dan 2010). Beberapa baris pelengkap dibuat sendiri untuk menguji kasus tepi (di luar bbox, kapasitas kosong, tahun SM, nama penjaga fiktif) dan memakai ID berawalan `fixture-` atau nilai jelas fiktif. Tes regresi di `tests/test_hardening.py` memakai bentuk data asli yang dipangkas (`>20 km`, kapasitas kosong, ` ` dan `-` sebagai nilai kosong, `00:00`, `objectid` huruf kecil, `DateTime` tanpa offset). Bentuk JSON-nya mengikuti dokumentasi layanan, tetapi belum dicocokkan ulang dengan satu respons langsung baru.

## Batasan yang diketahui

- Sumber `sleman`, `diy`, `usgs`, dan `bmkg` sudah dijalankan langsung sekali. Sumber `osm` belum pernah dijalankan pada PBF asli (pembaca PBF hanya teruji dengan `tests/pbf_builder.py`), jadi hasil `places` dan `road_cells` dari OSM belum terverifikasi.
- Layer DIY memakai `objectid` huruf kecil (dikenali). Bila tidak ada, ID diturunkan dari hash atribut tanpa kolom teks bebas.
- Belum ada label (kebenaran dasar) untuk melatih peringkat posko, dan fitur yang ada masih sedikit: elevasi dan kemiringan sudah ada dari SRTM (sumber `elevation`), kapasitas hanya 12 dari 52 barak dan nilainya hampir selalu 300, jalan dan fasilitas (`road_cells`, hasil `osm`) belum dijalankan, tidak ada jarak sungai atau lahar, dan kepadatan penduduk. Semua posko berada di Sleman, jadi Magelang, Klaten, dan Boyolali tidak punya posko, poligon KRB, atau label kejadian. Tentukan dulu label (penilaian pakar berpasangan, tingkat penetapan BNPB/BPBD, atau skor keterpaparan simulasi) sebelum menambah data.
- Elevasi hampir tidak ada di OSM (59 node dengan `ele`), jadi fitur ketinggian dan kemiringan memakai SRTM (sumber `elevation`).
- Tidak ada data riwayat kejadian bencana untuk Magelang, Klaten, dan Boyolali.
