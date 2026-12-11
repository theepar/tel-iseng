# Tel-Iseng — Disaster Mitigation App

Entry for **MAGMA API Hack 2026** (PVMBG / Badan Geologi, ESDM).

A mobile app for people in Indonesian geohazard areas (volcano, earthquake/tsunami, ground movement):

- Offline evacuation routes to the nearest assembly point / shelter
- SOS and location sharing without internet (phone-to-phone mesh, SMS fallback)
- Short offline status messages over the mesh
- Volunteer mode: prioritize vulnerable groups, claim and close SOS
- Groups can propose a shelter or assembly point with a location, description and supply needs. Published sites appear in the region pack until the group archives them.
- A VPS synchronizes published sites and receives regional SOS summaries from phones with internet access.

## Structure

```
tel-iseng/
├── backend/   # Go API (single binary + SQLite), MAGMA proxy — see backend/README.md
└── mobile/    # Flutter app (Android first)
```

## Notes

- MAGMA credentials live only in the backend `.env` (never committed).
- Demo uses dummy data only.
- Data source: PVMBG / MAGMA Indonesia. Map data © OpenStreetMap contributors.
