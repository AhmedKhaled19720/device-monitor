import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:sensors_plus/sensors_plus.dart';

import '../../core/platform/native_bridge.dart';
import '../../core/storage/vault_models.dart';
import '../../core/storage/vault_service.dart';
import '../decoy/onboarding_screen.dart';
import 'gallery_import_sheet.dart';
import 'note_editor_screen.dart';
import 'viewers.dart';

enum _VaultFilter { all, photos, videos, files, notes, favorites }

class VaultHomeScreen extends StatefulWidget {
  final VaultService vaultService;
  final DeviceStats? stats;

  const VaultHomeScreen({
    super.key,
    required this.vaultService,
    this.stats,
  });

  @override
  State<VaultHomeScreen> createState() => _VaultHomeScreenState();
}

class _VaultHomeScreenState extends State<VaultHomeScreen>
    with WidgetsBindingObserver {
  _VaultFilter _filter = _VaultFilter.all;
  String? _selectedFolderId;
  String _searchQuery = '';
  bool _suppressAutoLock = false;
  bool _isLockedOut = false;

  StreamSubscription<AccelerometerEvent>? _accelSub;
  int _faceDownSamples = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _startFlipToLock();
  }

  void _startFlipToLock() {
    _accelSub = accelerometerEventStream().listen((event) {
      if (_isLockedOut || _suppressAutoLock) return;
      // Z < -7.5 m/s^2 indicates phone is flipped face-down
      if (event.z < -7.5) {
        _faceDownSamples++;
        if (_faceDownSamples >= 3) {
          _lockAndExit();
        }
      } else {
        _faceDownSamples = 0;
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_suppressAutoLock || _isLockedOut) return;
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _lockAndExit();
    }
  }

  void _lockAndExit() {
    if (_isLockedOut) return;
    _isLockedOut = true;
    widget.vaultService.lock();
    if (mounted) {
      Navigator.of(context).popUntil((route) => route.isFirst);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _accelSub?.cancel();
    super.dispose();
  }

  Future<void> _importFromGallery() async {
    _suppressAutoLock = true;
    try {
      final count = await showModalBottomSheet<int>(
        context: context,
        isScrollControlled: true,
        builder: (_) => GalleryImportSheet(
          vaultService: widget.vaultService,
          targetFolderId: _selectedFolderId,
        ),
      );
      if (count != null && count > 0 && mounted) {
        setState(() {});
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تم تشفير وحفظ $count عنصر بنجاح')),
        );
      }
    } finally {
      _suppressAutoLock = false;
    }
  }

  Future<void> _importFile() async {
    _suppressAutoLock = true;
    try {
      final files = await FilePicker.pickFiles();
      if (files.isEmpty) return;

      var imported = 0;
      for (final pf in files) {
        if (pf.path == null) continue;
        final src = File(pf.path!);
        if (!await src.exists()) continue;

        final ext = (pf.extension ?? '').toLowerCase();
        final type = _classifyExtension(ext);
        final mime = _mimeFromExtension(ext);

        await widget.vaultService.importFile(
          sourceFile: src,
          type: type,
          originalTitle: pf.name,
          mimeType: mime,
          folderId: _selectedFolderId,
        );

        // Immediately wipe FilePicker's temporary cache copy
        try {
          if (src.path.contains('/cache/') || src.path.contains('file_picker')) {
            await src.delete();
          }
        } catch (_) {}

        imported++;
      }

      if (imported > 0 && mounted) {
        setState(() {});
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'تم تشفير $imported ملف. (تأكد من مسح النسخة الأصلية من التنزيلات لو موجودة)',
            ),
          ),
        );
      }
    } finally {
      _suppressAutoLock = false;
    }
  }

  VaultItemType _classifyExtension(String ext) {
    if (['jpg', 'jpeg', 'png', 'webp', 'gif', 'heic'].contains(ext)) {
      return VaultItemType.photo;
    }
    if (['mp4', 'mkv', 'mov', 'avi', 'webm', '3gp'].contains(ext)) {
      return VaultItemType.video;
    }
    return VaultItemType.file;
  }

  String _mimeFromExtension(String ext) {
    switch (ext) {
      case 'pdf':
        return 'application/pdf';
      case 'txt':
      case 'md':
      case 'json':
      case 'log':
        return 'text/plain';
      case 'mp4':
        return 'video/mp4';
      case 'png':
        return 'image/png';
      case 'jpg':
      case 'jpeg':
        return 'image/jpeg';
      default:
        return 'application/octet-stream';
    }
  }

  Future<void> _playVideoItem(VaultItem item) async {
    if (item.encryptedFileName == null) return;
    final encFile = await widget.vaultService.encryptedFileFor(item.encryptedFileName!);
    final keyBytes = await widget.vaultService.extractRawKeyBytes();
    _suppressAutoLock = true;
    try {
      await NativeBridge.playEncryptedVideo(
        encryptedPath: encFile.path,
        rawKeyBytes: keyBytes,
      );
    } finally {
      keyBytes.fillRange(0, keyBytes.length, 0);
      _suppressAutoLock = false;
    }
  }

  Future<void> _openItem(VaultItem item) async {
    switch (item.type) {
      case VaultItemType.photo:
        final mediaItems = _filteredItems
            .where((i) => i.type == VaultItemType.photo || i.type == VaultItemType.video)
            .toList();
        final idx = mediaItems.indexWhere((i) => i.id == item.id);
        await Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => SecurePhotoViewer(
              vaultService: widget.vaultService,
              item: item,
              galleryItems: mediaItems,
              initialIndex: idx < 0 ? 0 : idx,
              onPlayVideo: _playVideoItem,
            ),
          ),
        );
      case VaultItemType.video:
        await _playVideoItem(item);
      case VaultItemType.file:
        final isPdf = item.mimeType == 'application/pdf' ||
            item.title.toLowerCase().endsWith('.pdf');
        if (isPdf) {
          await Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => SecurePdfViewer(
                vaultService: widget.vaultService,
                item: item,
              ),
            ),
          );
        } else {
          await Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => SecureTextFileViewer(
                vaultService: widget.vaultService,
                item: item,
              ),
            ),
          );
        }
      case VaultItemType.note:
        final changed = await Navigator.of(context).push<bool>(
          MaterialPageRoute(
            builder: (_) => NoteEditorScreen(
              vaultService: widget.vaultService,
              existingNote: item,
            ),
          ),
        );
        if (changed == true && mounted) setState(() {});
    }
  }

  Future<void> _exportItem(VaultItem item) async {
    _suppressAutoLock = true;
    try {
      final dirPath = await FilePicker.getDirectoryPath(
        dialogTitle: 'اختر مجلد التصدير',
      );
      if (dirPath == null) return;
      final outFile = File('$dirPath/${item.title}');
      await widget.vaultService.exportItemToFile(item, outFile);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تم تصدير ${item.title} بنجاح')),
        );
      }
    } finally {
      _suppressAutoLock = false;
    }
  }

  Future<void> _createFolderDialog() async {
    final ctrl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('مجلد سري جديد'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'اسم المجلد...'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('إنشاء'),
          ),
        ],
      ),
    );
    if (name != null && name.isNotEmpty) {
      await widget.vaultService.createFolder(name);
      if (mounted) setState(() {});
    }
  }

  Future<void> _showRecoveryAndSecuritySheet() async {
    final hasRec = await widget.vaultService.hasRecoveryConfigured();
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('الأمان والاسترداد'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                hasRec
                    ? 'كود الاسترداد مفعّل.'
                    : 'لم يتم إنشاء كود استرداد لهذه الخزنة بعد — يُنصح بإنشائه الآن.',
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
              ),
              const SizedBox(height: 8),
              const Text(
                '• لو نسيت الحركة أو مكان الضغط: اضغط 5 مرات متتالية على رقم الإصدار أسفل شاشة Device Monitor وأدخل كود الاسترداد.',
                style: TextStyle(fontSize: 12),
              ),
              const SizedBox(height: 8),
              const Text(
                '• أماكن التفاعل السرية المتاحة في شاشة Device Monitor:\n'
                '  - كارت البطارية (ضغط / ضغط مطول)\n'
                '  - كارت الرامات (ضغط / سحب يمين أو يسار)\n'
                '  - كارت التخزين (ضغط / سحب يمين أو يسار)\n'
                '  - كارت مواصفات الجهاز (ضغط / ضغط مطول)\n'
                '  - رقم الإصدار بالأسفل (ضغط / ضغط مطول)\n'
                '  - أيقونة (i) أعلى اليمين أو العنوان',
                style: TextStyle(fontSize: 12, color: Colors.grey),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              Navigator.pop(ctx);
              await _exportEncryptedBackupFlow();
            },
            child: const Text('تصدير نسخة (.dmbak)'),
          ),
          TextButton(
            onPressed: () async {
              Navigator.pop(ctx);
              final code = await widget.vaultService.regenerateRecoveryKey();
              if (!mounted) return;
              await showRecoveryKeyDialog(context, code);
            },
            child: Text(hasRec ? 'توليد كود جديد' : 'إنشاء كود استرداد'),
          ),
          FilledButton(
            onPressed: () async {
              Navigator.pop(ctx);
              _suppressAutoLock = true;
              try {
                await Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => OnboardingScreen(
                      vaultService: widget.vaultService,
                      isResetMode: true,
                    ),
                  ),
                );
              } finally {
                _suppressAutoLock = false;
              }
            },
            child: const Text('تغيير الحركة والباسورد'),
          ),
        ],
      ),
    );
  }

  Future<void> _exportEncryptedBackupFlow() async {
    final c1 = TextEditingController();
    final c2 = TextEditingController();
    String? err;
    final transferPwd = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          title: const Text('تشفير النسخة الاحتياطية'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'أدخل كلمة مرور لحماية ملف النسخة الاحتياطية (.dmbak) عند نقله للجهاز الجديد:',
                style: TextStyle(fontSize: 12),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: c1,
                obscureText: true,
                autofocus: true,
                decoration: const InputDecoration(labelText: 'كلمة مرور النسخة'),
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
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('إلغاء'),
            ),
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
              child: const Text('اختيار مكان الحفظ'),
            ),
          ],
        ),
      ),
    );
    if (transferPwd == null || !mounted) return;

    _suppressAutoLock = true;
    try {
      final dirPath = await FilePicker.getDirectoryPath(
        dialogTitle: 'اختر مجلد حفظ النسخة الاحتياطية',
      );
      if (dirPath == null || !mounted) return;

      final now = DateTime.now();
      final stamp =
          '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}';
      final outFile = File('$dirPath/device_monitor_backup_$stamp.dmbak');

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('جاري تجهيز وتشفير النسخة الاحتياطية...')),
      );
      await widget.vaultService.exportEncryptedBackup(
        outputFile: outFile,
        transferPassword: transferPwd,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تم حفظ النسخة المشفرة: ${outFile.path}')),
        );
      }
    } finally {
      _suppressAutoLock = false;
    }
  }

  void _showAccessLogs() {
    final logs = widget.vaultService.db.accessLogs.reversed.toList();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('سجل محاولات الفتح'),
        content: SizedBox(
          width: double.maxFinite,
          height: 320,
          child: logs.isEmpty
              ? const Center(child: Text('لا توجد محاولات مسجلة'))
              : ListView.builder(
                  itemCount: logs.length,
                  itemBuilder: (_, idx) {
                    final l = logs[idx];
                    return ListTile(
                      dense: true,
                      leading: Icon(
                        l.success ? Icons.lock_open : Icons.warning_amber,
                        color: l.success ? Colors.green : Colors.red,
                      ),
                      title: Text(l.success ? 'فتح ناجح' : 'محاولة فاشلة'),
                      subtitle: Text(l.timestamp.toLocal().toString().split('.').first),
                    );
                  },
                ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إغلاق')),
        ],
      ),
    );
  }

  List<VaultItem> get _filteredItems {
    return widget.vaultService.db.items.where((item) {
      if (item.folderId != _selectedFolderId) {
        return false;
      }
      if (_searchQuery.isNotEmpty &&
          !item.title.toLowerCase().contains(_searchQuery.toLowerCase())) {
        return false;
      }
      switch (_filter) {
        case _VaultFilter.all:
          return true;
        case _VaultFilter.photos:
          return item.type == VaultItemType.photo;
        case _VaultFilter.videos:
          return item.type == VaultItemType.video;
        case _VaultFilter.files:
          return item.type == VaultItemType.file;
        case _VaultFilter.notes:
          return item.type == VaultItemType.note;
        case _VaultFilter.favorites:
          return item.isFavorite;
      }
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final isReal = widget.vaultService.activeType == VaultType.real;
    final items = _filteredItems;
    final folders = widget.vaultService.db.folders;
    final hasSecurityWarning =
        (widget.stats?.adbEnabled ?? false) || (widget.stats?.isRooted ?? false);

    return Scaffold(
      appBar: AppBar(
        title: Text(isReal ? 'الخزنة الخاصة' : 'مساحة العمل'),
        leading: IconButton(
          icon: const Icon(Icons.lock),
          tooltip: 'قفل فوري',
          onPressed: _lockAndExit,
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.create_new_folder_outlined),
            tooltip: 'مجلد جديد',
            onPressed: _createFolderDialog,
          ),
          if (isReal) ...[
            IconButton(
              icon: const Icon(Icons.vpn_key_outlined),
              tooltip: 'الاسترداد وتغيير الحركة',
              onPressed: _showRecoveryAndSecuritySheet,
            ),
            IconButton(
              icon: const Icon(Icons.history),
              tooltip: 'سجل المحاولات',
              onPressed: _showAccessLogs,
            ),
          ],
        ],
      ),
      body: Column(
        children: [
          if (hasSecurityWarning && isReal)
            MaterialBanner(
              backgroundColor: Colors.amber.shade100,
              content: Text(
                widget.stats?.isRooted == true
                    ? 'تنبيه أمني: الجهاز يحتوي على صلاحيات Root، مما قد يقلل من عزل التطبيقات.'
                    : 'تنبيه أمني: تصحيح USB (USB Debugging) مفعل حالياً على الجهاز.',
                style: const TextStyle(color: Colors.black87, fontSize: 12),
              ),
              actions: const [SizedBox.shrink()],
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            child: TextField(
              decoration: InputDecoration(
                hintText: 'بحث في الخزنة...',
                prefixIcon: const Icon(Icons.search),
                isDense: true,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              onChanged: (v) => setState(() => _searchQuery = v.trim()),
            ),
          ),
          SizedBox(
            height: 44,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              children: [
                _filterChip('الكل', _VaultFilter.all),
                _filterChip('صور', _VaultFilter.photos),
                _filterChip('فيديو', _VaultFilter.videos),
                _filterChip('ملفات', _VaultFilter.files),
                _filterChip('نوتس', _VaultFilter.notes),
                _filterChip('المفضلة', _VaultFilter.favorites),
              ],
            ),
          ),
          if (folders.isNotEmpty)
            SizedBox(
              height: 40,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                children: [
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: const Text('الرئيسية'),
                      selected: _selectedFolderId == null,
                      onSelected: (_) => setState(() => _selectedFolderId = null),
                    ),
                  ),
                  ...folders.map(
                    (f) => Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        avatar: const Icon(Icons.folder, size: 16),
                        label: Text(f.name),
                        selected: _selectedFolderId == f.id,
                        onSelected: (_) => setState(() {
                          _selectedFolderId = _selectedFolderId == f.id ? null : f.id;
                        }),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          const Divider(height: 8),
          Expanded(
            child: items.isEmpty
                ? const Center(
                    child: Text(
                      'الخزنة فارغة حالياً.\nاضغط + لإضافة صور أو فيديوهات أو ملفات أو نوتس.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.grey),
                    ),
                  )
                : ListView.builder(
                    itemCount: items.length,
                    itemBuilder: (_, idx) {
                      final item = items[idx];
                      return _VaultItemTile(
                        vaultService: widget.vaultService,
                        item: item,
                        onTap: () => _openItem(item),
                        onToggleFav: () async {
                          await widget.vaultService.toggleFavorite(item.id);
                          if (mounted) setState(() {});
                        },
                        onMoveFolder: () => _moveFolderDialog(item),
                        onExport: item.type == VaultItemType.note
                            ? null
                            : () => _exportItem(item),
                        onDelete: () async {
                          await widget.vaultService.deleteItem(item);
                          if (mounted) setState(() {});
                        },
                      );
                    },
                  ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: _showAddMenu,
        child: const Icon(Icons.add),
      ),
    );
  }

  Widget _filterChip(String label, _VaultFilter value) {
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: FilterChip(
        label: Text(label),
        selected: _filter == value,
        onSelected: (_) => setState(() => _filter = value),
      ),
    );
  }

  void _showAddMenu() {
    showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library),
              title: const Text('استيراد صور أو فيديو من الاستوديو'),
              subtitle: const Text('تشفير + مسح الأصل من المعرض نهائياً'),
              onTap: () {
                Navigator.pop(ctx);
                _importFromGallery();
              },
            ),
            ListTile(
              leading: const Icon(Icons.insert_drive_file),
              title: const Text('استيراد ملفات (PDF / مستندات)'),
              onTap: () {
                Navigator.pop(ctx);
                _importFile();
              },
            ),
            ListTile(
              leading: const Icon(Icons.note_add),
              title: const Text('إنشاء نوت سري جديد'),
              onTap: () async {
                Navigator.pop(ctx);
                final changed = await Navigator.of(context).push<bool>(
                  MaterialPageRoute(
                    builder: (_) => NoteEditorScreen(
                      vaultService: widget.vaultService,
                      defaultFolderId: _selectedFolderId,
                    ),
                  ),
                );
                if (changed == true && mounted) setState(() {});
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _moveFolderDialog(VaultItem item) async {
    final folders = widget.vaultService.db.folders;
    final picked = await showDialog<String?>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('نقل إلى مجلد'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, '__ROOT__'),
            child: const Text('بدون مجلد (الرئيسية)'),
          ),
          ...folders.map(
            (f) => SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, f.id),
              child: Text(f.name),
            ),
          ),
        ],
      ),
    );
    if (picked == null) return;
    await widget.vaultService.moveToFolder(
      item.id,
      picked == '__ROOT__' ? null : picked,
    );
    if (mounted) setState(() {});
  }
}

