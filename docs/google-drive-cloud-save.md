# Google Drive cloud save (proposed implementation)

Status: design contract only; no cloud provider or Windows helper is implemented by this document.

## Scope
Use a visible My Drive folder named AliceHub Saves. Android and Apple clients use the official Drive REST API v3 with OAuth and the narrow drive.file scope; create the folder from the app and persist the account-bound Drive folder ID. Do not use appDataFolder: Windows Drive for desktop cannot expose that space. The user authorizes the same Google account on each device once; credentials stay in Android Keystore-backed storage or Apple Keychain. Use platform-specific OAuth client registrations, system browser / supported Google authorization SDKs, and PKCE where supported. Do not embed confidential credentials or use a service account. Account switching must invalidate sync state, not merge accounts. OAuth client IDs and consent configuration must be supplied by the project maintainer.

## Integration
- Android: inspect SaveBackupRestore.kt, SaveImportPaths.kt, SaveManagerActivity.kt and XSystem4Activity.kt; reuse validated save discovery/import/export, add a serialized per-game sync job off the UI thread.
- iOS/iPadOS: reuse SaveManager and SaveSyncSession lifecycle (two-way before launch, upload-only after exit/background); keep existing Files/iCloud provider and its bookkeeping independent. Never pull while the engine is running.
- macOS: adapt after integrating feat/macos-arm64; do not modify that branch here.
- Windows: optional small companion rather than a native AliceHub launcher. It locates the original game's save directory and a mirrored Google Drive folder, then explicitly pulls before play and pushes after the game exits. First release may use manual import/export. The helper must use the same snapshot and compatibility rules as mobile, not raw folder mirroring.
- Linux: later adapter; no dependency on a server operated by AliceHub.

## Snapshot protocol proposal (v1)
Each game has a stable catalog ID or a user-confirmed mapping for imported games; never derive identity solely from a localized folder name. Each compatible save representation is a separate channel (engine-native, original Windows format). Explicit version/format compatibility checks are required before conversion or import. Never silently convert or replace engine-specific state.

Use immutable snapshot files with UUID names and a manifest containing schema version, game ID, format, compatibility version, snapshot ID, parent snapshot ID(s), device ID, UTC creation time, relative file paths, sizes and SHA-256 hashes. Snapshot payload must be bounded, with no traversal, symlinks, duplicate/case-colliding paths or hidden credential/config files. Write payload before publishing a complete manifest; readers ignore incomplete snapshots. Do not assume Drive file names are unique. Use exact Drive IDs and verify downloaded bytes. With immutable manifests, concurrent devices can publish distinct branches without overwriting each other; discover all heads, including pagination, and treat incomplete listings or unknown ancestry as errors. Do not choose by timestamp alone or delete remote snapshots automatically in MVP.

Persist last applied snapshot ID per account/game/format/device. If only one side changed from the common baseline, sync in the safe direction. If both changed, preserve both and ask user to choose or explicitly restore; if identical content, deduplicate logically. For first sync with unrelated nonempty saves, require a choice. Before applying any download, stage and verify, back up local data, ensure the engine is stopped and local state still matches, then atomically replace or roll back. Do not propagate deletions implicitly. Offline play is permitted; show pending status and retry later. No background execution guarantees on iOS.

## MVP UI
Settings > Cloud Save > Google Drive > Connect / Disconnect / Sync now; per-game last successful sync, pending changes, conflict resolution and restore. Keep existing iCloud folder sync selectable and prevent simultaneous providers for the same game. No automatic upload until the user explicitly enables cloud sync.

## Acceptance tests
Mock HTTP tests for pagination, duplicate folder names, token refresh/401, 403/429/backoff, timeout, interrupted upload and malformed manifests. Filesystem tests for archive traversal, corrupt hashes, rollback and simultaneous changes. Verify fresh device restore, two devices playing offline, account switch, original Windows save round-trip, different translation/engine versions, app kill and game exit. Use a disposable Google account and synthetic saves for live tests. No production save or account credentials in CI.

## Official documentation
- https://developers.google.com/workspace/drive/api/guides/api-specific-auth
- https://developers.google.com/workspace/drive/api/guides/appdata
- https://developers.google.com/workspace/drive/api/guides/manage-uploads
- https://support.google.com/drive/answer/13401938
