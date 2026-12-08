# AliceHub Cloud Save — Codex Desktop handoff
Date: 2026-12-08. Read this file and docs/google-drive-cloud-save.md before editing. The source tree and tests are authoritative, not claims in previous chat messages.

## User decisions / non-negotiable requirements
- Build LAN first, Google Drive only after LAN works on real devices. Windows PC is the primary server. Windows and Android are the first end-to-end test pair; then Apple Silicon MacBook and iOS/iPadOS. Windows runs original AliceSoft games; a companion tool syncs their saves, no Windows launcher port is required.
- Manual is the default on each device/account/game. Connection and pairing must never transfer save payloads. Auto is explicit opt-in; Off disables transfers. No pull into an active game. Conflicts must never silently select the latest timestamp or overwrite either version. Preserve offline play and backup/restore.
- Cloud Save settings plus per-game Save Manager. Do not add sync to Open Save Folder or the in-game menu. Preserve current iCloud/Files behavior.
- Use Superpowers workflow if installed locally (planning, TDD, review); group work into substantial milestones, not one task per file. Implement source first; APK/app builds, physical device tests, user credentials and OAuth setup may follow separately. Avoid paid GitHub Actions. No production save experimentation before validated synthetic and disposable round trips.

## Git state at handoff
Repository: pamlelr98/AliceHub
Branch: feat/google-drive-cloud-save
Implementation head before this handoff: c53bf0199c7ea5d84ef78cd0440bc23519e6614c
Server milestone: fbb4795e71559406ed0aa3aea7c1faa3b0cc09fe
Base main at branch creation: 30a19cdb551f48f18f682315a7659d6bfa9cb338
Existing Mac branch observed earlier: feat/macos-arm64 at 4dc264bad4d99c7d1c596d6061585d301b41f5d0. Re-fetch all refs before integrating; do not reset, force-push, or discard local changes. Do not merge to main until reviewed. Keep Mac integration separate if necessary.

## Implemented and committed
- tools/save-sync-dev/server.py: Python stdlib HTTP(S) server, SQLite, bearer token, immutable payload and manifest publication, pagination, hash and ancestry checks, concurrent branches retained.
- tools/save-sync-dev/client.py: manual CLI status/upload/download into a new directory; explicit parent IDs, bounded ZIP packing/extraction and hash verification. No automatic live-save replacement.
- tools/save-sync-dev/start-lan.ps1, README.md, ANDROID-LAN-TEST.md: Windows startup and cross-device synthetic test instructions.
- tools/save-sync-dev/test_server.py, test_client.py: seven Python test methods. Earlier prototype test run reported 7/7; rerun on the exact checked-out commit locally. No verified Windows/Android physical test or Android build yet.
- Android project/app/src/main/java/io/github/kichikuou/xsystem4/LanSnapshotClient.kt: HTTP transport, manifest parsing, pagination, list heads, upload and download with SHA-256. Debug HTTP restricted to private IPv4 and synthetic test channel.
- LanSaveTestActivity.kt: debug-only manual sample console; no game directory access or persisted token. Entry buttons in SettingsActivity.kt and SaveManagerActivity.kt; debug manifest permits cleartext for development; LanSnapshotClientTest.kt provides source-only tests. Android Kotlin compilation/tests not yet confirmed.
- Production save integration, persistent settings, Auto, native macOS/iOS integrations, Google OAuth/Drive, graphical Windows tool and packaging are NOT complete.

## Milestone A — complete Windows/Android LAN for real saves
Implement a reusable provider interface and sync planner; formalize v1 protocol with shared cross-language fixtures. The prototype schema has schema_version, game_id, format, snapshot_id, parent_ids, payload_size, payload_sha256. It does not yet implement all proposed manifest fields (device, timestamp, per-file hashes, format compatibility). Keep the protocol explicit and version incompatible changes; do not let new clients silently misinterpret old data. Use account/server-bound state and stable game catalog IDs or explicit mappings for imported games.

Android: replace the synthetic-only workflow with a real per-game Save Manager integration while retaining an isolated debug test console. Read SaveTarget, existing serialized save operations and game-running checks in SaveManagerActivity.kt; SaveBackupRestore.kt and SaveImportPaths.kt already contain safety and import logic. Reuse existing native/PC save conversion via GameModifierBridge and AIN resolution; do not implement blind ZIP-to-live-directory replacement. Inspect GameCatalog, AppStorage, XSystem4Activity and the actual launch/exit path before attaching Auto. Ensure save operations and launches share a gate; recheck engine state and local baseline before applying. Implement connection settings and token storage backed by Android Keystore; no tokens in logs, git or exported backups. Add Manual/Auto/Off persistence (missing/invalid defaults Manual) and per-game override. Show server status, upload, download, sync now, history, conflict choice, progress and errors. Use existing theme/localization resources.

