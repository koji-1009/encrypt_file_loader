// GENERATED CODE - DO NOT MODIFY BY HAND

// coverage:ignore-file

part of 'filename.dart';

// ignore_for_file: type=lint
class $CachesTable extends Caches with TableInfo<$CachesTable, Cache> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $CachesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _urlMeta = const VerificationMeta('url');
  @override
  late final GeneratedColumn<String> url = GeneratedColumn<String>(
    'url',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _groupMeta = const VerificationMeta('group');
  @override
  late final GeneratedColumn<String> group = GeneratedColumn<String>(
    'group',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _bytesMeta = const VerificationMeta('bytes');
  @override
  late final GeneratedColumn<Uint8List> bytes = GeneratedColumn<Uint8List>(
    'bytes',
    aliasedName,
    false,
    type: DriftSqlType.blob,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _filenameMeta = const VerificationMeta(
    'filename',
  );
  @override
  late final GeneratedColumn<String> filename = GeneratedColumn<String>(
    'filename',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _updatedMeta = const VerificationMeta(
    'updated',
  );
  @override
  late final GeneratedColumn<DateTime> updated = GeneratedColumn<DateTime>(
    'updated',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _expiresAtMeta = const VerificationMeta(
    'expiresAt',
  );
  @override
  late final GeneratedColumn<DateTime> expiresAt = GeneratedColumn<DateTime>(
    'expires_at',
    aliasedName,
    true,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    url,
    group,
    bytes,
    filename,
    updated,
    expiresAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'caches';
  @override
  VerificationContext validateIntegrity(
    Insertable<Cache> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('url')) {
      context.handle(
        _urlMeta,
        url.isAcceptableOrUnknown(data['url']!, _urlMeta),
      );
    } else if (isInserting) {
      context.missing(_urlMeta);
    }
    if (data.containsKey('group')) {
      context.handle(
        _groupMeta,
        group.isAcceptableOrUnknown(data['group']!, _groupMeta),
      );
    } else if (isInserting) {
      context.missing(_groupMeta);
    }
    if (data.containsKey('bytes')) {
      context.handle(
        _bytesMeta,
        bytes.isAcceptableOrUnknown(data['bytes']!, _bytesMeta),
      );
    } else if (isInserting) {
      context.missing(_bytesMeta);
    }
    if (data.containsKey('filename')) {
      context.handle(
        _filenameMeta,
        filename.isAcceptableOrUnknown(data['filename']!, _filenameMeta),
      );
    }
    if (data.containsKey('updated')) {
      context.handle(
        _updatedMeta,
        updated.isAcceptableOrUnknown(data['updated']!, _updatedMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedMeta);
    }
    if (data.containsKey('expires_at')) {
      context.handle(
        _expiresAtMeta,
        expiresAt.isAcceptableOrUnknown(data['expires_at']!, _expiresAtMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {url};
  @override
  Cache map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return Cache(
      url: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}url'],
      )!,
      group: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}group'],
      )!,
      bytes: attachedDatabase.typeMapping.read(
        DriftSqlType.blob,
        data['${effectivePrefix}bytes'],
      )!,
      filename: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}filename'],
      ),
      updated: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}updated'],
      )!,
      expiresAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}expires_at'],
      ),
    );
  }

  @override
  $CachesTable createAlias(String alias) {
    return $CachesTable(attachedDatabase, alias);
  }
}

