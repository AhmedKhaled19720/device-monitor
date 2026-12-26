# Device Monitor — Zero-Network Stealth Privacy Vault for Android

**Device Monitor** is an open-source, offline-first Android privacy vault built with **Flutter** and **Native Kotlin** that conceals encrypted photos, videos, documents, and notes inside a functional system diagnostics app with **zero network permissions**.

- **Project Page:** https://ahmedkhaled19720.github.io/device-monitor/
- **Latest APK Release:** https://github.com/AhmedKhaled19720/device-monitor/releases/latest
- **License:** MIT

---

## Why Device Monitor? (Comparison)

| Feature | Device Monitor | Typical Android Vault Apps |
|---|---|---|
| **Internet Permission** | **None** (Zero-Network by manifest) | Usually requests `INTERNET` (ads/analytics) |
| **App Disguise** | Working System & Hardware Diagnostics | Obvious calculator/vault icon or lock screen |
| **Unlock Mechanism** | Invisible gesture hotspots + Password | PIN / Biometrics (fingerprint can be forced) |
| **Biometric Bypass Risk** | **Zero** (No fingerprint/face unlock) | Vulnerable to device biometrics |
| **Plausible Deniability** | Dual-Vault (Real + Decoy Vault) | Single vault only |
| **Video Playback** | Native Kotlin `MediaDataSource` streaming in RAM | Decrypts temp `.mp4` to storage or uses local HTTP |
| **PDF Viewing** | In-memory `PdfRenderer` (`Os.memfd_create`) | Writes decrypted PDF to cache |
| **Backup & Migration** | Streaming AES-256-GCM `.dmbak` archive | Unencrypted export or cloud lock-in |

---

## Key Security & Privacy Features

- **Zero-Network Isolation:** No `INTERNET` permission in `AndroidManifest.xml` and `android:allowBackup="false"`, preventing telemetry, cloud leaks, or Google Auto Backup exposure.
- **Stealth Disguise & Raw-Pointer Unlock:**
  - Disguised as a real offline **Device Monitor** displaying live battery temperature/voltage, RAM, storage, CPU specs, dead-pixel display test, and live accelerometer telemetry.
  - Invisible raw-pointer gesture hotspots (`Listener`) across the dashboard with zero visual feedback, followed by a password prompt.
- **Dual-Vault Plausible Deniability:** Independent **Real Vault** and **Decoy Vault** with separate 256-bit Data Encryption Keys (DEKs), separate encrypted indexes, and separate gesture/password combinations.
- **AES-256-GCM Chunked Encryption (`DMV1`):**
  - All media and files are encrypted into random UUID `.dat` files inside isolated internal app storage (`.sys_cache_v1` with `.nomedia`), invisible to Android Gallery and file managers.
  - Native BoringSSL `PBKDF2WithHmacSHA256` (120,000 iterations) in Kotlin for instant ~25ms unlock, with background `Isolate.run` file encryption/decryption.
- **Physical & Lifecycle Protection:**
  - `WindowManager.LayoutParams.FLAG_SECURE` blocks screenshots, screen recording, and Recent Apps previews.
  - Instant lock & memory wipe on backgrounding, screen off, or **Flip-to-Lock** (accelerometer face-down detection).
- **Folder Isolation & Gallery Cleanup:**
  - Files placed inside vault folders are hidden from the root vault screen until their folder is opened.
  - Gallery import supports album selection, infinite pagination, Android 14 limited-access controls, and permanent deletion of originals via `MediaStore.createDeleteRequest`.
- **Master Recovery Key & Encrypted Transfer Backups (`.dmbak`):**
  - Recover access via a 16-character Master Recovery Key (`DM-XXXX-XXXX-XXXX-XXXX`) using a 5-tap fallback on the version footer.
  - Export and import the entire vault as a streaming AES-256-GCM encrypted `.dmbak` archive (`DMBK1`) when moving to a new phone.

---

## Frequently Asked Questions (FAQ)

### How does Device Monitor hide photos and videos so they never appear in Android Gallery?
Each imported file is encrypted with AES-256-GCM into a random UUID `.dat` file inside the app's private internal directory (`.sys_cache_v1`, which also includes a `.nomedia` file). When importing from the Gallery, the app triggers Android's `MediaStore.createDeleteRequest` to permanently remove the original file from public storage.

### Can encrypted videos be played without writing temporary files to storage?
Yes. Videos are encrypted in 1 MB `DMV1` AES-256-GCM chunks and streamed directly to Android's `MediaPlayer` through a custom Kotlin `MediaDataSource` (`ChunkedEncryptedMediaDataSource.kt`) inside a `FLAG_SECURE` activity. No decrypted video file is ever written to disk, and no `INTERNET` permission or local HTTP server is required.

### Why is fingerprint or face unlock not supported?
Device biometrics can be used by anyone whose fingerprint is registered on the phone or under coercion. Requiring an invisible gesture sequence followed by a password ensures only someone who knows both can unwrap the Real Vault key—while a second gesture/password opens an isolated Decoy Vault.

### How do I transfer my encrypted vault to a new Android device?
Open the Real Vault, tap the **Key** icon (`Security & Recovery`), and select **Export Backup (`.dmbak`)**. Choose a transfer password to create a streaming AES-256-GCM encrypted `.dmbak` archive. On the new phone, install Device Monitor, select **Import Backup** during onboarding (or from the 5-tap recovery menu), and enter the transfer password to restore all files, notes, folders, gestures, and passwords.

### What if I forget my secret gesture or hotspot locations?
Tap the version footer (`Device Monitor v1.0.0 • Build 1042`) **5 times** to open System Diagnostics Recovery, then enter your 16-character Master Recovery Key (`DM-XXXX-XXXX-XXXX-XXXX`) to unwrap your vault and set a new gesture and password without losing any data.

---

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
