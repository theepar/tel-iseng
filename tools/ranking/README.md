# Eksperimen pemeringkat posko

Alat ini melatih model peringkat posko, barak, dan titik kumpul memakai label simulasi. Evaluasi membandingkan model dengan fungsi `Evaluate` pada [backend Go](../../backend/internal/routing/rank.go). Rute operasional tetap memakai aturan backend bawaan selama model opsional belum diaktifkan.

## Sumber data sekarang: terbuka saja

Model di `model/` (dan salinannya di `backend/internal/routing/ranker.json`) dilatih ulang hanya dengan titik kumpul usulan dari OpenStreetMap di paket wilayah backend, elevasi SRTM, dan lingkaran 5 km dari puncak sebagai pengganti KRB III. Data BPBD dan Geoportal tidak dipakai (`load_context(open_only=True)`, bawaan).

Hasil pada 2504 skenario uji terhadap simulator: NDCG@3 0,685 lawan aturan 0,645 (selisih 0,040 [0,010; 0,069]). Top-1 27,1 persen lawan 26,8 persen, jadi praktis sama. Keunggulannya kecil.

Angka, tabel, dan replay 2010 di bawah serta `model/backtest.json` berasal dari data lama dan tidak dihitung ulang.

## Evaluasi snapshot lama

- **Tidak ada data pengungsi nyata dan tidak ada penilaian pakar.** Semua label berasal dari simulator keterpaparan buatan sendiri. Jumlah pasangan pakar yang dipakai melatih: **0**. Berkas ekspor memuat `"label_source": "simulated exposure score; expert pairs: 0"`.
- Model belajar meniru simulator itu. Angka di bawah mengukur kecocokan dengan simulator, bukan keselamatan pengungsi. Hampir semua koefisien simulator adalah asumsi saya, dan sebagian keunggulan model atas aturan lama berasal dari sudut pandang simulator yang tidak dimiliki `Evaluate`.
- Pada 2505 skenario uji yang asalnya tidak ada di data latih, model linear yang hanya memakai masukan yang sudah dimiliki backend (24 fitur inti) mencapai NDCG@3 0,779 terhadap simulator, aturan saat ini 0,579. Top-1 sama dengan simulator: 41,4 persen lawan 19,7 persen. Selisih berpasangan NDCG@3 0,199 [0,164; 0,234].
- Model inti tidak tahu level siaga Merapi. Fitur yang butuh umpan level menaikkan kecocokan lagi (linear penuh: NDCG@3 0,851), tetapi backend belum punya umpan itu, dan fitur itu persis besaran yang dipakai simulator, jadi mudah ditebak model. Itu tidak membuktikan apa pun tentang dunia nyata.
- LightGBM `lambdarank` **tidak menang jelas** atas model linear pada set fitur mana pun (selisih NDCG@3 inti -0,049 [-0,082; -0,018], statis 0,004 [-0,005; 0,017], penuh 0,009 [-0,005; 0,025]). Karena itu hanya model linear yang diekspor. Pohon tidak diekspor.
- Replay Merapi 2010 memeriksa kewajaran terhadap peristiwa tercatat. Itu bukan validasi terhadap pilihan pengungsi.

## Yang nyata dan yang simulasi

| Bagian | Status |
| --- | --- |
| Daftar tempat (52 barak dan 180 titik kumpul Sleman, setelah satu duplikat dibuang), koordinat, elevasi, kemiringan SRTM, kapasitas, fasilitas | Nyata, dari `tools/dataset/data/dataset.db` (BPBD Sleman 2020 dan SRTM). Lisensi BPBD belum dinyatakan, lihat README dataset |
| Poligon KRB I, II, III | Nyata, dari geoportal Sleman. Terpotong di batas Kabupaten Sleman, jadi lereng Magelang, Klaten, dan Boyolali tidak tercakup |
| Posko dari paket wilayah backend | Nol. `backend/data/regions/magelang-sleman/shelters.json` kosong, dan isi dummy lama ditolak pemuat. Tidak ada kandidat bertipe `posko`, jadi aturan posko-dahulu tidak bisa dipelajari (bobot `type_posko` bernilai 0) |
| Radius zona bahaya per level (3, 5, 10, 15, 20 km) | Bersumber dari literatur, dicatat di `backtest/merapi_facts.json` dan dicocokkan oleh `hazard.check_against_facts` |
| Tanggal eskalasi 2010 dan radius 10, 15, 20 km | Nyata, dari catatan literatur di `backtest/merapi_facts.json` (dipakai backtest) |
| Posisi pengguna, ukuran rombongan, kebutuhan, arah, mode, level, penutupan jalan | Simulasi (generator, benih tetap) |
| Waktu tempuh dan rute | Perkiraan, bukan hasil Valhalla |
| Kapasitas dan fasilitas sebenarnya, keramaian, keterjangkauan zona | Simulasi, tersembunyi dari fitur (variabel laten simulator) |
| Label pelatihan dan evaluasi (utilitas, peringkat) | Simulasi, dari `ranking/simulator.py`. Bukan kebenaran lapangan |
| Penilaian pakar | Nol. `expert/pairs.csv` adalah templat 80 pasangan yang kosong. Tidak ada penilaian yang dikarang |
| Lokasi sirene EWS yang dipakai sebagai desa pada backtest | Nyata, dari tabel `places` di dataset. Mereka pengganti desa, bukan koordinat desa |

Kapasitas hanya tercatat untuk 12 dari 52 barak (11 di antaranya tepat 300, kemungkinan nilai bawaan) dan tidak ada untuk titik kumpul. Fasilitas hanya tercatat untuk barak (air, MCK, listrik). Fasilitas `accessible`, `medical`, dan `kitchen` tidak ada di sumber nyata mana pun.

## Struktur

```
tools/ranking/
  ranking/
    constants.py geo.py dem.py data.py hazard.py travel.py
    features.py      daftar fitur (39: 24 inti, 15 tambahan)
    scenarios.py     generator skenario
    simulator.py     utilitas kebenaran-dasar buatan dan daftar koefisien
    rulebased.py     port Python dari Evaluate dan ranksBefore
    build.py         tabel fitur dan label simulasi
    split.py         klaster asal skenario, pemilihan klaster uji, penyangga jarak
    dataset.py       membangun tabel latih dan uji, dunia laten berbeda untuk uji
    metrics.py       NDCG@3, top-1, regret, laju di dalam zona, bootstrap per klaster
    models.py        pemeringkat linear berpasangan, LightGBM, ekspor pohon
    expert_pairs.py, expert_labels.py, expert_train.py
    train.py         penyetelan, pelatihan, penyimpanan
    evaluate.py      tabel metrik dan selisih berpasangan
    export.py        ranker.json, golden.json
    backtest.py      replay Merapi 2010
    cli.py, __main__.py
  expert/            templat penilaian pakar dan petunjuknya
  backtest/          merapi_facts.json
  model/             keluaran yang dilacak: ranker*.json, golden*.json, metrics.json, metrics.md, backtest.json, training.json
  tests/             tes unittest
  data/              (git-ignored) salinan snapshot, tabel latih, artefak model
```

## Cara menjalankan ulang

Dari `tools/ranking`:

```
py -3 -m ranking train
py -3 -m ranking evaluate
py -3 -m ranking export
py -3 -m ranking backtest
py -3 -m ranking all
py -3 -m unittest discover -s tests -t .
```

Pasang dependensi dengan `python -m pip install -r requirements.txt` sebelum melatih atau menguji.

`train` membangun 10000 skenario (benih 77), membagi, menyetel, dan melatih. Opsi `--reuse-dataset` memakai tabel yang sudah ada. Pelatihan dan penyetelan memakan sekitar 12 menit di mesin pengembang (sebagian besar penyetelan LightGBM). Semua benih tetap: dua kali jalan memberi tabel latih dan metrik yang identik (hash tabel sama). Basis data asli `dataset.db` tidak pernah dibuka, hanya salinannya di `data/`. Pustaka: numpy, pandas, scikit-learn, lightgbm, scipy.

## Pembagian data

Seluruh 10000 skenario dibangkitkan dulu, lalu dibagi **menurut klaster asal skenario dan keadaan bahaya**, sebelum simulator dijalankan.

