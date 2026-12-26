import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../core/platform/native_bridge.dart';
import '../../core/storage/vault_models.dart';
import '../../core/storage/vault_service.dart';

class SecurePhotoViewer extends StatefulWidget {
  final VaultService vaultService;
  final VaultItem item;

  const SecurePhotoViewer({
    super.key,
    required this.vaultService,
    required this.item,
  });

  @override
  State<SecurePhotoViewer> createState() => _SecurePhotoViewerState();
}

class _SecurePhotoViewerState extends State<SecurePhotoViewer> {
  Uint8List? _bytes;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final data = await widget.vaultService.decryptItemToMemory(widget.item);
      if (mounted) setState(() => _bytes = data);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  @override
  void dispose() {
    _bytes?.fillRange(0, _bytes!.length, 0);
    _bytes = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(widget.item.title),
      ),
      body: Center(
        child: _error != null
            ? Text(_error!, style: const TextStyle(color: Colors.redAccent))
            : _bytes == null
                ? const CircularProgressIndicator()
                : InteractiveViewer(
                    minScale: 0.5,
                    maxScale: 5.0,
                    child: Image.memory(_bytes!, fit: BoxFit.contain),
                  ),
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
