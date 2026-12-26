import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:photo_manager/photo_manager.dart';

import '../../core/storage/vault_models.dart';
import '../../core/storage/vault_service.dart';

/// Picks photos/videos from Android Gallery via photo_manager,
/// encrypts them into the private vault, and permanently deletes originals
/// using MediaStore.createDeleteRequest (bypassing Gallery visibility).
class GalleryImportSheet extends StatefulWidget {
  final VaultService vaultService;
  final String? targetFolderId;

  const GalleryImportSheet({
    super.key,
    required this.vaultService,
    this.targetFolderId,
  });

  @override
  State<GalleryImportSheet> createState() => _GalleryImportSheetState();
}

class _GalleryImportSheetState extends State<GalleryImportSheet> {
  static const int _pageSize = 90;

  final ScrollController _scrollController = ScrollController();
  List<AssetPathEntity> _albums = [];
  AssetPathEntity? _selectedAlbum;
  final List<AssetEntity> _assets = [];
  final Set<String> _selectedIds = {};

  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = true;
  int _currentPage = 0;
  bool _importing = false;
  bool _deleteOriginals = true;
  bool _isLimitedAccess = false;
  String? _permissionError;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _loadAlbumsAndAssets();
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_scrollController.position.pixels >=
            _scrollController.position.maxScrollExtent - 400 &&
        !_loadingMore &&
        _hasMore &&
        !_loading) {
      _loadNextPage();
    }
  }

  Future<void> _loadAlbumsAndAssets() async {
    setState(() {
      _loading = true;
      _permissionError = null;
    });

    final ps = await PhotoManager.requestPermissionExtend();
    if (!ps.isAuth && !ps.hasAccess) {
      if (mounted) {
        setState(() {
          _loading = false;
          _permissionError =
              'محتاجين إذن الوصول للصور والفيديوهات عشان ننقلها للخزنة';
        });
      }
      return;
    }

    _isLimitedAccess = ps == PermissionState.limited;

    final albums = await PhotoManager.getAssetPathList(
      hasAll: true,
      onlyAll: false,
      type: RequestType.common,
    );

    if (albums.isEmpty) {
      if (mounted) setState(() => _loading = false);
      return;
    }

    final defaultAlbum = albums.firstWhere(
      (a) => a.isAll,
      orElse: () => albums.first,
    );

    _albums = albums;
    await _selectAlbum(defaultAlbum);
  }

  Future<void> _selectAlbum(AssetPathEntity album) async {
    setState(() {
      _selectedAlbum = album;
      _assets.clear();
      _currentPage = 0;
      _hasMore = true;
      _loading = true;
    });

    final pageItems = await album.getAssetListPaged(page: 0, size: _pageSize);
    if (mounted) {
      setState(() {
        _assets.addAll(pageItems);
        _hasMore = pageItems.length == _pageSize;
        _currentPage = 1;
        _loading = false;
      });
    }
  }

  Future<void> _loadNextPage() async {
    final album = _selectedAlbum;
    if (album == null || _loadingMore || !_hasMore) return;
    setState(() => _loadingMore = true);
    try {
      final pageItems = await album.getAssetListPaged(
        page: _currentPage,
        size: _pageSize,
      );
      if (mounted) {
        setState(() {
          _assets.addAll(pageItems);
          _hasMore = pageItems.length == _pageSize;
          _currentPage++;
        });
      }
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  Future<void> _importSelected() async {
    if (_selectedIds.isEmpty) return;
    setState(() => _importing = true);

    final selectedAssets =
        _assets.where((a) => _selectedIds.contains(a.id)).toList();
    final importedIds = <String>[];

    for (final asset in selectedAssets) {
      final File? file = await asset.originFile;
      if (file == null) continue;

      final thumb =
          await asset.thumbnailDataWithSize(const ThumbnailSize.square(256));
      final isVideo = asset.type == AssetType.video;
      final title = asset.title ?? (isVideo ? 'video.mp4' : 'photo.jpg');

      await widget.vaultService.importFile(
        sourceFile: file,
        type: isVideo ? VaultItemType.video : VaultItemType.photo,
        originalTitle: title,
        mimeType: asset.mimeType ?? (isVideo ? 'video/mp4' : 'image/jpeg'),
        folderId: widget.targetFolderId,
        thumbnailBytes: thumb,
      );
      importedIds.add(asset.id);
    }

    if (_deleteOriginals && importedIds.isNotEmpty) {
      try {
        await PhotoManager.editor.deleteWithIds(importedIds);
      } catch (_) {}
    }

    if (mounted) Navigator.of(context).pop(importedIds.length);
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.85,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'استيراد من الاستوديو',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                  ),
                  FilledButton(
                    onPressed: (_selectedIds.isEmpty || _importing)
                        ? null
                        : _importSelected,
                    child: _importing
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Text('تشفير ونقل (${_selectedIds.length})'),
                  ),
                ],
              ),
            ),
            if (_isLimitedAccess)
              Container(
                width: double.infinity,
                color: Colors.amber.shade100,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'الوصول محدود لصور معينة فقط في أندرويد 14.',
                        style: TextStyle(color: Colors.black87, fontSize: 12),
                      ),
                    ),
                    TextButton(
                      onPressed: () async {
                        await PhotoManager.presentLimited(type: RequestType.common);
                        await _loadAlbumsAndAssets();
                      },
                      child: const Text('اختيار صور'),
                    ),
                    TextButton(
                      onPressed: () async {
                        await PhotoManager.openSetting();
                      },
                      child: const Text('الإعدادات'),
                    ),
                  ],
                ),
              ),
            if (_albums.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: DropdownButtonFormField<AssetPathEntity>(
                  initialValue: _selectedAlbum,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'الألبوم',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                  items: _albums.map((album) {
                    return DropdownMenuItem(
                      value: album,
                      child: FutureBuilder<int>(
                        future: album.assetCountAsync,
                        builder: (_, snap) {
                          final countStr =
                              snap.hasData ? ' (${snap.data})' : '';
                          return Text(
                            '${album.isAll ? 'كل الصور والفيديوهات' : album.name}$countStr',
                            overflow: TextOverflow.ellipsis,
                          );
                        },
                      ),
                    );
                  }).toList(),
                  onChanged: _importing
                      ? null
                      : (album) {
                          if (album != null) _selectAlbum(album);
                        },
                ),
              ),
            SwitchListTile(
              dense: true,
              title: const Text('مسح الأصل من الاستوديو نهائياً بعد التشفير'),
              subtitle: const Text('يمنع ظهور الملفات في المعرض أو سلة المحذوفات'),
              value: _deleteOriginals,
              onChanged:
                  _importing ? null : (v) => setState(() => _deleteOriginals = v),
            ),
            const Divider(height: 1),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _permissionError != null
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(_permissionError!),
                              const SizedBox(height: 8),
                              ElevatedButton(
                                onPressed: PhotoManager.openSetting,
                                child: const Text('فتح إعدادات الصلاحيات'),
                              ),
                            ],
                          ),
                        )
                      : _assets.isEmpty
                          ? const Center(child: Text('لا توجد صور أو فيديوهات في هذا الألبوم'))
                          : GridView.builder(
                              controller: _scrollController,
                              padding: const EdgeInsets.all(4),
                              gridDelegate:
                                  const SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: 3,
                                crossAxisSpacing: 4,
                                mainAxisSpacing: 4,
                              ),
                              itemCount: _assets.length + (_loadingMore ? 1 : 0),
                              itemBuilder: (_, idx) {
                                if (idx >= _assets.length) {
                                  return const Center(
                                    child: CircularProgressIndicator(strokeWidth: 2),
                                  );
                                }
                                final asset = _assets[idx];
                                final selected = _selectedIds.contains(asset.id);
                                return GestureDetector(
                                  onTap: () {
                                    setState(() {
                                      if (selected) {
                                        _selectedIds.remove(asset.id);
                                      } else {
                                        _selectedIds.add(asset.id);
                                      }
                                    });
                                  },
                                  child: Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      FutureBuilder<Uint8List?>(
                                        future: asset.thumbnailDataWithSize(
                                          const ThumbnailSize.square(240),
                                        ),
                                        builder: (_, snap) {
                                          if (snap.hasData && snap.data != null) {
                                            return Image.memory(
                                              snap.data!,
                                              fit: BoxFit.cover,
                                            );
                                          }
                                          return const ColoredBox(
                                            color: Colors.black12,
                                            child: Center(
                                              child: Icon(Icons.image, size: 24),
                                            ),
                                          );
                                        },
                                      ),
                                      if (asset.type == AssetType.video)
                                        const Positioned(
                                          bottom: 4,
                                          left: 4,
                                          child: Icon(
                                            Icons.videocam,
                                            color: Colors.white,
                                            size: 18,
                                          ),
                                        ),
                                      if (selected)
                                        Container(
                                          color: Colors.black38,
                                          alignment: Alignment.topRight,
                                          padding: const EdgeInsets.all(6),
                                          child: const Icon(
                                            Icons.check_circle,
                                            color: Colors.lightBlueAccent,
                                          ),
                                        ),
                                    ],
                                  ),
                                );
                              },
                            ),
            ),
          ],
        ),
      ),
    );
  }
}
