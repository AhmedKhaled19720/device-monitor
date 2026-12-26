import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import '../platform/native_bridge.dart';

/// Handles all cryptographic operations for the dual-vault system.
/// Uses AES-256-GCM for authenticated encryption and PBKDF2-HMAC-SHA256 for key derivation.
class VaultCrypto {
  static const int chunkPlaintextSize = 1024 * 1024; // 1 MB per chunk
  static const int nonceLength = 12;
  static const int macLength = 16;
  static const List<int> fileMagic = [0x44, 0x4D, 0x56, 0x31]; // "DMV1"
  static const int headerLength = 16; // 4 magic + 4 chunkSize + 8 totalLen

  static final AesGcm _aesGcm = AesGcm.with256bits();
  static final Sha256 _sha256 = Sha256();
  static final Pbkdf2 _pbkdf2 = Pbkdf2(
    macAlgorithm: Hmac.sha256(),
    iterations: 120000,
    bits: 256,
  );

  static String combineGestureAndPassword(String gesture, String password) =>
      '$gesture::$password';

  static Future<Uint8List> hashGesture(String gesture, List<int> salt) async {
    final digest = await _sha256.hash([...salt, ...utf8.encode(gesture)]);
    return Uint8List.fromList(digest.bytes);
  }

  static Uint8List generateRandomBytes(int length) {
    final rng = Random.secure();
    return Uint8List.fromList(
      List<int>.generate(length, (_) => rng.nextInt(256)),
    );
  }

  static Future<SecretKey> generateVaultKey() async {
    return _aesGcm.newSecretKey();
  }

  static Future<SecretKey> deriveKek(String secretSequence, List<int> salt) async {
    final saltBytes = Uint8List.fromList(salt);
    final nativeBytes = await NativeBridge.derivePbkdf2(
      secret: secretSequence,
      salt: saltBytes,
      iterations: 120000,
    );
    if (nativeBytes != null && nativeBytes.length == 32) {
      return SecretKey(nativeBytes);
    }
    // Fallback on unit tests / older APIs: run in background Isolate
    final derived = await Isolate.run(() async {
      final pbkdf2 = Pbkdf2(
        macAlgorithm: Hmac.sha256(),
        iterations: 120000,
        bits: 256,
      );
      final key = await pbkdf2.deriveKey(
        secretKey: SecretKey(utf8.encode(secretSequence)),
        nonce: saltBytes,
      );
      return Uint8List.fromList(await key.extractBytes());
    });
    return SecretKey(derived);
  }

  /// Encrypts a 32-byte DEK using the derived KEK.
  static Future<Uint8List> wrapKey(SecretKey dek, SecretKey kek) async {
    final mutableDek = Uint8List.fromList(await dek.extractBytes());
    try {
      return await encryptBytes(mutableDek, kek);
    } finally {
      mutableDek.fillRange(0, mutableDek.length, 0);
    }
  }

  /// Attempts to decrypt a wrapped DEK. Throws [SecretBoxAuthenticationError] on wrong secret.
  static Future<SecretKey> unwrapKey(Uint8List wrappedBlob, SecretKey kek) async {
    final plain = await decryptBytes(wrappedBlob, kek);
    return SecretKey(plain);
  }

  /// Encrypts an in-memory byte buffer as [12-byte nonce][ciphertext][16-byte MAC].
  static Future<Uint8List> encryptBytes(Uint8List plain, SecretKey key) async {
    final nonce = generateRandomBytes(nonceLength);
    final box = await _aesGcm.encrypt(
      plain,
      secretKey: key,
      nonce: nonce,
    );
    final out = BytesBuilder(copy: false)
      ..add(box.nonce)
      ..add(box.cipherText)
      ..add(box.mac.bytes);
    return out.toBytes();
  }

  /// Decrypts an in-memory [12-byte nonce][ciphertext][16-byte MAC] buffer.
  static Future<Uint8List> decryptBytes(Uint8List blob, SecretKey key) async {
    if (blob.length < nonceLength + macLength) {
      throw const FormatException('Corrupted encrypted payload');
    }
    final nonce = blob.sublist(0, nonceLength);
    final macStart = blob.length - macLength;
    final cipherText = blob.sublist(nonceLength, macStart);
    final mac = Mac(blob.sublist(macStart));
    final box = SecretBox(cipherText, nonce: nonce, mac: mac);
    final plain = await _aesGcm.decrypt(box, secretKey: key);
    return Uint8List.fromList(plain);
  }

