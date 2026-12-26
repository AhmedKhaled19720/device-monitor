import 'package:flutter/services.dart';

class DeviceStats {
  final int batteryPct;
  final bool isCharging;
  final double batteryTempC;
  final int batteryVoltageMv;
  final String batteryHealth;
  final String batteryTech;
  final int totalRamBytes;
  final int availRamBytes;
  final bool lowMemory;
  final int totalStorageBytes;
  final int freeStorageBytes;
  final String model;
  final String androidVersion;
  final int cpuCores;
  final String abi;
  final String hardware;
  final int uptimeSeconds;
  final String securityPatch;
  final bool adbEnabled;
  final bool isRooted;

  const DeviceStats({
    required this.batteryPct,
    required this.isCharging,
    required this.batteryTempC,
    required this.batteryVoltageMv,
    required this.batteryHealth,
    required this.batteryTech,
    required this.totalRamBytes,
    required this.availRamBytes,
    required this.lowMemory,
    required this.totalStorageBytes,
    required this.freeStorageBytes,
    required this.model,
    required this.androidVersion,
    required this.cpuCores,
    required this.abi,
    required this.hardware,
    required this.uptimeSeconds,
    required this.securityPatch,
    required this.adbEnabled,
    required this.isRooted,
  });

  factory DeviceStats.fromMap(Map<Object?, Object?> map) {
    return DeviceStats(
      batteryPct: (map['batteryPct'] as num?)?.toInt() ?? 0,
      isCharging: map['isCharging'] as bool? ?? false,
      batteryTempC: (map['batteryTempC'] as num?)?.toDouble() ?? 0.0,
      batteryVoltageMv: (map['batteryVoltageMv'] as num?)?.toInt() ?? 0,
      batteryHealth: map['batteryHealth'] as String? ?? 'Normal',
      batteryTech: map['batteryTech'] as String? ?? 'Li-ion',
      totalRamBytes: (map['totalRamBytes'] as num?)?.toInt() ?? 0,
      availRamBytes: (map['availRamBytes'] as num?)?.toInt() ?? 0,
      lowMemory: map['lowMemory'] as bool? ?? false,
      totalStorageBytes: (map['totalStorageBytes'] as num?)?.toInt() ?? 0,
      freeStorageBytes: (map['freeStorageBytes'] as num?)?.toInt() ?? 0,
      model: map['model'] as String? ?? 'Android Device',
      androidVersion: map['androidVersion'] as String? ?? 'Android',
      cpuCores: (map['cpuCores'] as num?)?.toInt() ?? 8,
      abi: map['abi'] as String? ?? 'arm64-v8a',
      hardware: map['hardware'] as String? ?? 'Unknown',
      uptimeSeconds: (map['uptimeSeconds'] as num?)?.toInt() ?? 0,
      securityPatch: map['securityPatch'] as String? ?? 'N/A',
      adbEnabled: map['adbEnabled'] as bool? ?? false,
      isRooted: map['isRooted'] as bool? ?? false,
    );
  }
}

class NativeBridge {
  static const _channel = MethodChannel('com.sysutils.device_monitor/native');

  static Future<DeviceStats> getDeviceStats() async {
    final map = await _channel.invokeMethod<Map<Object?, Object?>>('getDeviceStats');
    return DeviceStats.fromMap(map ?? {});
  }

  /// Native BoringSSL PBKDF2-HMAC-SHA256 on Android 8+ (~25ms vs ~1500ms in Dart).
  /// Returns null on non-Android/test environments so Dart Isolate fallback is used.
  static Future<Uint8List?> derivePbkdf2({
    required String secret,
    required Uint8List salt,
    int iterations = 120000,
  }) async {
    try {
      return await _channel.invokeMethod<Uint8List>('derivePbkdf2', {
        'secret': secret,
        'salt': salt,
        'iterations': iterations,
      });
    } catch (_) {
      return null;
    }
  }

  static Future<void> playEncryptedVideo({
    required String encryptedPath,
    required Uint8List rawKeyBytes,
  }) async {
    await _channel.invokeMethod('playEncryptedVideo', {
      'path': encryptedPath,
      'key': rawKeyBytes,
    });
  }

  static Future<int> getPdfPageCount(Uint8List pdfBytes) async {
    final count = await _channel.invokeMethod<int>('getPdfPageCount', {
      'bytes': pdfBytes,
    });
    return count ?? 0;
  }

  static Future<Uint8List?> renderPdfPage(Uint8List pdfBytes, int pageIndex) async {
    return _channel.invokeMethod<Uint8List>('renderPdfPage', {
      'bytes': pdfBytes,
      'pageIndex': pageIndex,
    });
  }
}
