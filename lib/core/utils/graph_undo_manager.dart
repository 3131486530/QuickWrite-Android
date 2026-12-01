import 'package:quick_write/core/models/graph/graph_document.dart';

/// 关系图可撤销操作
///
/// 图形操作一律以「命令」记录，撤销与重做成对实现，直接操作文档对象，
/// 不做整份文档快照：一次拖拽只记录受影响的节点位移，避免深拷贝与还原落点错乱。
abstract class GraphCommand {
  /// 命令说明，用于撤销提示
  String get description;

  /// 撤销：把文档恢复到命令执行前的状态
  void undo(GraphDocument doc);

  /// 重做：重新应用命令
  void redo(GraphDocument doc);
}

/// 新增节点
class GraphAddNodeCommand extends GraphCommand {
  GraphAddNodeCommand(this.node);

  /// 被新增的节点（命令持有同一实例）
  final GraphNode node;

  @override
  String get description => '添加节点';

  @override
  void undo(GraphDocument doc) {
    doc.nodes.removeWhere((n) => n.id == node.id);
  }

  @override
  void redo(GraphDocument doc) {
    if (doc.findNode(node.id) == null) doc.nodes.add(node);
  }
}

/// 删除节点及其关联连线
class GraphDeleteNodesCommand extends GraphCommand {
  GraphDeleteNodesCommand(this.nodes, this.edges);

  /// 被删除的节点
  final List<GraphNode> nodes;

  /// 随节点一起被删除的连线
  final List<GraphEdge> edges;

  @override
  String get description => '删除节点';

  @override
  void undo(GraphDocument doc) {
    for (final node in nodes) {
      if (doc.findNode(node.id) == null) doc.nodes.add(node);
    }
    for (final edge in edges) {
      if (!doc.edges.any((e) => e.id == edge.id)) doc.edges.add(edge);
    }
  }

  @override
  void redo(GraphDocument doc) {
    doc.nodes.removeWhere((n) => nodes.any((d) => d.id == n.id));
    doc.edges.removeWhere((e) => edges.any((d) => d.id == e.id));
  }
}

/// 批量移动节点
class GraphMoveNodesCommand extends GraphCommand {
  GraphMoveNodesCommand(this.before, this.after, {this.label = '移动节点'});

  /// 移动前的坐标：节点标识 -> [x, y]
  final Map<String, List<double>> before;

  /// 移动后的坐标：节点标识 -> [x, y]
  final Map<String, List<double>> after;

  /// 命令说明（自动布局与拖拽共用同一份位移还原逻辑）
  final String label;

  @override
  String get description => label;

  @override
  void undo(GraphDocument doc) => _applyTo(doc, before);

  @override
  void redo(GraphDocument doc) => _applyTo(doc, after);

  void _applyTo(GraphDocument doc, Map<String, List<double>> positions) {
    positions.forEach((id, xy) {
      final node = doc.findNode(id);
      if (node == null || xy.length < 2) return;
      node.x = xy[0];
      node.y = xy[1];
    });
  }
}

/// 修改节点文本
class GraphEditTextCommand extends GraphCommand {
  GraphEditTextCommand(this.nodeId, this.before, this.after);

  /// 节点标识
  final String nodeId;

  /// 修改前文本
  final String before;

  /// 修改后文本
  final String after;

  @override
  String get description => '修改文本';

  @override
  void undo(GraphDocument doc) => _setText(doc, before);

  @override
  void redo(GraphDocument doc) => _setText(doc, after);

  void _setText(GraphDocument doc, String text) {
    final node = doc.findNode(nodeId);
    if (node != null) node.text = text;
  }
}

/// 修改节点底色
class GraphSetColorCommand extends GraphCommand {
  GraphSetColorCommand(this.nodeId, this.before, this.after);

  /// 节点标识
  final String nodeId;

  /// 修改前底色
  final String before;

  /// 修改后底色
  final String after;

  @override
  String get description => '修改底色';

  @override
  void undo(GraphDocument doc) => _setColor(doc, before);

  @override
  void redo(GraphDocument doc) => _setColor(doc, after);

  void _setColor(GraphDocument doc, String color) {
    final node = doc.findNode(nodeId);
    if (node != null) node.colorHex = color;
  }
}

/// 新增连线
class GraphAddEdgeCommand extends GraphCommand {
  GraphAddEdgeCommand(this.edge);

  /// 被新增的连线
  final GraphEdge edge;

  @override
  String get description => '添加连线';

  @override
  void undo(GraphDocument doc) {
    doc.edges.removeWhere((e) => e.id == edge.id);
  }

  @override
  void redo(GraphDocument doc) {
    if (!doc.edges.any((e) => e.id == edge.id)) doc.edges.add(edge);
  }
}

/// 删除连线
class GraphDeleteEdgesCommand extends GraphCommand {
  GraphDeleteEdgesCommand(this.edges);

  /// 被删除的连线
  final List<GraphEdge> edges;

  @override
  String get description => '删除连线';

  @override
  void undo(GraphDocument doc) {
    for (final edge in edges) {
      if (!doc.edges.any((e) => e.id == edge.id)) doc.edges.add(edge);
    }
  }

  @override
  void redo(GraphDocument doc) {
    doc.edges.removeWhere((e) => edges.any((d) => d.id == e.id));
  }
}

