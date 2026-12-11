# tel-iseng backend

API-only Go service. One static binary plus SQLite. No JS, no admin dashboard and no user accounts.

- **Region packs**: shelters, evacuation routes and emergency contacts, kept as files in git (`data/regions/<slug>/`).
- **MAGMA proxy**: aggregated hazard status from PVMBG. The credentials and token stay on the server.
- **Signed alerts**: hazard escalations are signed with Ed25519 so phones can relay them over the mesh and reject fakes.
- **Anonymous devices**: each phone signs requests with its own P-256 key. The device id is derived from that key.
- **Groups without admins**: invite codes rotate every 30 minutes, kicking a member takes 2 votes, and members can admit someone offline with a signed voucher.

## Run

```sh
cp .env.example .env
go run ./cmd/server keygen      # paste DATA_KEY and SIGNING_KEY into .env
go run ./cmd/server pinhash 482913   # optional: volunteer PIN → VOLUNTEER_PINS
go run ./cmd/server             # listens on :8090
```

Other commands:

| Command | Purpose |
|---|---|
| `server check-data` | Validate region files (also runs during the Docker build) |
| `server purge-magma` | Delete all cached MAGMA data and alerts now (NDA deletion request) |

Docker:

```sh
docker build -t tel-iseng-backend .
docker run -d --env-file .env -p 8090:8090 \
  -v tel-iseng-db:/app/var \
  -v /srv/tel-iseng/tiles:/app/data/tiles:ro \
  tel-iseng-backend
```

## Tests

```sh
go test ./...
```

Covered: haversine and route length, danger-radius regex, region validation and version diff, request signatures (tampering, clock skew, replay), PIN hashing, invite codes, kick votes, secret rotation, offline vouchers, MAGMA login limits (token reuse, 429, no second login within an hour), status aggregation, stale fallback, signed alerts, and full HTTP flows.

## Data

Edit the files under `data/regions/<slug>/`, run `server check-data`, commit and redeploy. `data_version` is a hash of the files, so phones pick up changes automatically.

- `region.json`: slug, name, bbox `[minLng, minLat, maxLng, maxLat]`, center `[lng, lat]`, volcano codes, zoom range, published.
- `shelters.json`: `type` ∈ `assembly_point, shelter, posko, health`; `facilities` ⊆ `water, toilet, medical, power, kitchen, accessible`.
- `routes.geojson`: a FeatureCollection of LineStrings (you can draw them in geojson.io). `to_shelter` must name an existing shelter id. Distance and walking time are computed on load.
- `contacts.json`: `type` ∈ `bpbd, sar, police, health, posko`; `sms_sos` marks the SMS fallback numbers.

Tiles go in `data/tiles/<slug>.mbtiles` on the server. They are never committed to git.

The seed region contains **dummy data only**.

## API

Public, no auth:

| Method & path | Notes |
|---|---|
| `GET /healthz` | |
| `GET /api/regions?lat&lng` | Regions containing the point first, then the nearest |
| `GET /api/pack/{slug}?since=<data_version>` | Returns `{"changed":false}` when the phone is up to date |
| `GET /tiles/{slug}.mbtiles` | Supports Range, so downloads can resume |
| `GET /api/magma/status` | Cached for 3 min. `stale: true` when MAGMA is down; `partial: true` when one source failed |
| `GET /api/magma/var/{code}` | Cached for 10 min |
| `GET /api/alerts?after=<seq>` | Signed alerts |
| `GET /api/alerts/public-key` | Ed25519 key. Bundle it in the app; don't fetch it at runtime |
| `POST /api/volunteer/verify` | `{slug, pin}` → `{ok}`, limited to 5 per minute per IP |
| `POST /api/devices/register` | `{public_key}` (SPKI DER, base64), signed with that same key |

Signed (device) requests:

| Method & path | Notes |
|---|---|
| `POST /api/groups` | `{name, display_name}` |
| `GET /api/groups` | The caller's groups |
| `POST /api/groups/join` | `{group_id, code}` or `{group_id, voucher:{by,ts,sig}}`, plus an optional `display_name` |
| `GET /api/groups/{id}` | Members and `secret` (used to derive invite codes offline) |
| `GET /api/groups/{id}/invite` | Current code and `valid_until` |
| `PATCH /api/groups/{id}/me` | `{display_name}` |
| `POST /api/groups/{id}/kick/{device}` | Records a vote → `{kicked, votes, needed}` |
| `POST /api/groups/{id}/leave` | |
| `GET /api/groups/{id}/events?after=<id>` | Joins, leaves, kick votes, kicks, renames |

Errors look like `{"error": "<code>"}`. The app maps each code to a message in Bahasa Indonesia.

### Request signing (app side)

Create an EC P-256 key in Android Keystore on first launch. Send these headers:

```
X-Device-Id: first 16 chars of lowercase base32(SHA-256(uncompressed public key))
X-Timestamp: unix seconds (prefer GPS time when offline)
X-Signature: base64(DER ECDSA-SHA256 over the string below)
```

```
tel-iseng-v1
<METHOD>
<path?query>
<timestamp>
<device id>
<hex SHA-256 of body>
```

The server allows ±5 minutes of clock skew and rejects replayed signatures. The reference implementation is `auth.SignRequest`.

### Invite code (works offline on any member's phone)

```
window = floor(unix / 1800)
code   = base32(HMAC-SHA256(secret, uint64_be(window))[0:5])   // 8 chars, A-Z2-7
```

The code from the previous window is also accepted. The secret rotates whenever a member leaves or is kicked.

### Offline voucher

A member signs the following with their device key. The new member uploads it within 72 hours:

```
tel-iseng-v1
join
<group id>
<new device id>
<unix ts>
```

The voucher is rejected if the new device was kicked after `ts`.

### Alerts

`payload` is base64-encoded JSON, and `sig` is an Ed25519 signature over exactly those bytes. Verify before parsing (see `alerts.Verify`). Payload plus signature is under 400 bytes, so it fits in a mesh packet.

## MAGMA notes

- Login is limited to 1 per hour. The token is persisted in SQLite and reused across restarts. After a successful login, no new login is attempted for an hour, and the server honors `Retry-After` on 429.
- **Field names in `internal/magma/mapping.go` are best guesses.** Check them against `MAGMA_API_reference.md` and add the real keys to the candidate lists there.
- Retention: status and VAR data are served stale for at most 24 hours, alerts are kept 24 hours, and expired rows are deleted every hour. This is within the 7-day NDA limit.
- Data source credit: **PVMBG / MAGMA Indonesia**.
