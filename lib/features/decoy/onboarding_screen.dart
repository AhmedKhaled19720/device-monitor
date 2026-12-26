import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/platform/native_bridge.dart';
import '../../core/storage/vault_service.dart';
import 'decoy_monitor_screen.dart';

/// Shared boring Device Monitor layout with invisible gesture hotspots.
/// Used both during one-time Onboarding (with recording banner) and in normal Decoy mode.
class MonitorDashboardBody extends StatelessWidget {
  final DeviceStats? stats;
  final void Function(String token) onGestureToken;
  final List<Widget> extraSections;

  const MonitorDashboardBody({
    super.key,
    required this.stats,
    required this.onGestureToken,
    this.extraSections = const [],
  });

  String _formatBytes(int bytes) {
    if (bytes <= 0) return '0 GB';
    final gb = bytes / (1024 * 1024 * 1024);
    if (gb >= 1) return '${gb.toStringAsFixed(1)} GB';
    final mb = bytes / (1024 * 1024);
    return '${mb.toStringAsFixed(0)} MB';
  }

  String _formatUptime(int seconds) {
    final h = seconds ~/ 3600;
    final m = (seconds % 3600) ~/ 60;
    final s = seconds % 60;
    return '${h}h ${m.toString().padLeft(2, '0')}m ${s.toString().padLeft(2, '0')}s';
  }

  @override
  Widget build(BuildContext context) {
    final s = stats;
    final totalRam = s?.totalRamBytes ?? 1;
    final usedRam = (s?.totalRamBytes ?? 0) - (s?.availRamBytes ?? 0);
    final ramRatio = totalRam > 0 ? (usedRam / totalRam).clamp(0.0, 1.0) : 0.0;
    final ramPct = (ramRatio * 100).round();

    final totalStor = s?.totalStorageBytes ?? 1;
    final usedStor = (s?.totalStorageBytes ?? 0) - (s?.freeStorageBytes ?? 0);
    final storRatio = totalStor > 0 ? (usedStor / totalStor).clamp(0.0, 1.0) : 0.0;
    final storPct = (storRatio * 100).round();

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // Card 1: Battery
        _RawHotspot(
          onTap: () => onGestureToken('T:battery'),
          onLongPress: () => onGestureToken('L:battery'),
          child: _StaticInfoCard(
            icon: s?.isCharging == true ? Icons.battery_charging_full : Icons.battery_std,
            title: 'Battery Status',
            subtitle: s == null
                ? 'Reading sensor...'
                : '${s.batteryPct}% • ${s.isCharging ? 'Charging' : 'Discharging'} • ${s.batteryTempC.toStringAsFixed(1)}°C • ${s.batteryVoltageMv} mV\nHealth: ${s.batteryHealth} (${s.batteryTech})',
            progress: (s?.batteryPct ?? 0) / 100.0,
            progressColor: Colors.teal,
          ),
        ),
        const SizedBox(height: 12),

        // Card 2: Memory (RAM)
        _RawHotspot(
          onTap: () => onGestureToken('T:ram'),
          onSwipeLeft: () => onGestureToken('S:ram_left'),
          onSwipeRight: () => onGestureToken('S:ram_right'),
          child: _StaticInfoCard(
            icon: Icons.memory,
            title: 'System Memory (RAM)',
            subtitle: s == null
                ? 'Calculating...'
                : '${_formatBytes(usedRam)} / ${_formatBytes(totalRam)} ($ramPct% used)\nState: ${s.lowMemory ? 'Low Memory' : 'Optimal'}',
            progress: ramRatio,
            progressColor: Colors.blueGrey,
          ),
        ),
        const SizedBox(height: 12),

        // Card 3: Internal Storage
        _RawHotspot(
          onTap: () => onGestureToken('T:storage'),
          onSwipeLeft: () => onGestureToken('S:storage_left'),
          onSwipeRight: () => onGestureToken('S:storage_right'),
          child: _StaticInfoCard(
            icon: Icons.storage,
            title: 'Internal Storage',
            subtitle: s == null
                ? 'Scanning...'
                : '${_formatBytes(s.freeStorageBytes)} free of ${_formatBytes(totalStor)} ($storPct% used)',
            progress: storRatio,
            progressColor: Colors.indigo,
          ),
        ),
        const SizedBox(height: 12),

        // Card 4: Hardware & OS Info
        _RawHotspot(
          onTap: () => onGestureToken('T:device'),
          onLongPress: () => onGestureToken('L:device'),
          child: Card(
            elevation: 0,
            color: Theme.of(context).colorScheme.surfaceContainerLow,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(
                    children: [
                      Icon(Icons.perm_device_information, size: 20),
                      SizedBox(width: 8),
                      Text(
                        'Device Specifications',
                        style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  _kvRow('Model', s?.model ?? '...'),
                  const Divider(height: 14),
                  _kvRow('OS Build', s?.androidVersion ?? '...'),
                  const Divider(height: 14),
                  _kvRow('Processor', s == null ? '...' : '${s.cpuCores} Cores • ${s.abi} (${s.hardware})'),
                  const Divider(height: 14),
                  _kvRow('Security Patch', s?.securityPatch ?? '...'),
                  const Divider(height: 14),
                  _kvRow('System Uptime', s == null ? '...' : _formatUptime(s.uptimeSeconds)),
                ],
              ),
            ),
          ),
        ),

        ...extraSections,

        const SizedBox(height: 16),

        // Footer Version Text (Long-press / 5-tap hotspot)
        _RawHotspot(
          onTap: () => onGestureToken('T:version'),
          onLongPress: () => onGestureToken('L:version'),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Center(
              child: Text(
                'Device Monitor v1.0.0 • Build 1042',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _kvRow(String k, String v) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(k, style: const TextStyle(color: Colors.grey)),
        Flexible(
          child: Text(
            v,
            textAlign: TextAlign.end,
            style: const TextStyle(fontWeight: FontWeight.w500),
          ),
        ),
      ],
    );
  }
}

/// Raw pointer-level hotspot so ListView scrolling never steals swipes or taps.
class _RawHotspot extends StatefulWidget {
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onSwipeLeft;
  final VoidCallback? onSwipeRight;
  final Widget child;

