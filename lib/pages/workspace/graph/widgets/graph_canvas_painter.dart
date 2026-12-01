import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:quick_write/core/models/graph/graph_document.dart';

/// 关系图画布底层绘制器
///
/// 负责绘制点状网格、分组容器与全部连线；节点本身是真实 Widget，
/// 由调用方叠在上面，这里的绘制只使用节点坐标做几何计算，不参与命中测试。
class GraphCanvasPainter extends CustomPainter {
  GraphCanvasPainter({
    required this.nodes,
    required this.edges,
    required this.gridColor,
    required this.edgeColor,
    required this.labelColor,
    required this.labelBackground,
    this.groups = const <GraphGroup>[],
    this.groupLabelColor,
    this.groupBorderColor,
    this.treeStyle = false,
    this.showGrid = true,
  });

  /// 节点表（标识 -> 节点）
  final Map<String, GraphNode> nodes;

  /// 全部连线
  final List<GraphEdge> edges;

  /// 全部分组（范围按成员节点位置实时计算）
  final List<GraphGroup> groups;

  /// 网格点颜色
  final Color gridColor;

  /// 连线颜色
  final Color edgeColor;

  /// 连线说明文字颜色
  final Color labelColor;

  /// 连线说明底色
  final Color labelBackground;

  /// 分组标题文字颜色
  final Color? groupLabelColor;

  /// 分组边框颜色
  final Color? groupBorderColor;

  /// 是否按树形风格绘制（思维导图：贝塞尔曲线、无箭头）
  final bool treeStyle;

  /// 是否绘制点状网格（有底图时关掉，避免压花图片）
  final bool showGrid;

  /// 网格间距
  static const double _gridStep = 80;

  /// 网格点半径
  static const double _dotRadius = 1.2;

  /// 分组容器相对成员节点的留白
  static const double _groupPadding = 16;

  /// 分组标题占用的顶部高度
  static const double _groupTitleHeight = 26;

  @override
  void paint(Canvas canvas, Size size) {
    if (showGrid) _paintGrid(canvas, size);
    _paintGroups(canvas);
    _paintEdges(canvas);
  }

  void _paintGrid(Canvas canvas, Size size) {
    final paint = Paint()..color = gridColor;
    for (double x = 0; x <= size.width; x += _gridStep) {
      for (double y = 0; y <= size.height; y += _gridStep) {
        canvas.drawCircle(Offset(x, y), _dotRadius, paint);
      }
    }
  }

  /// 绘制分组容器：底色浅填充 + 边框 + 左上角标题
  void _paintGroups(Canvas canvas) {
    if (groups.isEmpty) return;
    // 先按分组聚拢成员节点，空分组不绘制
    final members = <String, List<GraphNode>>{};
    for (final node in nodes.values) {
      final gid = node.groupId;
      if (gid.isEmpty) continue;
      members.putIfAbsent(gid, () => <GraphNode>[]).add(node);
    }

    for (final group in groups) {
      final list = members[group.id];
      if (list == null || list.isEmpty) continue;

      double left = double.infinity;
      double top = double.infinity;
      double right = -double.infinity;
      double bottom = -double.infinity;
      for (final node in list) {
        left = math.min(left, node.x);
        top = math.min(top, node.y);
        right = math.max(right, node.x + node.width);
        bottom = math.max(bottom, node.y + node.height);
      }

      final rect = Rect.fromLTRB(
        left - _groupPadding,
        top - _groupPadding - _groupTitleHeight,
        right + _groupPadding,
        bottom + _groupPadding,
      );

      final custom = _parseColor(group.colorHex);
      final accent = custom ?? groupBorderColor ?? edgeColor;
      final fill = (custom ?? accent).withValues(alpha: 0.10);
      final border = accent.withValues(alpha: 0.55);

      final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(14));
      canvas.drawRRect(rrect, Paint()..color = fill);
      canvas.drawRRect(
        rrect,
        Paint()
          ..color = border
          ..strokeWidth = 1.4
          ..style = PaintingStyle.stroke,
      );

      // 标题条：小圆角块 + 文本，避免与内部节点文字混淆
      final titlePainter = TextPainter(
        text: TextSpan(
          text: group.title,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: groupLabelColor ?? accent,
          ),
        ),
        textDirection: ui.TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: math.max(40, rect.width - 24));

