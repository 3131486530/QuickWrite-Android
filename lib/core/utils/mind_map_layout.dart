import 'dart:math' as math;

import 'package:quick_write/core/models/graph/graph_document.dart';

/// 思维导图自动布局
///
/// 以「父子关系」为唯一层级依据，从根节点向左右两侧横向展开：
/// 子节点按顺序前半放右侧、后半放左侧，纵向按子树高度均分，
/// 父节点纵向对齐到其子树块的中心。布局只计算坐标，不产生连线，
/// 连线由画布按 parentId 自行推导。
class MindMapLayout {
  MindMapLayout._();

  /// 父节点与子节点之间的水平间距
  static const double horizontalGap = 64;

  /// 兄弟节点之间的垂直间距
  static const double verticalGap = 18;

  /// 第一个根节点的默认落点（与新建模板保持一致）
  static const double defaultRootX = 520;
  static const double defaultRootY = 620;

  /// 计算当前应渲染的节点集合
  ///
  /// 折叠节点本身可见，其全部后代不可见。
  static Set<String> visibleIds(GraphDocument doc) {
    final result = <String>{};
    for (final root in doc.roots) {
      _collect(doc, root, result);
    }
    return result;
  }

  static void _collect(GraphDocument doc, GraphNode node, Set<String> out) {
    if (!out.add(node.id)) return;
    if (node.collapsed) return;
    for (final child in doc.childrenOf(node.id)) {
      _collect(doc, child, out);
    }
  }

  /// 计算布局坐标（不修改文档），返回 标识 -> [x, y]
  static Map<String, List<double>> compute(GraphDocument doc) {
    final positions = <String, List<double>>{};
    final visited = <String>{};
    final roots = doc.roots;
    double cursorY = 0;
    for (int i = 0; i < roots.length; i++) {
      final root = roots[i];
      // 首个根节点沿用原落点，避免打开图谱时整图跳到左上角
      final double anchorX =
          i == 0 && root.x > 0 ? root.x : defaultRootX;
      final double anchorY =
          i == 0 && root.y > 0 ? root.y : defaultRootY;
      final double top = math.max(anchorY, cursorY);
      _place(doc, root, anchorX, top, positions, visited);
      cursorY = top + _subtreeHeight(doc, root, <String>{}) + verticalGap * 2;
    }
    return positions;
  }

  static void _place(
    GraphDocument doc,
    GraphNode node,
    double x,
    double top,
    Map<String, List<double>> out,
    Set<String> visited,
  ) {
    if (!visited.add(node.id)) return;
    final double blockHeight = _subtreeHeight(doc, node, <String>{});
    final double nodeY = top + math.max(0, (blockHeight - node.height) / 2);
    out[node.id] = <double>[math.max(0, x), math.max(0, nodeY)];
    if (node.collapsed) return;

    final children = doc.childrenOf(node.id);
    if (children.isEmpty) return;

    // 前半挂右侧、后半挂左侧：根节点的分支左右均衡
    final int rightCount = (children.length + 1) ~/ 2;
    final right = children.sublist(0, rightCount);
    final left = children.sublist(rightCount);

    double childTop = top;
    for (final child in right) {
      _place(
        doc,
        child,
        x + node.width + horizontalGap,
        childTop,
        out,
        visited,
      );
      childTop += _subtreeHeight(doc, child, <String>{}) + verticalGap;
    }

    childTop = top;
    for (final child in left) {
      _place(
        doc,
        child,
        x - horizontalGap - child.width,
        childTop,
        out,
        visited,
      );
      childTop += _subtreeHeight(doc, child, <String>{}) + verticalGap;
    }
  }

  /// 计算子树占据的纵向高度
  static double _subtreeHeight(
    GraphDocument doc,
    GraphNode node,
    Set<String> visited,
  ) {
    if (!visited.add(node.id)) return node.height;
    if (node.collapsed) return node.height;
    final children = doc.childrenOf(node.id);
    if (children.isEmpty) return node.height;
    double total = 0;
    for (int i = 0; i < children.length; i++) {
      total += _subtreeHeight(doc, children[i], visited);
      if (i > 0) total += verticalGap;
    }
    return math.max(node.height, total);
  }

  /// 把布局结果写回文档
  static void apply(GraphDocument doc) {
    compute(doc).forEach((id, xy) {
      final node = doc.findNode(id);
      if (node == null || xy.length < 2) return;
      node.x = xy[0];
      node.y = xy[1];
    });
  }
}