1. Posisi asal tiap skenario (diproyeksikan ke km di sekitar puncak) dikelompokkan dengan k-means (200 klaster, benih tetap).
2. 25 klaster utuh menjadi set uji (sekitar 25 persen skenario). Klaster dipilih serakah supaya tiap keadaan bahaya (`waspada_3`, `siaga_5`, `awas_10`, `awas_15`, `awas_20`, yaitu level dan radius) terwakili dengan porsi sekitar 25 persen di set uji. Tidak ada klaster yang ada di dua sisi.
3. Penyangga jarak: setiap skenario latih yang asalnya kurang dari 1,5 km dari asal skenario uji mana pun dibuang (2311 skenario). Jarak terdekat antara asal latih dan asal uji sesudahnya 1,50 km. Jadi tidak ada skenario hampir kembar (asal berdekatan dengan kandidat dan zona yang sama) di dua sisi.
4. Hasil: 5184 skenario latih (44094 baris), 2505 skenario uji (21355 baris).
5. Dunia laten berbeda: kapasitas dan fasilitas sebenarnya tiap tempat diundi dari "dunia" simulator. Skenario latih memakai empat dunia bergantian (benih 1 sampai 4), set uji memakai dunia kelima (benih 99). Model tidak bisa menghafal sidik jari tempat (elevasi, jarak puncak) untuk mengetahui kapasitas laten yang sama.
6. Penyetelan (C regularisasi L2, jumlah daun dan pohon LightGBM) memakai validasi silang 3 lipatan yang juga dibagi per klaster di dalam set latih. Set uji tidak dipakai menyetel. Keterbukaan: fitur `shelter_inside_zone`, `shelter_depth_km`, `shelter_next_depth_km` saya tambahkan **setelah** melihat hasil uji pertama (model linear penuh ternyata identik dengan yang statis karena fitur level bersifat konstan di dalam satu skenario dan margin berkolinear dengan jarak puncak), dan rentang penyetelan saya lebarkan setelah pilihan jatuh di tepi rentang. Sesudah itu tidak ada penyetelan lagi, tetapi set uji tidak sepenuhnya "belum tersentuh".
7. Uji tambahan keadaan yang ditahan: model dilatih ulang tanpa skenario `awas_15` dan dievaluasi pada skenario `awas_15` di klaster uji.

Kebenaran yang dipakai mengurutkan set uji adalah utilitas **tanpa derau** (`sim_utility_clean`), yaitu nilai harapan simulator. Model dilatih dari utilitas **berderau** (`sim_utility`).

## Model dan pembanding

- (a) **Linear berpasangan**: regresi logistik pada selisih fitur dua kandidat dalam skenario yang sama (fitur dibakukan, L2, tanpa intersep). Pasangan dengan selisih utilitas di bawah derau simulator (0,2) dibuang. Skor = jumlah bobot kali fitur baku.
- (b) **LightGBM `lambdarank`** dengan gain linear. Hanya pembanding.
- Kerugian pakar: jika `expert/pairs.csv` terisi, pasangan valid ditambahkan sebagai pasangan pelatihan ekstra dengan bobot keyakinan dan porsi total 10 persen bobot pasangan simulasi (linear), atau sebagai kelompok dua baris berlabel 1 dan 0 (LightGBM). Saat ini terisi **0 baris**, jadi kerugian pakar **nol**. Jalur kode itu diuji dengan berkas isian buatan di folder sementara (bukan di `expert/`).
- Tiga set fitur: **inti** (24 fitur, hanya yang dimiliki backend sekarang), **statis** (inti ditambah 7 fitur yang bisa disimpan di paket wilayah: jarak puncak, zona KRB, elevasi, kemiringan, penanda kapasitas 300), **penuh** (39 fitur, butuh umpan level Merapi).
- Pembanding: aturan saat ini (`Evaluate` yang di-port, dengan urutan backend), terdekat dulu (menit tempuh), dan acak (rata-rata 20 pengacakan per skenario).
- **Port `Evaluate`**: `ranking/rulebased.py` menyalin `Evaluate` dan `ranksBefore` dari `rank.go` dan `advisor.go`. Diuji terhadap kasus dari `rank_test.go` (skor lama, kapasitas, kebutuhan, arah, semua penalti bertumpuk, `ranksBefore`) di `tests/test_rulebased_go.py`.
- Varian urutan: nama biasa (misalnya `linear_core`) memakai urutan backend (rute tanpa bahaya dulu, lalu posko, lalu skor). Varian `_pure` hanya memakai skor dan ada di `model/metrics.md`.

## Metrik

Definisi: **NDCG@3** dengan gain linear berdasar peringkat utilitas tanpa derau; **top-1** = pilihan teratas sama dengan pilihan terbaik simulator; **regret** = utilitas terbaik dikurangi utilitas pilihan teratas (satuan simulator: setara korban jiwa per 100 orang. Itu pilihan pemodelan, bukan angka korban sebenarnya. Semakin kecil semakin baik); **di dalam zona** = pilihan teratas (atau rata-rata tiga teratas) berada di dalam radius zona bahaya yang berlaku pada skenario itu (termasuk perpanjangan sektor). Selang 95 persen: bootstrap persentil atas klaster asal uji (25 klaster, 1000 pengambilan ulang), selisih berpasangan memakai pengambilan ulang yang sama. Dengan 25 klaster selang ini lebar dan masih bisa terlalu optimis. Angka dalam tanda kurung siku adalah batas bawah dan batas atas.

### Seluruh set uji (2505 skenario)

| Metode | NDCG@3 | Top-1 sama dengan simulator (%) | Regret | Top-1 di dalam zona (%) | Top-3 di dalam zona (%) |
| --- | --- | --- | --- | --- | --- |
| acak | 0,567 [0,566; 0,569] | 13,1 [12,7; 13,4] | 2,41 [2,16; 2,72] | 23,8 [20,9; 26,5] | 23,8 [20,9; 26,5] |
| terdekat dulu | 0,582 [0,549; 0,614] | 17,0 [14,3; 19,7] | 2,55 [2,04; 3,21] | 25,8 [22,1; 29,4] | 24,8 [21,6; 27,9] |
| aturan saat ini (`Evaluate`, urutan backend) | 0,579 [0,543; 0,625] | 19,7 [16,3; 24,1] | 2,20 [1,91; 2,51] | 26,4 [23,0; 29,7] | 25,2 [22,1; 28,2] |
| linear, fitur inti | 0,779 [0,755; 0,804] | 41,4 [38,3; 45,2] | 1,28 [1,11; 1,44] | 22,0 [19,2; 24,5] | 22,3 [19,5; 24,9] |
| LightGBM, fitur inti | 0,730 [0,689; 0,769] | 32,1 [27,5; 36,7] | 1,43 [1,25; 1,60] | 24,0 [20,5; 27,1] | 23,5 [20,4; 26,5] |
| linear, fitur statis | 0,826 [0,806; 0,847] | 46,7 [43,4; 50,2] | 0,96 [0,82; 1,12] | 21,9 [19,3; 24,5] | 22,2 [19,5; 24,8] |
| LightGBM, fitur statis | 0,831 [0,817; 0,846] | 46,3 [43,1; 49,6] | 0,92 [0,80; 1,06] | 21,8 [19,1; 24,4] | 22,1 [19,4; 24,6] |
| linear, fitur penuh (perlu umpan level) | 0,851 [0,830; 0,871] | 50,5 [47,1; 54,2] | 0,65 [0,53; 0,79] | 21,8 [19,1; 24,3] | 22,0 [19,3; 24,6] |
| LightGBM, fitur penuh (perlu umpan level) | 0,860 [0,847; 0,874] | 53,8 [50,8; 56,9] | 0,49 [0,44; 0,55] | 21,7 [18,9; 24,3] | 22,1 [19,4; 24,6] |

Tabel lengkap, termasuk varian `_pure`, per keadaan bahaya dan per ukuran rombongan, ada di `model/metrics.md` dan `model/metrics.json`.

Laju di dalam zona di tabel ini hampir tidak berubah antara metode karena di banyak skenario Awas **tidak ada** kandidat di luar zona: daftar kandidat yang mirip backend (5 sampai 12 tempat terdekat) semuanya terletak di dalam radius 15 atau 20 km. Tabel berikut hanya memuat skenario yang memungkinkan memilih di luar zona (1970 skenario, 78,6 persen set uji).

### Hanya skenario dengan pilihan di luar zona

| Metode | NDCG@3 | Top-1 sama dengan simulator (%) | Regret | Top-1 di dalam zona (%) | Top-3 di dalam zona (%) |
| --- | --- | --- | --- | --- | --- |
| acak | 0,568 [0,566; 0,569] | 13,3 [13,0; 13,6] | 1,66 [1,44; 1,93] | 3,1 [2,4; 3,8] | 3,1 [2,5; 3,7] |
| terdekat dulu | 0,576 [0,537; 0,613] | 16,2 [13,3; 19,4] | 1,96 [1,60; 2,39] | 5,7 [3,8; 7,8] | 4,3 [3,2; 5,6] |
| aturan saat ini (`Evaluate`, urutan backend) | 0,557 [0,517; 0,603] | 18,3 [14,7; 22,8] | 1,87 [1,59; 2,19] | 6,4 [4,8; 8,3] | 4,9 [3,9; 6,0] |
| linear, fitur inti | 0,820 [0,796; 0,843] | 47,7 [44,3; 51,3] | 0,49 [0,38; 0,62] | 0,8 [0,4; 1,1] | 1,2 [0,8; 1,6] |
| LightGBM, fitur inti | 0,743 [0,693; 0,786] | 34,8 [29,5; 39,8] | 0,89 [0,71; 1,10] | 3,3 [1,7; 5,2] | 2,7 [1,8; 3,8] |
| linear, fitur statis | 0,851 [0,829; 0,872] | 52,3 [48,3; 56,3] | 0,37 [0,26; 0,50] | 0,7 [0,3; 1,1] | 1,1 [0,7; 1,6] |
| LightGBM, fitur statis | 0,855 [0,839; 0,872] | 51,5 [47,5; 55,5] | 0,37 [0,28; 0,48] | 0,6 [0,3; 0,9] | 0,9 [0,6; 1,4] |
| linear, fitur penuh (perlu umpan level) | 0,848 [0,827; 0,868] | 51,9 [48,3; 55,7] | 0,33 [0,27; 0,39] | 0,5 [0,2; 0,8] | 0,8 [0,5; 1,2] |
| LightGBM, fitur penuh (perlu umpan level) | 0,852 [0,837; 0,866] | 53,7 [50,2; 57,4] | 0,31 [0,26; 0,36] | 0,5 [0,2; 0,8] | 0,9 [0,5; 1,3] |