  const _RawHotspot({
    this.onTap,
    this.onLongPress,
    this.onSwipeLeft,
    this.onSwipeRight,
    required this.child,
  });

  @override
  State<_RawHotspot> createState() => _RawHotspotState();
}

class _RawHotspotState extends State<_RawHotspot> {
  Offset? _downPos;
  DateTime? _downTime;

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (e) {
        _downPos = e.position;
        _downTime = DateTime.now();
      },
      onPointerUp: (e) {
        final start = _downPos;
        final t0 = _downTime;
        _downPos = null;
        _downTime = null;
        if (start == null || t0 == null) return;

        final dx = e.position.dx - start.dx;
        final dy = e.position.dy - start.dy;
        final elapsedMs = DateTime.now().difference(t0).inMilliseconds;

        // Horizontal swipe
        if (dx.abs() >= 28 && dx.abs() > dy.abs() * 1.2) {
          if (dx < 0) {
            widget.onSwipeLeft?.call();
          } else {
            widget.onSwipeRight?.call();
          }
          return;
        }

        // Tap or Long press (minimal movement)
        if (dx.abs() < 20 && dy.abs() < 20) {
          if (elapsedMs >= 420 && widget.onLongPress != null) {
            widget.onLongPress!.call();
          } else {
            widget.onTap?.call();
          }
        }
      },
      onPointerCancel: (_) {
        _downPos = null;
        _downTime = null;
      },
      child: widget.child,
    );
  }
}

