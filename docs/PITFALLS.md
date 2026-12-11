# Pitfalls — Offline Disaster App

Things this app must never do, and what to do instead. Ordered by impact.
The app runs offline, on cheap phones, during a disaster: assume no internet, no power, panicked users, and wrong clocks.

## 1. Fatal

| Never | Why | Instead |
|---|---|---|
| Require internet on first launch | Someone who installs during a disaster gets a useless app | Bundle a minimal pack in the APK (low-zoom basemap + shelters). Allow sharing the APK and region pack phone-to-phone over Nearby / Bluetooth |
| Keep mesh discovery on constantly | Bluetooth + Wi-Fi Direct scanning drains the battery in hours; there is no power during a disaster | Duty-cycle (e.g. 30 s on, 2 min off). Power-save mode below 20 % battery. Show estimated battery time |
| Trust the device clock | Clocks are often wrong offline; breaks 30-min invite codes, request signatures and "earliest `ts` wins" | Use GPS time (`Location.time`) as reference; accept clock-skew windows |
| Let anyone send an `ALERT` | Hoaxes are common in Indonesian disasters; a fake "Merapi Level IV" causes mass panic | `ALERT` must be signed by the server key; the app bundles the server public key and drops unsigned alerts |

## 2. Mesh

- Do not flood. Forwarding everything to everyone grows exponentially. Use dedupe by `id`, `ttl`, rate limit per origin, packets < 512 bytes.
- Do not store packets without a limit. Cap storage; evict resolved and old SOS first.
- Do not forward unsigned packets, and do not fully trust packet content (an SOS location can be faked). Show volunteers whether the signature is valid.

## 3. Android killing the app

- Do not assume the foreground service survives. Xiaomi, Oppo, Vivo, Realme and Infinix (dominant in Indonesia) aggressively kill background apps.
  - Guide the user to set battery usage to unrestricted, with per-brand steps.
  - Android 14+ requires `foregroundServiceType` (`connectedDevice|location`).
- Do not crash or block when a permission is denied. Location denied → map still opens. Bluetooth off → show "Mesh nonaktif" and keep running.

## 4. Hazard data

- Never show "Aman" or green when data is stale. Unknown data shows a warning, not reassurance.
- Do not present `volcano_advisory` as a KRB level. Always show its `remark` disclaimer (NDA).
- Do not claim a route is safe. Roads and bridges can be cut. Label routes "Rute resmi — perhatikan kondisi jalan" and let users report a cut road over the mesh.
- Do not keep MAGMA data past `expires_at`, including copies carried in `ALERT` packets (NDA).

## 5. Panic UX

- SOS in at most 2 taps, but guard against accidental sends: hold 2 s, then 5 s to cancel.
- No small text, low contrast or heavy animation. Users are in sunlight, with shaking hands, on cheap screens. Use a high-contrast dark theme (also saves battery on OLED) and icons with labels.
- No walls of text or technical terms. Short sentences in plain Bahasa Indonesia.

## 6. Privacy and physical safety

- Do not keep location history. Store only the latest position.
- Do not broadcast in the clear that someone is elderly, alone, or that their house is empty. SOS packets must stay readable by volunteers; group location sharing is encrypted with the group key.
- No public map of SOS visible to everyone.
- Groups are not publicly listed; joining only via a code from a member.

## 7. SMS and network

- Do not send SMS automatically or repeatedly. It costs the user credit and adds to network congestion. Prefer opening the SMS app with a prefilled message (no `SEND_SMS` permission needed).
- Never block the UI on a network timeout. Read local data first; sync in the background.
- Do not depend on the server staying up; load spikes during a disaster. Serve tiles and packs as static files that can sit behind a CDN.

## 8. Storage and updates

- Check free space before downloading a pack. Cheap phones are often nearly full.
- Never ship an update that wipes local data. Test Drift migrations.
