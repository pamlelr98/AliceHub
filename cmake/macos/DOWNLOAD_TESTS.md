# Native download validation

This follow-up implements game catalog downloads, not a separate MOD download queue. The single-installer model follows the existing library lock. Native tasks persist per data root in UserDefaults. No new network sources or TLS behavior are introduced. Transfer controls use a private temporary-directory stop marker checked by the existing transfer callbacks. The backend remains responsible for transactional rollback and commit. Resume rechecks consent and the exact reviewed game target; valid upstream cache files are reused, and unsupported ranges or invalid hashes are re-fetched as required. Cancel clears only partial cache after successful rollback/recovery; a final successful commit is never undone by a late cancel.

## Local checks (not run when authored)

1. Build using scripts/build-macos.sh; run scripts/test-macos-ui.sh. The latter includes isolated, offline cache-clear, invalid-ID and symlink rejection checks, as well as consent persistence.
2. Use a disposable library and a lawfully licensed small catalog title. Accept terms, inspect disk requirements, confirm install. Verify Downloads view and sidebar, progress, network byte counters, speed/ETA, actual installed title and auto-refreshed library.
3. Pause during transfer; wait for state Paused. Check no partial game is exposed; cache remains. Close/reopen the app and Resume. Validate range resume and SHA-256 using backend logs or a lawful controlled test server; re-download is expected if the server does not support valid resume.
4. Cancel during transfer, and cancel a paused/failed task; verify rollback/recovery, cache removed for only that title, existing installed game and saves unchanged. Test cancellation during checking/unpacking, and late cancellation during commit (successful install must win).
5. Verify consent revocation prevents resume, an altered install target fails safely, failed network requests can retry, interrupted sessions are marked failed rather than auto-resumed, and active jobs cannot be duplicated. Verify the app cannot quit while the installer is active.
6. Test long file names, no network callbacks, slow transfer, retries, cached payloads and archive unpacking. Payload progress includes reused/cached bytes and may reach 100% before verification or commit; ETA is a network-only estimate and not total install time. Speed is per-file average and hidden when stale.

No actual macOS runtime or CDN download has been verified in this commit. Record commands and test results in CODEX_HANDOFF.md. Do not claim pause/resume or cancellation runtime validation without completing these checks.
