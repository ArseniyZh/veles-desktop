enum StorageFailure {
  alreadyOpen,
  closed,
  incompatibleVersion,
  invalidDatabase,
  invalidBackup,
  backupLimitExceeded,
}

class StorageException implements Exception {
  const StorageException(this.failure, this.message);

  const StorageException.backupLimitExceeded()
    : this(
        StorageFailure.backupLimitExceeded,
        'The backup exceeds the configured size or file count limits.',
      );

  const StorageException.unsupportedBackupEntry()
    : this(
        StorageFailure.invalidBackup,
        'Only regular files and directories can be backed up.',
      );

  final StorageFailure failure;
  final String message;

  @override
  String toString() => 'StorageException(${failure.name}): $message';
}
