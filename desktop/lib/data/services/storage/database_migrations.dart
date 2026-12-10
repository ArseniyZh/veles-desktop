import 'package:drift/drift.dart';
import 'package:veles_desktop/data/services/storage/storage_exception.dart';

typedef MigrationStep = Future<void> Function(Migrator migrator);

/// Шаг с ключом N переводит схему N−1 в N. Выпущенные шаги не изменяются.
Future<void> applyDatabaseMigrations(
  Migrator migrator,
  int from,
  int to,
  Map<int, MigrationStep> steps,
) async {
  if (from > to) {
    throw const StorageException(
      StorageFailure.incompatibleVersion,
      'Database downgrades are not supported.',
    );
  }
  for (int version = from + 1; version <= to; version++) {
    final MigrationStep? step = steps[version];
    if (step == null) {
      throw StorageException(
        StorageFailure.incompatibleVersion,
        'Missing database migration to version $version.',
      );
    }
    await step(migrator);
  }
}
