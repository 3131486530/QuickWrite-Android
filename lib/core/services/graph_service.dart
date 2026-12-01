import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:quick_write/core/models/graph/graph_document.dart';
import 'package:quick_write/core/services/app_paths.dart';
import 'package:uuid/uuid.dart';

/// 关系图存储服务
///
/// 一份图谱一个文件，按书籍存放在 `works/<书名>/graphs/` 下，
/// 与章节、设定并列，随书籍目录一起参与云同步与回收站迁移。
/// 文件后缀为 `.qwgraph`，内容是本项目的图谱 JSON。
class GraphService {
  GraphService._();

  /// 全局单例
  static final GraphService instance = GraphService._();

  /// 图谱子目录名
  static const String dirName = 'graphs';

  /// 图谱文件后缀
  static const String fileSuffix = '.qwgraph';

  /// 底图文件后缀
  ///
  /// 底图单独存为一个文件，键固定为图谱标识，扩展名统一（不改用原图扩展名），
  /// 这样换图时始终覆盖同一个键，远端不会留下无人清理的旧键。
  static const String backgroundSuffix = '.qwbg';

  /// 单份图谱建议的节点数量上限
  ///
  /// 超过该数量时界面会提示性能风险，但不阻止继续编辑
  static const int softNodeLimit = 500;

  final Uuid _uuid = const Uuid();

  /// 取得指定书籍的图谱目录，不存在时自动创建
  Future<String> graphDirOf(String bookTitle) async {
    final booksPath = await AppPaths.instance.getBooksPath();
    final dir = Directory(
      '$booksPath${Platform.pathSeparator}$bookTitle'
      '${Platform.pathSeparator}$dirName',
    );
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir.path;
  }

  /// 列出指定书籍的全部图谱，按最近修改时间倒序
  ///
  /// 单个文件损坏时跳过该文件，不影响其余图谱的展示
  Future<List<GraphDocument>> list(String bookTitle) async {
    final result = <GraphDocument>[];
    try {
      final dirPath = await graphDirOf(bookTitle);
      final dir = Directory(dirPath);
      await for (final entity in dir.list()) {
        if (entity is! File || !entity.path.endsWith(fileSuffix)) continue;
        try {
          final content = await entity.readAsString();
          final doc = GraphDocument.decode(content);
          if (doc.id.isEmpty) continue;
          result.add(doc);
        } catch (e) {
          debugPrint('关系图文件解析失败: ${entity.path} -> $e');
        }
      }
    } catch (e) {
      debugPrint('读取关系图列表失败: $e');
    }
    result.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return result;
  }

  /// 读取单份图谱，文件不存在或损坏时返回 null
  Future<GraphDocument?> load(String bookTitle, String id) async {
    try {
      final file = File(await _filePathOf(bookTitle, id));
      if (!await file.exists()) return null;
      return GraphDocument.decode(await file.readAsString());
    } catch (e) {
      debugPrint('读取关系图失败: $e');
      return null;
    }
  }

  /// 保存单份图谱
  ///
  /// 先写入临时文件再重命名，避免写入中断产生半截文件
  Future<bool> save(String bookTitle, GraphDocument doc) async {
    try {
      doc.updatedAt = DateTime.now();
      final path = await _filePathOf(bookTitle, doc.id);
      final temp = File('$path.tmp');
      await temp.writeAsString(doc.encode(), flush: true);
      await temp.rename(path);
      return true;
    } catch (e) {
      debugPrint('保存关系图失败: $e');
      return false;
    }
  }

  /// 删除单份图谱（含残留的临时文件）
  Future<bool> delete(String bookTitle, String id) async {
    try {
      final path = await _filePathOf(bookTitle, id);
      final file = File(path);
      if (await file.exists()) await file.delete();
      final temp = File('$path.tmp');
      if (await temp.exists()) await temp.delete();
      // 底图是独立文件，删图谱时一并清掉，避免残留占空间
      await deleteBackground(bookTitle, id);
      return true;
    } catch (e) {
      debugPrint('删除关系图失败: $e');
      return false;
    }
  }

  // ===================== 底图（独立键存储）=====================

  /// 底图文件的完整路径，键为空时返回 null
  Future<String?> backgroundPathOf(String bookTitle, String key) async {
    if (key.isEmpty) return null;
    final dirPath = await graphDirOf(bookTitle);
    return '$dirPath${Platform.pathSeparator}$key$backgroundSuffix';
  }