class _VaultItemTile extends StatelessWidget {
  final VaultService vaultService;
  final VaultItem item;
  final VoidCallback onTap;
  final VoidCallback onToggleFav;
  final VoidCallback onMoveFolder;
  final VoidCallback? onExport;
  final VoidCallback onDelete;

  const _VaultItemTile({
    required this.vaultService,
    required this.item,
    required this.onTap,
    required this.onToggleFav,
    required this.onMoveFolder,
    required this.onExport,
    required this.onDelete,
  });

  IconData _iconForType() {
    switch (item.type) {
      case VaultItemType.photo:
        return Icons.photo;
      case VaultItemType.video:
        return Icons.videocam;
      case VaultItemType.file:
        return Icons.description;
      case VaultItemType.note:
        return Icons.sticky_note_2;
    }
  }

  String _formatSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context) {
    return ListTile(
      onTap: onTap,
      leading: item.thumbnailFileName != null
          ? FutureBuilder<Uint8List?>(
              future: vaultService.decryptThumbnailToMemory(item),
              builder: (_, snap) {
                if (snap.hasData && snap.data != null) {
                  return ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: Image.memory(
                      snap.data!,
                      width: 44,
                      height: 44,
                      fit: BoxFit.cover,
                    ),
                  );
                }
                return CircleAvatar(child: Icon(_iconForType()));
              },
            )
          : CircleAvatar(child: Icon(_iconForType())),
      title: Text(item.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        item.type == VaultItemType.note
            ? (item.noteBody ?? '').replaceAll('\n', ' ')
            : '${item.type.name.toUpperCase()} • ${_formatSize(item.sizeBytes)}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            icon: Icon(
              item.isFavorite ? Icons.star : Icons.star_border,
              color: item.isFavorite ? Colors.amber : null,
            ),
            onPressed: onToggleFav,
          ),
          PopupMenuButton<String>(
            onSelected: (v) {
              if (v == 'folder') onMoveFolder();
              if (v == 'export') onExport?.call();
              if (v == 'delete') onDelete();
            },
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'folder', child: Text('نقل لمجلد')),
              if (onExport != null)
                const PopupMenuItem(value: 'export', child: Text('تصدير للخارج')),
              const PopupMenuItem(
                value: 'delete',
                child: Text('حذف نهائي', style: TextStyle(color: Colors.red)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
