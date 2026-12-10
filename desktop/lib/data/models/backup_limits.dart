/// Ограничения относятся и к экспорту: созданную копию можно импортировать
/// с той же политикой. Большие записи обрабатываются потоково.
class BackupLimits {
  const BackupLimits({
    this.maxFiles = 10000,
    this.maxFileBytes = 16 * 1024 * 1024 * 1024,
    this.maxTotalBytes = 32 * 1024 * 1024 * 1024,
    this.maxArchiveBytes = 33 * 1024 * 1024 * 1024,
    this.maxManifestBytes = 4 * 1024 * 1024,
  });

  static const maxPathBytes = 4096;

  final int maxFiles;
  final int maxFileBytes;
  final int maxTotalBytes;
  final int maxArchiveBytes;
  final int maxManifestBytes;
}