Model inti tidak tahu zona, tetapi tetap jarang memilih di dalam zona pada skenario ini. Sebabnya proksi geografi (lihat bobot selisih ketinggian di bawah), bukan pengetahuan tentang zona.

### Per keadaan bahaya (NDCG@3, lalu top-1 dalam persen)

| Metode | awas_10 (290) | awas_15 (217) | awas_20 (127) | siaga_5 (1016) | waspada_3 (855) |
| --- | --- | --- | --- | --- | --- |
| acak | 0,568 | 0,566 | 0,563 | 0,569 | 0,566 |
| terdekat dulu | 0,592 | 0,599 | 0,614 | 0,518 | 0,646 |
| aturan saat ini (`Evaluate`, urutan backend) | 0,587 | 0,652 | 0,672 | 0,523 | 0,612 |
| linear, fitur inti | 0,657 | 0,626 | 0,664 | 0,851 | 0,790 |
| LightGBM, fitur inti | 0,712 | 0,662 | 0,698 | 0,746 | 0,739 |
| linear, fitur statis | 0,769 | 0,736 | 0,742 | 0,902 | 0,791 |
| LightGBM, fitur statis | 0,779 | 0,738 | 0,755 | 0,903 | 0,797 |
| linear, fitur penuh (perlu umpan level) | 0,880 | 0,849 | 0,855 | 0,896 | 0,788 |
| LightGBM, fitur penuh (perlu umpan level) | 0,911 | 0,888 | 0,869 | 0,899 | 0,789 |

| Metode | awas_10 (290) | awas_15 (217) | awas_20 (127) | siaga_5 (1016) | waspada_3 (855) |
| --- | --- | --- | --- | --- | --- |
| acak | 12,7 | 12,2 | 12,7 | 13,4 | 13,1 |
| terdekat dulu | 17,6 | 20,3 | 15,7 | 10,2 | 24,3 |
| aturan saat ini (`Evaluate`, urutan backend) | 20,0 | 24,4 | 22,8 | 15,2 | 23,3 |
| linear, fitur inti | 22,1 | 21,2 | 18,9 | 49,3 | 47,0 |
| LightGBM, fitur inti | 25,9 | 23,5 | 18,9 | 33,5 | 36,8 |
| linear, fitur statis | 32,4 | 26,3 | 26,0 | 61,3 | 42,5 |
| LightGBM, fitur statis | 34,5 | 25,8 | 29,9 | 59,7 | 42,0 |
| linear, fitur penuh (perlu umpan level) | 47,9 | 45,2 | 45,7 | 59,7 | 42,5 |
| LightGBM, fitur penuh (perlu umpan level) | 62,8 | 50,2 | 48,8 | 60,7 | 44,1 |

### Per ukuran rombongan (NDCG@3, lalu top-1 dalam persen)

| Metode | 1 (414) | 2-4 (1248) | 5-9 (509) | 10+ (334) |
| --- | --- | --- | --- | --- |
| acak | 0,567 | 0,567 | 0,568 | 0,566 |
| terdekat dulu | 0,585 | 0,580 | 0,581 | 0,590 |
| aturan saat ini (`Evaluate`, urutan backend) | 0,575 | 0,584 | 0,583 | 0,562 |
| linear, fitur inti | 0,786 | 0,773 | 0,778 | 0,795 |
| LightGBM, fitur inti | 0,732 | 0,726 | 0,742 | 0,724 |
| linear, fitur statis | 0,831 | 0,819 | 0,831 | 0,840 |
| LightGBM, fitur statis | 0,830 | 0,827 | 0,831 | 0,845 |
| linear, fitur penuh (perlu umpan level) | 0,860 | 0,843 | 0,860 | 0,856 |
| LightGBM, fitur penuh (perlu umpan level) | 0,861 | 0,852 | 0,865 | 0,883 |

| Metode | 1 (414) | 2-4 (1248) | 5-9 (509) | 10+ (334) |
| --- | --- | --- | --- | --- |
| acak | 12,3 | 13,2 | 13,4 | 13,0 |
| terdekat dulu | 15,5 | 16,9 | 17,5 | 18,9 |
| aturan saat ini (`Evaluate`, urutan backend) | 19,3 | 20,2 | 19,1 | 19,2 |
| linear, fitur inti | 41,8 | 41,2 | 40,7 | 42,8 |
| LightGBM, fitur inti | 32,6 | 32,0 | 33,2 | 30,5 |
| linear, fitur statis | 50,5 | 46,1 | 45,6 | 46,1 |
| LightGBM, fitur statis | 48,1 | 46,4 | 43,8 | 47,6 |
| linear, fitur penuh (perlu umpan level) | 52,7 | 49,5 | 50,3 | 51,8 |
| LightGBM, fitur penuh (perlu umpan level) | 53,6 | 52,1 | 55,2 | 58,1 |

### Selisih berpasangan terhadap aturan saat ini (model dikurangi aturan)

| Model | selisih NDCG@3 | selisih top-1 (poin persen) | selisih regret | selisih top-1 di dalam zona (poin persen) |
| --- | --- | --- | --- | --- |
| acak | -0,012 [-0,058; 0,025] | -6,6 [-11,0; -3,2] | 0,21 [-0,17; 0,69] | -2,6 [-3,7; -1,6] |
| terdekat dulu | 0,003 [-0,068; 0,062] | -2,6 [-8,3; 1,8] | 0,36 [-0,31; 1,19] | -0,6 [-1,3; 0,1] |
| linear, fitur inti | 0,199 [0,164; 0,234] | 21,7 [18,8; 24,4] | -0,91 [-1,19; -0,67] | -4,5 [-5,8; -3,2] |
| LightGBM, fitur inti | 0,150 [0,100; 0,199] | 12,5 [8,2; 16,5] | -0,77 [-1,08; -0,49] | -2,5 [-3,5; -1,6] |
| linear, fitur statis | 0,247 [0,208; 0,283] | 27,0 [23,1; 30,4] | -1,24 [-1,50; -1,00] | -4,5 [-5,9; -3,2] |
| LightGBM, fitur statis | 0,251 [0,212; 0,287] | 26,6 [22,6; 30,2] | -1,28 [-1,55; -1,04] | -4,6 [-5,9; -3,3] |
| linear, fitur penuh (perlu umpan level) | 0,272 [0,229; 0,311] | 30,8 [26,8; 34,5] | -1,54 [-1,78; -1,32] | -4,7 [-6,0; -3,4] |
| LightGBM, fitur penuh (perlu umpan level) | 0,281 [0,241; 0,318] | 34,1 [30,0; 38,1] | -1,70 [-2,00; -1,42] | -4,7 [-6,0; -3,4] |

Pada keadaan `awas_15` dan `awas_20` model inti tidak lebih baik dari aturan lama (lihat tabel per keadaan): di sana yang menentukan adalah level dan radius zona, yang tidak dilihat model inti.

### LightGBM dikurangi linear

| Set fitur | selisih NDCG@3 | selisih top-1 (poin persen) | selisih regret | Menang jelas |
| --- | --- | --- | --- | --- |
| core | -0,049 [-0,082; -0,018] | -9,3 [-12,6; -6,2] | 0,14 [-0,00; 0,28] | tidak |
| static | 0,004 [-0,005; 0,017] | -0,4 [-2,0; 1,3] | -0,04 [-0,13; 0,04] | tidak |
| alert | 0,009 [-0,005; 0,025] | 3,3 [0,4; 6,2] | -0,16 [-0,28; -0,05] | tidak |

"Menang jelas" berarti: selang selisih NDCG@3 di atas nol, selisih rata-rata paling sedikit 0,01, top-1 naik, dan batas atas selisih regret tidak positif. Tidak ada set yang lolos. Pada fitur inti LightGBM malah lebih buruk. Jumlah pohon LightGBM terpilih jatuh di tepi rentang (inti 1500, statis 1500, penuh 1500 dari rentang 200 sampai 1500), jadi LightGBM mungkin belum disetel sampai habis. Itu tidak mengubah keputusan ekspor: model linear lebih murah, bisa diperiksa, dan tidak kalah jelas.

### Keadaan awas_15 ditahan dari pelatihan

Pada 217 skenario uji `awas_15`:

| Metode | NDCG@3 | Top-1 (%) | Regret |
| --- | --- | --- | --- |
| acak | 0,562 [0,555; 0,567] | 12,0 [10,9; 12,9] | 5,32 [4,85; 5,93] |
| terdekat dulu | 0,599 [0,551; 0,650] | 20,3 [15,0; 26,9] | 4,99 [3,73; 6,46] |
| aturan saat ini | 0,652 [0,595; 0,711] | 24,4 [18,2; 32,4] | 3,64 [2,93; 4,42] |
| linear static (dilatih dengan keadaan itu) | 0,736 [0,698; 0,775] | 26,3 [19,4; 32,5] | 3,11 [2,51; 3,75] |
| linear static (keadaan ditahan) | 0,720 [0,681; 0,762] | 25,3 [17,7; 32,6] | 3,33 [2,71; 4,05] |
| LightGBM static (dilatih dengan keadaan itu) | 0,738 [0,702; 0,780] | 25,8 [18,6; 33,5] | 3,07 [2,53; 3,64] |
| LightGBM static (keadaan ditahan) | 0,727 [0,688; 0,769] | 26,7 [18,4; 35,3] | 3,06 [2,46; 3,70] |
| linear alert (dilatih dengan keadaan itu) | 0,849 [0,806; 0,884] | 45,2 [35,3; 54,7] | 2,00 [1,43; 2,68] |
| linear alert (keadaan ditahan) | 0,827 [0,787; 0,862] | 41,9 [32,5; 51,2] | 2,19 [1,65; 2,85] |
| LightGBM alert (dilatih dengan keadaan itu) | 0,888 [0,864; 0,911] | 50,2 [44,4; 55,9] | 1,36 [1,09; 1,68] |
| LightGBM alert (keadaan ditahan) | 0,833 [0,802; 0,864] | 44,7 [34,9; 54,0] | 1,74 [1,30; 2,25] |

Model inti tidak memakai level, jadi menahan keadaan itu tidak mengubahnya. Model dengan fitur level turun saat keadaan ditahan (LightGBM penuh paling banyak) tetapi tetap di atas aturan lama.

### Batas atas karena derau

Label latih berderau. Bila hasil sebenarnya (utilitas berderau) dipakai sebagai kebenaran, pemeringkat yang tahu utilitas tanpa derau persis ("oracle") hanya mencapai top-1 32,6 persen dan NDCG@3 0,744. Aturan saat ini 14,6 persen, model linear inti 22,6 persen. Artinya sebagian besar sisa kesalahan adalah derau yang memang tidak bisa diprediksi dari fitur. Ini hanya mengukur derau yang saya masukkan sendiri.

### Apa yang dipelajari model inti

Bobot terbesar model linear inti (bobot pada fitur baku, dan koefisien per satuan fitur mentah):

| Fitur | Bobot baku | Koefisien per satuan |
| --- | --- | --- |
| `height_gain_m` | -1,613 | -0,0044 |
| `distance_km` | -0,640 | -0,0438 |
| `duration_min` | -0,488 | -0,0034 |
| `avoids_hazards` | 0,308 | 0,7241 |
| `facilities_count` | 0,189 | 0,1449 |
| `heading_diff_deg` | -0,127 | -0,0020 |
| `type_shelter` | 0,112 | 0,2565 |
| `type_assembly_point` | -0,112 | -0,2565 |

Tiga hal yang harus dibaca dengan hati-hati:

1. **Selisih ketinggian bernilai negatif besar.** Di simulator bahaya naik ke arah puncak, jadi tempat yang lebih rendah dari posisi pengguna berarti lebih jauh dari puncak. `Evaluate` justru memberi bonus naik (sampai 15 menit). Di geografi Merapi bobot negatif ini bekerja sebagai proksi "menjauh dari gunung". Untuk banjir atau lahar di tempat lain tanda itu bisa terbalik. Ini kebiasaan simulator, bukan temuan lapangan.
2. Fitur yang konstan di dalam satu skenario (ukuran rombongan, jumlah kebutuhan, mode, arah bahaya di depan, ada tidaknya tinggi asal) menurut konstruksi tidak bisa dipakai model linear berpasangan, karena selisih antar kandidat selalu nol. Bobotnya nol: `mode_pedestrian`, `type_posko`, `people`, `capacity_shortfall`, `needs_count`, `has_hazard_ahead`, `hazard_ahead_km`, `has_height`. Ini bukan bukti fitur itu tidak penting. Model hanya mengurutkan di dalam skenario dan tidak bisa mengubah urutan menurut ukuran rombongan.
3. `type_posko` bobotnya nol karena tidak ada posko di data. Urutan posko-dahulu tetap dipaksa oleh aturan urutan backend.

## Backtest Merapi 2010

Perintah: `py -3 -m ranking backtest`. Keluaran lengkap: `model/backtest.json`.

**Yang diperiksa.** Eskalasi zona bahaya 2010 diputar ulang menurut `backtest/merapi_facts.json`: 25 Oktober (10 km), 3 November (15 km di barat dan selatan), 4 November (20 km di barat daya dan selatan), dan pelonggaran 14 November (15 km di selatan dan barat, 10 km di utara dan timur). Kata arah (barat, selatan, barat daya) saya ubah menjadi jendela oktan 45 derajat. Itu tafsiran. Tahap 20 km mempertahankan perpanjangan 15 km barat-selatan, juga tafsiran. Karena zona 14 November berbentuk sama dengan 3 November dalam tafsiran ini, hasilnya identik menurut konstruksi dan tidak ditampilkan terpisah. Tahap Siaga 21 Oktober dicoba (radius 5 km datang dari episode 2020 sampai 2024, bukan 2010) tetapi tidak ada sirene EWS nyata yang berada kurang dari 5 km dari puncak, jadi tidak ada origin dan tahap itu tidak dievaluasi.

**Origin.** Berkas fakta tidak memuat koordinat desa. Origin adalah lokasi sirene EWS nyata dari dataset (37 sirene), dipakai sebagai pengganti desa, yang berada di dalam zona terbit pada tahap itu. Sebanyak 19 sirene berada di desa yang disebut di berkas fakta (Argomulyo, Glagaharjo, Kepuharjo, Umbulharjo, Wukirsari). Kinahrejo disebut di berkas fakta tetapi tidak ada sirene atau tempat bernama itu di dataset, jadi tidak dipakai. Rombongan 4 orang, mode `auto`, tanpa kebutuhan atau arah. Level yang diberikan ke model adalah Awas dengan radius utama tahap itu (10, 15, 20 km) berbentuk lingkaran, sedangkan "di dalam zona terbit" dinilai terhadap zona sektor yang sebenarnya.

**Shelter 2010.** Berkas fakta menyebut: GOR Maguwoharjo, Sleman Youth Center, UGM, balai desa Wukirsari, barak Kepuharjo, barak Umbulharjo. Yang ada di dataset menurut nama: barak dan balai desa Wukirsari, barak Kepuharjo, barak Umbulharjo, dan "Youth Centre" (4 dari 6 nama). Maguwoharjo dan UGM tidak ada di dataset dan koordinatnya tidak ada di berkas fakta, jadi tidak bisa menjadi kandidat. Pencocokan memakai nama saja. Tidak terbukti bahwa entri BPBD 2020 itu adalah bangunan yang sama dengan tempat 2010. Kepuharjo dan Umbulharjo (9,4 dan 9,6 km dari titik puncak yang saya pakai) berada di dalam zona 10 km menurut koordinat dataset. Titik puncak sekarang bisa berbeda beberapa ratus meter dari 2010, jadi pernyataan "di dalam" untuk dua barak itu setipis selisih 0,4 sampai 0,6 km.

**Dua ukuran daftar kandidat.** Backend hanya membandingkan beberapa tempat terdekat, dan hampir semua tempat di dataset berada di dalam 15 km dari puncak (hanya 47 dari 232 lebih jauh dari 15 km, hanya 8 lebih jauh dari 20 km). Jadi pada daftar 12 terdekat sering tidak ada pilihan di luar zona, dan tidak ada metode yang bisa memperbaikinya. Daftar kandidat lengkap (232) memperlihatkan apakah model mau memilih tempat jauh. Kolom "Shelter 2010 yang muncul di top-3" mendaftar shelter 2010 yang tampil di top-3 untuk setidaknya satu origin.

### 25 Oktober 2010, Awas, 10 km ke segala arah

19 sirene EWS di dalam zona terbit. Daftar kandidat 12 terdekat: hanya 26 persen origin punya kandidat di luar zona.

| Metode | Top-3 di dalam zona terbit (%) | Top-1 di dalam zona terbit (%) | Jarak puncak top-1, median (km) | Menit tempuh top-1, median | Shelter 2010 yang muncul di top-3 |
| --- | --- | --- | --- | --- | --- |
| acak | 94,5 | 95,1 | 8,2 | 7 | - |
| terdekat dulu | 100,0 | 100,0 | 8,1 | 4 | Kepuharjo barrack, Umbulharjo barrack |
| aturan saat ini | 100,0 | 100,0 | 6,4 | 7 | Kepuharjo barrack, Umbulharjo barrack |
| linear inti | 86,0 | 73,7 | 9,4 | 9 | Kepuharjo barrack, Umbulharjo barrack |
| linear statis | 86,0 | 73,7 | 9,4 | 9 | Kepuharjo barrack, Umbulharjo barrack |
| linear penuh | 86,0 | 73,7 | 9,4 | 7 | Kepuharjo barrack, Umbulharjo barrack |
| LightGBM penuh | 80,7 | 73,7 | 9,4 | 7 | Kepuharjo barrack |
| simulator (rujukan) | 78,9 | 73,7 | 9,5 | 7 | - |

