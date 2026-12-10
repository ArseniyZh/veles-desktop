import 'package:veles_desktop/data/services/storage/data_paths.dart';
import 'package:veles_desktop/data/services/storage/storage_exception.dart';

/// Пока маркер существует, незавершённая замена откатывается при запуске.
/// Каталоги находятся на одном томе, поэтому каждое переименование атомарно.
class RestoreTransaction {
  const RestoreTransaction(this.paths);

  final DataPaths paths;

  Future<void> recover() async {
    final bool pending = await paths.restoreMarker.exists();
    if (!await paths.data.exists() &&
        !await paths.previous.exists() &&
        pending) {
      throw const StorageException(
        StorageFailure.invalidDatabase,
        'The interrupted restore has no recoverable data directory.',
      );
    }
    if (await paths.previous.exists()) {
      if (pending) {
        if (await paths.data.exists()) await paths.data.delete(recursive: true);
        await paths.previous.rename(paths.data.path);
      } else {
        if (!await paths.data.exists()) {
          throw const StorageException(
            StorageFailure.invalidDatabase,
            'The committed restore data directory is missing.',
          );
        }
        await paths.previous.delete(recursive: true);
      }
    }
    if (await paths.incoming.exists()) {
      await paths.incoming.delete(recursive: true);
    }
    if (pending) await paths.restoreMarker.delete();
  }

  Future<void> begin() async {
    await paths.restoreMarker.writeAsString('1', flush: true);
    await paths.data.rename(paths.previous.path);
    await paths.incoming.rename(paths.data.path);
  }

  Future<void> commit() async {
    await paths.restoreMarker.delete();
  }
}