Windows: extend manual CLI to a practical companion (small GUI acceptable, stdlib/Tkinter or native tooling as appropriate), select game save directory and compatible format explicitly; allow staging/download, preview, backup and safe apply only when game is stopped. Keep server and client separate even on same PC; local client may use loopback. Auto optional launch wrapper, never enabled by default. Server GUI start/stop, address, pairing, storage status and logs without leaking credentials; optional portable EXE packaging later, not a prerequisite for source implementation.

Security/data integrity before real saves: trusted HTTPS or explicitly pinned server cert with a workable Android trust flow; no trust-all verifier. Debug HTTP is synthetic only, including CLI/server; enforce channel restrictions consistently (current Python synthetic flag does not restrict channel names). Review LAN bind/firewall, TLS, durable token setup, storage permissions, quotas and orphaned unpublished payload cleanup; do not prune published history without policy. Keep dev and real data separate. Harden archive limits, Windows reserved names/reparse points, symlinks, case/Unicode collisions, cross-file snapshot stability, concurrent writes, malformed manifests/duplicate JSON keys and pagination completeness. Server keeps concurrent heads, not a complete sync conflict UI. Implement explicit baseline-based planning; if both sides changed preserve both; if initial local and remote both exist require choice. For a conflict resolution require explicit review and acknowledge selected parents. A stale listing cannot authorize blind replacement. Do not propagate deletions implicitly.

Acceptance: synthetic Windows <-> Android round trip; then disposable copy of compatible Rance X saves in both directions, hashes and actual load verified. Manual zero payload transfers on pairing/launch/exit/network reconnect; Auto opt-in only; Off blocks transfers; wrong token, unavailable host, partial upload, competing heads, corrupt archive, game running, interrupted restore and rollback tested. Tests on source before build; user controls live test timing.

## Milestone B — Apple platforms
macOS: inspect feat/macos-arm64, cmake/macos/swiftui/MacBridge.swift (MacGame.savePath, MacLibrary.play), ManagementViews.swift (SavePanel), AliceHubMacApp.swift settings and cmake/macos/bridge.c --macos-save operations. Integrate via separate branch against the current Mac port, reuse validated native/PC conversion, avoid overwriting original branch. Swift networking and Keychain, same provider schema, Manual default, process gate, backup and conflict UI.

iOS/iPadOS: ios/App/SaveManager.swift, SaveManagerView.swift, HubSettingsView.swift, SaveSync.swift, SaveSyncSession.swift, ios/project.yml, ios/Tests. Keep legacy Files/iCloud independent; current SaveSyncSession automatically launches sync for configured legacy folder, so do not accidentally apply that to new provider. Add LAN local-network permission, secure TLS trust, Keychain and lifecycle gate. iOS can suspend background tasks; no guaranteed upload after forced quit.

## Milestone C — Google Drive
Only after LAN acceptance. Reuse planner/manifest/format/UI, implement Drive REST v3 provider and official OAuth with narrow drive.file scope; visible My Drive folder AliceHub Saves rather than appDataFolder to support Windows desktop access. Handle duplicate names with stable IDs, pagination, refresh, rate limits and account switching. OAuth credentials/consent configuration and real Google authorization are deferred user steps; never commit secrets. Keep LAN independently usable. Windows Drive folder should hold snapshots, not mirror the active game save directory.

## Local commands / first action
In the user's existing local repo, inspect git status and preserve local work before switching branches. Fetch origin and check out/track feat/google-drive-cloud-save (or create a new work branch from it if preferred). Read docs/google-drive-cloud-save.md and this handoff.
Run Python tests when ready:
  python -m unittest discover -s tools/save-sync-dev -p "test_*.py" -v
Windows start instructions are in tools/save-sync-dev/README.md. Android debug LAN instructions in ANDROID-LAN-TEST.md. For actual builds later, use repository README.en.md and platform build documentation; do not claim builds passed until run.
Next source task: implement Milestone A as a coherent change, tests and review together; leave real-device verification, packaging and Google authorization explicitly pending until the user proceeds. Do not restart the project or create a second protocol from scratch.