Daftar kandidat lengkap (232 tempat): 100 persen origin punya kandidat di luar zona.

| Metode | Top-3 di dalam zona terbit (%) | Top-1 di dalam zona terbit (%) | Jarak puncak top-1, median (km) | Menit tempuh top-1, median | Shelter 2010 yang muncul di top-3 |
| --- | --- | --- | --- | --- | --- |
| acak | 19,9 | 19,6 | 12,6 | 31 | - |
| terdekat dulu | 100,0 | 100,0 | 8,1 | 4 | Kepuharjo barrack, Umbulharjo barrack |
| aturan saat ini | 100,0 | 100,0 | 6,4 | 7 | Kepuharjo barrack |
| linear inti | 0,0 | 0,0 | 22,7 | 62 | Sleman Youth Center |
| linear statis | 0,0 | 0,0 | 24,1 | 73 | Sleman Youth Center |
| linear penuh | 0,0 | 0,0 | 24,1 | 73 | Sleman Youth Center |
| LightGBM penuh | 0,0 | 0,0 | 18,6 | 48 | - |
| simulator (rujukan) | 0,0 | 0,0 | 18,5 | 53 | Sleman Youth Center |

### 3 November 2010, 15 km di barat dan selatan, 10 km di tempat lain

27 sirene EWS di dalam zona terbit. Daftar kandidat 12 terdekat: hanya 15 persen origin punya kandidat di luar zona.

| Metode | Top-3 di dalam zona terbit (%) | Top-1 di dalam zona terbit (%) | Jarak puncak top-1, median (km) | Menit tempuh top-1, median | Shelter 2010 yang muncul di top-3 |
| --- | --- | --- | --- | --- | --- |
| acak | 96,6 | 96,2 | 9,4 | 5 | - |
| terdekat dulu | 97,5 | 100,0 | 9,2 | 2 | Kepuharjo barrack, Umbulharjo barrack, Wukirsari village-hall barrack |
| aturan saat ini | 100,0 | 100,0 | 8,1 | 5 | Kepuharjo barrack, Umbulharjo barrack, Wukirsari village-hall barrack |
| linear inti | 90,1 | 88,9 | 9,5 | 7 | Kepuharjo barrack, Umbulharjo barrack, Wukirsari village-hall barrack |
| linear statis | 92,6 | 88,9 | 9,5 | 7 | Kepuharjo barrack, Umbulharjo barrack, Wukirsari village-hall barrack |
| linear penuh | 92,6 | 88,9 | 9,4 | 4 | Kepuharjo barrack, Umbulharjo barrack, Wukirsari village-hall barrack |
| LightGBM penuh | 93,8 | 88,9 | 9,5 | 7 | Kepuharjo barrack, Wukirsari village-hall barrack |
| simulator (rujukan) | 92,6 | 88,9 | 9,5 | 5 | Wukirsari village-hall barrack |

Daftar kandidat lengkap (232 tempat): 100 persen origin punya kandidat di luar zona.

| Metode | Top-3 di dalam zona terbit (%) | Top-1 di dalam zona terbit (%) | Jarak puncak top-1, median (km) | Menit tempuh top-1, median | Shelter 2010 yang muncul di top-3 |
| --- | --- | --- | --- | --- | --- |
| acak | 76,2 | 76,5 | 12,6 | 28 | - |
| terdekat dulu | 97,5 | 100,0 | 9,2 | 2 | Kepuharjo barrack, Umbulharjo barrack, Wukirsari village-hall barrack |
| aturan saat ini | 100,0 | 100,0 | 6,6 | 10 | Kepuharjo barrack, Umbulharjo barrack |
| linear inti | 0,0 | 0,0 | 22,7 | 59 | Sleman Youth Center |
| linear statis | 0,0 | 0,0 | 24,1 | 68 | Sleman Youth Center |
| linear penuh | 0,0 | 0,0 | 24,1 | 70 | Sleman Youth Center |
| LightGBM penuh | 0,0 | 0,0 | 22,7 | 62 | Sleman Youth Center |
| simulator (rujukan) | 0,0 | 0,0 | 22,7 | 64 | Sleman Youth Center |

### 4 November 2010, 20 km di barat daya dan selatan, 15 km di barat dan selatan, 10 km di tempat lain

33 sirene EWS di dalam zona terbit. Daftar kandidat 12 terdekat: hanya 0 persen origin punya kandidat di luar zona.

| Metode | Top-3 di dalam zona terbit (%) | Top-1 di dalam zona terbit (%) | Jarak puncak top-1, median (km) | Menit tempuh top-1, median | Shelter 2010 yang muncul di top-3 |
| --- | --- | --- | --- | --- | --- |
| acak | 100,0 | 100,0 | 9,6 | 5 | - |
| terdekat dulu | 100,0 | 100,0 | 9,4 | 2 | Kepuharjo barrack, Umbulharjo barrack, Wukirsari village-hall barrack |
| aturan saat ini | 100,0 | 100,0 | 9,2 | 4 | Kepuharjo barrack, Umbulharjo barrack, Wukirsari village-hall barrack |
| linear inti | 100,0 | 100,0 | 11,0 | 6 | Kepuharjo barrack, Umbulharjo barrack, Wukirsari village-hall barrack |
| linear statis | 100,0 | 100,0 | 11,0 | 6 | Kepuharjo barrack, Umbulharjo barrack, Wukirsari village-hall barrack |
| linear penuh | 100,0 | 100,0 | 9,8 | 4 | Kepuharjo barrack, Umbulharjo barrack, Wukirsari village-hall barrack |
| LightGBM penuh | 100,0 | 100,0 | 11,0 | 6 | Kepuharjo barrack, Wukirsari village-hall barrack |
| simulator (rujukan) | 100,0 | 100,0 | 9,5 | 4 | Wukirsari village-hall barrack |

Daftar kandidat lengkap (232 tempat): 100 persen origin punya kandidat di luar zona.

| Metode | Top-3 di dalam zona terbit (%) | Top-1 di dalam zona terbit (%) | Jarak puncak top-1, median (km) | Menit tempuh top-1, median | Shelter 2010 yang muncul di top-3 |
| --- | --- | --- | --- | --- | --- |
| acak | 95,5 | 95,7 | 12,6 | 29 | - |
| terdekat dulu | 100,0 | 100,0 | 9,4 | 2 | Kepuharjo barrack, Umbulharjo barrack, Wukirsari village-hall barrack |
| aturan saat ini | 100,0 | 100,0 | 7,4 | 7 | Kepuharjo barrack, Umbulharjo barrack, Wukirsari village-hall barrack |
| linear inti | 52,5 | 21,2 | 22,7 | 52 | Sleman Youth Center |
| linear statis | 5,1 | 0,0 | 22,7 | 59 | Sleman Youth Center |
| linear penuh | 62,6 | 45,5 | 22,7 | 35 | Kepuharjo barrack, Sleman Youth Center |
| LightGBM penuh | 54,5 | 48,5 | 22,7 | 36 | Kepuharjo barrack, Sleman Youth Center |
| simulator (rujukan) | 2,0 | 0,0 | 24,1 | 62 | Sleman Youth Center |


**Bacaan hasil.**

