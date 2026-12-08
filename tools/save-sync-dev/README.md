# AliceHub LAN server — development milestone

Windows host, Python 3.10+; no third-party dependencies. Android app integration is not implemented yet. The server stores opaque immutable payloads; clients must validate/extract archives, detect conflicts and apply backups safely. This prototype does not implement the final per-file manifest, retention, or full production hardening.

## Start on Windows

Open PowerShell in this directory. Run `ipconfig` and choose your Windows PC's private IPv4 address (example 192.168.1.20). On a trusted private LAN with disposable test data only:

```powershell
.\start-lan.ps1 -BindAddress 192.168.1.20 -SyntheticTest
```

Permit inbound TCP 8765 for the Private profile and local subnet only if needed; do not turn off the firewall or expose the port to the internet. From Android on the same Wi-Fi, open `http://192.168.1.20:8765/health` in the browser. Expect `{"version":1,"ready":true}`. This verifies connectivity, not game-save synchronization. Use Ctrl+C to stop. Keep the PC awake. A fresh random bearer token is printed each start unless `ALICEHUB_LAN_TOKEN` is supplied; do not share it or commit it. Storage defaults to `%LOCALAPPDATA%\AliceHubSaveServer`.

For real saves, TLS is required; supply `-Cert` and `-Key` (PEM) and configure client trust. The test server is not intended for production or internet exposure. No automatic transfers are implemented. No game directory is read or modified.

## Test

```powershell
py -3 -m unittest discover -v
```

## Prototype protocol

All save endpoints use `Authorization: Bearer <token>`. `/health` is unauthenticated. Use `/v1/games/{gameId}/{format}/` as prefix. PUT `payloads/{uuid}` with opaque bytes, then PUT `snapshots/{uuid}` with JSON fields `schema_version: 1`, `game_id`, `format`, `snapshot_id`, `parent_ids` (array), `payload_size`, `payload_sha256` (hex). GET `snapshots?limit=50&cursor=0` lists complete manifests and `next_cursor`. GET `payloads/{uuid}` downloads published bytes. Same ID and same data are idempotent; changed bytes return 409. Multiple children of one parent are retained. No server-side latest-wins policy. Payload limit 32 MiB. Database is SQLite. Stop the server before copying the database for backup. No automatic cleanup or storage quota in this prototype.

The CLI supports manual status, upload with explicit parent IDs and download into a new directory. Run `py -3 client.py --help`. No automatic overwrite of live saves.
