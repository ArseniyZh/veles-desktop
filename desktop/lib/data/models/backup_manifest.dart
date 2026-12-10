class BackupFileEntry {
  const BackupFileEntry({
    required this.path,
    required this.bytes,
    required this.sha256,
  });

  final String path;
  final int bytes;
  final String sha256;

  factory BackupFileEntry.fromJson(Object? value) {
    if (value
        case {
          'path': final String path,
          'bytes': final int bytes,
          'sha256': final String digest,
        }
        when bytes >= 0 && RegExp(r'^[a-f0-9]{64}$').hasMatch(digest)) {
      return BackupFileEntry(path: path, bytes: bytes, sha256: digest);
    }
    throw const FormatException('Invalid backup file entry.');
  }

  Map<String, Object> toJson() => <String, Object>{
    'path': path,
    'bytes': bytes,
    'sha256': sha256,
  };
}

class BackupManifest {
  const BackupManifest({
    required this.schemaVersion,
    required this.appVersion,
    required this.createdAt,
    required this.files,
  });

  static const formatVersion = 1;
  static const fileName = 'manifest.json';

  final int schemaVersion;
  final String appVersion;
  final DateTime createdAt;
  final List<BackupFileEntry> files;

  factory BackupManifest.fromJson(Object? value) {
    if (value
        case {
          'formatVersion': formatVersion,
          'schemaVersion': final int schema,
          'appVersion': final String app,
          'createdAt': final String date,
          'files': final List<Object?> entries,
        }
        when schema > 0 && app.isNotEmpty) {
      final DateTime? createdAt = DateTime.tryParse(date);
      if (createdAt != null && createdAt.isUtc) {
        return BackupManifest(
          schemaVersion: schema,
          appVersion: app,
          createdAt: createdAt,
          files: List<BackupFileEntry>.unmodifiable(
            entries.map(BackupFileEntry.fromJson),
          ),
        );
      }
    }
    throw const FormatException('Unsupported or invalid backup manifest.');
  }

  Map<String, Object> toJson() => <String, Object>{
    'formatVersion': formatVersion,
    'schemaVersion': schemaVersion,
    'appVersion': appVersion,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'files': files.map((BackupFileEntry entry) => entry.toJson()).toList(),
  };
}