  /// 读取底图字节，文件不存在或读取失败返回 null
  Future<Uint8List?> loadBackground(String bookTitle, String key) async {
    if (key.isEmpty) return null;
    try {
      final path = await backgroundPathOf(bookTitle, key);
      if (path == null) return null;
      final file = File(path);
      if (!await file.exists()) return null;
      return await file.readAsBytes();
    } catch (e) {
      debugPrint('读取底图失败: $e');
      return null;
    }
  }

  /// 写入底图字节（先写临时文件再重命名，避免半截图片）
  Future<bool> saveBackground(
    String bookTitle,
    String key,
    Uint8List bytes,
  ) async {
    if (key.isEmpty) return false;
    try {
      final path = await backgroundPathOf(bookTitle, key);
      if (path == null) return false;
      final temp = File('$path.tmp');
      await temp.writeAsBytes(bytes, flush: true);
      final target = File(path);
      if (await target.exists()) await target.delete();
      await temp.rename(path);
      return true;
    } catch (e) {
      debugPrint('保存底图失败: $e');
      return false;
    }
  }

  /// 删除底图（键为空视为无需删除）
  Future<bool> deleteBackground(String bookTitle, String key) async {
    if (key.isEmpty) return true;
    try {
      final path = await backgroundPathOf(bookTitle, key);
      if (path == null) return true;
      final file = File(path);
      if (await file.exists()) await file.delete();
      final temp = File('$path.tmp');
      if (await temp.exists()) await temp.delete();
      return true;
    } catch (e) {
      debugPrint('删除底图失败: $e');
      return false;
    }
  }

  /// 新建一份空白图谱（按类型放入少量引导节点）
  GraphDocument create({required GraphKind kind, String title = ''}) {
    final now = DateTime.now();
    final doc = GraphDocument(
      id: _uuid.v4(),
      title: title.isEmpty ? '${kind.label} ${_shortStamp(now)}' : title,
      kind: kind,
      createdAt: now,
      updatedAt: now,
    );
    switch (kind) {
      case GraphKind.whiteboard:
        break;
      case GraphKind.mindMap:
        final String rootId = _uuid.v4();
        doc.nodes.add(
          GraphNode(id: rootId, text: '中心主题', x: 520, y: 620, width: 180),
        );
        for (int i = 1; i <= 3; i++) {
          doc.nodes.add(
            GraphNode(
              id: _uuid.v4(),
              text: '分支 $i',
              x: 900,
              y: 560 + (i - 1) * 80,
              parentId: rootId,
            ),
          );
        }
        break;
      case GraphKind.relation:
        doc.nodes
          ..add(GraphNode(id: _uuid.v4(), text: '角色 A', x: 380, y: 560))
          ..add(GraphNode(id: _uuid.v4(), text: '角色 B', x: 760, y: 560));
        doc.edges.add(
          GraphEdge(
            id: _uuid.v4(),
            fromId: doc.nodes[0].id,
            toId: doc.nodes[1].id,
            label: '关系',
          ),
        );
        break;
      case GraphKind.map:
        doc.nodes
          ..add(
            GraphNode(
              id: _uuid.v4(),
              text: '区域',
              x: 300,
              y: 300,
              width: 420,
              height: 300,
              colorHex: '#BBDEFB',
              shape: GraphNode.shapeArea,
            ),
          )
          ..add(
            GraphNode(
              id: _uuid.v4(),
              text: '据点',
              x: 420,
              y: 420,
              detail: '在此填写据点的守军、特产或剧情线索',
            ),
          );
        break;
    }
    return doc;
  }

  /// 生成一份新的节点标识
  String newNodeId() => _uuid.v4();

  /// 生成一份新的连线标识
  String newEdgeId() => _uuid.v4();

  Future<String> _filePathOf(String bookTitle, String id) async {
    final dirPath = await graphDirOf(bookTitle);
    return '$dirPath${Platform.pathSeparator}$id$fileSuffix';
  }

  /// 生成形如 20261201-0930 的短时间戳，用于默认标题
  String _shortStamp(DateTime time) {
    String two(int value) => value.toString().padLeft(2, '0');
    return '${time.year}${two(time.month)}${two(time.day)}'
        '-${two(time.hour)}${two(time.minute)}';
  }
}
