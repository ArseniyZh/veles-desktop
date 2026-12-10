import 'package:drift/drift.dart';
import 'package:veles_desktop/data/models/recording_file_name.dart';

class Recordings extends Table {
  TextColumn get id => text()();
  DateTimeColumn get createdAt => dateTime()();
  IntColumn get durationMs => integer()();
  TextColumn get status => text()();
  TextColumn get microphoneName => text()();
  TextColumn get warning => text().nullable()();
  TextColumn get audioFileName =>
      text().withDefault(const Constant(RecordingFileName.legacy))();

  @override
  Set<Column<Object>> get primaryKey => {id};
}
