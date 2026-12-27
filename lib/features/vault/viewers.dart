import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../core/platform/native_bridge.dart';
import '../../core/storage/vault_models.dart';
import '../../core/storage/vault_service.dart';

/// Swipeable gallery viewer for photos and videos in the current folder/filter.
/// Decrypts only the active item (plus ±1 neighbor) in RAM and wipes buffers on close.
class SecurePhotoViewer extends StatefulWidget {
  final VaultService vaultService;
  final VaultItem item;
  final List<VaultItem>? galleryItems;
  final int initialIndex;
  final Future<void> Function(VaultItem videoItem)? onPlayVideo;

  const SecurePhotoViewer({
    super.key,
    required this.vaultService,
    required this.item,
    this.galleryItems,
    this.initialIndex = 0,
    this.onPlayVideo,
  });

  @override
  State<SecurePhotoViewer> createState() => _SecurePhotoViewerState();
}

class _SecurePhotoViewerState extends State<SecurePhotoViewer> {
  late final List<VaultItem> _items;
  late final PageController _pageController;
  late int _currentIndex;
  final Map<String, Uint8List> _cache = {};
  final Map<String, String> _errors = {};

  @override
  void initState() {
    super.initState();
    _items = (widget.galleryItems != null && widget.galleryItems!.isNotEmpty)
        ? widget.galleryItems!
        : [widget.item];
    _currentIndex = widget.initialIndex.clamp(0, _items.length - 1);
    _pageController = PageController(initialPage: _currentIndex);
    _loadAround(_currentIndex);
  }

  Future<void> _loadAround(int index) async {
    await _loadItem(index);
    if (index + 1 < _items.length) _loadItem(index + 1);
    if (index - 1 >= 0) _loadItem(index - 1);
    _evictDistant(index);
  }

  Future<void> _loadItem(int index) async {
    final item = _items[index];
    if (_cache.containsKey(item.id) || _errors.containsKey(item.id)) return;
    try {
      Uint8List? data;
      if (item.type == VaultItemType.video) {
        data = await widget.vaultService.decryptThumbnailToMemory(item);
        data ??= Uint8List(0);
      } else {
        data = await widget.vaultService.decryptItemToMemory(item);
      }
      if (mounted) {
        setState(() => _cache[item.id] = data!);
      } else {
        data.fillRange(0, data.length, 0);
      }
    } catch (e) {
      if (mounted) setState(() => _errors[item.id] = e.toString());
    }
  }

  void _evictDistant(int center) {
    final keepIds = <String>{};
    for (var i = center - 1; i <= center + 1; i++) {
      if (i >= 0 && i < _items.length) keepIds.add(_items[i].id);
    }
    final toRemove = _cache.keys.where((id) => !keepIds.contains(id)).toList();
    for (final id in toRemove) {
      final buf = _cache.remove(id);
      buf?.fillRange(0, buf.length, 0);
    }
  }

  @override
  void dispose() {
    _pageController.dispose();
    for (final buf in _cache.values) {
      buf.fillRange(0, buf.length, 0);
    }
    _cache.clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final current = _items[_currentIndex];
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(current.title, overflow: TextOverflow.ellipsis),
        actions: [
          if (_items.length > 1)
            Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Text(
                  '${_currentIndex + 1} / ${_items.length}',
                  style: const TextStyle(color: Colors.white70, fontSize: 13),
                ),
              ),
            ),
        ],
      ),
      body: PageView.builder(
        controller: _pageController,
        itemCount: _items.length,
        onPageChanged: (idx) {
          setState(() => _currentIndex = idx);
          _loadAround(idx);
        },
        itemBuilder: (_, idx) {
          final item = _items[idx];
          final err = _errors[item.id];
          final bytes = _cache[item.id];

          if (err != null) {
            return Center(
              child: Text(err, style: const TextStyle(color: Colors.redAccent)),
            );
          }
          if (bytes == null) {
            return const Center(child: CircularProgressIndicator());
          }
          if (item.type == VaultItemType.video) {
            return Stack(
              fit: StackFit.expand,
              children: [
                if (bytes.isNotEmpty)
                  Image.memory(bytes, fit: BoxFit.contain)
                else
                  const Center(
                    child: Icon(Icons.videocam, color: Colors.white38, size: 72),
                  ),
                Center(
                  child: IconButton(
                    iconSize: 72,
                    icon: const Icon(
                      Icons.play_circle_fill,
                      color: Colors.white,
                    ),
                    onPressed: () => widget.onPlayVideo?.call(item),
                  ),
                ),
              ],
            );
          }
          return Center(
            child: InteractiveViewer(
              minScale: 0.5,
              maxScale: 5.0,
              child: Image.memory(bytes, fit: BoxFit.contain),
            ),
          );
        },
      ),
    );
  }
}

