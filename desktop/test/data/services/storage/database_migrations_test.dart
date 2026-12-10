import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:veles_desktop/data/services/storage/app_database.dart';
import 'package:veles_desktop/data/services/storage/database_migrations.dart';
import 'package:veles_desktop/data/services/storage/storage_exception.dart';

void main() {
  late Directory sandbox;
  late File file;

  setUp(() async {
    sandbox = await Directory.systemTemp.createTemp('veles-migration-test-');
    file = File(p.join(sandbox.path, 'fixture.sqlite'));
    final AppDatabase baseline = _VersionOne(file);
    try {
      await baseline.customStatement(
        'CREATE TABLE migration_fixture (content TEXT NOT NULL)',
      );
      await baseline.customStatement(
        'INSERT INTO migration_fixture VALUES (?)',
        <Object?>['saved text'],
      );
    } finally {
      await baseline.close();
    }
  });

  tearDown(() => sandbox.delete(recursive: true));

  test(
    'applies sequential Dart migrations and retains existing values',
    () async {
      final _MigrationFixture upgraded = _MigrationFixture(file);
      try {
        await upgraded.initialize();
        final QueryRow row = await upgraded
            .customSelect('SELECT * FROM migration_fixture')
            .getSingle();
        expect(row.read<String>('content'), 'saved text');
        expect(row.read<String>('state'), 'retained');
        expect(
          (await upgraded.customSelect('PRAGMA user_version').getSingle())
              .read<int>('user_version'),
          3,
        );
      } finally {
        await upgraded.close();
      }
    },
  );

  test('failed migration rolls back schema, values and version', () async {
    final _MigrationFixture broken = _MigrationFixture(
      file,
      failLastStep: true,
    );
    await expectLater(broken.initialize(), throwsStateError);
    await broken.close();
    final AppDatabase original = _VersionOne(file);
    try {
      final QueryRow row = await original
          .customSelect('SELECT * FROM migration_fixture')
          .getSingle();
      expect(row.data, <String, Object?>{'content': 'saved text'});
      expect(
        (await original.customSelect('PRAGMA user_version').getSingle())
            .read<int>('user_version'),
        1,
      );
    } finally {
      await original.close();
    }
  });

  test(
    'missing migration stops opening and leaves existing data intact',
    () async {
      final _MissingMigration upgraded = _MissingMigration(file);
      await expectLater(
        upgraded.initialize(),
        throwsA(isA<StorageException>()),
      );
      await upgraded.close();
      final AppDatabase original = _VersionOne(file);
      try {
        expect(
          (await original
                  .customSelect('SELECT content FROM migration_fixture')
                  .getSingle())
              .read<String>('content'),
          'saved text',
        );
        expect(
          (await original.customSelect('PRAGMA user_version').getSingle())
              .read<int>('user_version'),
          1,
        );
      } finally {
        await original.close();
      }
    },
  );

  test(
    'migration runner rejects a downgrade without changing the version',
    () async {
      final _MigrationFixture upgraded = _MigrationFixture(file);
      await upgraded.initialize();
      await upgraded.close();
      final AppDatabase older = AppDatabase(NativeDatabase(file));
      try {
        await expectLater(older.initialize(), throwsA(isA<StorageException>()));
      } finally {
        await older.close();
      }
      final _MigrationFixture reopened = _MigrationFixture(file);
      try {
        expect(
          (await reopened.customSelect('PRAGMA user_version').getSingle())
              .read<int>('user_version'),
          3,
        );
        expect(
          (await reopened
                  .customSelect('SELECT content FROM migration_fixture')
                  .getSingle())
              .read<String>('content'),
          'saved text',
        );
      } finally {
        await reopened.close();
      }
    },
  );
}

class _VersionOne extends AppDatabase {
  _VersionOne(File file) : super(NativeDatabase(file));
  @override
  int get schemaVersion => 1;
  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (Migrator migrator) async {
      await customStatement(
        'PRAGMA application_id = ${AppDatabase.applicationId}',
      );
    },
  );
}

class _MissingMigration extends AppDatabase {
  _MissingMigration(File file) : super(NativeDatabase(file));

  @override
  int get schemaVersion => 2;
  @override
  MigrationStrategy get migration => MigrationStrategy(
    onUpgrade: (Migrator migrator, int from, int to) =>
        applyDatabaseMigrations(migrator, from, to, const {}),
  );
}

class _MigrationFixture extends AppDatabase {
  _MigrationFixture(File file, {this.failLastStep = false})
    : super(NativeDatabase(file));

  final bool failLastStep;

  @override
  int get schemaVersion => 3;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onUpgrade: (Migrator migrator, int from, int to) => transaction(
      () => applyDatabaseMigrations(migrator, from, to, <int, MigrationStep>{
        2: (Migrator m) => customStatement(
          "ALTER TABLE migration_fixture ADD COLUMN state TEXT NOT NULL DEFAULT 'pending'",
        ),
        3: (Migrator m) async {
          await customStatement(
            "UPDATE migration_fixture SET state = 'retained'",
          );
          if (failLastStep) throw StateError('Simulated migration failure');
        },
      }),
    ),
  );
}
