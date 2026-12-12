import 'package:quick_write/core/data/app_database.dart';
import 'package:quick_write/core/models/book.dart';
import 'package:quick_write/core/models/group.dart';

// isar 业务模型 ↔ drift 数据行的字段映射。
//
// app_database.dart 里的表列顺序与 lib/core/models 下的 isar 模型字段顺序
// 完全一致，因此写入时按顺序展开成值列表、读取时逐字段回填即可；
// 时间字段在库里存毫秒时间戳，这里负责与 DateTime 互相转换。

/// BookModel → books 表一行（列顺序：id, uuid, title, coverFileName,
/// synopsis, wordCount, latestChapter, updatedAt, createdAt, orderIndex,
/// orderUpdatedAt, groupId）
List<Object?> bookDriftValues(BookModel book) => <Object?>[
      book.id,
      book.uuid,
      book.title,
      book.coverFileName,
      book.synopsis,
      book.wordCount,
      book.latestChapter,
      book.updatedAt.millisecondsSinceEpoch,
      book.createdAt.millisecondsSinceEpoch,
      book.orderIndex,
      book.orderUpdatedAt?.millisecondsSinceEpoch,
      book.groupId,
    ];

/// books 表一行 → BookModel
BookModel bookFromDrift(BookEntity row) => BookModel()
  ..id = row.id
  ..uuid = row.uuid
  ..title = row.title
  ..coverFileName = row.coverFileName
  ..synopsis = row.synopsis
  ..wordCount = row.wordCount
  ..latestChapter = row.latestChapter
  ..updatedAt = DateTime.fromMillisecondsSinceEpoch(row.updatedAt)
  ..createdAt = DateTime.fromMillisecondsSinceEpoch(row.createdAt)
  ..orderIndex = row.orderIndex
  ..orderUpdatedAt = row.orderUpdatedAt == null
      ? null
      : DateTime.fromMillisecondsSinceEpoch(row.orderUpdatedAt!)
  ..groupId = row.groupId;

/// GroupModel → groups 表一行（列顺序：id, name, uuid, orderIndex,
/// createdAt, updatedAt）
List<Object?> groupDriftValues(GroupModel group) => <Object?>[
      group.id,
      group.name,
      group.uuid,
      group.orderIndex,
      group.createdAt.millisecondsSinceEpoch,
      group.updatedAt.millisecondsSinceEpoch,
    ];

/// groups 表一行 → GroupModel
GroupModel groupFromDrift(GroupEntity row) => GroupModel()
  ..id = row.id
  ..name = row.name
  ..uuid = row.uuid
  ..orderIndex = row.orderIndex
  ..createdAt = DateTime.fromMillisecondsSinceEpoch(row.createdAt)
  ..updatedAt = DateTime.fromMillisecondsSinceEpoch(row.updatedAt);