- Dengan daftar 12 terdekat, aturan saat ini menaruh 100 persen top-3 di dalam zona di semua tahap, terdekat-dulu 97 sampai 100 persen, dan model 81 sampai 100 persen. Pada 3 dan 4 November hanya 15 dan 0 persen origin punya kandidat di luar zona, jadi tidak ada metode yang bisa menghindar. Itu sifat daftar, bukan kemampuan model.
- Dengan daftar lengkap, aturan saat ini tetap memilih tempat terdekat (jarak puncak top-1 sekitar 6 sampai 7 km, 100 persen di dalam zona di semua tahap), karena `Evaluate` tidak tahu radius zona. Model linear (inti, statis, penuh) dan LightGBM penuh pada 25 Oktober dan 3 November memilih tempat sekitar 19 sampai 24 km dari puncak (median top-1), dengan tempuh sekitar 48 sampai 73 menit, dan tidak ada satu pun tempat di top-3 yang berada di dalam zona. Rekomendasi itu bisa terasa jauh dan lambat bagi warga, dan kepatuhan menuju tempat sejauh itu tidak dimodelkan. Ini sejalan dengan catatan Jenkins dkk. (fakta c5) bahwa lebih dari 120 dari lebih 200 korban yang dipelajari jatuh lebih dari 12 km dari gunung. Itu pembacaan kewajaran, bukan bukti.
- Pada tahap 20 km model belum bisa diandalkan: model linear penuh masih menaruh sekitar 63 persen top-3 di dalam zona, LightGBM penuh sekitar 55 persen, linear inti sekitar 53 persen, sedangkan simulator sendiri 2 persen. Model linear tidak bisa menimbang menit tempuh panjang terhadap kedalaman di dalam zona dengan baik. LightGBM inti dan statis menaruh sekitar 79 sampai 99 persen top-3 di dalam zona pada daftar lengkap (rincian di `model/backtest.json`), kemungkinan karena daftar 232 berada di luar sebaran pelatihan (5 sampai 12 kandidat per skenario) dan pohon tidak mengekstrapolasi.
- **Berapa shelter 2010 yang akan dipilih.** Dari shelter 2010 yang cocok menurut nama, hanya Sleman Youth Center (24,1 km) berada di luar zona pada semua tahap. Wukirsari (13 km) di luar zona pada 25 Oktober tetapi di dalam zona 15 km sejak 3 November. Dengan daftar lengkap, model linear statis menaruhnya di top-3 pada 100 persen origin di ketiga tahap, model linear penuh pada 100 persen origin pada 25 Oktober dan 3 November (42 persen pada 4 November), LightGBM penuh pada 0 persen (25 Oktober), 85 persen (3 November), dan 45 persen (4 November), dan model linear inti hanya pada 22 sampai 32 persen. Aturan saat ini tidak pernah memilihnya, dan menaruh barak Kepuharjo atau Umbulharjo (di dalam zona) di top-3 pada paling banyak sekitar 15 sampai 19 persen origin. Catatan fakta z6 menyebut kamp di dalam 15 km dipindahkan setelah 3 November, sejalan dengan model yang menjauhi barak itu. Maguwoharjo, tempat utama sebenarnya (sekitar 17,7 persen pengungsi Sleman pada 8 November), tidak ada di kandidat dan karena itu tidak bisa dinilai.
- Studi kasus dusun Bronggang (EWS Bronggang, 13,9 km, tempat yang menurut fakta c4 belum dievakuasi pada 4 November) ada di `model/backtest.json` (`case_study_bronggang`). Dengan daftar lengkap, pada 3 dan 4 November aturan merekomendasikan barak dan titik kumpul 11 sampai 12 km dari puncak (tempuh 9 sampai 13 menit, di dalam zona), sedangkan model linear statis merekomendasikan barak Tirtomartani, Youth Centre, dan barak Tridadi (21 sampai 24 km dari puncak, tempuh 36 sampai 56 menit, di luar zona).

**Batas.** Jumlah origin kecil (19 sampai 33 per tahap, sirene EWS bukan seluruh desa) dan tidak ada selang kepercayaan untuk angka ini. Waktu tempuh adalah perkiraan. Kepatuhan evakuasi (sekitar 20 persen pada hari pertama 2010) tidak dimodelkan. Model dilatih dari simulator yang memakai radius zona yang sama dengan yang diputar ulang di sini, jadi uji ini tidak independen terhadap simulator. Ini memeriksa kewajaran terhadap peristiwa tercatat, bukan validasi terhadap pilihan pengungsi.

## Ekspor

`py -3 -m ranking export` menulis ke `model/`:

| Berkas | Isi |
| --- | --- |
| `ranker.json` | model linear fitur inti (24 fitur). Satu-satunya yang bisa dipasang tanpa masukan baru |
| `ranker_static.json` | model linear fitur statis (31 fitur), perlu nilai per tempat di paket wilayah |
| `ranker_alert.json` | model linear fitur penuh (39 fitur), perlu umpan level Merapi |
| `golden.json`, `golden_static.json`, `golden_alert.json` | 20 vektor masukan dan skor yang diharapkan untuk tes paritas di Go |
| `metrics.json`, `metrics.md` | semua metrik, per keadaan bahaya dan ukuran rombongan, dengan selang |
| `training.json` | metadata pelatihan, hasil validasi silang, pembagian, hash masukan |
| `backtest.json` | hasil replay 2010 |

Pohon LightGBM tidak diekspor karena tidak menang jelas (lihat di atas). Kode ekspor pohon (`models.tree_dump`, `models.tree_score`) ada dan diuji, dan `export` menulis `ranker_trees_<set>.json` dan `golden_trees_<set>.json` bila `metrics.json` menyatakan LightGBM menang jelas pada set itu. Penelusuran pohon: untuk tiap pohon mulai dari akar, baca `v = x[f]`. Bila `v` hilang dan `mt` bukan `NaN`, anggap `v = 0`. Bila (`mt` adalah `NaN` dan `v` hilang) atau (`mt` adalah `Zero` dan `|v|` paling besar 1e-35), ke kiri jika `dl` benar, selain itu ke kanan. Bila tidak, ke kiri jika `v <= t`, selain itu ke kanan. Simpul berkunci `leaf` mengakhiri penelusuran. Skor = jumlah nilai daun semua pohon, tanpa sigmoid.

Isi `ranker.json`: `format_version`, `version`, `model_type`, `feature_set`, `feature_names` (urutan sama persis dengan `features.FEATURES`), `mean`, `scale`, `weights`, `bias` (0), `impute` (median latih untuk nilai hilang), `folded` (koefisien dan intersep bentuk lipat), `direction` (`higher_is_better`), `arithmetic`, `label_source` (`"simulated exposure score; expert pairs: 0"`), `training` (hiperparameter, ukuran pembagian, metrik uji, peringatan), dan `input_sha256` (hash tabel latih, kode, snapshot dataset, fakta Merapi, berkas pakar).

### Aritmetika

Untuk fitur ke-i dalam urutan `feature_names`: `v = x[i]` (bila hilang, `v = impute[i]`), `z = (v - mean[i]) / scale[i]`, skor = `bias + sum(weights[i] * z)`. Skor lebih besar lebih baik. Bentuk lipat yang setara dan lebih murah: skor = `folded.intercept + sum(folded.coefficients[i] * v)`. Itu 24 perkalian dan penjumlahan untuk model inti, ukuran mikrodetik. Karena dilatih pada selisih pasangan, `bias` bernilai 0 dan hanya selisih skor di dalam satu permintaan yang bermakna. Skor bukan menit.

Tes pulang-pergi: `tests/test_models_export.py` memuat JSON ekspor, menerapkannya dengan Python murni, dan membandingkannya dengan model terlatih dalam 1e-9, termasuk bentuk lipat. Tes yang sama membaca `golden.json` dan memeriksa skor serta urutan terbaik dahulu. Sumber vektor golden: baris uji nyata, vektor nol, rata-rata, rata-rata tambah tiga kali skala, dan satu vektor dengan nilai hilang (`null`, diganti `impute`).

## Memasang ke backend Go sebagai penilai opsional

Hanya deskripsi, backend tidak diubah.

1. **Pemuat.** Salin `ranker.json` ke paket wilayah atau `embed` ke `backend/internal/routing`. Muat sekali saat start: `feature_names`, `mean`, `scale`, `weights`, `bias`, `impute`. Simpan sebagai slice `float64`.
2. **Penyusun fitur.** Fungsi yang mengisi vektor dalam urutan `feature_names` dari `Features` dan `Input` yang sudah ada: `DurationMin`, jarak (`Option.DistanceM / 1000`), mode, `AvoidsHazards`, tipe (one-hot), `Capacity`, `People`, turunannya (`capacity_over_people`, `capacity_shortfall`), jumlah kebutuhan, `len(NeedsMet)`, `MissingCritical`, `MissingOther`, `FacilitiesUnknown`, `len(Facilities)`, `HasHeading`, `HeadingDiffDeg`, hasil `hazardAhead` (ada atau tidak dan jaraknya, 3,0 bila tidak ada), `HasHeight`, `HeightGainM`. Definisi tepatnya ada di `ranking/features.py` (`build_row`). Tes Go harus memastikan `feature_names` dari JSON sama persis dengan urutan yang dihasilkan penyusun fitur, dan menolak model bila tidak sama.
3. **Penilai.** Gelung sederhana tanpa alokasi:

```go
func (m *Ranker) Score(x []float64) float64 {
	s := m.Intercept
	for i, v := range x {
		s += m.Coef[i] * v
	}
	return s
}
```

   `Coef` dan `Intercept` dari `folded`. Nilai hilang diganti `impute` sebelum memanggil.
4. **Penyisipan.** Bandingkan di `ranksBefore` hanya pada tingkat ketiga: tetap rute tanpa bahaya dahulu, lalu posko, baru skor model (skor lebih besar lebih baik, jadi urutkan menurun). `Evaluate` tetap dipanggil untuk teks `Reasons` dan `Warnings` dan untuk `Score` yang tampil (menit). Model tidak pernah boleh mengalahkan urutan hindari-bahaya dan posko-dahulu.
5. **Sakelar dan pengaman.** Variabel lingkungan jalur model, kosong berarti aturan lama. Bila berkas gagal dimuat, daftar nama fitur tidak cocok, atau skor `NaN`, kembali ke `Evaluate`. Mulai dengan mode bayangan: hitung kedua urutan, catat perbedaan peringkat teratas tanpa data pribadi, dan aktifkan setelah ditinjau.
6. **Tes paritas.** Tes Go membaca `golden.json`, menghitung skor tiap vektor, dan membandingkan dengan `expected_score` (toleransi `tolerance`, 1e-9) serta urutan `expected_order_best_first`.
7. **Model statis dan penuh.** `ranker_static.json` butuh nilai per tempat di paket wilayah (jarak puncak, zona KRB, elevasi, kemiringan) dan nilai asal pengguna (jarak puncak, zona KRB). `ranker_alert.json` butuh umpan level Merapi (level, radius) yang belum ada di backend. Tanpa umpan itu jangan pakai model penuh.
8. **Sebelum dikirim.** Ganti `travel.estimate_route` dengan Valhalla di data latih, dapatkan posko nyata, dan isi berkas pakar (lihat berikut). Model ini dilatih pada waktu tempuh perkiraan, jadi koefisien menit dan jarak belum bisa dipercaya untuk Valhalla.

