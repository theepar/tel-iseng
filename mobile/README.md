# Tel-Iseng mobile app

Flutter app, Android first. Not built yet. This file holds the rules the app must follow. The app runs offline, on cheap phones, during a disaster, so assume no internet, no power, panicked users and wrong clocks.

The backend already handles its side of these rules. Each section notes what the app must do with it.

## Must never break

| Never | Instead |
|---|---|
| Require internet on first launch | Bundle a minimal pack in the APK (low-zoom basemap and shelters). Let phones share the APK and region pack with each other over Nearby or Bluetooth. |
| Keep mesh discovery on constantly | Run it in cycles (for example 30 s on, 2 min off). Switch to power-save mode below 20 % battery. Show the estimated battery time left. |
| Trust the phone clock | Use GPS time (`Location.time`) when offline. When online, compare with the HTTP `Date` header of any backend response. Allow some clock drift. |
| Accept an `ALERT` without checking it | Bundle the server public key (`GET /api/alerts/public-key`, fetched once at build time). Verify the Ed25519 signature over the raw payload bytes before parsing. Reject `v != 1` and expired alerts (`exp`). The reference implementation is `alerts.VerifyAt` in the backend. |

## Mesh

- Drop duplicates by `id`. Respect `ttl`. Rate limit per origin device. Keep packets under 512 bytes.
- Cap stored packets. Delete resolved and old SOS first.
- Never forward unsigned packets. Show volunteers whether a packet's signature is valid, because SOS locations can be faked.

## Android background limits

- Xiaomi, Oppo, Vivo, Realme and Infinix kill background apps aggressively. Guide users to set battery usage to unrestricted, with steps for each brand.
- Android 14+ requires `foregroundServiceType` `connectedDevice|location`.
- Never crash or block when a permission is denied. If location is denied, the map still opens. If Bluetooth is off, show "Mesh nonaktif" and keep running.

## Hazard data

- Never show "Aman" or green when data is old. Compute freshness on the phone from `fetched_at`: fresh under 30 min, stale under 6 h, old after that. The server's `stale` and `partial` flags only describe the moment of fetching.
- `volcano_advisory` from `my-location` is not a KRB level. Always show its `remark` disclaimer.
- Never claim a route is safe. Label routes "Rute resmi - perhatikan kondisi jalan". Let users report a cut road over the mesh.
- Delete MAGMA data after `expires_at`, including copies carried in `ALERT` packets. Settings has "Hapus data MAGMA".

## Panic UX

- SOS in at most 2 taps: hold for 2 s, then allow 5 s to cancel.
- No small text, low contrast or heavy animation. Use a high-contrast dark theme (it also saves battery on OLED) and icons with labels.
- Short sentences in plain Bahasa Indonesia. Keep all strings in one l10n file.

## Privacy and safety

- Never keep location history. Store only the latest position.
- Never broadcast in the clear that someone is elderly, alone, or that their house is empty. SOS packets stay readable by volunteers. Keep family member status and location on the device. Posko forum messages are public plain text readable by anyone, so never put personal data in them. See "Forum posko" in [backend/README.md](../backend/README.md).
- No public map of SOS.

## SMS and network

- Never send SMS automatically or repeatedly. Open the SMS app with a prefilled message, which also needs no `SEND_SMS` permission.
- Never block the UI on a network timeout. Read local data first and sync in the background.
- Update packs with `GET /api/pack/{slug}?since=<data_version>` or `If-None-Match`. An unchanged pack costs almost nothing.

## Storage and updates

- Before downloading tiles, compare `tiles_size_bytes` from `GET /api/regions` with free storage. Downloads support HTTP Range, so resume them after interruptions.
- Never ship an update that wipes local data. Test Drift migrations.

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

Open **Pengaturan > Peta offline** to see the Indonesia and Magelang-Sleman packs, download progress and the network policy. The Indonesia pack covers zoom 0-9. The regional pack provides local detail. The app streams missing tiles when a connection is available.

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