class Cache extends DataClass implements Insertable<Cache> {
  final String url;
  final String group;
  final Uint8List bytes;
  final String? filename;
  final DateTime updated;
  final DateTime? expiresAt;
  const Cache({
    required this.url,
    required this.group,
    required this.bytes,
    this.filename,
    required this.updated,
    this.expiresAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['url'] = Variable<String>(url);
    map['group'] = Variable<String>(group);
    map['bytes'] = Variable<Uint8List>(bytes);
    if (!nullToAbsent || filename != null) {
      map['filename'] = Variable<String>(filename);
    }
    map['updated'] = Variable<DateTime>(updated);
    if (!nullToAbsent || expiresAt != null) {
      map['expires_at'] = Variable<DateTime>(expiresAt);
    }
    return map;
  }

  CachesCompanion toCompanion(bool nullToAbsent) {
    return CachesCompanion(
      url: Value(url),
      group: Value(group),
      bytes: Value(bytes),
      filename: filename == null && nullToAbsent
          ? const Value.absent()
          : Value(filename),
      updated: Value(updated),
      expiresAt: expiresAt == null && nullToAbsent
          ? const Value.absent()
          : Value(expiresAt),
    );
  }

  factory Cache.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return Cache(
      url: serializer.fromJson<String>(json['url']),
      group: serializer.fromJson<String>(json['group']),
      bytes: serializer.fromJson<Uint8List>(json['bytes']),
      filename: serializer.fromJson<String?>(json['filename']),
      updated: serializer.fromJson<DateTime>(json['updated']),
      expiresAt: serializer.fromJson<DateTime?>(json['expiresAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'url': serializer.toJson<String>(url),
      'group': serializer.toJson<String>(group),
      'bytes': serializer.toJson<Uint8List>(bytes),
      'filename': serializer.toJson<String?>(filename),
      'updated': serializer.toJson<DateTime>(updated),
      'expiresAt': serializer.toJson<DateTime?>(expiresAt),
    };
  }

  Cache copyWith({
    String? url,
    String? group,
    Uint8List? bytes,
    Value<String?> filename = const Value.absent(),
    DateTime? updated,
    Value<DateTime?> expiresAt = const Value.absent(),
  }) => Cache(
    url: url ?? this.url,
    group: group ?? this.group,
    bytes: bytes ?? this.bytes,
    filename: filename.present ? filename.value : this.filename,
    updated: updated ?? this.updated,
    expiresAt: expiresAt.present ? expiresAt.value : this.expiresAt,
  );
  Cache copyWithCompanion(CachesCompanion data) {
    return Cache(
      url: data.url.present ? data.url.value : this.url,
      group: data.group.present ? data.group.value : this.group,
      bytes: data.bytes.present ? data.bytes.value : this.bytes,
      filename: data.filename.present ? data.filename.value : this.filename,
      updated: data.updated.present ? data.updated.value : this.updated,
      expiresAt: data.expiresAt.present ? data.expiresAt.value : this.expiresAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('Cache(')
          ..write('url: $url, ')
          ..write('group: $group, ')
          ..write('bytes: $bytes, ')
          ..write('filename: $filename, ')
          ..write('updated: $updated, ')
          ..write('expiresAt: $expiresAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    url,
    group,
    $driftBlobEquality.hash(bytes),
    filename,
    updated,
    expiresAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is Cache &&
          other.url == this.url &&
          other.group == this.group &&
          $driftBlobEquality.equals(other.bytes, this.bytes) &&
          other.filename == this.filename &&
          other.updated == this.updated &&
          other.expiresAt == this.expiresAt);
}

class CachesCompanion extends UpdateCompanion<Cache> {
  final Value<String> url;
  final Value<String> group;
  final Value<Uint8List> bytes;
  final Value<String?> filename;
  final Value<DateTime> updated;
  final Value<DateTime?> expiresAt;
  final Value<int> rowid;
  const CachesCompanion({
    this.url = const Value.absent(),
    this.group = const Value.absent(),
    this.bytes = const Value.absent(),
    this.filename = const Value.absent(),
    this.updated = const Value.absent(),
    this.expiresAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  CachesCompanion.insert({
    required String url,
    required String group,
    required Uint8List bytes,
    this.filename = const Value.absent(),
    required DateTime updated,
    this.expiresAt = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : url = Value(url),
       group = Value(group),
       bytes = Value(bytes),
       updated = Value(updated);
  static Insertable<Cache> custom({
    Expression<String>? url,
    Expression<String>? group,
    Expression<Uint8List>? bytes,
    Expression<String>? filename,
    Expression<DateTime>? updated,
    Expression<DateTime>? expiresAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (url != null) 'url': url,
      if (group != null) 'group': group,
      if (bytes != null) 'bytes': bytes,
      if (filename != null) 'filename': filename,
      if (updated != null) 'updated': updated,
      if (expiresAt != null) 'expires_at': expiresAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  CachesCompanion copyWith({
    Value<String>? url,
    Value<String>? group,
    Value<Uint8List>? bytes,
    Value<String?>? filename,
    Value<DateTime>? updated,
    Value<DateTime?>? expiresAt,
    Value<int>? rowid,
  }) {
    return CachesCompanion(
      url: url ?? this.url,
      group: group ?? this.group,
      bytes: bytes ?? this.bytes,
      filename: filename ?? this.filename,
      updated: updated ?? this.updated,
      expiresAt: expiresAt ?? this.expiresAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (url.present) {
      map['url'] = Variable<String>(url.value);
    }
    if (group.present) {
      map['group'] = Variable<String>(group.value);
    }
    if (bytes.present) {
      map['bytes'] = Variable<Uint8List>(bytes.value);
    }
    if (filename.present) {
      map['filename'] = Variable<String>(filename.value);
    }
    if (updated.present) {
      map['updated'] = Variable<DateTime>(updated.value);
    }
    if (expiresAt.present) {
      map['expires_at'] = Variable<DateTime>(expiresAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('CachesCompanion(')
          ..write('url: $url, ')
          ..write('group: $group, ')
          ..write('bytes: $bytes, ')
          ..write('filename: $filename, ')
          ..write('updated: $updated, ')
          ..write('expiresAt: $expiresAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

abstract class _$Database extends GeneratedDatabase {
  _$Database(QueryExecutor e) : super(e);
  $DatabaseManager get managers => $DatabaseManager(this);
  late final $CachesTable caches = $CachesTable(this);
  @override
  Iterable<TableInfo<Table, Object?>> get allTables =>
      allSchemaEntities.whereType<TableInfo<Table, Object?>>();
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => [caches];
}

typedef $$CachesTableCreateCompanionBuilder = CachesCompanion Function({
  required String url,
  required String group,
  required Uint8List bytes,
  Value<String?> filename,
  required DateTime updated,
  Value<DateTime?> expiresAt,
  Value<int> rowid,
});
typedef $$CachesTableUpdateCompanionBuilder = CachesCompanion Function({
  Value<String> url,
  Value<String> group,
  Value<Uint8List> bytes,
  Value<String?> filename,
  Value<DateTime> updated,
  Value<DateTime?> expiresAt,
  Value<int> rowid,
});

class $$CachesTableFilterComposer extends Composer<_$Database, $CachesTable> {
  $$CachesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get url => $composableBuilder(
    column: $table.url,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get group => $composableBuilder(
    column: $table.group,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<Uint8List> get bytes => $composableBuilder(
    column: $table.bytes,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get filename => $composableBuilder(
    column: $table.filename,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get updated => $composableBuilder(
    column: $table.updated,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get expiresAt => $composableBuilder(
    column: $table.expiresAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$CachesTableOrderingComposer extends Composer<_$Database, $CachesTable> {
  $$CachesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get url => $composableBuilder(
    column: $table.url,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get group => $composableBuilder(
    column: $table.group,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<Uint8List> get bytes => $composableBuilder(
    column: $table.bytes,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get filename => $composableBuilder(
    column: $table.filename,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get updated => $composableBuilder(
    column: $table.updated,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get expiresAt => $composableBuilder(
    column: $table.expiresAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$CachesTableAnnotationComposer
    extends Composer<_$Database, $CachesTable> {
  $$CachesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get url =>
      $composableBuilder(column: $table.url, builder: (column) => column);

  GeneratedColumn<String> get group =>
      $composableBuilder(column: $table.group, builder: (column) => column);

  GeneratedColumn<Uint8List> get bytes =>
      $composableBuilder(column: $table.bytes, builder: (column) => column);

  GeneratedColumn<String> get filename =>
      $composableBuilder(column: $table.filename, builder: (column) => column);

  GeneratedColumn<DateTime> get updated =>
      $composableBuilder(column: $table.updated, builder: (column) => column);

  GeneratedColumn<DateTime> get expiresAt =>
      $composableBuilder(column: $table.expiresAt, builder: (column) => column);
}

class $$CachesTableTableManager
    extends
        RootTableManager<
          _$Database,
          $CachesTable,
          Cache,
          $$CachesTableFilterComposer,
          $$CachesTableOrderingComposer,
          $$CachesTableAnnotationComposer,
          $$CachesTableCreateCompanionBuilder,
          $$CachesTableUpdateCompanionBuilder,
          (Cache, BaseReferences<_$Database, $CachesTable, Cache>),
          Cache,
          PrefetchHooks Function()
        > {
  $$CachesTableTableManager(_$Database db, $CachesTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$CachesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$CachesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$CachesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> url = const Value.absent(),
                Value<String> group = const Value.absent(),
                Value<Uint8List> bytes = const Value.absent(),
                Value<String?> filename = const Value.absent(),
                Value<DateTime> updated = const Value.absent(),
                Value<DateTime?> expiresAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => CachesCompanion(
                url: url,
                group: group,
                bytes: bytes,
                filename: filename,
                updated: updated,
                expiresAt: expiresAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String url,
                required String group,
                required Uint8List bytes,
                Value<String?> filename = const Value.absent(),
                required DateTime updated,
                Value<DateTime?> expiresAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => CachesCompanion.insert(
                url: url,
                group: group,
                bytes: bytes,
                filename: filename,
                updated: updated,
                expiresAt: expiresAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$CachesTable, Cache>(table),
                  BaseReferences<_$Database, $CachesTable, Cache>(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$CachesTableProcessedTableManager =
    ProcessedTableManager<
      _$Database,
      $CachesTable,
      Cache,
      $$CachesTableFilterComposer,
      $$CachesTableOrderingComposer,
      $$CachesTableAnnotationComposer,
      $$CachesTableCreateCompanionBuilder,
      $$CachesTableUpdateCompanionBuilder,
      (Cache, BaseReferences<_$Database, $CachesTable, Cache>),
      Cache,
      PrefetchHooks Function()
    >;

class $DatabaseManager {
  final _$Database _db;
  $DatabaseManager(this._db);
  $$CachesTableTableManager get caches =>
      $$CachesTableTableManager(_db, _db.caches);
}