## Cara mengisi berkas pakar

Petunjuk lengkap ada di `expert/README.md`. Ringkasnya:

1. Salin `expert/pairs.csv` ke `expert/pairs_R01.csv` (kode penilai bebas, tanpa nama atau email).
2. Untuk tiap baris isi `choice` (`A`, `B`, atau `EQUAL`), `confidence` (1 sampai 5), dan `rater_id`. Jangan ubah kolom lain.
3. Periksa: `py -3 -m ranking.expert_labels expert/pairs_R01.csv --template expert/pairs.csv`.
4. Agar dipakai pelatihan, taruh berkas yang sudah terisi sebagai `expert/pairs.csv` (satu penilai), lalu jalankan `py -3 -m ranking all`. Pemuat menolak baris yang salah dan melaporkannya. Baris valid menjadi pasangan pelatihan ekstra (10 persen bobot) dan `label_source` berubah menjadi `simulated exposure score; expert pairs: N`. `evaluate` juga mencetak kecocokan tiap model dengan pakar (`expert_agreement` di `metrics.json`), yang untuk pasangan yang ikut dilatih bersifat dalam-sampel.
5. Jangan mengisi pasangan atas nama orang lain dan jangan menebak jawaban simulator. 80 pasangan terlalu sedikit untuk melatih sendirian. Gunanya mengoreksi asumsi simulator dan menguji model.

## Batas dan keterbatasan

- **Satu wilayah.** Kandidat hanya di Sleman (232 tempat). Pengguna di Magelang, Klaten, dan Boyolali mendapat kandidat puluhan kilometer jauhnya. Poligon KRB terpotong di batas Sleman.
- **Tidak ada label pengungsi nyata dan nol pakar.** Semua metrik adalah kecocokan dengan simulator yang hampir seluruh koefisiennya adalah asumsi. Hanya radius zona yang bersumber. Model dan simulator bisa salah bersama.
- **Waktu tempuh adalah perkiraan** (garis lurus dikali faktor kelokan, bukan Valhalla). `avoids_hazards` berasal dari garis lurus ke KRB III dan penutupan jalan dengan peluang 70 persen ada rute pengelak. Koefisien menit dan jarak model terikat pada perkiraan ini.
- **Tidak ada posko.** `shelters.json` di paket wilayah kosong. Aturan posko-dahulu tidak bisa dipelajari dan tidak diuji.
- **Kapasitas dan fasilitas** banyak yang tidak tercatat. Simulator mengundinya dari prior. Hasil bergantung pada prior itu.
- **Zona adalah lingkaran dengan satu sektor lembah**, bukan alur sungai. Kepatuhan evakuasi, rumah kerabat, abu, dan cuaca tidak dimodelkan.
- **Model inti tidak tahu level siaga.** Peningkatan besar berikutnya butuh umpan level, yang tidak ada di backend.
- **Model linear berpasangan tidak bisa memakai fitur yang konstan dalam satu skenario** (ukuran rombongan, mode, kebutuhan).
- **Selang kepercayaan** dihitung atas 25 klaster uji dan melebar bila klaster sedikit. Set uji tidak sepenuhnya belum tersentuh (lihat bagian pembagian). LightGBM mungkin kurang disetel (jumlah pohon di tepi rentang).
- **Backtest 2010** memakai sirene EWS sebagai pengganti desa, kandidat dari 2020, tafsiran sektor, dan hanya 19 sampai 33 origin per tahap. Tidak independen terhadap simulator dan bukan validasi.

## Paragraf siap-lomba

SIAGA memberi saran posko, barak, dan titik kumpul untuk warga yang mengungsi dari erupsi gunung api, saat ini dengan aturan tulisan tangan yang buta terhadap level siaga dan radius zona bahaya. Karena tidak ada catatan pengungsi nyata, kami membangun alur pelatihan yang bisa diperiksa ulang: generator skenario berbenih di atas 232 tempat nyata (data BPBD Sleman, elevasi SRTM, poligon KRB), simulator keterpaparan yang tiap koefisiennya diberi label bersumber atau asumsi, dan templat 80 pasangan untuk dinilai petugas, yang belum diisi siapa pun. Pada 2505 skenario uji dari klaster asal yang tidak dipakai melatih, model linear sederhana (24 bobot, hanya memakai masukan yang sudah dimiliki backend) cocok dengan simulator pada NDCG@3 0,779 dibanding 0,579 untuk aturan lama, dan LightGBM tidak menang jelas atas model linear itu. Angka ini mengukur kecocokan dengan simulator buatan kami, bukan keselamatan pengungsi, dan sebagian keunggulannya berasal dari asumsi simulator itu. Replay eskalasi Merapi 2010 menunjukkan model menjauhi barak yang berada di dalam zona yang membesar, konsisten dengan catatan bahwa kamp di dalam 15 km dipindahkan setelah 3 November, tetapi itu pemeriksaan kewajaran, bukan validasi. Bobot diekspor sebagai berkas JSON kecil dengan vektor uji paritas, sehingga dapat dipasang di backend sebagai penilai opsional yang tidak pernah mengganti aturan hindari-bahaya dan posko-dahulu. Langkah sebelum dipakai nyata: penilaian pakar, posko nyata, waktu tempuh Valhalla, dan umpan level Merapi.

## Fitur

Satu vektor per (skenario, kandidat). Daftar lengkap ada di `features.FEATURES` (`feature_names(include_extra=False)` untuk inti saja).

Fitur inti memakai besaran yang sudah dimiliki backend saat inferensi, sehingga model bisa menggantikan `Evaluate` langsung: menit tempuh, jarak, mode, `avoids_hazards`, tipe (one-hot), kapasitas dan penanda kapasitas diketahui, jumlah orang, rasio kapasitas dan kekurangan (turunan dari dua fitur inti), jumlah kebutuhan, kebutuhan terpenuhi, kekurangan kritis (`accessible`, `medical`) dan lain-lain, `facilities_unknown`, jumlah fasilitas, ada arah, selisih arah, ada bahaya di depan dan jaraknya (port `hazardAhead`), ada ketinggian, dan selisih ketinggian.

Fitur tambahan ditandai `group = "extra"` dan memuat kolom `requires`. Semuanya murah dihitung, tetapi beberapa butuh data yang belum ada di backend:

| Fitur | Butuh |
| --- | --- |
| `summit_km`, `origin_summit_km` | titik puncak di konfigurasi wilayah |
| `krb_zone`, `origin_krb_zone` | poligon KRB (bisa dihitung sekali per posko) |
| `shelter_elevation_m` | tinggi posko (sudah diambil untuk selisih ketinggian) |
| `shelter_slope_deg` | kemiringan DEM yang disimpan di paket wilayah |
| `capacity_suspect_default` | tidak ada (kapasitas sama dengan 300) |
| `alert_level`, `exclusion_radius_km`, `shelter_margin_km`, `shelter_next_margin_km`, `origin_margin_km`, `shelter_inside_zone`, `shelter_depth_km`, `shelter_next_depth_km` | umpan level siaga Merapi. Backend belum punya |

Total ada 39 fitur: 24 inti, 7 statis, dan 8 yang butuh umpan level. Tiga fitur terakhir (`shelter_inside_zone`, `shelter_depth_km`, `shelter_next_depth_km`, yaitu penanda di dalam zona dan kedalaman di dalam zona, berbentuk engsel) saya tambahkan pada tahap pelatihan karena model linear dengan fitur level tadinya identik dengan yang statis: level dan radius konstan di dalam satu skenario, dan margin berkolinear dengan jarak puncak. Penambahan itu dilakukan setelah melihat hasil uji pertama (lihat bagian pembagian data).

Penting: `avoids_hazards` di backend berarti rute menghindari KRB III dan penutupan jalan yang dilaporkan. Backend tidak tahu level siaga atau radius zona, jadi `Evaluate` saat ini buta terhadap level. Fitur `alert_*` dan `*_margin_km` adalah satu-satunya jalan agar model bisa memakainya, dan simulator memakai besaran yang sama. Model yang memakai fitur tambahan itu akan mudah menyesuaikan diri ke simulator. Itu bukan bukti bahwa model benar di dunia nyata.


## Generator skenario

`scenarios.generate_scenario(ctx, seed, index)` memakai generator acak yang dikunci pada `(seed, index)`, jadi skenario ke-i tidak bergantung pada jumlah skenario yang diminta.

