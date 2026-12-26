import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../crypto/vault_crypto.dart';
import 'vault_models.dart';

enum GestureMatchStatus { none, v2RequiresPassword, v1LegacyUnlocked }

class GestureMatchResult {
  final GestureMatchStatus status;
  final VaultType? legacyVaultType;

  const GestureMatchResult({required this.status, this.legacyVaultType});
}

class VaultService {
  static const _vaultDirName = '.sys_cache_v1';
  static const _configFileName = 'sys_profile.bin';
  static const _realIndexName = 'cache_idx_0.dat';
  static const _decoyIndexName = 'cache_idx_1.dat';
  static const _uuid = Uuid();

  final Directory? _overrideRootDir;
  Directory? _vaultDir;
  SecretKey? _activeKey;
  VaultType? _activeType;
  VaultDatabase _db = const VaultDatabase();
  final List<AccessLogEntry> _pendingLogs = [];
  final Map<String, Uint8List> _thumbCache = {};

  VaultService({Directory? overrideRootDir}) : _overrideRootDir = overrideRootDir;

  bool get isUnlocked => _activeKey != null && _activeType != null;
  VaultType? get activeType => _activeType;
  VaultDatabase get db => _db;

  Future<Directory> _ensureVaultDir() async {
    if (_vaultDir != null) return _vaultDir!;
    final docs = _overrideRootDir ?? await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}/$_vaultDirName');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    final nomedia = File('${dir.path}/.nomedia');
    if (!await nomedia.exists()) {
      await nomedia.writeAsString('');
    }
    _vaultDir = dir;
    return dir;
  }

  Future<File> _configFile() async {
    final dir = await _ensureVaultDir();
    return File('${dir.path}/$_configFileName');
  }

  Future<File> _indexFile(VaultType type) async {
    final dir = await _ensureVaultDir();
    final name = type == VaultType.real ? _realIndexName : _decoyIndexName;
    return File('${dir.path}/$name');
  }

  Future<File> encryptedFileFor(String fileName) async {
    final dir = await _ensureVaultDir();
    return File('${dir.path}/$fileName');
  }

  Future<bool> isInitialized() async {
    final cfg = await _configFile();
    return cfg.exists();
  }

  /// One-time setup (v2): creates two independent 256-bit DEKs (Real + Decoy),
  /// stores salted gesture hashes for stealth trigger, wraps each DEK with
  /// PBKDF2(gesture + password), and wraps Real DEK with a Master Recovery Key.
  /// Returns the generated Master Recovery Key so the user can save it safely.
  Future<String> initializeVaults({
    required String realGesture,
    required String realPassword,
    required String decoyGesture,
    required String decoyPassword,
  }) async {
    if (realGesture == decoyGesture) {
      throw ArgumentError('Real and decoy gestures must be different');
    }

    final realDek = await VaultCrypto.generateVaultKey();
    final decoyDek = await VaultCrypto.generateVaultKey();
    final recoveryKey = generateRecoveryCode();

    final realEntry = await _buildV2Entry(realGesture, realPassword, realDek);
    final decoyEntry = await _buildV2Entry(decoyGesture, decoyPassword, decoyDek);
    final recoveryEntry = await _buildRecoveryEntry(recoveryKey, realDek);

    final config = {
      'v': 2,
      'a': realEntry,
      'b': decoyEntry,
      'r': recoveryEntry,
    };

    final cfgFile = await _configFile();
    await cfgFile.writeAsString(jsonEncode(config), flush: true);

    // Initialize both encrypted indexes as empty
    const emptyDb = VaultDatabase();
    final emptyBytes = Uint8List.fromList(utf8.encode(emptyDb.encode()));
    await (await _indexFile(VaultType.real))
        .writeAsBytes(await VaultCrypto.encryptBytes(emptyBytes, realDek), flush: true);
    await (await _indexFile(VaultType.decoy))
        .writeAsBytes(await VaultCrypto.encryptBytes(emptyBytes, decoyDek), flush: true);

    return recoveryKey;
  }

  /// Generates a human-readable 16-char recovery key: DM-XXXX-XXXX-XXXX-XXXX
  static String generateRecoveryCode() {
    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final bytes = VaultCrypto.generateRandomBytes(16);
    final groups = <String>[];
    for (var g = 0; g < 4; g++) {
      final sb = StringBuffer();
      for (var i = 0; i < 4; i++) {
        sb.write(chars[bytes[g * 4 + i] % chars.length]);
      }
      groups.add(sb.toString());
    }
    return 'DM-${groups.join('-')}';
  }

  Future<Map<String, dynamic>> _buildRecoveryEntry(
    String recoveryKey,
    SecretKey realDek,
  ) async {
    final normalized = recoveryKey.trim().toUpperCase();
    final salt = VaultCrypto.generateRandomBytes(16);
    final kek = await VaultCrypto.deriveKek(normalized, salt);
    final wrapped = await VaultCrypto.wrapKey(realDek, kek);
    return {
      's': base64Encode(salt),
      'k': base64Encode(wrapped),
    };
  }

  Future<bool> hasRecoveryConfigured() async {
    final cfgFile = await _configFile();
    if (!await cfgFile.exists()) return false;
    final config = jsonDecode(await cfgFile.readAsString()) as Map<String, dynamic>;
    return config.containsKey('r');
  }

  /// Generates and stores a new Master Recovery Key for the currently unlocked Real Vault.
  Future<String> regenerateRecoveryKey() async {
    if (_activeKey == null || _activeType != VaultType.real) {
      throw StateError('Real vault must be unlocked');
    }
    final recoveryKey = generateRecoveryCode();
    final cfgFile = await _configFile();
    final config = jsonDecode(await cfgFile.readAsString()) as Map<String, dynamic>;
    config['r'] = await _buildRecoveryEntry(recoveryKey, _activeKey!);
    await cfgFile.writeAsString(jsonEncode(config), flush: true);
    return recoveryKey;
  }

  /// Unlocks the Real Vault using the Master Recovery Key when gesture/password is forgotten.
  Future<bool> tryUnlockWithRecoveryKey(String recoveryKey) async {
    final cfgFile = await _configFile();
    if (!await cfgFile.exists()) return false;
    final config = jsonDecode(await cfgFile.readAsString()) as Map<String, dynamic>;
    final recEntry = config['r'] as Map<String, dynamic>?;
    if (recEntry == null) return false;

    final normalized = recoveryKey.trim().toUpperCase();
    final realKey = await _tryUnwrap(normalized, recEntry);
    if (realKey == null) {
      _pendingLogs.add(AccessLogEntry(timestamp: DateTime.now(), success: false));
      return false;
    }
    await _loadVault(VaultType.real, realKey);
    return true;
  }

  /// Updates the Real Vault's secret gesture and password while preserving all data.
  Future<void> updateRealCredentials({
    required String newGesture,
    required String newPassword,
  }) async {
    if (_activeKey == null || _activeType != VaultType.real) {
      throw StateError('Real vault must be unlocked');
    }
    final cfgFile = await _configFile();
    final config = jsonDecode(await cfgFile.readAsString()) as Map<String, dynamic>;
    config['a'] = await _buildV2Entry(newGesture, newPassword, _activeKey!);
    config['v'] = 2;
    await cfgFile.writeAsString(jsonEncode(config), flush: true);
  }

  Future<Map<String, dynamic>> _buildV2Entry(
    String gesture,
    String password,
    SecretKey dek,
  ) async {
    final gSalt = VaultCrypto.generateRandomBytes(16);
    final gHash = await VaultCrypto.hashGesture(gesture, gSalt);
    final kSalt = VaultCrypto.generateRandomBytes(16);
    final kek = await VaultCrypto.deriveKek(
      VaultCrypto.combineGestureAndPassword(gesture, password),
      kSalt,
    );
    final wrapped = await VaultCrypto.wrapKey(dek, kek);
    return {
      'gs': base64Encode(gSalt),
      'gh': base64Encode(gHash),
      's': base64Encode(kSalt),
      'k': base64Encode(wrapped),
    };
  }

  /// Checks if a gesture sequence matches either Real or Decoy trigger.
  /// Handles both v2 (requires password next) and v1 (legacy migration) seamlessly.
  Future<GestureMatchResult> checkGesture(String gestureSequence) async {
    final cfgFile = await _configFile();
    if (!await cfgFile.exists()) {
      return const GestureMatchResult(status: GestureMatchStatus.none);
    }

    final config = jsonDecode(await cfgFile.readAsString()) as Map<String, dynamic>;
    final version = config['v'] as int? ?? 1;
    final a = config['a'] as Map<String, dynamic>;
    final b = config['b'] as Map<String, dynamic>;

    if (await _matchesGestureEntry(gestureSequence, a) ||
        await _matchesGestureEntry(gestureSequence, b)) {
      return const GestureMatchResult(status: GestureMatchStatus.v2RequiresPassword);
    }

    if (version == 1) {
      final legacyType = await tryUnlock(gestureSequence);
      if (legacyType != null) {
        return GestureMatchResult(
          status: GestureMatchStatus.v1LegacyUnlocked,
          legacyVaultType: legacyType,
        );
      }
    }

    return const GestureMatchResult(status: GestureMatchStatus.none);
  }

  /// Checks suffixes of [tokens] for legacy v1 configs so preceding taps don't block unlock.
  Future<String?> findMatchingV1LegacySuffix(List<String> tokens) async {
    if (tokens.length < 3) return null;
    final cfgFile = await _configFile();
    if (!await cfgFile.exists()) return null;
    final config = jsonDecode(await cfgFile.readAsString()) as Map<String, dynamic>;
    if ((config['v'] as int? ?? 1) != 1) return null;

    // Limit suffix scan to at most 2 latest suffixes to keep v1 PBKDF2 snappy
    final minStart = (tokens.length - 4) > 0 ? tokens.length - 4 : 0;
    for (var start = tokens.length - 3; start >= minStart; start--) {
      final candidate = tokens.sublist(start).join('|');
      final res = await tryUnlock(candidate);
      if (res != null) return candidate;
    }
    return null;
  }

  /// Fast suffix-matching for v2 gestures (SHA-256): even if the user tapped
  /// another card before starting their secret sequence, completing the sequence
  /// anywhere at the tail of [tokens] matches instantaneously.
  Future<String?> findMatchingV2GestureSuffix(List<String> tokens) async {
    if (tokens.length < 3) return null;
    final cfgFile = await _configFile();
    if (!await cfgFile.exists()) return null;

    final config = jsonDecode(await cfgFile.readAsString()) as Map<String, dynamic>;
    final a = config['a'] as Map<String, dynamic>;
    final b = config['b'] as Map<String, dynamic>;
    if (!a.containsKey('gh') && !b.containsKey('gh')) return null;

    for (var start = tokens.length - 3; start >= 0; start--) {
      final candidate = tokens.sublist(start).join('|');
      if (await _matchesGestureEntry(candidate, a) ||
          await _matchesGestureEntry(candidate, b)) {
        return candidate;
      }
    }
    return null;
  }

  Future<bool> _matchesGestureEntry(
    String gesture,
    Map<String, dynamic> entry,
  ) async {
    final gsRaw = entry['gs'] as String?;
    final ghRaw = entry['gh'] as String?;
    if (gsRaw == null || ghRaw == null) return false;
    final computed = await VaultCrypto.hashGesture(gesture, base64Decode(gsRaw));
    final expected = base64Decode(ghRaw);
    return listEquals(computed, expected);
  }

  /// Unlocks a v2 vault using BOTH the secret gesture and password.
  /// Checks gesture hash first so PBKDF2 runs only ONCE on the matched vault entry.
  Future<VaultType?> tryUnlockWithPassword(
    String gestureSequence,
    String password,
  ) async {
    final cfgFile = await _configFile();
    if (!await cfgFile.exists()) return null;
    final config = jsonDecode(await cfgFile.readAsString()) as Map<String, dynamic>;
    final combined = VaultCrypto.combineGestureAndPassword(gestureSequence, password);

    final a = config['a'] as Map<String, dynamic>;
    if (await _matchesGestureEntry(gestureSequence, a)) {
      final key = await _tryUnwrap(combined, a);
      if (key != null) {
        await _loadVault(VaultType.real, key);
        return VaultType.real;
      }
      _pendingLogs.add(AccessLogEntry(timestamp: DateTime.now(), success: false));
      return null;
    }

    final b = config['b'] as Map<String, dynamic>;
    if (await _matchesGestureEntry(gestureSequence, b)) {
      final key = await _tryUnwrap(combined, b);
      if (key != null) {
        await _loadVault(VaultType.decoy, key);
        return VaultType.decoy;
      }
      _pendingLogs.add(AccessLogEntry(timestamp: DateTime.now(), success: false));
      return null;
    }

    return tryUnlock(combined);
  }

  /// Losslessly upgrades an unlocked v1 vault entry to v2 (adds password protection)
  /// without modifying any encrypted files or database indexes.
  Future<void> upgradeActiveV1VaultToV2({
    required String gesture,
    required String password,
  }) async {
    final dek = _activeKey;
    final type = _activeType;
    if (dek == null || type == null) throw StateError('Vault must be unlocked');

    final cfgFile = await _configFile();
    final config = jsonDecode(await cfgFile.readAsString()) as Map<String, dynamic>;
    final keyName = type == VaultType.real ? 'a' : 'b';
    config[keyName] = await _buildV2Entry(gesture, password, dek);

    // Only bump version to 2 once both entries or active entry is upgraded;
    // keep per-entry gs/gh so the other entry still works if not yet upgraded.
    final a = config['a'] as Map<String, dynamic>;
    final b = config['b'] as Map<String, dynamic>;
    if (a.containsKey('gh') && b.containsKey('gh')) {
      config['v'] = 2;
    }
    await cfgFile.writeAsString(jsonEncode(config), flush: true);
  }

  /// Attempts to unlock either the Real or Decoy vault.
  /// Returns the unlocked [VaultType], or null if the secret matches neither.
  Future<VaultType?> tryUnlock(String secretSequence) async {
    final cfgFile = await _configFile();
    if (!await cfgFile.exists()) return null;

    final config = jsonDecode(await cfgFile.readAsString()) as Map<String, dynamic>;

    // Try Real vault first
    final realEntry = config['a'] as Map<String, dynamic>;
    final realKey = await _tryUnwrap(secretSequence, realEntry);
    if (realKey != null) {
      await _loadVault(VaultType.real, realKey);
      return VaultType.real;
    }

    // Try Decoy vault
    final decoyEntry = config['b'] as Map<String, dynamic>;
    final decoyKey = await _tryUnwrap(secretSequence, decoyEntry);
    if (decoyKey != null) {
      await _loadVault(VaultType.decoy, decoyKey);
      return VaultType.decoy;
    }

    _pendingLogs.add(AccessLogEntry(timestamp: DateTime.now(), success: false));
    return null;
  }

  Future<SecretKey?> _tryUnwrap(
    String secretSequence,
    Map<String, dynamic> entry,
  ) async {
    try {
      final salt = base64Decode(entry['s'] as String);
      final wrapped = base64Decode(entry['k'] as String);
      final kek = await VaultCrypto.deriveKek(secretSequence, salt);
      return await VaultCrypto.unwrapKey(wrapped, kek);
    } on SecretBoxAuthenticationError {
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _loadVault(VaultType type, SecretKey key) async {
    _activeKey = key;
    _activeType = type;

    final idxFile = await _indexFile(type);
    if (await idxFile.exists()) {
      final enc = await idxFile.readAsBytes();
      final plain = await VaultCrypto.decryptBytes(enc, key);
      _db = VaultDatabase.decode(utf8.decode(plain));
    } else {
      _db = const VaultDatabase();
    }

    if (type == VaultType.real) {
      final logs = [
        ..._db.accessLogs,
        ..._pendingLogs,
        AccessLogEntry(timestamp: DateTime.now(), success: true),
      ];
      _pendingLogs.clear();
      // Keep last 50 logs
      final trimmed = logs.length > 50 ? logs.sublist(logs.length - 50) : logs;
      _db = VaultDatabase(
        folders: _db.folders,
        items: _db.items,
        accessLogs: trimmed,
      );
      await _saveIndex();
    }
  }

  Future<void> _saveIndex() async {
    if (_activeKey == null || _activeType == null) return;
    final plain = Uint8List.fromList(utf8.encode(_db.encode()));
    final enc = await VaultCrypto.encryptBytes(plain, _activeKey!);
    final idxFile = await _indexFile(_activeType!);
    await idxFile.writeAsBytes(enc, flush: true);
  }

  /// Exports the entire private vault directory (.sys_cache_v1) into a single
  /// streaming AES-256-GCM encrypted `.dmbak` archive protected by [transferPassword].
  /// Memory-safe for large video vaults (streams in 1MB chunks).
  Future<void> exportEncryptedBackup({
    required File outputFile,
    required String transferPassword,
  }) async {
    if (_activeKey == null || _activeType != VaultType.real) {
      throw StateError('Real vault must be unlocked');
    }
    final dir = await _ensureVaultDir();
    final files = dir
        .listSync()
        .whereType<File>()
        .where((f) => !f.path.endsWith('.nomedia'))
        .toList();

    final salt = VaultCrypto.generateRandomBytes(16);
    final backupKey = await VaultCrypto.deriveKek(transferPassword, salt);
    final rafOut = await outputFile.open(mode: FileMode.write);
    try {
      // Header: "DMBK1" (5 bytes) + salt (16 bytes) + fileCount (4 bytes)
      await rafOut.writeFrom(utf8.encode('DMBK1'));
      await rafOut.writeFrom(salt);
      final countBd = ByteData(4)..setUint32(0, files.length, Endian.big);
      await rafOut.writeFrom(countBd.buffer.asUint8List());

      const chunkSize = VaultCrypto.chunkPlaintextSize;
      for (final f in files) {
        final name = f.uri.pathSegments.last;
        final encName = await VaultCrypto.encryptBytes(
          Uint8List.fromList(utf8.encode(name)),
          backupKey,
        );
        final fileLen = await f.length();

        final metaBd = ByteData(12)
          ..setUint32(0, encName.length, Endian.big)
          ..setUint64(4, fileLen, Endian.big);
        await rafOut.writeFrom(metaBd.buffer.asUint8List());
        await rafOut.writeFrom(encName);

        final rafIn = await f.open(mode: FileMode.read);
        try {
          var remaining = fileLen;
          while (remaining > 0) {
            final toRead = remaining > chunkSize ? chunkSize : remaining;
            final chunk = await rafIn.read(toRead);
            if (chunk.isEmpty) break;
            final encChunk = await VaultCrypto.encryptBytes(chunk, backupKey);
            await rafOut.writeFrom(encChunk);
            remaining -= chunk.length;
          }
        } finally {
          await rafIn.close();
        }
      }
    } finally {
      await rafOut.close();
    }
  }

  /// Restores an encrypted `.dmbak` archive into the private vault directory,
  /// preserving all encrypted files, notes, folders, gestures, and passwords.
  /// Throws [SecretBoxAuthenticationError] on wrong [transferPassword] before
  /// modifying existing vault files.
  Future<int> importEncryptedBackup({
    required File backupFile,
    required String transferPassword,
  }) async {
    final rafIn = await backupFile.open(mode: FileMode.read);
    try {
      final header = await rafIn.read(25); // 5 magic + 16 salt + 4 count
      if (header.length < 25 || utf8.decode(header.sublist(0, 5)) != 'DMBK1') {
        throw const FormatException('ملف النسخة الاحتياطية غير صالح');
      }
      final salt = header.sublist(5, 21);
      final fileCount = ByteData.sublistView(header, 21, 25).getUint32(0, Endian.big);
      final backupKey = await VaultCrypto.deriveKek(transferPassword, salt);

      final dir = await _ensureVaultDir();
      const chunkSize = VaultCrypto.chunkPlaintextSize;
      const overhead = VaultCrypto.nonceLength + VaultCrypto.macLength;

      for (var i = 0; i < fileCount; i++) {
        final metaBytes = await rafIn.read(12);
        if (metaBytes.length < 12) {
          throw const FormatException('Truncated backup entry');
        }
        final metaBd = ByteData.sublistView(metaBytes);
        final encNameLen = metaBd.getUint32(0, Endian.big);
        final fileLen = metaBd.getUint64(4, Endian.big);

        final encName = await rafIn.read(encNameLen);
        // Authenticates password on the very first entry before writing anything
        final name = utf8.decode(await VaultCrypto.decryptBytes(encName, backupKey));
        final safeName = name.split('/').last.split('\\').last;

        final outFile = File('${dir.path}/$safeName');
        final rafOut = await outFile.open(mode: FileMode.write);
        try {
          var remaining = fileLen;
          while (remaining > 0) {
            final plainLen = remaining > chunkSize ? chunkSize : remaining;
            final encChunk = await rafIn.read(plainLen + overhead);
            if (encChunk.length != plainLen + overhead) {
              throw const FormatException('Truncated backup chunk');
            }
            final plain = await VaultCrypto.decryptBytes(encChunk, backupKey);
            await rafOut.writeFrom(plain);
            remaining -= plainLen;
          }
        } finally {
          await rafOut.close();
        }
      }
      lock();
      return fileCount;
    } finally {
      await rafIn.close();
    }
  }

  /// Immediately locks the vault and wipes in-memory state.
  void lock() {
    _activeKey = null;
    _activeType = null;
    _db = const VaultDatabase();
    for (final bytes in _thumbCache.values) {
      bytes.fillRange(0, bytes.length, 0);
    }
    _thumbCache.clear();
  }

  Future<Uint8List> extractRawKeyBytes() async {
    final key = _activeKey;
    if (key == null) throw StateError('Vault is locked');
    return Uint8List.fromList(await key.extractBytes());
  }

  /// Imports a file from disk into the encrypted vault using random UUID `.dat` name.
  Future<VaultItem> importFile({
    required File sourceFile,
    required VaultItemType type,
    required String originalTitle,
    required String mimeType,
    String? folderId,
    Uint8List? thumbnailBytes,
  }) async {
    final key = _activeKey;
    if (key == null) throw StateError('Vault is locked');

    final id = _uuid.v4();
    final encName = '${_uuid.v4().replaceAll('-', '')}.dat';
    final destFile = await encryptedFileFor(encName);

    final sizeBytes = await VaultCrypto.encryptFileChunked(sourceFile, destFile, key);

    String? thumbName;
    if (thumbnailBytes != null && thumbnailBytes.isNotEmpty) {
      thumbName = '${_uuid.v4().replaceAll('-', '')}.thm';
      final thumbFile = await encryptedFileFor(thumbName);
      await VaultCrypto.encryptRawBytesToChunkedFile(thumbnailBytes, thumbFile, key);
    }

    final now = DateTime.now();
    final item = VaultItem(
      id: id,
      type: type,
      title: originalTitle,
      mimeType: mimeType,
      sizeBytes: sizeBytes,
      folderId: folderId,
      encryptedFileName: encName,
      thumbnailFileName: thumbName,
      createdAt: now,
      updatedAt: now,
    );

    _db = VaultDatabase(
      folders: _db.folders,
      items: [item, ..._db.items],
      accessLogs: _db.accessLogs,
    );
    await _saveIndex();
    return item;
  }

  /// Imports raw bytes (e.g. from photo_manager or in-memory capture) directly into encrypted vault.
  Future<VaultItem> importBytes({
    required Uint8List plainBytes,
    required VaultItemType type,
    required String originalTitle,
    required String mimeType,
    String? folderId,
    Uint8List? thumbnailBytes,
  }) async {
    final key = _activeKey;
    if (key == null) throw StateError('Vault is locked');

    final id = _uuid.v4();
    final encName = '${_uuid.v4().replaceAll('-', '')}.dat';
    final destFile = await encryptedFileFor(encName);
    await VaultCrypto.encryptRawBytesToChunkedFile(plainBytes, destFile, key);

    String? thumbName;
    if (thumbnailBytes != null && thumbnailBytes.isNotEmpty) {
      thumbName = '${_uuid.v4().replaceAll('-', '')}.thm';
      final thumbFile = await encryptedFileFor(thumbName);
      await VaultCrypto.encryptRawBytesToChunkedFile(thumbnailBytes, thumbFile, key);
    }

    final now = DateTime.now();
    final item = VaultItem(
      id: id,
      type: type,
      title: originalTitle,
      mimeType: mimeType,
      sizeBytes: plainBytes.length,
      folderId: folderId,
      encryptedFileName: encName,
      thumbnailFileName: thumbName,
      createdAt: now,
      updatedAt: now,
    );

    _db = VaultDatabase(
      folders: _db.folders,
      items: [item, ..._db.items],
      accessLogs: _db.accessLogs,
    );
    await _saveIndex();
    return item;
  }

  Future<Uint8List> decryptItemToMemory(VaultItem item) async {
    final key = _activeKey;
    if (key == null) throw StateError('Vault is locked');
    if (item.encryptedFileName == null) {
      throw StateError('Item has no binary payload');
    }
    final file = await encryptedFileFor(item.encryptedFileName!);
    return VaultCrypto.decryptFileChunkedToBytes(file, key);
  }

  Future<Uint8List?> decryptThumbnailToMemory(VaultItem item) async {
    final key = _activeKey;
    if (key == null || item.thumbnailFileName == null) return null;
    final cached = _thumbCache[item.id];
    if (cached != null) return cached;
    final file = await encryptedFileFor(item.thumbnailFileName!);
    if (!await file.exists()) return null;
    final bytes = await VaultCrypto.decryptFileChunkedToBytes(file, key);
    _thumbCache[item.id] = bytes;
    return bytes;
  }

  Future<void> exportItemToFile(VaultItem item, File outputFile) async {
    final key = _activeKey;
    if (key == null) throw StateError('Vault is locked');
    if (item.encryptedFileName == null) return;
    final encFile = await encryptedFileFor(item.encryptedFileName!);
    await VaultCrypto.decryptFileChunkedToFile(encFile, outputFile, key);
  }

  Future<VaultItem> saveNote({
    String? existingId,
    required String title,
    required String body,
    List<NoteChecklistItem> checklist = const [],
    List<String> attachedPhotoIds = const [],
    String? folderId,
  }) async {
    if (_activeKey == null) throw StateError('Vault is locked');
    final now = DateTime.now();

    if (existingId != null) {
      final updated = _db.items.map((item) {
        if (item.id != existingId) return item;
        return item.copyWith(
          title: title,
          noteBody: body,
          checklist: checklist,
          attachedPhotoIds: attachedPhotoIds,
          folderId: folderId,
          updatedAt: now,
        );
      }).toList();
      _db = VaultDatabase(
        folders: _db.folders,
        items: updated,
        accessLogs: _db.accessLogs,
      );
      await _saveIndex();
      return updated.firstWhere((e) => e.id == existingId);
    }

    final note = VaultItem(
      id: _uuid.v4(),
      type: VaultItemType.note,
      title: title,
      mimeType: 'text/plain',
      sizeBytes: utf8.encode(body).length,
      folderId: folderId,
      noteBody: body,
      checklist: checklist,
      attachedPhotoIds: attachedPhotoIds,
      createdAt: now,
      updatedAt: now,
    );

    _db = VaultDatabase(
      folders: _db.folders,
      items: [note, ..._db.items],
      accessLogs: _db.accessLogs,
    );
    await _saveIndex();
    return note;
  }

  Future<void> toggleFavorite(String itemId) async {
    if (_activeKey == null) return;
    final updated = _db.items
        .map((e) => e.id == itemId ? e.copyWith(isFavorite: !e.isFavorite) : e)
        .toList();
    _db = VaultDatabase(
      folders: _db.folders,
      items: updated,
      accessLogs: _db.accessLogs,
    );
    await _saveIndex();
  }

  Future<void> moveToFolder(String itemId, String? folderId) async {
    if (_activeKey == null) return;
    final updated = _db.items
        .map(
          (e) => e.id == itemId
              ? e.copyWith(folderId: folderId, clearFolder: folderId == null)
              : e,
        )
        .toList();
    _db = VaultDatabase(
      folders: _db.folders,
      items: updated,
      accessLogs: _db.accessLogs,
    );
    await _saveIndex();
  }

  Future<void> deleteItem(VaultItem item) async {
    if (_activeKey == null) return;
    if (item.encryptedFileName != null) {
      final f = await encryptedFileFor(item.encryptedFileName!);
      if (await f.exists()) await f.delete();
    }
    if (item.thumbnailFileName != null) {
      final tf = await encryptedFileFor(item.thumbnailFileName!);
      if (await tf.exists()) await tf.delete();
    }
    _db = VaultDatabase(
      folders: _db.folders,
      items: _db.items.where((e) => e.id != item.id).toList(),
      accessLogs: _db.accessLogs,
    );
    await _saveIndex();
  }

  Future<VaultFolder> createFolder(String name) async {
    if (_activeKey == null) throw StateError('Vault is locked');
    final folder = VaultFolder(
      id: _uuid.v4(),
      name: name,
      createdAt: DateTime.now(),
    );
    _db = VaultDatabase(
      folders: [..._db.folders, folder],
      items: _db.items,
      accessLogs: _db.accessLogs,
    );
    await _saveIndex();
    return folder;
  }

  Future<void> deleteFolder(String folderId) async {
    if (_activeKey == null) return;
    final updatedItems = _db.items
        .map((e) => e.folderId == folderId ? e.copyWith(clearFolder: true) : e)
        .toList();
    _db = VaultDatabase(
      folders: _db.folders.where((f) => f.id != folderId).toList(),
      items: updatedItems,
      accessLogs: _db.accessLogs,
    );
    await _saveIndex();
  }
}
