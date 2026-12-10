// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'app_database.dart';

// ignore_for_file: type=lint
class $RecordingsTable extends Recordings
    with TableInfo<$RecordingsTable, Recording> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $RecordingsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta(
    'createdAt',
  );
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _durationMsMeta = const VerificationMeta(
    'durationMs',
  );
  @override
  late final GeneratedColumn<int> durationMs = GeneratedColumn<int>(
    'duration_ms',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _statusMeta = const VerificationMeta('status');
  @override
  late final GeneratedColumn<String> status = GeneratedColumn<String>(
    'status',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _microphoneNameMeta = const VerificationMeta(
    'microphoneName',
  );
  @override
  late final GeneratedColumn<String> microphoneName = GeneratedColumn<String>(
    'microphone_name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _warningMeta = const VerificationMeta(
    'warning',
  );
  @override
  late final GeneratedColumn<String> warning = GeneratedColumn<String>(
    'warning',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _audioFileNameMeta = const VerificationMeta(
    'audioFileName',
  );
  @override
  late final GeneratedColumn<String> audioFileName = GeneratedColumn<String>(
    'audio_file_name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(RecordingFileName.legacy),
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    createdAt,
    durationMs,
    status,
    microphoneName,
    warning,
    audioFileName,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'recordings';
  @override
  VerificationContext validateIntegrity(
    Insertable<Recording> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('created_at')) {
      context.handle(
        _createdAtMeta,
        createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta),
      );
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    if (data.containsKey('duration_ms')) {
      context.handle(
        _durationMsMeta,
        durationMs.isAcceptableOrUnknown(data['duration_ms']!, _durationMsMeta),
      );
    } else if (isInserting) {
      context.missing(_durationMsMeta);
    }
    if (data.containsKey('status')) {
      context.handle(
        _statusMeta,
        status.isAcceptableOrUnknown(data['status']!, _statusMeta),
      );
    } else if (isInserting) {
      context.missing(_statusMeta);
    }
    if (data.containsKey('microphone_name')) {
      context.handle(
        _microphoneNameMeta,
        microphoneName.isAcceptableOrUnknown(
          data['microphone_name']!,
          _microphoneNameMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_microphoneNameMeta);
    }
    if (data.containsKey('warning')) {
      context.handle(
        _warningMeta,
        warning.isAcceptableOrUnknown(data['warning']!, _warningMeta),
      );
    }
    if (data.containsKey('audio_file_name')) {
      context.handle(
        _audioFileNameMeta,
        audioFileName.isAcceptableOrUnknown(
          data['audio_file_name']!,
          _audioFileNameMeta,
        ),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  Recording map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return Recording(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      createdAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}created_at'],
      )!,
      durationMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}duration_ms'],
      )!,
      status: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}status'],
      )!,
      microphoneName: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}microphone_name'],
      )!,
      warning: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}warning'],
      ),
      audioFileName: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}audio_file_name'],
      )!,
    );
  }

  @override
  $RecordingsTable createAlias(String alias) {
    return $RecordingsTable(attachedDatabase, alias);
  }
}

