import 'package:drift/drift.dart' show Table, TableInfo;
import 'package:flutter/foundation.dart';
import 'package:isar/isar.dart';
import 'package:quick_write/core/data/app_database.dart';
import 'package:quick_write/core/models/book.dart';
import 'package:quick_write/core/models/chapter.dart';
import 'package:quick_write/core/models/group.dart';
import 'package:quick_write/core/models/recycle_bin.dart';
import 'package:quick_write/core/models/recycle_item.dart';
import 'package:quick_write/core/models/setting_group.dart';
import 'package:quick_write/core/models/setting_item.dart';
import 'package:quick_write/core/models/volume.dart';
import 'package:quick_write/core/models/writing_stat.dart';

/// isar → drift 数据搬运报告
class IsarToDriftMigrationReport {
  const IsarToDriftMigrationReport({
    required this.tableRows,
    required this.skippedTables,
    required this.elapsed,
  });

  /// 本次实际搬运的表与行数
  final Map<String, int> tableRows;

  /// 因目标表已有数据而整表跳过的表名
  final List<String> skippedTables;

  /// 总耗时
  final Duration elapsed;

  bool get isEmpty => tableRows.isEmpty;

  String describe() {
    final moved = tableRows.isEmpty
        ? '无新数据'
        : tableRows.entries.map((e) => '${e.key}=${e.value}').join(', ');
    final skip = skippedTables.isEmpty ? '无' : skippedTables.join(', ');
    return 'isar→drift 搬运: $moved；跳过(已有数据): $skip；耗时 ${elapsed.inMilliseconds}ms';
  }

  @override
  String toString() => describe();
}

/// 把 isar 旧库的数据一次性搬到 drift 新库
///
/// 约定：
/// - 只读 isar，绝不改动旧库，可反复执行
/// - 目标表已有数据时整表跳过，避免覆盖切换后的新数据
/// - 单表在一个事务内写入，中途失败整表回滚，不留半截数据
/// - 时间列统一写毫秒时间戳，与 isar 存储精度一致
/// - 表名与列名全部取自 drift 生成的 TableInfo，不依赖手写字符串
class IsarToDriftMigrator {
  IsarToDriftMigrator._();

