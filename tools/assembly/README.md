# assembly: generator titik kumpul sendiri

Alat ini menghitung usulan titik kumpul (assembly point) untuk SIAGA dari data yang lisensinya jelas, supaya aplikasi tidak bergantung pada dataset pihak ketiga yang butuh izin. Wilayah: `magelang-sleman`, bbox `[110.15, -7.85, 110.6, -7.35]` (lon_min, lat_min, lon_max, lat_max).

Semua titik keluaran berstatus `verified: false`. Ini usulan hasil hitungan, bukan penetapan resmi BPBD.

## Sumber data dan lisensi

| Data | Sumber | Lisensi |
| --- | --- | --- |
| Tempat, jalan, sungai, bangunan, nama dusun | OpenStreetMap (ekstrak PBF lokal dan `osm.db` dari kolektor) | ODbL 1.0 |
| Elevasi dan lereng | SRTM 1 arc-second, tile `S08E110` | domain publik (NASA/USGS) |
| Fakta bahaya Merapi | `tools/ranking/backtest/merapi_facts.json`, tiap fakta punya URL sumber | rujukan publikasi, tidak disalin |

Atribusi wajib ada di setiap keluaran:

```
(c) OpenStreetMap contributors, ODbL 1.0, https://www.openstreetmap.org/copyright
```

Basis data turunan (`titik_kumpul.geojson`, `titik_kumpul_pack.json`) berlisensi ODbL 1.0. Syarat share-alike berlaku untuk basis data turunan, dan karya yang diproduksi dari data ini (misalnya tampilan di aplikasi) cukup mencantumkan atribusi.

### Yang sengaja tidak dipakai

Layer Geoportal Sleman dan BPBD DIY tidak punya lisensi yang jelas. Layer itu tidak dipakai sebagai masukan dan tidak muncul di keluaran, README, fixture, maupun data uji. Data tersebut hanya dibaca oleh perintah `evaluate`, untuk satu tujuan: metrik lokal "berapa persen titik resmi yang juga dipilih generator". Perintah itu hanya mencetak angka agregat, tidak menulis berkas apa pun.

## Cara pakai

Jalankan dari folder `tools/assembly`. Di Windows pakai `py -3`.

```
py -3 -m assembly extract-dem
py -3 -m assembly build
py -3 -m assembly report
py -3 -m assembly evaluate --reference-db ../dataset/data/dataset.db
py -3 -m unittest discover -s tests -t .
```

- `extract-dem`: mengekstrak tile SRTM dari cache `raw_fetch` di `dataset.db` ke `data/S08E110.hgt`. Sekali saja, tanpa jaringan. Hanya tabel `raw_fetch` yang dibaca.
- `build`: opsi `--pbf --osm-db --dem --facts --out`, plus `--min-spacing` dan `--min-score` untuk percobaan. Waktu jalan sekitar 2 menit, hampir semuanya untuk membaca PBF dengan Python murni.
- `report`: ringkasan build terakhir.
- `evaluate`: metrik lokal terhadap titik referensi resmi, hanya angka agregat.

Hanya pustaka standar Python. Pembaca PBF dan elevasi diimpor dari paket `tools/dataset` (`dataset.pbf`, `dataset.dem`, `dataset.sources.osm.classify`), bukan disalin.

`data/` dan `out/` ada di `.gitignore` lokal folder ini. Gunakan `git check-ignore -v tools/assembly/out` untuk memastikan sebelum commit.

## Tahap