  /// Encrypts a file of any size in 1 MB AES-256-GCM chunks ("DMV1" format)
  /// in a background Isolate so the UI never stutters.
  static Future<int> encryptFileChunked(
    File inputFile,
    File outputFile,
    SecretKey key,
  ) async {
    final keyBytes = Uint8List.fromList(await key.extractBytes());
    final inPath = inputFile.path;
    final outPath = outputFile.path;
    try {
      return await Isolate.run(() async {
        final aes = AesGcm.with256bits();
        final sk = SecretKey(keyBytes);
        final src = File(inPath);
        final dst = File(outPath);
        final totalLen = await src.length();
        final rafIn = await src.open(mode: FileMode.read);
        final rafOut = await dst.open(mode: FileMode.write);
        try {
          final header = ByteData(headerLength);
          for (var i = 0; i < 4; i++) {
            header.setUint8(i, fileMagic[i]);
          }
          header.setUint32(4, chunkPlaintextSize, Endian.big);
          header.setUint64(8, totalLen, Endian.big);
          await rafOut.writeFrom(header.buffer.asUint8List());

          var remaining = totalLen;
          while (remaining > 0) {
            final toRead = remaining > chunkPlaintextSize ? chunkPlaintextSize : remaining;
            final chunk = await rafIn.read(toRead);
            if (chunk.isEmpty) break;

            final nonce = generateRandomBytes(nonceLength);
            final box = await aes.encrypt(chunk, secretKey: sk, nonce: nonce);
            await rafOut.writeFrom(box.nonce);
            await rafOut.writeFrom(box.cipherText);
            await rafOut.writeFrom(box.mac.bytes);
            remaining -= chunk.length;
          }
          return totalLen;
        } finally {
          await rafIn.close();
          await rafOut.close();
        }
      });
    } finally {
      keyBytes.fillRange(0, keyBytes.length, 0);
    }
  }

  /// Encrypts raw in-memory bytes into a DMV1 chunked file.
  static Future<void> encryptRawBytesToChunkedFile(
    Uint8List plainBytes,
    File outputFile,
    SecretKey key,
  ) async {
    final rafOut = await outputFile.open(mode: FileMode.write);
    try {
      final totalLen = plainBytes.length;
      final header = ByteData(headerLength);
      for (var i = 0; i < 4; i++) {
        header.setUint8(i, fileMagic[i]);
      }
      header.setUint32(4, chunkPlaintextSize, Endian.big);
      header.setUint64(8, totalLen, Endian.big);
      await rafOut.writeFrom(header.buffer.asUint8List());

      var offset = 0;
      while (offset < totalLen) {
        final end = (offset + chunkPlaintextSize) > totalLen
            ? totalLen
            : offset + chunkPlaintextSize;
        final chunk = plainBytes.sublist(offset, end);
        final nonce = generateRandomBytes(nonceLength);
        final box = await _aesGcm.encrypt(chunk, secretKey: key, nonce: nonce);
        await rafOut.writeFrom(box.nonce);
        await rafOut.writeFrom(box.cipherText);
        await rafOut.writeFrom(box.mac.bytes);
        offset = end;
      }
    } finally {
      await rafOut.close();
    }
  }

  /// Decrypts a DMV1 chunked file directly into RAM in a background Isolate.
  static Future<Uint8List> decryptFileChunkedToBytes(
    File encryptedFile,
    SecretKey key,
  ) async {
    final keyBytes = Uint8List.fromList(await key.extractBytes());
    final path = encryptedFile.path;
    try {
      return await Isolate.run(() async {
        final aes = AesGcm.with256bits();
        final sk = SecretKey(keyBytes);
        final raf = await File(path).open(mode: FileMode.read);
        try {
          final headerBytes = await raf.read(headerLength);
          if (headerBytes.length < headerLength) {
            throw const FormatException('Invalid encrypted file header');
          }
          for (var i = 0; i < 4; i++) {
            if (headerBytes[i] != fileMagic[i]) {
              throw const FormatException('Invalid DMV1 magic header');
            }
          }
          final bd = ByteData.sublistView(headerBytes);
          final cSize = bd.getUint32(4, Endian.big);
          final totalLen = bd.getUint64(8, Endian.big);

          final builder = BytesBuilder(copy: false);
          var remaining = totalLen;
          while (remaining > 0) {
            final plainLen = remaining > cSize ? cSize : remaining;
            final encChunkLen = nonceLength + plainLen + macLength;
            final encChunk = await raf.read(encChunkLen);
            if (encChunk.length != encChunkLen) {
              throw const FormatException('Truncated encrypted chunk');
            }
            final nonce = encChunk.sublist(0, nonceLength);
            final macStart = encChunk.length - macLength;
            final cipherText = encChunk.sublist(nonceLength, macStart);
            final mac = Mac(encChunk.sublist(macStart));
            final plain = await aes.decrypt(
              SecretBox(cipherText, nonce: nonce, mac: mac),
              secretKey: sk,
            );
            builder.add(plain);
            remaining -= plainLen;
          }
          return builder.toBytes();
        } finally {
          await raf.close();
        }
      });
    } finally {
      keyBytes.fillRange(0, keyBytes.length, 0);
    }
  }

  /// Decrypts a DMV1 chunked file to an external file (used only on explicit user export).
  static Future<void> decryptFileChunkedToFile(
    File encryptedFile,
    File outputFile,
    SecretKey key,
  ) async {
    final rafIn = await encryptedFile.open(mode: FileMode.read);
    final rafOut = await outputFile.open(mode: FileMode.write);
    try {
      final headerBytes = await rafIn.read(headerLength);
      if (headerBytes.length < headerLength) {
        throw const FormatException('Invalid encrypted file header');
      }
      final bd = ByteData.sublistView(headerBytes);
      final cSize = bd.getUint32(4, Endian.big);
      final totalLen = bd.getUint64(8, Endian.big);

      var remaining = totalLen;
      while (remaining > 0) {
        final plainLen = remaining > cSize ? cSize : remaining;
        final encChunk = await rafIn.read(nonceLength + plainLen + macLength);
        final plain = await decryptBytes(encChunk, key);
        await rafOut.writeFrom(plain);
        remaining -= plainLen;
      }
    } finally {
      await rafIn.close();
      await rafOut.close();
    }
  }
}
