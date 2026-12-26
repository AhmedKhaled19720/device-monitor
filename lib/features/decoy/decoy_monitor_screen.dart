import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:sensors_plus/sensors_plus.dart';

import '../../core/platform/native_bridge.dart';
import '../../core/storage/vault_models.dart';
import '../../core/storage/vault_service.dart';
import '../vault/vault_home_screen.dart';
import 'onboarding_screen.dart';
import 'stealth_controller.dart';

class DecoyMonitorScreen extends StatefulWidget {
  final VaultService vaultService;

  const DecoyMonitorScreen({super.key, required this.vaultService});

  @override
  State<DecoyMonitorScreen> createState() => _DecoyMonitorScreenState();
}

class _DecoyMonitorScreenState extends State<DecoyMonitorScreen> {
  final StealthSequenceController _stealth = StealthSequenceController();
  DeviceStats? _stats;
  Timer? _refreshTimer;
  bool _checking = false;
  bool _pendingRecheck = false;

  @override
  void initState() {
    super.initState();
    _loadStats();
    _refreshTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      _loadStats();
    });
  }

  Future<void> _loadStats() async {
    final s = await NativeBridge.getDeviceStats();
    if (mounted) setState(() => _stats = s);
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    _stealth.dispose();
    super.dispose();
  }

  Future<void> _handleToken(String token) async {
    _stealth.addToken(token);
    if (_stealth.tokens.length < 3) return;
    if (_checking) {
      _pendingRecheck = true;
      return;
    }

    _checking = true;
    try {
      do {
        _pendingRecheck = false;
        final tokensSnapshot = List<String>.from(_stealth.tokens);
        if (tokensSnapshot.length < 3) break;

        // 1. Instant v2 suffix match (works even if user touched screen beforehand)
        final matchedV2 = await widget.vaultService.findMatchingV2GestureSuffix(tokensSnapshot);
        if (matchedV2 != null && mounted) {
          _stealth.clear();
          final pwd = await _promptPassword();
          if (pwd == null || pwd.isEmpty) break;

          final unlocked = await widget.vaultService.tryUnlockWithPassword(matchedV2, pwd);
          if (unlocked != null && mounted) {
            await _openVault();
          }
          break;
        }

        // 2. Fallback: v1 legacy suffix check or 5-tap recovery
        final matchedV1 = await widget.vaultService.findMatchingV1LegacySuffix(tokensSnapshot);
        if (matchedV1 != null && mounted) {
          _stealth.clear();
          final newPwd = await _promptLegacyUpgradePassword();
          if (newPwd != null && newPwd.length >= 4) {
            await widget.vaultService.upgradeActiveV1VaultToV2(
              gesture: matchedV1,
              password: newPwd,
            );
          }
          if (mounted) await _openVault();
          break;
        } else if (_isFiveVersionTaps(tokensSnapshot) && mounted) {
          _stealth.clear();
          final recoveryCode = await _promptRecoveryKey();
          if (recoveryCode == null || recoveryCode.trim().isEmpty) break;

          final recovered = await widget.vaultService.tryUnlockWithRecoveryKey(recoveryCode);
          if (recovered && mounted) {
            await Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => OnboardingScreen(
                  vaultService: widget.vaultService,
                  isResetMode: true,
                ),
              ),
            );
            widget.vaultService.lock();
          }
          break;
        }
      } while (_pendingRecheck && mounted);
    } finally {
      _checking = false;
      _pendingRecheck = false;
    }
  }

  bool _isFiveVersionTaps(List<String> tokens) {
    if (tokens.length < 5) return false;
    final lastFive = tokens.sublist(tokens.length - 5);
    return lastFive.every((t) => t == 'T:version');
  }

  Future<String?> _promptRecoveryKey() async {
    final ctrl = TextEditingController();
    return showDialog<String>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => AlertDialog(
        title: const Text('System Diagnostics Recovery'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          textCapitalization: TextCapitalization.characters,
          decoration: const InputDecoration(
            hintText: 'DM-XXXX-XXXX-XXXX-XXXX',
            border: OutlineInputBorder(),
          ),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              Navigator.pop(ctx);
              await _importBackupFromRecovery();
            },
            child: const Text('Import Backup'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text),
            child: const Text('Restore'),
          ),
        ],
      ),
    );
  }

  Future<void> _importBackupFromRecovery() async {
    final files = await FilePicker.pickFiles();
    if (files.isEmpty || files.first.path == null || !mounted) return;
    final src = File(files.first.path!);

    final pwdCtrl = TextEditingController();
    final pwd = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Backup Password'),
        content: TextField(
          controller: pwdCtrl,
          obscureText: true,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Enter backup password'),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, pwdCtrl.text),
            child: const Text('Import'),
          ),
        ],
      ),
    );
    if (pwd == null || pwd.isEmpty || !mounted) return;

    try {
      await widget.vaultService.importEncryptedBackup(
        backupFile: src,
        transferPassword: pwd,
      );
      try {
        if (src.path.contains('/cache/') || src.path.contains('file_picker')) {
          await src.delete();
        }
      } catch (_) {}
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Backup restored. Unlock with your secret gesture.')),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Invalid backup password or corrupted file.')),
        );
      }
    }
  }

  Future<void> _openVault() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => VaultHomeScreen(
          vaultService: widget.vaultService,
          stats: _stats,
        ),
      ),
    );
    widget.vaultService.lock();
  }

  Future<String?> _promptPassword() async {
    final ctrl = TextEditingController();
    return showDialog<String>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => AlertDialog(
        title: const Text('Diagnostic Verification'),
        content: TextField(
          controller: ctrl,
          obscureText: true,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: 'Enter key',
            border: OutlineInputBorder(),
          ),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text),
            child: const Text('Verify'),
          ),
        ],
      ),
    );
  }

  Future<String?> _promptLegacyUpgradePassword() async {
    final c1 = TextEditingController();
    final c2 = TextEditingController();
    String? err;
    return showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          title: const Text('ترقية الأمان'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'تم الحفاظ على كل بياناتك. أضف كلمة مرور لتأمين الخزنة بعد الحركة السرية:',
                style: TextStyle(fontSize: 12),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: c1,
                obscureText: true,
                autofocus: true,
                decoration: const InputDecoration(labelText: 'كلمة المرور'),
              ),
              TextField(
                controller: c2,
                obscureText: true,
                decoration: const InputDecoration(labelText: 'تأكيد كلمة المرور'),
              ),
              if (err != null) ...[
                const SizedBox(height: 6),
                Text(err!, style: const TextStyle(color: Colors.red, fontSize: 12)),
              ],
            ],
          ),
          actions: [
            FilledButton(
              onPressed: () {
                if (c1.text.length < 4) {
                  setDlgState(() => err = '4 أحرف على الأقل');
                  return;
                }
                if (c1.text != c2.text) {
                  setDlgState(() => err = 'كلمتا المرور غير متطابقتين');
                  return;
                }
                Navigator.pop(ctx, c1.text);
              },
              child: const Text('حفظ الترقية'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _handleToken('T:title'),
            onLongPress: () => _handleToken('L:title'),
            child: const Text('Device Monitor'),
          ),
          actions: [
            IconButton(
              icon: const Icon(Icons.refresh, size: 20),
              tooltip: 'Refresh Telemetry',
              onPressed: _loadStats,
            ),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _handleToken('T:top_right'),
              onLongPress: () => _handleToken('L:top_right'),
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                child: Icon(Icons.info_outline, size: 20),
              ),
            ),
          ],
          bottom: const TabBar(
            tabs: [
              Tab(text: 'Overview'),
              Tab(text: 'Diagnostics'),
            ],
          ),
        ),
        body: TabBarView(
          physics: const NeverScrollableScrollPhysics(),
          children: [
            MonitorDashboardBody(
              stats: _stats,
              onGestureToken: _handleToken,
            ),
            ListView(
              padding: const EdgeInsets.all(16),
              children: [
                _buildDiagnosticsCard(context),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDiagnosticsCard(BuildContext context) {
    return Card(
      elevation: 0,
      color: Theme.of(context).colorScheme.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.build_circle_outlined, size: 20, color: Colors.teal),
                SizedBox(width: 8),
                Text(
                  'Hardware Diagnostics',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
                ),
              ],
            ),
            const SizedBox(height: 10),
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              leading: const Icon(Icons.health_and_safety_outlined),
              title: const Text('Quick System Health Check'),
              subtitle: const Text('Analyze battery temp, RAM, and free space'),
              trailing: const Icon(Icons.chevron_right),
              onTap: _runHealthCheck,
            ),
            const Divider(height: 4),
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              leading: const Icon(Icons.monitor_outlined),
              title: const Text('Display Dead-Pixel Test'),
              subtitle: const Text('Cycle solid RGB colors to inspect screen'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const _PixelTestScreen()),
                );
              },
            ),
            const Divider(height: 4),
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              leading: const Icon(Icons.sensors),
              title: const Text('Live Accelerometer Sensor'),
              subtitle: const Text('Inspect real-time 3-axis motion telemetry'),
              trailing: const Icon(Icons.chevron_right),
              onTap: _showSensorDialog,
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _runHealthCheck() async {
    await _loadStats();
    final s = _stats;
    if (!mounted || s == null) return;
    final freePct = s.totalStorageBytes > 0
        ? ((s.freeStorageBytes / s.totalStorageBytes) * 100).round()
        : 0;
    final tempOk = s.batteryTempC < 42.0;
    final storOk = freePct >= 10;
    final ramOk = !s.lowMemory;

    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('System Health Report'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _checkRow('Battery Temperature (${s.batteryTempC.toStringAsFixed(1)}°C)', tempOk),
            _checkRow('Battery Health (${s.batteryHealth})', s.batteryHealth == 'Good' || s.batteryHealth == 'Normal'),
            _checkRow('Memory Pressure (${s.lowMemory ? 'High' : 'Normal'})', ramOk),
            _checkRow('Free Storage ($freePct% free)', storOk),
          ],
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Done'),
          ),
        ],
      ),
    );
  }

  Widget _checkRow(String label, bool ok) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Icon(
            ok ? Icons.check_circle : Icons.warning_amber,
            color: ok ? Colors.teal : Colors.orange,
            size: 18,
          ),
          const SizedBox(width: 8),
          Expanded(child: Text(label, style: const TextStyle(fontSize: 13))),
        ],
      ),
    );
  }

  void _showSensorDialog() {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Accelerometer Telemetry'),
        content: StreamBuilder<AccelerometerEvent>(
          stream: accelerometerEventStream(),
          builder: (_, snap) {
            final e = snap.data;
            if (e == null) {
              return const SizedBox(
                height: 60,
                child: Center(child: CircularProgressIndicator()),
              );
            }
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('X-Axis: ${e.x.toStringAsFixed(2)} m/s²'),
                const SizedBox(height: 6),
                Text('Y-Axis: ${e.y.toStringAsFixed(2)} m/s²'),
                const SizedBox(height: 6),
                Text('Z-Axis: ${e.z.toStringAsFixed(2)} m/s²'),
              ],
            );
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }
}

class _PixelTestScreen extends StatefulWidget {
  const _PixelTestScreen();

  @override
  State<_PixelTestScreen> createState() => _PixelTestScreenState();
}

class _PixelTestScreenState extends State<_PixelTestScreen> {
  static const _colors = [
    Colors.red,
    Colors.green,
    Colors.blue,
    Colors.white,
    Colors.black,
  ];
  int _idx = 0;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () {
        if (_idx + 1 >= _colors.length) {
          Navigator.of(context).pop();
        } else {
          setState(() => _idx++);
        }
      },
      child: Scaffold(
        backgroundColor: _colors[_idx],
        body: Align(
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: const EdgeInsets.only(bottom: 36),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.black54,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Text(
                'Tap to cycle (${_idx + 1}/${_colors.length})',
                style: const TextStyle(color: Colors.white, fontSize: 12),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
