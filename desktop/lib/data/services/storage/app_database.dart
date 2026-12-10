import 'dart:io';
import 'dart:isolate';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:veles_desktop/data/models/recording_file_name.dart';
import 'package:veles_desktop/data/services/storage/database_migrations.dart';
import 'package:veles_desktop/data/services/storage/recordings.dart';

part 'app_database.g.dart';

@DriftDatabase(tables: [Recordings])
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.executor);

  AppDatabase.open(File file) : super(NativeDatabase.createInBackground(file));

  static const currentVersion = 3;
  static const applicationId = 0x56454c45;

  @override
  int get schemaVersion => currentVersion;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (Migrator migrator) async {
      await migrator.createAll();
      await customStatement('PRAGMA application_id = $applicationId');
    },
    onUpgrade: (Migrator migrator, int from, int to) => transaction(
      () => applyDatabaseMigrations(migrator, from, to, {
        2: (Migrator step) => step.createTable(recordings),
        3: (Migrator step) async {
          // Из v1 таблица создаётся уже по текущей схеме на предыдущем шаге.
          if (from >= 2) {
            await step.addColumn(recordings, recordings.audioFileName);
          }
        },
      }),
    ),
    beforeOpen: (OpeningDetails details) async {
      await customStatement('PRAGMA foreign_keys = ON');
    },
  );

  Future<void> initialize() async {
    await customSelect('SELECT 1').get();
  }

  static Future<void> prepareFile(File file) => Isolate.run(() async {
    final AppDatabase database = AppDatabase(NativeDatabase(file));
    try {
      await database.initialize();
    } finally {
      await database.close();
    }
  });
}