class Recording extends DataClass implements Insertable<Recording> {
  final String id;
  final DateTime createdAt;
  final int durationMs;
  final String status;
  final String microphoneName;
  final String? warning;
  final String audioFileName;
  const Recording({
    required this.id,
    required this.createdAt,
    required this.durationMs,
    required this.status,
    required this.microphoneName,
    this.warning,
    required this.audioFileName,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['created_at'] = Variable<DateTime>(createdAt);
    map['duration_ms'] = Variable<int>(durationMs);
    map['status'] = Variable<String>(status);
    map['microphone_name'] = Variable<String>(microphoneName);
    if (!nullToAbsent || warning != null) {
      map['warning'] = Variable<String>(warning);
    }
    map['audio_file_name'] = Variable<String>(audioFileName);
    return map;
  }

  RecordingsCompanion toCompanion(bool nullToAbsent) {
    return RecordingsCompanion(
      id: Value(id),
      createdAt: Value(createdAt),
      durationMs: Value(durationMs),
      status: Value(status),
      microphoneName: Value(microphoneName),
      warning: warning == null && nullToAbsent
          ? const Value.absent()
          : Value(warning),
      audioFileName: Value(audioFileName),
    );
  }

  factory Recording.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return Recording(
      id: serializer.fromJson<String>(json['id']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
      durationMs: serializer.fromJson<int>(json['durationMs']),
      status: serializer.fromJson<String>(json['status']),
      microphoneName: serializer.fromJson<String>(json['microphoneName']),
      warning: serializer.fromJson<String?>(json['warning']),
      audioFileName: serializer.fromJson<String>(json['audioFileName']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'createdAt': serializer.toJson<DateTime>(createdAt),
      'durationMs': serializer.toJson<int>(durationMs),
      'status': serializer.toJson<String>(status),
      'microphoneName': serializer.toJson<String>(microphoneName),
      'warning': serializer.toJson<String?>(warning),
      'audioFileName': serializer.toJson<String>(audioFileName),
    };
  }

  Recording copyWith({
    String? id,
    DateTime? createdAt,
    int? durationMs,
    String? status,
    String? microphoneName,
    Value<String?> warning = const Value.absent(),
    String? audioFileName,
  }) => Recording(
    id: id ?? this.id,
    createdAt: createdAt ?? this.createdAt,
    durationMs: durationMs ?? this.durationMs,
    status: status ?? this.status,
    microphoneName: microphoneName ?? this.microphoneName,
    warning: warning.present ? warning.value : this.warning,
    audioFileName: audioFileName ?? this.audioFileName,
  );
  Recording copyWithCompanion(RecordingsCompanion data) {
    return Recording(
      id: data.id.present ? data.id.value : this.id,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      durationMs: data.durationMs.present
          ? data.durationMs.value
          : this.durationMs,
      status: data.status.present ? data.status.value : this.status,
      microphoneName: data.microphoneName.present
          ? data.microphoneName.value
          : this.microphoneName,
      warning: data.warning.present ? data.warning.value : this.warning,
      audioFileName: data.audioFileName.present
          ? data.audioFileName.value
          : this.audioFileName,
    );
  }

  @override
  String toString() {
    return (StringBuffer('Recording(')
          ..write('id: $id, ')
          ..write('createdAt: $createdAt, ')
          ..write('durationMs: $durationMs, ')
          ..write('status: $status, ')
          ..write('microphoneName: $microphoneName, ')
          ..write('warning: $warning, ')
          ..write('audioFileName: $audioFileName')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    createdAt,
    durationMs,
    status,
    microphoneName,
    warning,
    audioFileName,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is Recording &&
          other.id == this.id &&
          other.createdAt == this.createdAt &&
          other.durationMs == this.durationMs &&
          other.status == this.status &&
          other.microphoneName == this.microphoneName &&
          other.warning == this.warning &&
          other.audioFileName == this.audioFileName);
}

class RecordingsCompanion extends UpdateCompanion<Recording> {
  final Value<String> id;
  final Value<DateTime> createdAt;
  final Value<int> durationMs;
  final Value<String> status;
  final Value<String> microphoneName;
  final Value<String?> warning;
  final Value<String> audioFileName;
  final Value<int> rowid;
  const RecordingsCompanion({
    this.id = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.durationMs = const Value.absent(),
    this.status = const Value.absent(),
    this.microphoneName = const Value.absent(),
    this.warning = const Value.absent(),
    this.audioFileName = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  RecordingsCompanion.insert({
    required String id,
    required DateTime createdAt,
    required int durationMs,
    required String status,
    required String microphoneName,
    this.warning = const Value.absent(),
    this.audioFileName = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       createdAt = Value(createdAt),
       durationMs = Value(durationMs),
       status = Value(status),
       microphoneName = Value(microphoneName);
  static Insertable<Recording> custom({
    Expression<String>? id,
    Expression<DateTime>? createdAt,
    Expression<int>? durationMs,
    Expression<String>? status,
    Expression<String>? microphoneName,
    Expression<String>? warning,
    Expression<String>? audioFileName,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (createdAt != null) 'created_at': createdAt,
      if (durationMs != null) 'duration_ms': durationMs,
      if (status != null) 'status': status,
      if (microphoneName != null) 'microphone_name': microphoneName,
      if (warning != null) 'warning': warning,
      if (audioFileName != null) 'audio_file_name': audioFileName,
      if (rowid != null) 'rowid': rowid,
    });
  }

  RecordingsCompanion copyWith({
    Value<String>? id,
    Value<DateTime>? createdAt,
    Value<int>? durationMs,
    Value<String>? status,
    Value<String>? microphoneName,
    Value<String?>? warning,
    Value<String>? audioFileName,
    Value<int>? rowid,
  }) {
    return RecordingsCompanion(
      id: id ?? this.id,
      createdAt: createdAt ?? this.createdAt,
      durationMs: durationMs ?? this.durationMs,
      status: status ?? this.status,
      microphoneName: microphoneName ?? this.microphoneName,
      warning: warning ?? this.warning,
      audioFileName: audioFileName ?? this.audioFileName,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (durationMs.present) {
      map['duration_ms'] = Variable<int>(durationMs.value);
    }
    if (status.present) {
      map['status'] = Variable<String>(status.value);
    }
    if (microphoneName.present) {
      map['microphone_name'] = Variable<String>(microphoneName.value);
    }
    if (warning.present) {
      map['warning'] = Variable<String>(warning.value);
    }
    if (audioFileName.present) {
      map['audio_file_name'] = Variable<String>(audioFileName.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('RecordingsCompanion(')
          ..write('id: $id, ')
          ..write('createdAt: $createdAt, ')
          ..write('durationMs: $durationMs, ')
          ..write('status: $status, ')
          ..write('microphoneName: $microphoneName, ')
          ..write('warning: $warning, ')
          ..write('audioFileName: $audioFileName, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

abstract class _$AppDatabase extends GeneratedDatabase {
  _$AppDatabase(QueryExecutor e) : super(e);
  late final $RecordingsTable recordings = $RecordingsTable(this);
  @override
  Iterable<TableInfo<Table, Object?>> get allTables =>
      allSchemaEntities.whereType<TableInfo<Table, Object?>>();
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => [recordings];
}