class _StaticInfoCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final double progress;
  final Color progressColor;

  const _StaticInfoCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.progress,
    required this.progressColor,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 0,
      color: Theme.of(context).colorScheme.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 20, color: progressColor),
                const SizedBox(width: 8),
                Text(
                  title,
                  style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(subtitle, style: Theme.of(context).textTheme.bodyMedium),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 6,
                color: progressColor,
                backgroundColor: progressColor.withValues(alpha: 0.15),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

enum _SetupStep { recordReal, confirmReal, recordDecoy, confirmDecoy }

class OnboardingScreen extends StatefulWidget {
  final VaultService vaultService;
  final bool isResetMode;

  const OnboardingScreen({
    super.key,
    required this.vaultService,
    this.isResetMode = false,
  });

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  _SetupStep _step = _SetupStep.recordReal;
  final List<String> _currentTokens = [];
  String? _realPattern;
  String? _realPassword;
  String? _decoyPattern;
  DeviceStats? _stats;
  String? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    NativeBridge.getDeviceStats().then((s) {
      if (mounted) setState(() => _stats = s);
    });
  }

  void _onToken(String token) {
    if (_saving) return;
    setState(() {
      _error = null;
      _currentTokens.add(token);
    });
  }

  Future<void> _nextStep() async {
    if (_currentTokens.length < 3) {
      setState(() => _error = 'اختار على الأقل 3 حركات (ضغطات أو سحب أو ضغطة مطولة)');
      return;
    }
    final encoded = _currentTokens.join('|');

    switch (_step) {
      case _SetupStep.recordReal:
        setState(() {
          _realPattern = encoded;
          _currentTokens.clear();
          _step = _SetupStep.confirmReal;
        });
      case _SetupStep.confirmReal:
        if (encoded != _realPattern) {
          setState(() {
            _currentTokens.clear();
            _error = 'النمط غير متطابق! جرب تأكد النمط الحقيقي تاني.';
          });
          return;
        }
        final pwd = await _askPasswordDialog(
          title: 'كلمة مرور الخزنة الحقيقية',
          subtitle: 'أدخل كلمة مرور (4 أحرف على الأقل) تُطلب بعد تنفيذ الحركة السرية.',
        );
        if (pwd == null) return;
        if (widget.isResetMode) {
          setState(() => _saving = true);
          await widget.vaultService.updateRealCredentials(
            newGesture: _realPattern!,
            newPassword: pwd,
          );
          widget.vaultService.lock();
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('تم تحديث الحركة السرية وكلمة المرور بنجاح')),
          );
          Navigator.of(context).popUntil((route) => route.isFirst);
          return;
        }
        setState(() {
          _realPassword = pwd;
          _currentTokens.clear();
          _step = _SetupStep.recordDecoy;
        });
      case _SetupStep.recordDecoy:
        if (encoded == _realPattern) {
          setState(() {
            _currentTokens.clear();
            _error = 'لازم نمط الخزنة الوهمية يكون مختلف عن الحقيقية!';
          });
          return;
        }
        setState(() {
          _decoyPattern = encoded;
          _currentTokens.clear();
          _step = _SetupStep.confirmDecoy;
        });
      case _SetupStep.confirmDecoy:
        if (encoded != _decoyPattern) {
          setState(() {
            _currentTokens.clear();
            _error = 'النمط الوهمي غير متطابق! أعد المحاولة.';
          });
          return;
        }
        final decoyPwd = await _askPasswordDialog(
          title: 'كلمة مرور الخزنة الوهمية',
          subtitle: 'أدخل كلمة مرور مختلفة لفتح الخزنة الوهمية عند الطوارئ.',
        );
        if (decoyPwd == null) return;
        setState(() => _saving = true);
        final recoveryKey = await widget.vaultService.initializeVaults(
          realGesture: _realPattern!,
          realPassword: _realPassword!,
          decoyGesture: _decoyPattern!,
          decoyPassword: decoyPwd,
        );
        if (!mounted) return;
        await showRecoveryKeyDialog(context, recoveryKey);
        if (!mounted) return;
        Navigator.of(context).pushReplacement(
          MaterialPageRoute(
            builder: (_) => DecoyMonitorScreen(vaultService: widget.vaultService),
          ),
        );
    }
  }

  Future<void> _importBackupFlow() async {
    final files = await FilePicker.pickFiles();
    if (files.isEmpty || files.first.path == null || !mounted) return;
    final src = File(files.first.path!);

    final pwdCtrl = TextEditingController();
    final pwd = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('استيراد نسخة احتياطية (.dmbak)'),
        content: TextField(
          controller: pwdCtrl,
          obscureText: true,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'كلمة مرور النسخة الاحتياطية'),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, pwdCtrl.text),
            child: const Text('استيراد'),
          ),
        ],
      ),
    );
    if (pwd == null || pwd.isEmpty || !mounted) return;

    setState(() => _saving = true);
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
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تم استيراد جميع البيانات بنجاح! استخدم حركتك السرية للدخول.')),
      );
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) => DecoyMonitorScreen(vaultService: widget.vaultService),
        ),
      );
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'فشل الاستيراد: كلمة المرور غير صحيحة أو الملف تالف.');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<String?> _askPasswordDialog({
    required String title,
    required String subtitle,
  }) async {
    final c1 = TextEditingController();
    final c2 = TextEditingController();
    String? err;
    return showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          title: Text(title),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(subtitle, style: const TextStyle(fontSize: 12)),
              const SizedBox(height: 12),
              TextField(
                controller: c1,
                obscureText: true,
                autofocus: true,
                decoration: const InputDecoration(labelText: 'كلمة المرور'),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: c2,
                obscureText: true,
                decoration: const InputDecoration(labelText: 'تأكيد كلمة المرور'),
              ),
              if (err != null) ...[
                const SizedBox(height: 8),
                Text(err!, style: const TextStyle(color: Colors.red, fontSize: 12)),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('رجوع'),
            ),
            FilledButton(
              onPressed: () {
                if (c1.text.length < 4) {
                  setDlgState(() => err = 'كلمة المرور يجب أن تكون 4 أحرف على الأقل');
                  return;
                }
                if (c1.text != c2.text) {
                  setDlgState(() => err = 'كلمتا المرور غير متطابقتين');
                  return;
                }
                Navigator.pop(ctx, c1.text);
              },
              child: const Text('حفظ'),
            ),
          ],
        ),
      ),
    );
  }

  String get _stepTitle {
    switch (_step) {
      case _SetupStep.recordReal:
        return widget.isResetMode
            ? '1/2: سجل الحركة السرية الجديدة للخزنة'
            : '1/4: سجل حركة الفتح السرية (الخزنة الحقيقية)';
      case _SetupStep.confirmReal:
        return widget.isResetMode
            ? '2/2: أكد الحركة الجديدة ثم اختر كلمة المرور'
            : '2/4: أكد حركة الخزنة الحقيقية';
      case _SetupStep.recordDecoy:
        return '3/4: سجل حركة الخزنة الوهمية (للطوارئ)';
      case _SetupStep.confirmDecoy:
        return '4/4: أكد حركة الخزنة الوهمية';
    }
  }

  Future<void> _unusedMarker() async {}

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('إعداد النظام لأول مرة')),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            color: Theme.of(context).colorScheme.primaryContainer,
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _stepTitle,
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                ),
                const SizedBox(height: 4),
                const Text(
                  'اضغط أو اسحب أو اضغط مطولاً على أي كارت تحت لتسجيل التسلسل السري. الشاشة دي هتختفي للأبد بعد الحفظ.',
                  style: TextStyle(fontSize: 12),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: _currentTokens.isEmpty
                      ? [const Chip(label: Text('في انتظار الحركات...'))]
                      : _currentTokens
                          .map((t) => Chip(
                                label: Text(t, style: const TextStyle(fontSize: 11)),
                                visualDensity: VisualDensity.compact,
                              ))
                          .toList(),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                      fontWeight: FontWeight.w600,
                      fontSize: 12,
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                Row(
                  children: [
                    OutlinedButton(
                      onPressed: _saving
                          ? null
                          : () => setState(() {
                                _currentTokens.clear();
                                _error = null;
                              }),
                      child: const Text('مسح'),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: _saving ? null : _nextStep,
                      child: _saving
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Text('تأكيد ومتابعة'),
                    ),
                    if (!widget.isResetMode) ...[
                      const Spacer(),
                      TextButton.icon(
                        onPressed: _saving ? null : _importBackupFlow,
                        icon: const Icon(Icons.restore, size: 18),
                        label: const Text('استيراد نسخة'),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
          Expanded(
            child: MonitorDashboardBody(
              stats: _stats,
              onGestureToken: _onToken,
            ),
          ),
        ],
      ),
    );
  }
}