  /// 执行搬运；异常向上抛出，由调用方决定是否吞掉
  static Future<IsarToDriftMigrationReport> run({
    required Isar isar,
    required AppDatabase db,
  }) async {
    final sw = Stopwatch()..start();
    final rows = <String, int>{};
    final skipped = <String>[];
    await _migrateTable(
      db: db,
      table: db.books,
      skipped: skipped,
      rows: rows,
      fetch: () => isar.bookModels.where().findAll(),
      valuesOf: (BookModel m) => <Object?>[m.id, m.uuid, m.title, m.coverFileName, m.synopsis, m.wordCount, m.latestChapter, m.updatedAt.millisecondsSinceEpoch, m.createdAt.millisecondsSinceEpoch, m.orderIndex, m.orderUpdatedAt?.millisecondsSinceEpoch, m.groupId],
    );
    await _migrateTable(
      db: db,
      table: db.chapters,
      skipped: skipped,
      rows: rows,
      fetch: () => isar.chapterModels.where().findAll(),
      valuesOf: (ChapterModel m) => <Object?>[m.id, m.uuid, m.bookUuid, m.title, m.volumeUuid, m.orderIndex, m.volumeOrderIndex, m.wordCount, m.filePath, m.createdAt.millisecondsSinceEpoch, m.updatedAt.millisecondsSinceEpoch],
    );
    await _migrateTable(
      db: db,
      table: db.groups,
      skipped: skipped,
      rows: rows,
      fetch: () => isar.groupModels.where().findAll(),
      valuesOf: (GroupModel m) => <Object?>[m.id, m.name, m.uuid, m.orderIndex, m.createdAt.millisecondsSinceEpoch, m.updatedAt.millisecondsSinceEpoch],
    );
    await _migrateTable(
      db: db,
      table: db.volumes,
      skipped: skipped,
      rows: rows,
      fetch: () => isar.volumeModels.where().findAll(),
      valuesOf: (VolumeModel m) => <Object?>[m.id, m.uuid, m.bookUuid, m.name, m.orderIndex, (m.isExpanded ? 1 : 0), m.createdAt.millisecondsSinceEpoch, m.updatedAt.millisecondsSinceEpoch],
    );
    await _migrateTable(
      db: db,
      table: db.settingGroups,
      skipped: skipped,
      rows: rows,
      fetch: () => isar.settingGroupModels.where().findAll(),
      valuesOf: (SettingGroupModel m) => <Object?>[m.id, m.uuid, m.bookUuid, m.name, m.orderIndex, (m.isExpanded ? 1 : 0), m.createdAt.millisecondsSinceEpoch, m.updatedAt.millisecondsSinceEpoch],
    );
    await _migrateTable(
      db: db,
      table: db.settingItems,
      skipped: skipped,
      rows: rows,
      fetch: () => isar.settingItemModels.where().findAll(),
      valuesOf: (SettingItemModel m) => <Object?>[m.id, m.uuid, m.bookUuid, m.title, m.groupUuid, m.orderIndex, m.groupOrderIndex, m.wordCount, m.filePath, m.createdAt.millisecondsSinceEpoch, m.updatedAt.millisecondsSinceEpoch],
    );
    await _migrateTable(
      db: db,
      table: db.recycleBins,
      skipped: skipped,
      rows: rows,
      fetch: () => isar.recycleBinModels.where().findAll(),
      valuesOf: (RecycleBinModel m) => <Object?>[m.id, m.uuid, m.bookUuid, m.title, m.coverFileName, m.synopsis, m.wordCount, m.latestChapter, m.updatedAt.millisecondsSinceEpoch, m.createdAt.millisecondsSinceEpoch, m.orderIndex, m.groupId, m.recycleFolderName, m.originalFolderName, m.deletedAt.millisecondsSinceEpoch],
    );
    await _migrateTable(
      db: db,
      table: db.recycleItems,
      skipped: skipped,
      rows: rows,
      fetch: () => isar.recycleItemModels.where().findAll(),
      valuesOf: (RecycleItemModel m) => <Object?>[m.id, m.uuid, m.itemType, m.itemUuid, m.bookUuid, m.bookTitle, m.title, m.containerName, m.containerUuid, m.wordCount, m.createdAt.millisecondsSinceEpoch, m.updatedAt.millisecondsSinceEpoch, m.recycleFilePath, m.deletedAt.millisecondsSinceEpoch],
    );
    await _migrateTable(
      db: db,
      table: db.writingStats,
      skipped: skipped,
      rows: rows,
      fetch: () => isar.writingStatModels.where().findAll(),
      valuesOf: (WritingStatModel m) => <Object?>[m.id, m.bookUuid, m.date.millisecondsSinceEpoch, m.wordsAdded, m.typedWords, m.durationSeconds, m.updatedAt.millisecondsSinceEpoch],
    );

    sw.stop();
    return IsarToDriftMigrationReport(
      tableRows: rows,
      skippedTables: skipped,
      elapsed: sw.elapsed,
    );
  }

  /// 通用单表搬运
  ///
  /// [table] 由 drift 生成，列名与真实表名从它读取，顺序与 isar 模型字段顺序一致；
  /// [valuesOf] 把一条 isar 记录按同样顺序展开成值列表。
  static Future<void> _migrateTable<T>({
    required AppDatabase db,
    required TableInfo<Table, dynamic> table,
    required List<String> skipped,
    required Map<String, int> rows,
    required Future<List<T>> Function() fetch,
    required List<Object?> Function(T) valuesOf,
  }) async {
    final name = table.actualTableName;
    if (await _hasRows(db, name)) {
      skipped.add(name);
      return;
    }

    final items = await fetch();
    if (items.isEmpty) return;

    final columns = table.$columns.map((c) => c.name).toList();
    final placeholders = List.filled(columns.length, '?').join(', ');
    final sql = 'INSERT OR REPLACE INTO $name (${columns.join(', ')}) '
        'VALUES ($placeholders)';

    await db.transaction(() async {
      for (final item in items) {
        final values = valuesOf(item);
        if (values.length != columns.length) {
          throw StateError(
            '$name 列数 ${columns.length} 与值数 ${values.length} 不一致',
          );
        }
        await db.customStatement(sql, values);
      }
    });

    rows[name] = items.length;
    debugPrint('isar→drift: $name 搬运 ${items.length} 行');
  }

  /// 目标表是否已有数据
  static Future<bool> _hasRows(AppDatabase db, String table) async {
    final row =
        await db.customSelect('SELECT COUNT(*) AS c FROM $table').getSingle();
    return row.read<int>('c') > 0;
  }
}
