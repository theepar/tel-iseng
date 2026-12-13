# Aplikasi SIAGA

Klien Flutter untuk melihat bahaya geologi, mengikuti petunjuk evakuasi, berbagi informasi di posko, dan menghubungi bantuan. Android menjalankan fitur native seperti kompas, pelacakan latar belakang, dan Bluetooth. Web memakai fitur yang didukung peramban.

## Menjalankan aplikasi

Pakai Flutter 3.50.1, Dart 3.14, dan Android SDK dengan platform 37. Dari direktori `mobile/`:

```sh
flutter pub get
flutter run
```

Aplikasi memakai `https://tel-iseng.my.id` secara bawaan. Untuk backend lokal pada emulator Android gunakan:

```sh
flutter run --dart-define=API_BASE_URL=http://10.0.2.2:8090
```

Buat APK rilis dengan `flutter build apk --release`. Build ini memakai kunci debug sesuai konfigurasi repo. Jalankan `flutter run -d chrome` untuk uji web.

## Mode offline

- Aplikasi mendeteksi pulau lokasi saat ini secara otomatis, menawarkan checklist pengunduhan pulau lain secara paralel/antrean dengan bilah progres langsung, batas opsi jaringan (termasuk izin penyimpanan lokal bila dibutuhkan), dan label waktu pembaruan (`Diperbarui`). Peta jalan membutuhkan raster atau vektor yang sudah diunduh atau tersimpan di cache.
- Perhitungan rute baru memakai backend, sementara rute yang sudah dimulai serta peta vektor pulau yang sudah diunduh tetap memberikan petunjuk arah, jarak belokan berikutnya, dan *Live Track* saat koneksi terputus.
- Forum posko menyimpan pesan yang masih antre dan mengirimnya saat internet kembali. **Chat Sekitar Offline** mendukung **Bluetooth Low Energy (BLE)**, **Wi-Fi Direct tanpa internet**, dan Bluetooth klasik terpasang dengan pemilih perangkat kustom sesuai tema SIAGA. Pengiriman pesan lintas perangkat bergantung pada dukungan hardware/izin perangkat sekitar masing-masing HP.
- Panel SOS menyiapkan draf SMS dan membuka nomor darurat. Pengguna mengirim SMS dari aplikasi pesan, dengan layanan seluler yang tersedia.

Posisi GPS bisa terlambat atau kurang akurat saat sinyal satelit lemah. Periksa posisi pada peta sebelum mengikuti rute.

## Live Track dan Picture-in-Picture

- Pelacakan perjalanan aktif berjalan sebagai foreground service Android (`EvacTrackingService`) dengan bilah progres **Live Track** di layar navigasi, kartu posko, dan panel rute, serta mempertahankan layar tetap menyala selama navigasi aktif.
- Jarak ke tujuan, instruksi belokan berikutnya, dan deteksi otomatis moda gerak (**Jalan kaki**, **Sepeda**, **Motor**, atau **Mobil**) langsung diperbarui tanpa menunggu status `Mencari lokasi Anda` berkepanjangan.
- Pada Android 16+ (SDK 36+, termasuk Samsung One UI terbaru), notifikasi memakai `ProgressStyle` dan meminta mode *Promoted Ongoing* bila diizinkan sistem; aplikasi juga mengarahkan pengguna ke pengaturan notifikasi aplikasi bila perangkat belum menyediakan intent khusus pembaruan langsung.
- Pada Android 8–15 dan perangkat OEM lain (termasuk Samsung One UI versi sebelumnya, Xiaomi, OPPO, Vivo), notifikasi otomatis memakai mode kompatibel dengan hitung mundur ETA langsung, jarak belokan, bilah progres, serta tombol **Buka** dan **Berhenti**.
- Mode peta mini (*Picture-in-Picture*) aktif di layar navigasi selama perjalanan berlangsung pada perangkat Android yang mendukung fitur PiP sistem.

## Push notifications (FCM)
The app subscribes to the topic `region-<slug>`, for example `region-magelang-sleman`. A data-only, high-priority message wakes the app, which runs its normal sync. Alerts are still checked against the Ed25519 signature, so the push content is never trusted and cannot spoof an alert.

Message the server sends (FCM HTTP v1, `POST /v1/projects/<project>/messages:send`):

```json
{"message": {"topic": "region-magelang-sleman", "data": {"type": "alert"}, "android": {"priority": "HIGH", "collapse_key": "alert-sync", "ttl": "86400s"}}}
```

`type` is `alert` or `wake`. Any other type is ignored.

Push is off until a Firebase config exists. Without `android/app/google-services.json` (git-ignored) the app builds and runs as before and keeps polling every sync interval. To turn it on:
1. Create a Firebase project and add an Android app with the id `id.teliseng.tel_iseng`.
2. Download `google-services.json` into `mobile/android/app/`.
3. Rebuild the app.

Phones without Google Play services use polling. Enable the sender on the [backend](../backend/README.md#notifikasi-push-fcm). The console notification test checks Android delivery. To exercise alert sync, use a data-only wake after a signed alert has been saved on a test backend.

FlutterFire CLI workspace files are kept local. The Android build loads its native configuration from `google-services.json`.

## Offline maps

Buka **Pengaturan > Peta offline** untuk mengelola unduhan. Build dengan dukungan vektor memakai katalog untuk menawarkan basemap Indonesia (zoom 0–9) dan detail per wilayah (zoom 10–14). Bila katalog belum tersedia, aplikasi memakai peta raster. [Panduan MBTiles](../tools/tiles/README.md)

## Debug location

Use an Android debug build and select SIAGA as the mock location app in Developer options. Send the coordinates from ADB:

```sh
adb shell am broadcast -n id.teliseng.tel_iseng/.MockLocationReceiver --es lat -7.62 --es lng 110.37
adb shell am broadcast -n id.teliseng.tel_iseng/.MockLocationReceiver --ez off true
```

The debug receiver requires Android's `DUMP` permission, which ADB shell has. Release builds omit the receiver.

## Map orientation

Tap the compass to select **Utara di atas** or **Ikuti arah HP**. Android follows the device's magnetic heading, including while the phone is stationary. The map stays north-up until a heading is available. GPS readings and distances appear after a device location fix.

## Tests

- `flutter test` runs unit and widget tests (`test/`, mirrors `lib/`).
- `flutter test integration_test -d <emulator id>` runs the on-device walkthrough in `integration_test/` against seeded data, no backend needed.
- `test/integration_local` runs against a local backend seeded with the simulated map fixtures. Start the server from `backend/` with `DATA_DIR=internal/testdata`, use a separate test database, and set `BACKEND_URL` to the local server URL before running the tests.
- Android unit tests: `cd android && ./gradlew :app:testDebugUnitTest`.