1. **Kandidat.** Tempat OSM yang realistis untuk berkumpul: `leisure=pitch|stadium|sports_centre|park|playground`, `landuse=grass|recreation_ground|village_green`, `amenity=school` (halaman), balai warga, balai desa, bangunan publik atau kantor pemerintah, tempat ibadah, `tourism=camp_site`. Titik OSM `emergency=assembly_point` selalu masuk sebagai kandidat dan ditandai `source_tag`. Luas poligon dihitung dari PBF (rumus shoelace pada proyeksi equirectangular lokal). Titik tanpa poligon punya luas `null` dan kena penalti skor, luas tidak dikarang. Rumah sakit dan klinik hanya dipakai sebagai fitur informasi (jarak).
2. **Fitur bahaya.** Jarak ke puncak Merapi (simpul volcano OSM, diverifikasi nama dan jaraknya terhadap posisi puncak yang dikenal, bukan nilai hardcode), jarak ke sungai (`waterway=river|stream|canal`), elevasi dan lereng SRTM, beda tinggi terhadap sungai terdekat, jarak ke bangunan `building:levels >= 3`.
3. **Akses.** Jarak ke jalan kelas residential atau lebih baik, jarak ke rumah sakit atau klinik (informasi saja).
4. **Penolakan keras**, terpisah dari skor. Alasan dicatat satu per satu di `run_report.json`.
5. **Skor** aditif 0 sampai 1. Bobot dan ambang ada di `assembly/config.py` (`PARAMS`), tiap nilai bertanda `assumption` atau `sourced:<id fakta>`. Daftar lengkap ikut tercetak di `run_report.json` bagian `parameters`.
6. **Seleksi** greedy non-maximum suppression: urut skor, jarak antar titik minimal `min_spacing_m`, titik `emergency=assembly_point` dikecualikan dari jarak minimum.
7. **Kapasitas dan nama**, lalu keluaran dan laporan cakupan.

## Penolakan keras

| Kode | Aturan | Dasar |
| --- | --- | --- |
| `summit_exclusion` | jarak ke puncak < 10 km, atau < 15 km pada sektor selatan dan barat | `sourced:z1,z4` untuk jarak historis. Batas sudut sektor adalah asumsi model. |
| `pdc_river_corridor` | < 300 m dari sungai hulu Merapi dan masih dalam jangkauan awan panas sungai itu (Gendol 16 km, lainnya 8 km) | `sourced:r1,r2,e3,e6` untuk jangkauan, 300 m adalah asumsi |
| `in_lahar_river_buffer` | < 100 m dari sungai hulu Merapi (Gendol, Kuning, Boyong, Krasak, Bedog, Code, Opak, Pabelan, Blongkeng, Senowo, Putih, Lamat, Apu, Woro, Bebeng, Trising) | asumsi, arah dari `l3` dan `k1` |
| `in_river_buffer` | < 25 m dari sungai, anak sungai, atau kanal | asumsi |
| `slope_too_steep` | lereng SRTM >= 15 derajat | asumsi (proksi longsor) |
| `centroid_outside_polygon` | titik pusat poligon jatuh di luar poligon | menjaga titik tetap di lahan |
| `area_below_min` | lahan < 1000 m2, atau footprint bangunan < 150 m2 | asumsi |
| `area_above_max` | lahan > 250000 m2 (pusat area besar bukan lokasi kumpul yang andal) | asumsi |
| `kind_area_required` | tempat ibadah, kantor, gedung publik, taman kanak-kanak, bangunan penampung wajib punya luas dan melewati ambang jenisnya | asumsi |
| `no_demand_nearby` | kurang dari 5 bangunan OSM dalam radius 500 m | asumsi |
| `no_road_access` | jalan kelas residential atau lebih baik lebih jauh dari 1000 m | asumsi |

Titik `emergency=assembly_point` dikecualikan dari aturan luas, kebutuhan, dan akses, tetapi tetap kena aturan bahaya (puncak, sungai, lereng).

Sektor puncak skenario Awas 2010 sampai 20 km (`z3`) diberi peringatan jika berada di luar zona penolakan. Keluaran mencatat sektor model dan batas jaraknya. Skenario historis ini tidak mewakili informasi bahaya terkini.

## Skor

