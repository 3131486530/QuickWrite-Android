part of re_editor;

/// 蓝鲸光标：用像素风小鲸鱼替代默认竖条光标。
///
/// 造型为原创像素图（10 x 8 网格），头朝文字前进方向（右），
/// 尾鳍在左，眼睛以路径挖空实现透出背景，不使用任何第三方素材。
class WhaleCursor {
  const WhaleCursor._();

  /// 鲸鱼高度相对行高的比例
  static const double _heightRatio = 0.58;

  /// 像素网格列数
  static const int _cols = 10;

  /// 像素网格行数
  static const int _rows = 8;

  /// 在光标位置绘制鲸鱼。
  ///
  /// [caretTopLeft] 为默认光标矩形的左上角，[lineHeight] 为当前行高；
  /// 鲸鱼右侧靠近插入点、垂直居中于该行，底部与文字基线区域对齐。
  static void paint(
    Canvas canvas, {
    required Offset caretTopLeft,
    required double lineHeight,
    required Color color,
    double opacity = 1.0,
  }) {
    if (lineHeight <= 4 || color.a == 0) {
      return;
    }
    final double alpha = opacity.clamp(0.0, 1.0).toDouble();
    if (alpha <= 0.01) {
      return;
    }
    final Color paintColor = alpha >= 0.999
        ? color
        : color.withValues(
            alpha: (color.a * alpha).clamp(0.0, 1.0).toDouble(),
          );
    final Paint paint = Paint()
      ..color = paintColor
      ..isAntiAlias = false;

    final double height = lineHeight * _heightRatio;
    final double unit = height / _rows;
    final double width = unit * _cols;
    // 右侧留出半个像素块，避免鲸鱼头部完全压住插入点后的字符
    final double left = caretTopLeft.dx - width + unit * 0.5;
    final double top = caretTopLeft.dy + (lineHeight - height) / 2;

    Path body = Path();
    void block(int col, int row, [int colSpan = 1, int rowSpan = 1]) {
      body.addRect(Rect.fromLTWH(
        left + col * unit,
        top + row * unit,
        colSpan * unit,
        rowSpan * unit,
      ));
    }

    // 尾鳍：上下分叉
    block(0, 1, 1, 2);
    block(1, 2, 1, 1);
    block(0, 5, 1, 2);
    block(1, 5, 1, 1);
    // 身体
    block(2, 2, 6, 4);
    block(2, 3, 1, 2);
    // 背脊
    block(5, 1, 2, 1);
    // 头部
    block(8, 3, 2, 2);
    block(7, 2, 2, 1);
    // 眼睛（挖空，透出背景）
    final Path eye = Path()
      ..addRect(Rect.fromLTWH(
        left + 8 * unit,
        top + 3 * unit,
        unit,
        unit,
      ));
    body = Path.combine(PathOperation.difference, body, eye);
    canvas.drawPath(body, paint);

    // 喷出的水花
    final Path spout = Path()
      ..addRect(Rect.fromLTWH(left + 4 * unit, top, unit, unit))
      ..addRect(Rect.fromLTWH(left + 3 * unit, top + unit, unit, unit))
      ..addRect(Rect.fromLTWH(left + 5 * unit, top + unit, unit, unit));
    canvas.drawPath(spout, paint);
  }
}