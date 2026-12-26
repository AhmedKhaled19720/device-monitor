# Device Monitor — Zero-Network Stealth Privacy Vault

An offline-first Android privacy vault built with **Flutter** and **Native Kotlin**, disguised as a functional **Device Monitor & Hardware Diagnostics** utility.

## Overview

`Device Monitor` operates as a working offline system telemetry and hardware diagnostics tool (displaying real-time battery temperature, voltage, RAM usage, storage, CPU specs, dead-pixel display test, and live accelerometer telemetry) while concealing a **dual-vault encrypted storage system** behind invisible gesture hotspots and a secondary password layer.

## Key Security & Privacy Features

- **Zero-Network Isolation:** No `INTERNET` permission in `AndroidManifest.xml` and `android:allowBackup="false"`, guaranteeing no telemetry, cloud sync, or accidental backups.
- **Stealth Disguise & Raw-Pointer Unlock:**
  - Invisible gesture hotspots (taps, long-presses, horizontal swipes) across the Device Monitor dashboard with zero visual feedback.
  - **2-Factor Stealth Unlock:** Secret gesture sequence + password (`PBKDF2-HMAC-SHA256` with 120,000 iterations via Android's native BoringSSL `SecretKeyFactory`).
  - **No Biometrics:** Fingerprint/face unlock is intentionally excluded so device biometrics cannot compromise the vault.
- **Dual-Vault Plausible Deniability:** Independent **Real Vault** and **Decoy Vault** with separate 256-bit Data Encryption Keys (DEKs), separate encrypted indexes, and separate gesture/password combinations.
- **AES-256-GCM Chunked Encryption (`DMV1`):**
  - Photos, videos, files, and notes are encrypted into random UUID `.dat` files inside isolated internal app storage (`.sys_cache_v1` with `.nomedia`), invisible to Gallery and file managers.
  - **Zero-Disk-Leak Viewers:**
    - **Photos & Text:** Decrypted strictly in RAM (`Uint8List`) and wiped on close.
    - **Videos:** Streamed directly from encrypted 1 MB `DMV1` chunks using a native Kotlin `MediaDataSource` (`ChunkedEncryptedMediaDataSource.kt`) inside a `FLAG_SECURE` `SecureVideoActivity`—no temp files and no local HTTP server.
    - **PDFs:** Rendered in memory via Android `PdfRenderer` (`Os.memfd_create` on Android 8.1+).
- **Physical & Lifecycle Protection:**
  - `WindowManager.LayoutParams.FLAG_SECURE` blocks screenshots, screen recording, and Recent Apps previews.
  - Instant lock & memory wipe on app backgrounding, screen off, or **Flip-to-Lock** (accelerometer face-down detection).
- **Folder Isolation & Gallery Cleanup:**
  - Items placed inside folders are hidden from the root vault view until you open their folder.
  - Gallery imports support album filtering, infinite pagination, Android 14 limited-access management, and permanent deletion of originals via `MediaStore.createDeleteRequest`.
- **Master Recovery Key & Encrypted Transfer Backups (`.dmbak`):**
  - Recover access via a 16-character Master Recovery Key (`DM-XXXX-XXXX-XXXX-XXXX`) using a 5-tap fallback on the version footer.
  - Export and import the entire vault as a streaming AES-256-GCM encrypted `.dmbak` archive (`DMBK1`) to migrate to a new device.

## Tech Stack

- **Framework:** Flutter (Dart)
- **Native Android:** Kotlin (`MethodChannel`, `MediaDataSource`, `PdfRenderer`, `BatteryManager`, `StatFs`, `SecretKeyFactory`)
- **Cryptography:** `cryptography` (AES-256-GCM, PBKDF2-HMAC-SHA256, SHA-256)
- **Sensors & Media:** `sensors_plus`, `photo_manager`, `file_picker`, `path_provider`, `uuid`

## Build & Test

```bash
flutter test
flutter build apk --release
```