/// 修改连线说明
class GraphEdgeLabelCommand extends GraphCommand {
  GraphEdgeLabelCommand(this.edgeId, this.before, this.after);

  /// 连线标识
  final String edgeId;

  /// 修改前说明
  final String before;

  /// 修改后说明
  final String after;

  @override
  String get description => '修改连线说明';

  @override
  void undo(GraphDocument doc) => _setLabel(doc, before);

  @override
  void redo(GraphDocument doc) => _setLabel(doc, after);

  void _setLabel(GraphDocument doc, String label) {
    for (final edge in doc.edges) {
      if (edge.id == edgeId) {
        edge.label = label;
        return;
      }
    }
  }
}

/// 关系图撤销栈
///
/// 只保存命令序列，不持有文档快照；调用方负责在命令已生效后 [push]，
/// 撤销/重做后由界面刷新即可。
class GraphUndoManager {
  GraphUndoManager({this.maxLevels = 100});

  /// 最多保留的撤销层数
  final int maxLevels;

  final List<GraphCommand> _undoStack = <GraphCommand>[];
  final List<GraphCommand> _redoStack = <GraphCommand>[];

  /// 是否可撤销
  bool get canUndo => _undoStack.isNotEmpty;

  /// 是否可重做
  bool get canRedo => _redoStack.isNotEmpty;

  /// 撤销栈深度
  int get undoCount => _undoStack.length;

  /// 下一步撤销的命令说明
  String? get undoDescription =>
      _undoStack.isEmpty ? null : _undoStack.last.description;

  /// 注册一条已经生效的命令
  void push(GraphCommand command) {
    _undoStack.add(command);
    if (_undoStack.length > maxLevels) _undoStack.removeAt(0);
    _redoStack.clear();
  }

  /// 撤销一步，成功返回 true
  bool undo(GraphDocument doc) {
    if (_undoStack.isEmpty) return false;
    final command = _undoStack.removeLast();
    command.undo(doc);
    _redoStack.add(command);
    return true;
  }

  /// 重做一步，成功返回 true
  bool redo(GraphDocument doc) {
    if (_redoStack.isEmpty) return false;
    final command = _redoStack.removeLast();
    command.redo(doc);
    _undoStack.add(command);
    return true;
  }

  /// 清空历史（如重新加载文档）
  void clear() {
    _undoStack.clear();
    _redoStack.clear();
  }
}

/// 折叠或展开思维导图节点
class GraphSetCollapsedCommand extends GraphCommand {
  GraphSetCollapsedCommand(this.nodeId, this.before, this.after);

  /// 节点标识
  final String nodeId;

  /// 变更前的折叠状态
  final bool before;

  /// 变更后的折叠状态
  final bool after;

  @override
  String get description => after ? '折叠节点' : '展开节点';

  @override
  void undo(GraphDocument doc) => _set(doc, before);

  @override
  void redo(GraphDocument doc) => _set(doc, after);

  void _set(GraphDocument doc, bool collapsed) {
    final node = doc.findNode(nodeId);
    if (node != null) node.collapsed = collapsed;
  }
}

/// 新建分组：把选中的节点一起归入新分组
class GraphAddGroupCommand extends GraphCommand {
  GraphAddGroupCommand(this.group, this.members);

  /// 新建的分组
  final GraphGroup group;

  /// 成员节点标识 -> 变更前的分组标识
  final Map<String, String> members;

  @override
  String get description => '新建分组';

  @override
  void undo(GraphDocument doc) {
    doc.groups.removeWhere((g) => g.id == group.id);
    members.forEach((id, before) {
      doc.findNode(id)?.groupId = before;
    });
  }

  @override
  void redo(GraphDocument doc) {
    if (!doc.groups.any((g) => g.id == group.id)) doc.groups.add(group);
    members.forEach((id, _) {
      doc.findNode(id)?.groupId = group.id;
    });
  }
}

/// 重命名分组
class GraphRenameGroupCommand extends GraphCommand {
  GraphRenameGroupCommand(this.groupId, this.before, this.after);

  /// 分组标识
  final String groupId;

  /// 原名称
  final String before;

  /// 新名称
  final String after;

  @override
  String get description => '重命名分组';

  @override
  void undo(GraphDocument doc) => _set(doc, before);

  @override
  void redo(GraphDocument doc) => _set(doc, after);

  void _set(GraphDocument doc, String title) {
    final group = doc.findGroup(groupId);
    if (group != null) group.title = title;
  }
}

/// 解散分组：删除容器并保留成员节点
class GraphDeleteGroupCommand extends GraphCommand {
  GraphDeleteGroupCommand(this.group, this.index, this.members);

  /// 被删除的分组
  final GraphGroup group;

  /// 原在列表中的位置
  final int index;

  /// 成员节点标识 -> 变更前的分组标识
  final Map<String, String> members;

  @override
  String get description => '解散分组';

  @override
  void undo(GraphDocument doc) {
    if (!doc.groups.any((g) => g.id == group.id)) {
      final at = index.clamp(0, doc.groups.length).toInt();
      doc.groups.insert(at, group);
    }
    members.forEach((id, before) {
      doc.findNode(id)?.groupId = before;
    });
  }

  @override
  void redo(GraphDocument doc) {
    doc.groups.removeWhere((g) => g.id == group.id);
    members.forEach((id, _) {
      doc.findNode(id)?.groupId = '';
    });
  }
}