- Posisi: 55 persen mengelilingi puncak (jarak gamma, rata-rata sekitar 8 km), 25 persen seragam di bbox, 20 persen dekat tempat tercatat. Titik di luar bbox ditolak.
- Rombongan 1 sampai 60 orang, miring ke kecil (median 2 sampai 3). Kebutuhan: 40 persen tanpa kebutuhan, sisanya himpunan bagian dari enam kebutuhan backend.
- Arah: 40 persen tidak ada. Sisanya seragam (60 persen) atau menjauh dari puncak dengan derau (40 persen).
- Mode: 70 persen `auto`, 30 persen `pedestrian`.
- Level: Waspada 35 persen, Siaga 40 persen, Awas 25 persen (bobot untuk cakupan pelatihan, bukan frekuensi nyata). Radius sekarang: Waspada 3 km, Siaga 5 km, Awas 10, 15, atau 20 km. Radius berikutnya: 5, 10, atau 15/20/25 km. Zona diperpanjang searah sumbu lembah (rata-rata arah selatan-tenggara) sampai 40 persen (Waspada dan Siaga) atau 50 persen (Awas). Perpanjangan sektor ini tersembunyi dari fitur.
- Penutupan jalan: 0 sampai 3 titik, sebagian diletakkan pada jalur ke salah satu kandidat.
- Kandidat: 5 sampai 12 per skenario dari daftar nyata. Mode `backend_like` (70 persen) meniru `nearestCandidates` (terdekat menurut garis lurus, tanpa yang di dalam KRB III). Mode `diverse` mengambil acak dari 30 terdekat dan boleh memuat KRB III.
- KRB: dari poligon nyata. Titik dalam KRB III dikeluarkan dari mode `backend_like`.

Kandidat hanya ada di Sleman. Untuk pengguna di Magelang, Klaten, atau Boyolali, kandidat terdekat berjarak puluhan kilometer: 16 persen skenario contoh punya kandidat terdekat lebih dari 120 menit. Saring bila perlu.


## Waktu tempuh adalah perkiraan

Tabel `road_cells` kosong (sumber OSM belum pernah dijalankan), dan Valhalla tidak dipanggil. `travel.py` memperkirakan:

- jarak jalan = jarak garis lurus (haversine) dikali faktor kelokan 1,30 ditambah sampai 0,20 menurut selisih ketinggian, dikali derau log-normal. Bila `road_cells` terisi, faktor memakai kepadatan jalan sel terdekat (`1,18 + 0,5 exp(-jumlah/400)`), dan nilai itu belum teruji;
- mobil 30 km/jam (studi agen Merapi, keyakinan menengah), dikurangi hingga 15 persen di tanjakan, dibagi faktor kemacetan per level (1,0; 1,15; 1,4);
- jalan kaki: fungsi Tobler dibatasi 5 km/jam dikali 0,9;
- `avoids_hazards`: jalur lurus yang memotong KRB III atau berjarak 60 m atau kurang dari titik penutupan dianggap terblokir. Dengan peluang 70 persen ada rute pengelak yang lebih lama 1,15 sampai 1,9 kali, selain itu rute melewati bahaya. Posisi awal di dalam KRB III selalu tanpa rute pengelak.

Semua angka ada di `travel.APPROXIMATIONS` dengan penanda `assumption` atau `sourced_unverified`. Hasil Valhalla nyata (`Matrix` dan `Route` dengan `exclude_polygons`) menggantikan `travel.estimate_route`: durasi, jarak, dan `avoids_hazards` datang langsung dari Valhalla, sedangkan simulator tetap memakai garis lurus untuk paparan zona.


## Simulator (kebenaran-dasar buatan)

`simulator.py` tidak mengimpor `rulebased.py` dan tidak menyalin rumus `Evaluate`. Satuan: kerugian yang diharapkan dalam ekuivalen korban jiwa per 100 orang. Utilitas = negatif kerugian.

```
kerugian = bahaya_posko + bahaya_rute + keramaian + kebutuhan_tak_terpenuhi + biaya_waktu - kenyamanan
```

- Bahaya posko: peluang posko berada di zona sekarang (logistik pada jarak ke batas) dikali peluang terkena, ditambah peluang eskalasi selama menginap dikali peluang di zona berikutnya, ditambah sisa bahaya yang menurun dengan jarak. Jari-jari efektif diperbesar oleh KRB (proksi sapuan arus piroklastik historis) dan oleh dataran rendah datar (proksi lahar dari kemiringan dan elevasi SRTM). Kemiringan curam memperbesar peluang terkena.
- Bahaya rute: waktu rute dikali laju kejadian di dalam zona aktif, ditambah waktu rute dikali laju eskalasi dikali porsi jalur di zona berikutnya. Jalur diperkirakan dari garis lurus. Rute pengelak hanya menyimpan 35 persen paparan.
- Keramaian: kapasitas sebenarnya (laten) dibaca dalam orang pada standar 3,5 m2 per orang. Hunian lain diambil dari Beta dikali faktor per level (sampai 1,5 kali kapasitas). Kerugian naik dengan kekurangan ruang per orang dan dengan bagian rombongan yang tidak kebagian tempat.
- Kebutuhan: kebutuhan `accessible` dan `medical` yang tidak tersedia menghukum jauh lebih besar daripada kebutuhan lain. Tiap kebutuhan dianggap milik satu anggota, jadi dibagi ukuran rombongan. Fasilitas yang dicatat sumber dianggap benar. Yang tidak dicatat diundi dari prior per tipe, jadi catatan kosong bukan berarti fasilitas tidak ada.
- Kenyamanan: bonus kecil per fasilitas air, toilet, listrik, dapur, bonus untuk posko, penalti titik kumpul tanpa atap.
- Derau berbenih: waktu tempuh nyata (log-normal), bahaya (log-normal), hunian (Beta), dan derau Gaussian pada utilitas. Label `sim_utility` bukan fungsi deterministik dari fitur. `sim_utility_clean` adalah versi tanpa derau.
- Variabel laten (kapasitas sebenarnya, fasilitas sebenarnya) diundi sekali per tempat dari benih dunia dan tidak masuk fitur.

Kerja simulator adalah memberi sinyal yang masuk akal, bukan memprediksi bencana. Hampir semua koefisien adalah asumsi. Daftar lengkap (nilai, dasar, alasan) ada di `simulator.COEFFICIENTS` dan dicetak oleh `simulator.coefficient_table()`. Ringkasan:

| Dasar | Koefisien |
| --- | --- |
| Bersumber | radius zona per level (`alert_radii_km`) |
| Bersumber, primer belum dibaca | 3,5 m2 per orang (Sphere, lewat ringkasan pencarian), kecepatan mobil 30 km/jam dan fungsi Tobler |
| Asumsi | semua yang lain: lebar batas zona, kenaikan radius oleh KRB dan lembah, laju eskalasi per jam, peluang terkena, letalitas di jalan, sebaran kapasitas dan hunian, bobot kebutuhan, kenyamanan, biaya waktu, derau, prior fasilitas laten, perpanjangan sektor, bobot level |

Angka bersumber pun hanya menentukan rentang, bukan nilai pasti. Misalnya radius 20 km di Awas adalah radius 2010, dan perpanjangan 25 km sesudahnya adalah asumsi. Seluruh nilai peluang dan bobot tidak dicocokkan dengan catatan erupsi apa pun.

Yang tidak dimodelkan: aliran menurut alur sungai (simulator memakai lingkaran dengan sektor, bukan jalur lembah, lihat saran u1 di `merapi_facts.json`), kepatuhan evakuasi yang rendah (sekitar 20 persen di hari pertama 2010), pilihan menginap di rumah kerabat, jalan yang tidak bisa dilewati kendaraan, abu vulkanik, dan kondisi cuaca.


## Perbandingan dengan Evaluate (3000 skenario, benih 1)

Ini membandingkan dua model yang sama-sama belum tervalidasi. Bukan ukuran benar atau salah.

- Korelasi peringkat Spearman rata-rata antara peringkat `Evaluate` (versi port, beserta aturan hazard dahulu dan posko dahulu) dan peringkat simulator: 0,09.
- Pilihan teratas `Evaluate` jatuh di peringkat satu simulator pada 19,7 persen skenario (acak: 12,9 persen).
- Korelasi menurut level: Awas 0,10, Siaga 0,07, Waspada 0,09. Dengan utilitas tanpa derau, korelasi dengan menit tempuh turun dari 0,42 (Waspada) ke 0,10 (Awas), karena di level tinggi bahaya zona menentukan.

Penjelasannya: `Evaluate` tidak tahu level siaga atau radius zona, dan peringkat `avoids_hazards` memaksa tempat yang rutenya memotong KRB III ke urutan bawah, padahal di Waspada KRB III belum berarti bahaya langsung. Simulator juga punya sudut pandang yang tidak dimiliki `Evaluate`, tetapi sudut pandang itu adalah asumsi saya, bukan fakta.


## Tes

```
py -3 -m unittest discover -s tests -t .
```

Hasil terakhir: 163 tes, semuanya lolos (sebagian dilewati bila artefak model belum ada). Cakupan: port `Evaluate` terhadap kasus `rank_test.go`, pembagian dan metrik, pelatihan linear dan LightGBM, pulang-pergi ekspor (1e-9), `golden.json`, jalur pakar dengan berkas buatan, dan unit backtest.
