# Google Drive cloud save (proposed implementation)

Status: LAN server and manual Windows CLI prototype committed; Android debug synthetic client source added (not built). Production save synchronization, automatic mode and Google Drive are pending.

## Phase 0 — LAN-first sync (mandatory before Google Drive)
Use a real local network provider, not merely an in-process mock. The Windows PC is the primary and required MVP host for a lightweight Python 3 server. Android, iPhone, iPad, MacBook (Apple Silicon) and the Windows game-save companion are clients; the companion on the host itself may connect through loopback. macOS hosting is not an MVP requirement. No Google account, internet, paid infrastructure or GitHub Actions required for this phase. The server stays available while the host is awake; offline clients retain local saves.

### Planned server (Windows first)
- Provide a Windows PowerShell start script and documented `py -3` setup, configurable storage under a dedicated directory such as `%LOCALAPPDATA%\\AliceHubSaveServer`, and clear start/stop/status output. A portable executable and optional launch-at-login can follow after validation; do not install a service or enable startup by default.
- Provide instructions to permit TCP 8765 only on the Windows Private firewall profile and local subnet, never Public; do not disable the firewall. Recommend a DHCP reservation for a stable host IP. Keep the host awake while syncing; do not alter power settings automatically.
- tools/save-sync-dev/server.py, test_server.py, README.md; shared protocol fixtures in tests/fixtures/cloud-save/.
- Default bind loopback; explicit LAN bind to the host interface, port 8765. Display reachable address in setup. On clients enter address manually; QR pairing and mDNS/Bonjour discovery are optional later enhancements, never required. Same Wi-Fi or wired LAN, with client isolation disabled if needed.
- Require a locally generated random pairing token, not committed to Git. Use a dedicated firewall rule restricted to the trusted local subnet. No public exposure or router port forwarding. HTTP only for synthetic test saves on a trusted LAN; use authenticated HTTPS with a trusted/pinned certificate before testing real saves. Android network security and iOS local network permission/ATS changes must be debug-scoped; release security remains unchanged.
- Store test snapshots separately from active game directories. Bound request sizes, validate paths and IDs, reject symlinks and traversal, serialize atomic writes, and never overwrite immutable snapshots. Host shutdown or connection failure must not change a client's active saves.

### Shared provider contract
Define CloudSaveProvider (health, list complete manifests with pagination, put immutable payload, publish manifest after payload validation, fetch payload by ID). LAN and later Google Drive implement this contract; the sync planner, mode gate, identity, compatibility, conflict handling and backup logic stay independent. LAN is not a Drive API emulator. Suggested authenticated endpoints: GET /health; GET /v1/games/{gameId}/{format}/snapshots?cursor=...; PUT and GET /v1/games/{gameId}/{format}/payloads/{uuid}; PUT /v1/games/{gameId}/{format}/snapshots/{uuid}. Repeated identical PUT is idempotent; mismatched content at the same ID is a conflict. Verify hashes, ancestry and complete payload before publication. Keep manifests immutable and list all concurrent heads.

### Client UI and behavior
Settings > Cloud Save > Local Network: host address, pairing, Test connection, Manual/Auto/Off. Manual is default; pairing never transfers saves. Launcher Save Manager > Sync now, Upload, Download, status, history and conflicts. Leave existing Open Save Folder and in-game menus unchanged. Per-device and per-game overrides; no pull while game is running. Windows companion supports selecting the actual game's save folder and explicit format mapping; never assume PC-format and engine-native saves are interchangeable. Use existing PC export/import conversion when validated, otherwise keep separate format channels. No raw live folder mirroring.

### Ordered milestones / gates
1. Implement and run server on Windows plus integration tests using two independent clients; exercise no-internet LAN, immutable snapshots, bad token, corrupt hash, interrupted uploads, conflicts and server restart.
2. Prioritize Windows server + Windows companion and Android client as the first usable pair; then implement macOS (separate integration branch) and iOS/iPadOS. Use the same protocol fixtures across languages.
3. Real LAN matrix: Android to MacBook, MacBook to iPad/iPhone, Windows to AliceHub and reverse (compatible game/format only). Use disposable Rance X test saves and verified round trips before production saves. Confirm Manual produces no transfers on launch, exit, reconnect or pairing; Auto only when explicitly enabled. Verify simultaneous offline play retains both versions, rollback, and unchanged existing iCloud sync.
4. After LAN gates pass, implement GoogleDriveProvider and OAuth in the same client UI and test real Google authorization, pagination, token renewal and failures. Keep LAN available as a separate provider if desired; do not migrate or combine histories implicitly. Google OAuth configuration and device testing remain external prerequisites.

Status: server and manual CLI implemented as a prototype; Android debug transport/test console source added. Real save integration, Auto, platform builds, and physical device testing remain pending.

## Scope (phase after LAN validation)
Use a visible My Drive folder named AliceHub Saves. Android and Apple clients use the official Drive REST API v3 with OAuth and the narrow drive.file scope; create the folder from the app and persist the account-bound Drive folder ID. Do not use appDataFolder: Windows Drive for desktop cannot expose that space. The user authorizes the same Google account on each device once; credentials stay in Android Keystore-backed storage or Apple Keychain. Use platform-specific OAuth client registrations, system browser / supported Google authorization SDKs, and PKCE where supported. Do not embed confidential credentials or use a service account. Account switching must invalidate sync state, not merge accounts. OAuth client IDs and consent configuration must be supplied by the project maintainer.