Future<void> showRecoveryKeyDialog(BuildContext context, String recoveryKey) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => AlertDialog(
      title: const Text('كود الاسترداد الاحتياطي (مهم جداً)'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'احفظ هذا الكود في مكان آمن خارج الهاتف. لو نسيت الحركة السرية أو مكان الضغط أو كلمة المرور:',
            style: TextStyle(fontSize: 13),
          ),
          const SizedBox(height: 8),
          const Text(
            '• اضغط 5 مرات متتالية على رقم الإصدار أسفل شاشة Device Monitor وأدخل هذا الكود لاستعادة كل بياناتك.',
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.black12,
              borderRadius: BorderRadius.circular(8),
            ),
            child: SelectableText(
              recoveryKey,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 16,
                letterSpacing: 1.2,
              ),
            ),
          ),
        ],
      ),
      actions: [
        TextButton.icon(
          icon: const Icon(Icons.copy, size: 18),
          label: const Text('نسخ الكود'),
          onPressed: () {
            Clipboard.setData(ClipboardData(text: recoveryKey));
            ScaffoldMessenger.of(ctx).showSnackBar(
              const SnackBar(content: Text('تم نسخ كود الاسترداد')),
            );
          },
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('تم الحفظ'),
        ),
      ],
    ),
  );
}
