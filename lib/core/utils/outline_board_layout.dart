/// 大纲转白板的布局投影
///
/// 只做单向投影：大纲树是唯一数据源，白板视图按层级把节点摊到画布坐标上，
/// 不写回任何结构，也不生成独立的图谱文件，因此不引入新的存储与同步成本。
/// 关闭的节点（[OutlineNode.isExpanded] 为 false）其子树不参与投影，
/// 这样白板视图和大纲当前的折叠状态保持一致。
library;

import 'package:quick_write/core/models/graph/graph_document.dart';
import 'package:quick_write/core/models/outline_models.dart';

/// 把大纲树投影成一份只读的白板文档
class OutlineBoardLayout {
  const OutlineBoardLayout._();

  /// 同级节点之间的横向间距
  static const double _siblingGap = 28;

  /// 父子层级之间的纵向间距
  static const double _levelGap = 120;

  /// 画布四周留白
  static const double _padding = 72;

  /// 按层级自上而下排布，父节点在子节点上方居中
  ///
  /// [roots] 为大纲根节点列表；返回的文档只用于渲染，不落盘。
  static GraphDocument build({
    required String bookTitle,
    required List<OutlineNode> roots,
  }) {
    final DateTime now = DateTime.now();
    final GraphDocument doc = GraphDocument(
      id: 'outline_board',
      title: bookTitle,
      kind: GraphKind.whiteboard,
      createdAt: now,
      updatedAt: now,
    );
    if (roots.isEmpty) return doc;

    // 先自底向上量出每棵子树的横向占位，再自顶向下摆放
    final Map<String, double> subtreeWidths = <String, double>{};
    _measure(roots, subtreeWidths);

    double cursor = _padding;
    for (int i = 0; i < roots.length; i++) {
      if (i > 0) cursor += _siblingGap;
      cursor = _place(
        node: roots[i],
        left: cursor,
        depth: 0,
        subtreeWidths: subtreeWidths,
        doc: doc,
        parentGraphId: null,
      );
    }
    return doc;
  }

  /// 节点在白板上的标识：加前缀避免与图谱节点标识冲突
  static String graphIdOf(OutlineNode node) => 'on_${node.id}';

  /// 从白板节点标识还原大纲节点标识
  static String outlineIdOf(String graphId) =>
      graphId.startsWith('on_') ? graphId.substring(3) : graphId;

  /// 单个节点的宽度：按文本长度估算，标题层级越大越宽
  static double _ownWidth(OutlineNode node) {
    final int length = _displayText(node).runes.length;
    final double base = node.headingLevel > 0 ? 15.0 : 13.5;
    return (length * base + 36).clamp(120.0, 264.0);
  }

  /// 单个节点的高度：一级标题略高，其余统一
  static double _ownHeight(OutlineNode node) =>
      node.headingLevel == 1 ? 62.0 : 52.0;

  /// 白板节点上显示的文本：取首行，空节点给占位文案
  static String _displayText(OutlineNode node) {
    final List<String> lines = node.text.split('\n');
    final String first = lines.isEmpty ? '' : lines.first.trim();
    if (first.isNotEmpty)
      return first.length > 120 ? '${first.substring(0, 120)}…' : first;
    return '未命名主题';
  }

  /// 量出每个节点所在子树的横向占位，写入 [widths]
  static double _measure(List<OutlineNode> nodes, Map<String, double> widths) {
    double total = 0;
    for (int i = 0; i < nodes.length; i++) {
      final OutlineNode node = nodes[i];
      final double own = _ownWidth(node);
      double childrenWidth = 0;
      if (node.isExpanded && node.children.isNotEmpty) {
        childrenWidth = _measure(node.children, widths);
      }
      final double width = childrenWidth > own ? childrenWidth : own;
      widths[node.id] = width;
      total += width;
      if (i > 0) total += _siblingGap;
    }
    return total;
  }

  /// 摆一个节点及其子树，返回该子树右侧的坐标
  static double _place({
    required OutlineNode node,
    required double left,
    required int depth,
    required Map<String, double> subtreeWidths,
    required GraphDocument doc,
    required String? parentGraphId,
  }) {
    final double width = subtreeWidths[node.id] ?? _ownWidth(node);
    final double ownWidth = _ownWidth(node);
    final String graphId = graphIdOf(node);

    // 父节点在自己子树占位的中间，子节点整体也按占位居中
    final double x = left + (width - ownWidth) / 2;
    final double y = _padding + depth * _levelGap;

    final GraphNode graphNode = GraphNode(
      id: graphId,
      text: _displayText(node),
      x: x,
      y: y,
      width: ownWidth,
      height: _ownHeight(node),
      parentId: parentGraphId ?? '',
    );
    doc.nodes.add(graphNode);
    if (parentGraphId != null) {
      doc.edges.add(
        GraphEdge(
          id: 'oe_${parentGraphId}_$graphId',
          fromId: parentGraphId,
          toId: graphId,
        ),
      );
    }

    if (!node.isExpanded || node.children.isEmpty) return left + width;

    // 子节点整体在父节点占位内居中，避免父节点偏左
    double childrenWidth = 0;
    for (int i = 0; i < node.children.length; i++) {
      childrenWidth +=
          subtreeWidths[node.children[i].id] ?? _ownWidth(node.children[i]);
      if (i > 0) childrenWidth += _siblingGap;
    }
    double cursor = left + (width - childrenWidth) / 2;
    if (cursor < left) cursor = left;

    for (int i = 0; i < node.children.length; i++) {
      if (i > 0) cursor += _siblingGap;
      cursor = _place(
        node: node.children[i],
        left: cursor,
        depth: depth + 1,
        subtreeWidths: subtreeWidths,
        doc: doc,
        parentGraphId: graphId,
      );
    }
    return left + width;
  }
}