## Integration
- Android: inspect SaveBackupRestore.kt, SaveImportPaths.kt, SaveManagerActivity.kt and XSystem4Activity.kt; reuse validated save discovery/import/export, add a serialized per-game sync job off the UI thread.
- iOS/iPadOS: reuse SaveManager and SaveSyncSession lifecycle (two-way before launch, upload-only after exit/background); keep existing Files/iCloud provider and its bookkeeping independent. Never pull while the engine is running.
- macOS (Apple Silicon) is in scope for MVP. Integrate against feat/macos-arm64 on a separate integration branch; reuse MacGame.savePath and the SwiftUI SavePanel in cmake/macos/swiftui/ManagementViews.swift, plus validated save operations via --macos-save. Do not mutate the existing macOS branch without review. Use the same Drive snapshot protocol and mode policy as mobile.
- Windows: optional small companion rather than a native AliceHub launcher. It locates the original game's save directory and a mirrored Google Drive folder, then offers manual pull/push and sync, with an optional explicitly enabled launch wrapper for automatic sync. First release may use manual import/export. The helper must use the same snapshot and compatibility rules as mobile, not raw folder mirroring.
- Linux: later adapter; no dependency on a server operated by AliceHub.

## Snapshot protocol proposal (v1)
Each game has a stable catalog ID or a user-confirmed mapping for imported games; never derive identity solely from a localized folder name. Each compatible save representation is a separate channel (engine-native, original Windows format). Explicit version/format compatibility checks are required before conversion or import. Never silently convert or replace engine-specific state.

Use immutable snapshot files with UUID names and a manifest containing schema version, game ID, format, compatibility version, snapshot ID, parent snapshot ID(s), device ID, UTC creation time, relative file paths, sizes and SHA-256 hashes. Snapshot payload must be bounded, with no traversal, symlinks, duplicate/case-colliding paths or hidden credential/config files. Write payload before publishing a complete manifest; readers ignore incomplete snapshots. Do not assume Drive file names are unique. Use exact Drive IDs and verify downloaded bytes. With immutable manifests, concurrent devices can publish distinct branches without overwriting each other; discover all heads, including pagination, and treat incomplete listings or unknown ancestry as errors. Do not choose by timestamp alone or delete remote snapshots automatically in MVP.

Persist last applied snapshot ID per account/game/format/device. If only one side changed from the common baseline, sync in the safe direction. If both changed, preserve both and ask user to choose or explicitly restore; if identical content, deduplicate logically. For first sync with unrelated nonempty saves, require a choice. Before applying any download, stage and verify, back up local data, ensure the engine is stopped and local state still matches, then atomically replace or roll back. Do not propagate deletions implicitly. Offline play is permitted; show pending status and retry later. No background execution guarantees on iOS.

## MVP UI
Settings > Cloud Save > Local Network or Google Drive > Connect / Disconnect; Save Manager > Sync now; per-game last successful sync, pending changes, conflict resolution and restore. Keep existing iCloud folder sync selectable and prevent simultaneous providers for the same game. Connecting a provider never enables automatic transfers.

## Sync mode policy (required)
- Off: no cloud transfers; disconnect remains separate.
- Manual (default for every newly connected account/game/device): transfer only on explicit Sync now, Pull, Push or Restore. Never sync on launch, exit, foreground, background, timer, network reconnect or a queued retry without another user action. Account connection may read folder metadata but never upload or download save payloads.
- Auto (explicit opt-in per device, optional per-game override): check before launch and upload after clean exit; background upload only when the engine can provide a stable snapshot. Retry on a later eligible event; never pull while playing.
- The settings UI uses Manual / Auto / Off; display effective mode per game. Existing installations and missing/invalid preference values resolve to Manual for the new Google Drive provider. Preserve legacy Files/iCloud behavior unless users change that provider's settings.
- Switching to Manual or Off cancels queued automatic work and invalidates in-flight automatic jobs before publishing or applying data where possible. Already committed operations cannot be undone; surface status and history.
- In either mode, conflicts require an explicit choice, never silently choose the newest timestamp; show direction and backup/restore affordances.
- On Windows the companion starts in Manual mode; automatic pre/post-game sync requires explicit opt-in to launching through the wrapper. Merely running Google Drive for desktop does not authorize applying cloud save files into the game directory.

## Acceptance tests
Verify default Manual on each platform, zero save transfers on connect and lifecycle events in Manual/Off, explicit actions in Manual, auto opt-in, game overrides, cancellation on switching modes, and independent per-device settings. 
Mock HTTP tests for pagination, duplicate folder names, token refresh/401, 403/429/backoff, timeout, interrupted upload and malformed manifests. Filesystem tests for archive traversal, corrupt hashes, rollback and simultaneous changes. Verify fresh device restore, two devices playing offline, account switch, original Windows save round-trip, different translation/engine versions, app kill and game exit. Use a disposable Google account and synthetic saves for live tests. No production save or account credentials in CI.

## Official documentation
- https://developers.google.com/workspace/drive/api/guides/api-specific-auth
- https://developers.google.com/workspace/drive/api/guides/appdata
- https://developers.google.com/workspace/drive/api/guides/manage-uploads
- https://support.google.com/drive/answer/13401938