Delapan komponen, tiap komponen di 0 sampai 1, dibobot di `config.PARAMS["weights"]`: kesesuaian jenis (0,20), luas (0,20), jarak sungai (0,14), jarak puncak (0,14), kebutuhan atau jumlah bangunan sekitar (0,12), lereng (0,08), akses jalan (0,08), bangunan bertingkat (0,04). Semua bobot adalah asumsi.

Komponen jarak puncak memakai selisih jarak titik dari batas eksklusi pada sektornya.

Luas tidak diketahui memberi skor luas 0,25. Footprint bangunan (bukan halaman) diberi skor luas maksimum 0,7 karena tidak menceritakan halamannya.

## Kapasitas

- Tag OSM `capacity` dipakai jika jenis lokasinya sesuai. Jika luas diketahui, nilai tag juga harus masuk dalam perkiraan kapasitas dari luas. Tag sekolah dan tempat ibadah diabaikan karena dapat berarti jumlah murid atau jamaah. Alasan penolakan tag dicatat di GeoJSON.
- Jika tidak: `luas x bagian_terpakai / 3,5 m2 per orang`, dibatasi 10000 (urutan besar yang teramati: stadion Maguwoharjo menampung 9.492 orang pada 8 November 2010, fakta `h1` dan `h2`). `capacity_source = "derived:area"`.
  - 3,5 m2 per orang berasal dari Sphere (fakta `f1`, keyakinan sedang, dari ringkasan pencarian). Sphere sebenarnya mengatur ruang hidup tertutup untuk menginap. Memakainya untuk lahan terbuka adalah pilihan konservatif, bukan klaim standar.
  - Bagian terpakai 0,5 untuk lahan terbuka (tiang gawang, pohon, jalur) dan 0,8 untuk bangunan adalah asumsi.
- Luas tidak diketahui: kapasitas `0` dan `capacity_source = "unknown"`. Di backend, kapasitas <= 0 berarti tidak diketahui (tanpa penalti kapasitas di ranking).
- `capacity_verified` selalu `false`.

## Nama

Nama OSM dipakai apa adanya. Jika kosong, nama deskriptif dibuat dari jenis fitur dan dusun atau desa bernama terdekat dari simpul `place=*` di PBF (radius 3 km), misalnya `Lapangan dekat Dusun Kinahrejo`. Jika tidak ada, dipakai fitur bernama terdekat (1 km), terakhir `... tanpa nama OSM (way/123)`. Nama turunan diberi peringatan, dan ID OSM selalu ada di properti.

## Keluaran di `out/`

| Berkas | Isi |
| --- | --- |
| `titik_kumpul.geojson` | kaya: skor, bagian skor, alasan, peringatan, fitur, provenance, lisensi, atribusi, `verified: false` |
| `titik_kumpul_pack.json` | larik shelter yang diterima loader backend, hanya bidang yang dikenal, `type: assembly_point`, `source` berisi atribusi ODbL |
| `coverage.json` | cakupan dan klaster permukiman yang belum terlayani |
| `run_report.json` | jumlah per tahap, penolakan per alasan, parameter dan dasarnya, hash masukan, fakta yang dikutip, keterbatasan |
| `run_timing.json` | waktu jalan per tahap |

Keluaran deterministik: masukan yang sama menghasilkan berkas yang identik byte demi byte. `run_timing.json` sengaja dipisah karena nilainya berubah tiap jalan, dan satu-satunya berkas yang tidak deterministik.

Pack kompatibel dengan `backend/internal/region` (dibaca saja, tidak diubah): `DisallowUnknownFields`, tipe `assembly_point`, fasilitas hanya dari `water, toilet, medical, power, kitchen, accessible` (diturunkan dari tag OSM, kosong jika tidak ada), titik di dalam bbox, ID unik (`tk-way-123`, `tk-node-456`). Uji `tests/test_schema.py` membandingkan konstanta dan struct di sumber Go jika file itu ada. Pack belum disalin ke `backend/data`, itu keputusan terpisah.

## Cakupan

