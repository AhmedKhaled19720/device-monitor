import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:device_monitor/core/crypto/vault_crypto.dart';
import 'package:device_monitor/core/storage/vault_models.dart';
import 'package:device_monitor/core/storage/vault_service.dart';
import 'package:device_monitor/features/decoy/stealth_controller.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('VaultCrypto DMV1 & AES-256-GCM', () {
    test('encrypts and decrypts multi-chunk (2.3MB) file byte-for-byte', () async {
      final tempDir = await Directory.systemTemp.createTemp('dmv1_test_');
      try {
        final key = await VaultCrypto.generateVaultKey();
        final plainSize = (2 * 1024 * 1024) + 314159; // > 2 chunks
        final plainBytes = Uint8List.fromList(
          List<int>.generate(plainSize, (i) => (i * 31 + 7) & 0xFF),
        );

        final srcFile = File('${tempDir.path}/src.bin');
        final encFile = File('${tempDir.path}/enc.dat');
        final expFile = File('${tempDir.path}/exp.bin');
        await srcFile.writeAsBytes(plainBytes);

        final writtenLen = await VaultCrypto.encryptFileChunked(srcFile, encFile, key);
        expect(writtenLen, plainSize);

        // Decrypt to RAM
        final ramPlain = await VaultCrypto.decryptFileChunkedToBytes(encFile, key);
        expect(ramPlain, plainBytes);

        // Decrypt to export file
        await VaultCrypto.decryptFileChunkedToFile(encFile, expFile, key);
        expect(await expFile.readAsBytes(), plainBytes);

        // Tamper test: flip 1 byte in encrypted file -> must fail GCM auth
        final tampered = await encFile.readAsBytes();
        tampered[40] ^= 0xFF;
        await encFile.writeAsBytes(tampered);
        await expectLater(
          VaultCrypto.decryptFileChunkedToBytes(encFile, key),
          throwsA(isA<SecretBoxAuthenticationError>()),
        );
      } finally {
        await tempDir.delete(recursive: true);
      }
    });
  });

  group('Dual-Vault Isolation & StealthSequenceController', () {
    test('real and decoy vaults are completely isolated and log failed attempts', () async {
      final tempDir = await Directory.systemTemp.createTemp('vault_test_');
      try {
        final service = VaultService(overrideRootDir: tempDir);
        expect(await service.isInitialized(), isFalse);

        const realSeq = 'T:battery|T:battery|S:storage_left|L:version';
        const realPwd = 'secret_pass_1';
        const decoySeq = 'T:ram|T:ram|T:device';
        const decoyPwd = 'decoy_pass_2';

        final recoveryKey = await service.initializeVaults(
          realGesture: realSeq,
          realPassword: realPwd,
          decoyGesture: decoySeq,
          decoyPassword: decoyPwd,
        );
        expect(recoveryKey.startsWith('DM-'), isTrue);
        expect(await service.isInitialized(), isTrue);

        // Wrong gesture must return none
        final badMatch = await service.checkGesture('T:battery|T:ram|T:device');
        expect(badMatch.status, GestureMatchStatus.none);

        // Right gesture requires password (and works even with preceding accidental taps)
        final realMatch = await service.checkGesture(realSeq);
        expect(realMatch.status, GestureMatchStatus.v2RequiresPassword);
        final suffixMatch = await service.findMatchingV2GestureSuffix([
          'T:ram',
          'T:device',
          ...realSeq.split('|'),
        ]);
        expect(suffixMatch, realSeq);

        // Wrong password fails silently
        expect(await service.tryUnlockWithPassword(realSeq, 'wrong_pwd'), isNull);
        expect(service.isUnlocked, isFalse);

        // Correct gesture + password unlocks Real vault
        final unlockedReal = await service.tryUnlockWithPassword(realSeq, realPwd);
        expect(unlockedReal, VaultType.real);
        expect(service.isUnlocked, isTrue);

        // Verify failed attempt was logged in Real vault
        expect(service.db.accessLogs.any((l) => !l.success), isTrue);
        expect(service.db.accessLogs.any((l) => l.success), isTrue);

        // Save secret note, folder, and encrypted binary
        final folder = await service.createFolder('Private Docs');
        final note = await service.saveNote(
          title: 'Bank PIN',
          body: 'Secret body 9988',
          checklist: [const NoteChecklistItem(text: 'Task 1', checked: true)],
          folderId: folder.id,
        );
        final secretBytes = Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8]);
        final photo = await service.importBytes(
          plainBytes: secretBytes,
          type: VaultItemType.photo,
          originalTitle: 'secret_id.jpg',
          mimeType: 'image/jpeg',
          folderId: folder.id,
        );

        expect(service.db.items.length, 2);
        expect(await service.decryptItemToMemory(photo), secretBytes);

        // Lock and verify memory cleared
        service.lock();
        expect(service.isUnlocked, isFalse);
        expect(service.db.items, isEmpty);

        // Unlock Decoy vault -> must see ZERO items and ZERO folders from Real vault
        final decoyMatch = await service.checkGesture(decoySeq);
        expect(decoyMatch.status, GestureMatchStatus.v2RequiresPassword);
        final unlockedDecoy = await service.tryUnlockWithPassword(decoySeq, decoyPwd);
        expect(unlockedDecoy, VaultType.decoy);
        expect(service.db.items, isEmpty);
        expect(service.db.folders, isEmpty);

        // Add decoy note and verify it stays isolated
        await service.saveNote(title: 'Shopping list', body: 'Milk, Bread');
        expect(service.db.items.length, 1);
        service.lock();

        // Re-unlock Real vault -> still has original 2 items intact
        await service.tryUnlockWithPassword(realSeq, realPwd);
        expect(service.db.items.length, 2);
        expect(service.db.items.any((i) => i.id == note.id), isTrue);
        service.lock();

        // Simulate forgetting gesture/password -> recover with Master Recovery Key
        expect(await service.tryUnlockWithRecoveryKey('DM-WRONG-KEY'), isFalse);
        expect(await service.tryUnlockWithRecoveryKey(recoveryKey), isTrue);
        expect(service.db.items.length, 2);

        // Reset credentials via recovery and verify old creds stop working & new creds work
        const newSeq = 'T:device|T:device|L:version';
        const newPwd = 'brand_new_pass';
        await service.updateRealCredentials(newGesture: newSeq, newPassword: newPwd);
        service.lock();

        expect((await service.checkGesture(realSeq)).status, GestureMatchStatus.none);
        expect((await service.checkGesture(newSeq)).status, GestureMatchStatus.v2RequiresPassword);
        expect(await service.tryUnlockWithPassword(newSeq, newPwd), VaultType.real);
        expect(service.db.items.length, 2);

        // Export encrypted .dmbak backup and restore onto a brand new device directory
        final backupFile = File('${tempDir.path}/transfer.dmbak');
        await service.exportEncryptedBackup(
          outputFile: backupFile,
          transferPassword: 'transfer_pass_99',
        );
        expect(await backupFile.exists(), isTrue);

        final newDeviceDir = await Directory.systemTemp.createTemp('new_phone_');
        try {
          final newService = VaultService(overrideRootDir: newDeviceDir);
          // Wrong backup password must throw before writing anything
          await expectLater(
            newService.importEncryptedBackup(
              backupFile: backupFile,
              transferPassword: 'wrong_transfer_pass',
            ),
            throwsA(isA<SecretBoxAuthenticationError>()),
          );

          final count = await newService.importEncryptedBackup(
            backupFile: backupFile,
            transferPassword: 'transfer_pass_99',
          );
          expect(count, greaterThanOrEqualTo(4));
          expect(await newService.tryUnlockWithPassword(newSeq, newPwd), VaultType.real);
          expect(newService.db.items.length, 2);
          final restoredPhoto = newService.db.items.firstWhere((i) => i.type == VaultItemType.photo);
          expect(await newService.decryptItemToMemory(restoredPhoto), secretBytes);
        } finally {
          await newDeviceDir.delete(recursive: true);
        }

        // Verify .nomedia exists in hidden dir
        final nomedia = File('${tempDir.path}/.sys_cache_v1/.nomedia');
        expect(await nomedia.exists(), isTrue);
      } finally {
        await tempDir.delete(recursive: true);
      }
    });

    test('StealthSequenceController buffers and resets on timeout', () async {
      final ctrl = StealthSequenceController(
        timeout: const Duration(milliseconds: 150),
      );
      ctrl.addToken('T:battery');
      ctrl.addToken('S:storage_left');
      expect(ctrl.encoded, 'T:battery|S:storage_left');

      await Future<void>.delayed(const Duration(milliseconds: 220));
      expect(ctrl.tokens, isEmpty);
      ctrl.dispose();
    });
  });
}
