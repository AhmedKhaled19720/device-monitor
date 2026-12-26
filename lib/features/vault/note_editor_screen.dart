import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../core/storage/vault_models.dart';
import '../../core/storage/vault_service.dart';
import 'viewers.dart';

class NoteEditorScreen extends StatefulWidget {
  final VaultService vaultService;
  final VaultItem? existingNote;
  final String? defaultFolderId;

  const NoteEditorScreen({
    super.key,
    required this.vaultService,
    this.existingNote,
    this.defaultFolderId,
  });

  @override
  State<NoteEditorScreen> createState() => _NoteEditorScreenState();
}

class _NoteEditorScreenState extends State<NoteEditorScreen> {
  late final TextEditingController _titleController;
  late final TextEditingController _bodyController;
  late List<NoteChecklistItem> _checklist;
  late List<String> _attachedPhotoIds;
  final _newCheckController = TextEditingController();
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _titleController = TextEditingController(text: widget.existingNote?.title ?? '');
    _bodyController = TextEditingController(text: widget.existingNote?.noteBody ?? '');
    _checklist = List<NoteChecklistItem>.from(widget.existingNote?.checklist ?? []);
    _attachedPhotoIds = List<String>.from(widget.existingNote?.attachedPhotoIds ?? []);
  }

  @override
  void dispose() {
    _titleController.dispose();
    _bodyController.dispose();
    _newCheckController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final title = _titleController.text.trim().isEmpty
        ? 'ملاحظة بدون عنوان'
        : _titleController.text.trim();
    setState(() => _saving = true);
    await widget.vaultService.saveNote(
      existingId: widget.existingNote?.id,
      title: title,
      body: _bodyController.text,
      checklist: _checklist,
      attachedPhotoIds: _attachedPhotoIds,
      folderId: widget.existingNote?.folderId ?? widget.defaultFolderId,
    );
    if (mounted) Navigator.of(context).pop(true);
  }

  Future<void> _pickVaultPhoto() async {
    final photos = widget.vaultService.db.items
        .where((i) => i.type == VaultItemType.photo)
        .toList();
    if (photos.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('مفيش صور جوه الخزنة حالياً لإرفاقها')),
      );
      return;
    }

    final selected = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('إرفاق صورة من الخزنة'),
        content: SizedBox(
          width: double.maxFinite,
          height: 300,
          child: ListView.builder(
            itemCount: photos.length,
            itemBuilder: (_, idx) {
              final p = photos[idx];
              return ListTile(
                leading: const Icon(Icons.photo),
                title: Text(p.title),
                onTap: () => Navigator.of(ctx).pop(p.id),
              );
            },
          ),
        ),
      ),
    );

    if (selected != null && !_attachedPhotoIds.contains(selected)) {
      setState(() => _attachedPhotoIds.add(selected));
    }
  }

  @override
  Widget build(BuildContext context) {
    final allItems = widget.vaultService.db.items;
    final attachedItems = allItems
        .where((i) => _attachedPhotoIds.contains(i.id))
        .toList();

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.existingNote == null ? 'نوت سري جديد' : 'تعديل النوت'),
        actions: [
          IconButton(
            icon: const Icon(Icons.attach_file),
            tooltip: 'إرفاق صورة من الخزنة',
            onPressed: _pickVaultPhoto,
          ),
          IconButton(
            icon: _saving
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.check),
            onPressed: _saving ? null : _save,
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: _titleController,
            decoration: const InputDecoration(
              hintText: 'عنوان الملاحظة...',
              border: InputBorder.none,
            ),
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
          ),
          const Divider(),
          TextField(
            controller: _bodyController,
            maxLines: null,
            minLines: 6,
            decoration: const InputDecoration(
              hintText: 'اكتب ملاحظاتك السرية هنا (مشفرة بالكامل)...',
              border: InputBorder.none,
            ),
          ),
          const Divider(height: 24),
          const Text('قائمة المهام (Checklist)', style: TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          ..._checklist.asMap().entries.map((entry) {
            final idx = entry.key;
            final item = entry.value;
            return CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: item.checked,
              title: Text(
                item.text,
                style: TextStyle(
                  decoration: item.checked ? TextDecoration.lineThrough : null,
                ),
              ),
              secondary: IconButton(
                icon: const Icon(Icons.close, size: 18),
                onPressed: () => setState(() => _checklist.removeAt(idx)),
              ),
              onChanged: (v) {
                setState(() {
                  _checklist[idx] = item.copyWith(checked: v ?? false);
                });
              },
            );
          }),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _newCheckController,
                  decoration: const InputDecoration(hintText: 'إضافة عنصر للقائمة...'),
                  onSubmitted: (_) => _addChecklistItem(),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.add_circle_outline),
                onPressed: _addChecklistItem,
              ),
            ],
          ),
          if (attachedItems.isNotEmpty) ...[
            const Divider(height: 24),
            const Text('الصور المرفقة', style: TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            SizedBox(
              height: 110,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: attachedItems.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (_, idx) {
                  final photo = attachedItems[idx];
                  return _AttachedThumb(
                    vaultService: widget.vaultService,
                    item: photo,
                    onTap: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => SecurePhotoViewer(
                            vaultService: widget.vaultService,
                            item: photo,
                          ),
                        ),
                      );
                    },
                    onRemove: () => setState(() => _attachedPhotoIds.remove(photo.id)),
                  );
                },
              ),
            ),
          ],
        ],
      ),
    );
  }

  void _addChecklistItem() {
    final txt = _newCheckController.text.trim();
    if (txt.isEmpty) return;
    setState(() {
      _checklist.add(NoteChecklistItem(text: txt, checked: false));
      _newCheckController.clear();
    });
  }
}

class _AttachedThumb extends StatelessWidget {
  final VaultService vaultService;
  final VaultItem item;
  final VoidCallback onTap;
  final VoidCallback onRemove;

  const _AttachedThumb({
    required this.vaultService,
    required this.item,
    required this.onTap,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Uint8List?>(
      future: vaultService.decryptThumbnailToMemory(item),
      builder: (_, snap) {
        return Stack(
          children: [
            GestureDetector(
              onTap: onTap,
              child: Container(
                width: 100,
                height: 100,
                decoration: BoxDecoration(
                  color: Colors.black12,
                  borderRadius: BorderRadius.circular(8),
                ),
                clipBehavior: Clip.antiAlias,
                child: snap.hasData && snap.data != null
                    ? Image.memory(snap.data!, fit: BoxFit.cover)
                    : const Icon(Icons.photo),
              ),
            ),
            Positioned(
              top: 2,
              right: 2,
              child: GestureDetector(
                onTap: onRemove,
                child: const CircleAvatar(
                  radius: 11,
                  backgroundColor: Colors.black54,
                  child: Icon(Icons.close, size: 14, color: Colors.white),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