Proksi kebutuhan: jumlah bangunan OSM (`building=*`) per sel 250 m. Tidak ada data penduduk, dan tidak ada angka penduduk yang dikarang. Sel dianggap terlayani jika pusatnya berjarak garis lurus <= 1 km dari titik terpilih. `coverage.json` memuat pangsa sel dan bangunan pada 500 m, 1 km, 2 km, terpisah di dalam dan di luar radius eksklusi, serta klaster tak terlayani terbesar (jumlah bangunan, pusat, dusun terdekat). Jarak garis lurus bukan jarak jalan kaki.

## Evaluasi lokal

`evaluate` membandingkan titik terpilih dengan titik kumpul resmi di dalam bbox: pangsa titik resmi yang punya titik terpilih dalam 300, 500, 1000 m, dan median jarak. Hanya angka agregat yang dicetak, koordinat acuan tidak ditulis ke mana pun.

Catatan kejujuran: parameter dipilih dengan alasan desain, bukan dengan menyetel angka evaluasi. Titik resmi hanya sebagian kecil dari yang mungkin, jadi persentase titik terpilih yang dekat titik resmi (`selected_share_with_reference_*`) tidak bermakna sebagai presisi. Titik resmi kerap berupa halaman masjid atau sekolah yang luas halamannya tidak ada di OSM, sehingga metrik ini mengukur kemiripan, bukan kebenaran.

## Keterbatasan

- Gempa: tidak ada data zona, jadi tidak ada klaim keamanan gempa. Skor hanya menyukai lahan terbuka yang jauh dari bangunan 3 lantai atau lebih (tag `building:levels` jarang terisi).
- Tsunami: di luar lingkup bbox ini (daratan).
- Lahar, banjir, longsor adalah proksi dari sungai OSM, lereng SRTM, dan beda tinggi SRTM, bukan peta bahaya. Galat vertikal SRTM sekitar 10 m, jadi "dataran rendah dekat sungai" hanya peringatan.
- Sektor eksklusi memakai skenario Awas 2010. Sudutnya merupakan asumsi dan tidak menggantikan peta bahaya atau arahan resmi.
- Relasi multipolygon OSM tidak dibaca oleh pembaca PBF, jadi taman atau kampus yang hanya dipetakan sebagai relasi tidak ada.
- Cakupan dibatasi kelengkapan OSM. Daerah dengan sedikit lapangan terpetakan menyisakan klaster tak terlayani, lihat `coverage.json`.
- Titik tanpa luas diketahui (banyak sekolah berupa simpul) tetap bisa terpilih dengan penalti dan kapasitas tidak diketahui.
- Titik hasil hitungan belum ditinjau di lapangan. Jangan dipakai sebagai penetapan resmi tanpa verifikasi.

## Hasil build nyata (13 Desember 2026)

Dari ekstrak PBF `magelang-sleman` (hash masukan ada di `run_report.json`):

- 12.245 kandidat (6.505 dengan luas poligon), 8.571 ditolak, 3.674 lolos, dan 504 terpilih. Sebanyak 21 titik terpilih memiliki tag OSM `emergency=assembly_point`.
- Cakupan garis lurus 1 km mencapai 54,0 persen sel kebutuhan dan 72,0 persen bangunan.
- Kapasitas tidak diketahui pada 170 titik. Median kapasitas turunan adalah 914 orang.
- Build berjalan sekitar 109 detik, dengan sebagian besar waktu untuk pemindaian PBF.

## Tes

`py -3 -m unittest discover -s tests -t .` memakai fixture sintetis yang dibuat di kode (PBF kecil, DEM sintetis, `osm.db` mini), tanpa data nyata. Cakupan uji: geometri (luas, jarak ke polyline, indeks spasial), filter, monotonisitas skor, jarak seleksi, determinisme byte, skema pack terhadap loader backend, atribusi di semua keluaran, tidak ada kebocoran data acuan ke keluaran, tidak ada komentar atau docstring di kode, hanya pustaka standar.
