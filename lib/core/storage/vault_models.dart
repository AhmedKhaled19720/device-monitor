import 'dart:convert';

enum VaultType { real, decoy }

enum VaultItemType { photo, video, file, note }

class VaultFolder {
  final String id;
  final String name;
  final DateTime createdAt;

  const VaultFolder({
    required this.id,
    required this.name,
    required this.createdAt,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'createdAt': createdAt.toIso8601String(),
      };

  factory VaultFolder.fromJson(Map<String, dynamic> json) => VaultFolder(
        id: json['id'] as String,
        name: json['name'] as String,
        createdAt: DateTime.parse(json['createdAt'] as String),
      );
}

class NoteChecklistItem {
  final String text;
  final bool checked;

  const NoteChecklistItem({required this.text, required this.checked});

  NoteChecklistItem copyWith({String? text, bool? checked}) => NoteChecklistItem(
        text: text ?? this.text,
        checked: checked ?? this.checked,
      );

  Map<String, dynamic> toJson() => {'text': text, 'checked': checked};

  factory NoteChecklistItem.fromJson(Map<String, dynamic> json) =>
      NoteChecklistItem(
        text: json['text'] as String,
        checked: json['checked'] as bool? ?? false,
      );
}

class VaultItem {
  final String id;
  final VaultItemType type;
  final String title;
  final String mimeType;
  final int sizeBytes;
  final String? folderId;
  final bool isFavorite;
  final String? encryptedFileName;
  final String? thumbnailFileName;
  final String? noteBody;
  final List<NoteChecklistItem> checklist;
  final List<String> attachedPhotoIds;
  final DateTime createdAt;
  final DateTime updatedAt;

  const VaultItem({
    required this.id,
    required this.type,
    required this.title,
    required this.mimeType,
    required this.sizeBytes,
    this.folderId,
    this.isFavorite = false,
    this.encryptedFileName,
    this.thumbnailFileName,
    this.noteBody,
    this.checklist = const [],
    this.attachedPhotoIds = const [],
    required this.createdAt,
    required this.updatedAt,
  });

  VaultItem copyWith({
    String? title,
    String? folderId,
    bool clearFolder = false,
    bool? isFavorite,
    String? noteBody,
    List<NoteChecklistItem>? checklist,
    List<String>? attachedPhotoIds,
    DateTime? updatedAt,
  }) {
    return VaultItem(
      id: id,
      type: type,
      title: title ?? this.title,
      mimeType: mimeType,
      sizeBytes: sizeBytes,
      folderId: clearFolder ? null : (folderId ?? this.folderId),
      isFavorite: isFavorite ?? this.isFavorite,
      encryptedFileName: encryptedFileName,
      thumbnailFileName: thumbnailFileName,
      noteBody: noteBody ?? this.noteBody,
      checklist: checklist ?? this.checklist,
      attachedPhotoIds: attachedPhotoIds ?? this.attachedPhotoIds,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'type': type.name,
        'title': title,
        'mimeType': mimeType,
        'sizeBytes': sizeBytes,
        'folderId': folderId,
        'isFavorite': isFavorite,
        'encryptedFileName': encryptedFileName,
        'thumbnailFileName': thumbnailFileName,
        'noteBody': noteBody,
        'checklist': checklist.map((e) => e.toJson()).toList(),
        'attachedPhotoIds': attachedPhotoIds,
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
      };

  factory VaultItem.fromJson(Map<String, dynamic> json) => VaultItem(
        id: json['id'] as String,
        type: VaultItemType.values.byName(json['type'] as String),
        title: json['title'] as String,
        mimeType: json['mimeType'] as String? ?? 'application/octet-stream',
        sizeBytes: json['sizeBytes'] as int? ?? 0,
        folderId: json['folderId'] as String?,
        isFavorite: json['isFavorite'] as bool? ?? false,
        encryptedFileName: json['encryptedFileName'] as String?,
        thumbnailFileName: json['thumbnailFileName'] as String?,
        noteBody: json['noteBody'] as String?,
        checklist: (json['checklist'] as List<dynamic>? ?? [])
            .map((e) => NoteChecklistItem.fromJson(e as Map<String, dynamic>))
            .toList(),
        attachedPhotoIds: (json['attachedPhotoIds'] as List<dynamic>? ?? [])
            .map((e) => e as String)
            .toList(),
        createdAt: DateTime.parse(json['createdAt'] as String),
        updatedAt: DateTime.parse(json['updatedAt'] as String),
      );
}

class AccessLogEntry {
  final DateTime timestamp;
  final bool success;

  const AccessLogEntry({required this.timestamp, required this.success});

  Map<String, dynamic> toJson() => {
        'timestamp': timestamp.toIso8601String(),
        'success': success,
      };

  factory AccessLogEntry.fromJson(Map<String, dynamic> json) => AccessLogEntry(
        timestamp: DateTime.parse(json['timestamp'] as String),
        success: json['success'] as bool? ?? false,
      );
}

class VaultDatabase {
  final List<VaultFolder> folders;
  final List<VaultItem> items;
  final List<AccessLogEntry> accessLogs;

  const VaultDatabase({
    this.folders = const [],
    this.items = const [],
    this.accessLogs = const [],
  });

  String encode() => jsonEncode({
        'folders': folders.map((e) => e.toJson()).toList(),
        'items': items.map((e) => e.toJson()).toList(),
        'accessLogs': accessLogs.map((e) => e.toJson()).toList(),
      });

  factory VaultDatabase.decode(String raw) {
    final map = jsonDecode(raw) as Map<String, dynamic>;
    return VaultDatabase(
      folders: (map['folders'] as List<dynamic>? ?? [])
          .map((e) => VaultFolder.fromJson(e as Map<String, dynamic>))
          .toList(),
      items: (map['items'] as List<dynamic>? ?? [])
          .map((e) => VaultItem.fromJson(e as Map<String, dynamic>))
          .toList(),
      accessLogs: (map['accessLogs'] as List<dynamic>? ?? [])
          .map((e) => AccessLogEntry.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }
}