class SecurePdfViewer extends StatefulWidget {
  final VaultService vaultService;
  final VaultItem item;

  const SecurePdfViewer({
    super.key,
    required this.vaultService,
    required this.item,
  });

  @override
  State<SecurePdfViewer> createState() => _SecurePdfViewerState();
}

class _SecurePdfViewerState extends State<SecurePdfViewer> {
  Uint8List? _pdfBytes;
  int _pageCount = 0;
  int _currentPage = 0;
  Uint8List? _pagePng;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadPdf();
  }

  Future<void> _loadPdf() async {
    try {
      final bytes = await widget.vaultService.decryptItemToMemory(widget.item);
      final count = await NativeBridge.getPdfPageCount(bytes);
      if (!mounted) return;
      _pdfBytes = bytes;
      _pageCount = count;
      if (count > 0) {
        await _renderPage(0);
      } else {
        setState(() {});
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  Future<void> _renderPage(int index) async {
    if (_pdfBytes == null) return;
    final png = await NativeBridge.renderPdfPage(_pdfBytes!, index);
    if (mounted) {
      setState(() {
        _currentPage = index;
        _pagePng = png;
      });
    }
  }

  @override
  void dispose() {
    _pdfBytes?.fillRange(0, _pdfBytes!.length, 0);
    _pdfBytes = null;
    _pagePng = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.item.title),
        actions: [
          if (_pageCount > 0)
            Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Text('${_currentPage + 1} / $_pageCount'),
              ),
            ),
        ],
      ),
      body: _error != null
          ? Center(child: Text(_error!))
          : _pagePng == null
              ? const Center(child: CircularProgressIndicator())
              : InteractiveViewer(
                  minScale: 0.8,
                  maxScale: 4.0,
                  child: Center(child: Image.memory(_pagePng!)),
                ),
      bottomNavigationBar: _pageCount > 1
          ? BottomAppBar(
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  IconButton(
                    icon: const Icon(Icons.chevron_left),
                    onPressed: _currentPage > 0
                        ? () => _renderPage(_currentPage - 1)
                        : null,
                  ),
                  Text('صفحة ${_currentPage + 1} من $_pageCount'),
                  IconButton(
                    icon: const Icon(Icons.chevron_right),
                    onPressed: _currentPage < _pageCount - 1
                        ? () => _renderPage(_currentPage + 1)
                        : null,
                  ),
                ],
              ),
            )
          : null,
    );
  }
}

class SecureTextFileViewer extends StatefulWidget {
  final VaultService vaultService;
  final VaultItem item;

  const SecureTextFileViewer({
    super.key,
    required this.vaultService,
    required this.item,
  });

  @override
  State<SecureTextFileViewer> createState() => _SecureTextFileViewerState();
}

class _SecureTextFileViewerState extends State<SecureTextFileViewer> {
  String? _content;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final bytes = await widget.vaultService.decryptItemToMemory(widget.item);
      if (mounted) {
        setState(() => _content = utf8.decode(bytes, allowMalformed: true));
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.item.title)),
      body: _error != null
          ? Center(child: Text(_error!))
          : _content == null
              ? const Center(child: CircularProgressIndicator())
              : SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: SelectableText(_content!),
                ),
    );
  }
}
