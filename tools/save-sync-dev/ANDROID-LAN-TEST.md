# Android ↔ Windows LAN test (development only)

The Windows host and CLI are in this directory. The Android debug build adds a synthetic LAN test console in Settings and Save Manager. No game files are read or replaced. No automatic transfers occur. Production builds cannot open the test console.

1. Start the host with `start-lan.ps1 -BindAddress <private IPv4> -SyntheticTest` on the trusted Windows private LAN. Use disposable data only. Allow TCP 8765 on the private local subnet if necessary.
2. Build the Android debug APK later using the repository's existing Android SDK/NDK setup. Open Settings → Cloud Save · LAN test. Enter the server URL and the pairing token. Press Test connection. Use a private IPv4 address; HTTP cannot be used for a real game channel.
3. On Android, upload sample text with no parents if history is empty. Copy the published UUID. On Windows use:
   ```powershell
   py -3 client.py --server http://192.168.1.20:8765 --game alicehub-lan-test --format synthetic-v1 --synthetic-test status
   py -3 client.py --server http://192.168.1.20:8765 --game alicehub-lan-test --format synthetic-v1 --synthetic-test download <uuid> .\android-probe
   ```
4. Change probe.txt in a disposable directory on Windows. Upload that directory with `upload <directory> --parent <uuid>`. If multiple heads exist, pass each explicit parent only after reviewing conflicts.
5. Refresh Android heads, enter the new UUID, and download and verify the sample. Test server stop/restart and wrong token. For restart, reuse the same token via a locally supplied environment variable if needed.
6. Do not run against real game save folders. Production integration must add existing safe save import/export, verified format compatibility, backup/rollback, credential storage, and Manual/Auto/Off preferences.

Source-only handoff: Android tests/APK are not run yet. Python suite from the original prototype passed 7 tests in Linux; Windows and physical Android verification pending. No Google OAuth required.