      final chip = Rect.fromLTWH(
        rect.left + 10,
        rect.top + 7,
        titlePainter.width + 14,
        titlePainter.height + 4,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(chip, const Radius.circular(6)),
        Paint()..color = accent.withValues(alpha: 0.16),
      );
      titlePainter.paint(canvas, Offset(chip.left + 7, chip.top + 2));
    }
  }

  void _paintEdges(Canvas canvas) {
    final linePaint = Paint()
      ..color = edgeColor
      ..strokeWidth = 1.6
      ..style = PaintingStyle.stroke;

    for (final edge in edges) {
      final from = nodes[edge.fromId];
      final to = nodes[edge.toId];
      if (from == null || to == null) continue;

      if (treeStyle) {
        _paintTreeEdge(canvas, from, to, linePaint);
        if (edge.label.isNotEmpty) {
          _paintLabel(
            canvas,
            Offset(
              (from.x + from.width / 2 + to.x + to.width / 2) / 2,
              (from.y + from.height / 2 + to.y + to.height / 2) / 2,
            ),
            edge.label,
          );
        }
        continue;
      }

      final start = Offset(from.x + from.width / 2, from.y + from.height / 2);
      final end = Offset(to.x + to.width / 2, to.y + to.height / 2);
      final direction = end - start;
      if (direction.distance < 1) continue;

      // 终点方向单位向量，连线收在节点边缘外侧，避免压住节点
      final unit = direction / direction.distance;
      final startPoint = _edgePoint(from, unit);
      final endPoint = _edgePoint(to, -unit);

      canvas.drawLine(startPoint, endPoint, linePaint);
      _paintArrow(canvas, endPoint, unit, edgeColor);
      if (edge.label.isNotEmpty) {
        _paintLabel(canvas, (startPoint + endPoint) / 2, edge.label);
      }
    }
  }

  /// 绘制父子连线：从父节点侧边中点出发，水平切出后接入子节点侧边中点
  void _paintTreeEdge(
    Canvas canvas,
    GraphNode parent,
    GraphNode child,
    Paint paint,
  ) {
    final bool toRight =
        (child.x + child.width / 2) >= (parent.x + parent.width / 2);
    final start = Offset(
      toRight ? parent.x + parent.width : parent.x,
      parent.y + parent.height / 2,
    );
    final end = Offset(
      toRight ? child.x : child.x + child.width,
      child.y + child.height / 2,
    );
    final double midX = (start.dx + end.dx) / 2;
    final path = Path()
      ..moveTo(start.dx, start.dy)
      ..cubicTo(midX, start.dy, midX, end.dy, end.dx, end.dy);
    canvas.drawPath(path, paint);
  }

  /// 计算连线与节点边框的交点
  Offset _edgePoint(GraphNode node, Offset unit) {
    final centerX = node.x + node.width / 2;
    final centerY = node.y + node.height / 2;
    final halfWidth = node.width / 2;
    final halfHeight = node.height / 2;
    if (unit.dx == 0 && unit.dy == 0) return Offset(centerX, centerY);

    // 取横向与纵向到达边框所需比例的较小值
    final scaleX = unit.dx == 0 ? double.infinity : halfWidth / unit.dx.abs();
    final scaleY = unit.dy == 0 ? double.infinity : halfHeight / unit.dy.abs();
    final scale = math.min(scaleX, scaleY);
    return Offset(centerX + unit.dx * scale, centerY + unit.dy * scale);
  }

  /// 绘制箭头
  void _paintArrow(Canvas canvas, Offset tip, Offset unit, Color color) {
    const double length = 12;
    const double spread = 0.42;
    final angle = math.atan2(unit.dy, unit.dx);
    final left = Offset(
      tip.dx - length * math.cos(angle - spread),
      tip.dy - length * math.sin(angle - spread),
    );
    final right = Offset(
      tip.dx - length * math.cos(angle + spread),
      tip.dy - length * math.sin(angle + spread),
    );
    final paint = Paint()..color = color;
    canvas.drawPath(
      Path()
        ..moveTo(tip.dx, tip.dy)
        ..lineTo(left.dx, left.dy)
        ..lineTo(right.dx, right.dy)
        ..close(),
      paint,
    );
  }

  /// 绘制连线说明
  void _paintLabel(Canvas canvas, Offset anchor, String text) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(fontSize: 12, color: labelColor),
      ),
      textDirection: ui.TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: 160);

    final rect = Rect.fromCenter(
      center: anchor,
      width: painter.width + 12,
      height: painter.height + 6,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(4)),
      Paint()..color = labelBackground,
    );
    painter.paint(canvas, Offset(rect.left + 6, rect.top + 3));
  }

  /// 宽容解析 #RRGGBB（或 #AARRGGBB），失败返回 null
  Color? _parseColor(String hex) {
    if (hex.isEmpty) return null;
    final text = hex.replaceAll('#', '');
    if (text.length == 6) {
      final value = int.tryParse(text, radix: 16);
      return value == null ? null : Color(0xFF000000 | value);
    }
    if (text.length == 8) {
      final value = int.tryParse(text, radix: 16);
      return value == null ? null : Color(value);
    }
    return null;
  }

  @override
  bool shouldRepaint(covariant GraphCanvasPainter oldDelegate) => true;
}
