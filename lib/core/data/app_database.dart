import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

part 'app_database.g.dart';

/// 数据库文件名（与旧 isar 库 quick_write_db.isar 同目录并存）。
const String appDatabaseFileName = 'quick_write_db.sqlite';

// ================= 表结构 =================
//
// 本文件用 drift（SQLite）重建原先 isar 的 9 个集合。字段顺序、字段名与
// lib/core/models 下的 Isar 模型保持一致，便于迁移代码逐字段搬运。
//
// 约定：所有时间列统一存「毫秒时间戳」（integer），与 isar 内部 DateTime
// 的精度一致，迁移时无需换算；排序、比较都按整数处理。

/// 书籍表，对应原 Isar 的 BookModel
@DataClassName('BookEntity')
@TableIndex(name: 'books_group_id', columns: {#groupId})
class Books extends Table {
  @override
  String get tableName => 'books';

  IntColumn get id => integer().autoIncrement()();

  /// 书籍唯一 ID（跨设备同步、重装恢复都用它，不依赖自增主键）
  TextColumn get uuid => text()();

  /// 书名
  TextColumn get title => text().withDefault(const Constant(''))();

  /// 封面文件名，空表示无封面
  TextColumn get coverFileName => text().withDefault(const Constant(''))();

  /// 简介/大纲
  TextColumn get synopsis => text().withDefault(const Constant(''))();

  /// 总字数
  IntColumn get wordCount => integer().withDefault(const Constant(0))();

  /// 最新章节名
  TextColumn get latestChapter =>
      text().withDefault(const Constant('暂无章节'))();

  /// 上次编辑时间（毫秒）
  IntColumn get updatedAt => integer()();

  /// 创建时间（毫秒）
  IntColumn get createdAt => integer()();

  /// 排序索引
  IntColumn get orderIndex => integer().withDefault(const Constant(0))();

  /// 上次调整排序的时间（毫秒），可为空
  IntColumn get orderUpdatedAt => integer().nullable()();

  /// 所属分组 UUID，空表示未分组
  TextColumn get groupId => text().withDefault(const Constant(''))();

  @override
  List<Set<Column>> get uniqueKeys => [
        {uuid},
      ];
}

/// 章节表，对应原 Isar 的 ChapterModel
@DataClassName('ChapterEntity')
@TableIndex(name: 'chapters_book_uuid', columns: {#bookUuid})
@TableIndex(name: 'chapters_volume_uuid', columns: {#volumeUuid})
class Chapters extends Table {
  @override
  String get tableName => 'chapters';

  IntColumn get id => integer().autoIncrement()();

  /// 章节唯一 ID
  TextColumn get uuid => text()();

  /// 所属书籍 UUID
  TextColumn get bookUuid => text()();

  /// 章节标题
  TextColumn get title => text().withDefault(const Constant(''))();

  /// 所属分卷 UUID，空表示未分卷
  TextColumn get volumeUuid => text().withDefault(const Constant(''))();

  /// 在全书中的排序
  IntColumn get orderIndex => integer().withDefault(const Constant(0))();

  /// 在所属分卷内的排序
  IntColumn get volumeOrderIndex => integer().withDefault(const Constant(0))();

  /// 字数
  IntColumn get wordCount => integer().withDefault(const Constant(0))();

  /// 正文文件路径（相对作品根目录）
  TextColumn get filePath => text().withDefault(const Constant(''))();

  IntColumn get createdAt => integer()();

  IntColumn get updatedAt => integer()();

  @override
  List<Set<Column>> get uniqueKeys => [
        {uuid},
      ];
}

/// 书籍分组表，对应原 Isar 的 GroupModel
@DataClassName('GroupEntity')
class Groups extends Table {
  @override
  String get tableName => 'groups';

  IntColumn get id => integer().autoIncrement()();

  TextColumn get name => text().withDefault(const Constant(''))();

  /// 分组唯一 ID
  TextColumn get uuid => text()();

  IntColumn get orderIndex => integer().withDefault(const Constant(0))();

  IntColumn get createdAt => integer()();

  IntColumn get updatedAt => integer()();

  @override
  List<Set<Column>> get uniqueKeys => [
        {uuid},
      ];
}

/// 分卷表，对应原 Isar 的 VolumeModel
@DataClassName('VolumeEntity')
@TableIndex(name: 'volumes_book_uuid', columns: {#bookUuid})
class Volumes extends Table {
  @override
  String get tableName => 'volumes';

  IntColumn get id => integer().autoIncrement()();

  /// 分卷唯一 ID
  TextColumn get uuid => text()();

  /// 所属书籍 UUID
  TextColumn get bookUuid => text()();

  TextColumn get name => text().withDefault(const Constant(''))();

  IntColumn get orderIndex => integer().withDefault(const Constant(0))();

  /// 分卷在目录中是否展开
  BoolColumn get isExpanded => boolean().withDefault(const Constant(true))();

  IntColumn get createdAt => integer()();

  IntColumn get updatedAt => integer()();

  @override
  List<Set<Column>> get uniqueKeys => [
        {uuid},
      ];
}

/// 设定分组表，对应原 Isar 的 SettingGroupModel
@DataClassName('SettingGroupEntity')
@TableIndex(name: 'setting_groups_book_uuid', columns: {#bookUuid})
class SettingGroups extends Table {
  @override
  String get tableName => 'setting_groups';

  IntColumn get id => integer().autoIncrement()();

  /// 分组唯一 ID
  TextColumn get uuid => text()();

  /// 所属书籍 UUID
  TextColumn get bookUuid => text()();

  TextColumn get name => text().withDefault(const Constant(''))();

  IntColumn get orderIndex => integer().withDefault(const Constant(0))();

  BoolColumn get isExpanded => boolean().withDefault(const Constant(true))();

  IntColumn get createdAt => integer()();

  IntColumn get updatedAt => integer()();

  @override
  List<Set<Column>> get uniqueKeys => [
        {uuid},
      ];
}

/// 设定项表，对应原 Isar 的 SettingItemModel
@DataClassName('SettingItemEntity')
@TableIndex(name: 'setting_items_book_uuid', columns: {#bookUuid})
@TableIndex(name: 'setting_items_group_uuid', columns: {#groupUuid})
class SettingItems extends Table {
  @override
  String get tableName => 'setting_items';

  IntColumn get id => integer().autoIncrement()();

  /// 设定项唯一 ID
  TextColumn get uuid => text()();

  /// 所属书籍 UUID
  TextColumn get bookUuid => text()();

  TextColumn get title => text().withDefault(const Constant(''))();

  /// 所属设定分组 UUID
  TextColumn get groupUuid => text().withDefault(const Constant(''))();

  /// 在全书设定中的排序
  IntColumn get orderIndex => integer().withDefault(const Constant(0))();

  /// 在所属分组内的排序
  IntColumn get groupOrderIndex => integer().withDefault(const Constant(0))();

  IntColumn get wordCount => integer().withDefault(const Constant(0))();

  /// 正文文件路径（相对作品根目录）
  TextColumn get filePath => text().withDefault(const Constant(''))();

  IntColumn get createdAt => integer()();

  IntColumn get updatedAt => integer()();

  @override
  List<Set<Column>> get uniqueKeys => [
        {uuid},
      ];
}

/// 回收站记录表，对应原 Isar 的 RecycleBinModel
@DataClassName('RecycleBinEntity')
class RecycleBins extends Table {
  @override
  String get tableName => 'recycle_bins';

  IntColumn get id => integer().autoIncrement()();

  /// 记录唯一 ID
  TextColumn get uuid => text()();

  /// 原书籍 UUID
  TextColumn get bookUuid => text().withDefault(const Constant(''))();

  TextColumn get title => text().withDefault(const Constant(''))();

  TextColumn get coverFileName => text().withDefault(const Constant(''))();

  TextColumn get synopsis => text().withDefault(const Constant(''))();

  IntColumn get wordCount => integer().withDefault(const Constant(0))();

  TextColumn get latestChapter =>
      text().withDefault(const Constant('暂无章节'))();

  IntColumn get updatedAt => integer()();

  IntColumn get createdAt => integer()();

  /// 原排序索引
  IntColumn get orderIndex => integer().withDefault(const Constant(0))();

  /// 原所属分组 UUID
  TextColumn get groupId => text().withDefault(const Constant(''))();

  /// 回收站中的文件夹名（UUID 命名）
  TextColumn get recycleFolderName => text().withDefault(const Constant(''))();

  /// 原书籍文件夹名，恢复时用于检测重名
  TextColumn get originalFolderName =>
      text().withDefault(const Constant(''))();

  /// 删除时间（毫秒）
  IntColumn get deletedAt => integer()();

  @override
  List<Set<Column>> get uniqueKeys => [
        {uuid},
      ];
}

/// 回收项表（被删除的单章/单条设定），对应原 Isar 的 RecycleItemModel
@DataClassName('RecycleItemEntity')
@TableIndex(name: 'recycle_items_book_uuid', columns: {#bookUuid})
class RecycleItems extends Table {
  @override
  String get tableName => 'recycle_items';

  IntColumn get id => integer().autoIncrement()();

  /// 记录唯一 ID
  TextColumn get uuid => text()();

  /// 回收项类型：'chapter' 或 'setting'（与 Isar 端 RecycleItemType.value 一致）
  TextColumn get itemType => text().withDefault(const Constant('chapter'))();

  /// 被删除对象的 UUID
  TextColumn get itemUuid => text().withDefault(const Constant(''))();

  /// 所属书籍 UUID
  TextColumn get bookUuid => text().withDefault(const Constant(''))();

  TextColumn get bookTitle => text().withDefault(const Constant(''))();

  TextColumn get title => text().withDefault(const Constant(''))();

  /// 所属容器（分卷/设定分组）名称
  TextColumn get containerName => text().withDefault(const Constant(''))();

  /// 所属容器 UUID
  TextColumn get containerUuid => text().withDefault(const Constant(''))();

  IntColumn get wordCount => integer().withDefault(const Constant(0))();

  IntColumn get createdAt => integer()();

  IntColumn get updatedAt => integer()();

  /// 回收站中的正文文件路径
  TextColumn get recycleFilePath => text().withDefault(const Constant(''))();

  /// 删除时间（毫秒）
  IntColumn get deletedAt => integer()();

  @override
  List<Set<Column>> get uniqueKeys => [
        {uuid},
      ];
}

/// 写作统计表，对应原 Isar 的 WritingStatModel
@DataClassName('WritingStatEntity')
@TableIndex(name: 'writing_stats_book_uuid', columns: {#bookUuid})
@TableIndex(name: 'writing_stats_date', columns: {#date})
class WritingStats extends Table {
  @override
  String get tableName => 'writing_stats';

  IntColumn get id => integer().autoIncrement()();

  /// 所属书籍 UUID
  TextColumn get bookUuid => text()();

  /// 统计日期（当天 0 点的毫秒时间戳）
  IntColumn get date => integer()();

  /// 新增字数
  IntColumn get wordsAdded => integer().withDefault(const Constant(0))();

  /// 键（击）入字数
  IntColumn get typedWords => integer().withDefault(const Constant(0))();

  /// 写作时长（秒）
  IntColumn get durationSeconds => integer().withDefault(const Constant(0))();

  IntColumn get updatedAt => integer()();

  /// 同一本书同一天只应有一条统计记录
  @override
  List<Set<Column>> get uniqueKeys => [
        {bookUuid, date},
      ];
}

// ================= 数据库 =================

@DriftDatabase(tables: [
  Books,
  Chapters,
  Groups,
  Volumes,
  SettingGroups,
  SettingItems,
  RecycleBins,
  RecycleItems,
  WritingStats,
])
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.e);

  /// 单元测试用内存库。
  AppDatabase.memory() : super(NativeDatabase.memory());

  /// 迁移期新库只承载搬运数据，表结构变化直接重建，不做逐版本迁移
  @override
  int get schemaVersion => 2;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) async => m.createAll(),
        onUpgrade: (m, from, to) async {
          // 表结构与 isar 对齐，版本升级时整库重建：
          // 新库数据全部来自 isar 搬运，重建后下次启动会自动重新搬运，不会丢数据
          for (final table in allTables) {
            await m.deleteTable(table.actualTableName);
          }
          await m.createAll();
        },
        beforeOpen: (details) async {
          await customStatement('PRAGMA foreign_keys = OFF');
          await customStatement('PRAGMA journal_mode = WAL');
        },
      );
}

/// 打开（或创建）本地 SQLite 数据库。
/// isar 仍在服役期间两套库并存，互不干扰。
LazyDatabase openAppDatabaseConnection({String? filePath}) {
  return LazyDatabase(() async {
    try {
      sqlite3.tempDirectory = (await getTemporaryDirectory()).path;
    } catch (_) {
      // 临时目录不可用时交给 sqlite3 默认值
    }
    final String target;
    if (filePath != null) {
      target = filePath;
    } else {
      final dir = await getApplicationDocumentsDirectory();
      target = p.join(dir.path, appDatabaseFileName);
    }
    return NativeDatabase.createInBackground(File(target));
  });
}
