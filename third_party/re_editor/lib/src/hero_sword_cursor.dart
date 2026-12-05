part of re_editor;

/// 像素风勇者之剑光标：用一把竖立的像素剑替代默认竖条光标。
///
/// 造型为原创像素图（12 x 44 网格，约 300 个像素块），剑尖向上、
/// 护手与剑柄落在文字基线附近，整体贴住插入点左侧，不使用任何第三方素材。
///
/// 与旧版鲸鱼的差异：
/// 1. 像素密度从 10 x 8（80 格）提升到 12 x 44（约 300 格），细节明显更锐利；
/// 2. 宽度从约 0.72 行高收窄到约 0.19 行高，不再大面积压住插入点前的字符；
/// 3. 垂直方向改为"底部贴基线"，不再整行居中，避免压住前一个文字的上半部分。
class HeroSwordCursor {
  const HeroSwordCursor._();

  /// 剑高相对行高的比例
  static const double _heightRatio = 0.70;

  /// 剑底相对行顶的位置（约占行高的比例），贴近文字基线
  static const double _baselineRatio = 0.88;

  /// 剑刃右缘相对插入点的右移量（行高比例），让剑身略微压住插入点
  static const double _rightOverhangRatio = 0.02;

  /// 像素图案：'.' 透明，
  /// a 刃主色 / b 刃高光 / c 刃暗面 / d 护手金 / e 护手暗金 /
  /// f 剑柄深色 / g 剑柄亮色 / h 柄头宝石
  static const List<String> _sprite = <String>[
    '.....bb.....',
    '.....ba.....',
    '....baac....',
    '....baac....',
    '....baac....',
    '....baac....',
    '....baac....',
    '....baac....',
    '....baac....',
    '....baac....',
    '....baac....',
    '....baac....',
    '....baac....',
    '....baac....',
    '....baac....',
    '....baac....',
    '....baac....',
    '....baac....',
    '....baac....',
    '....baac....',
    '....baac....',
    '....baac....',
    '....baac....',
    '....baac....',
    '...bbaacc...',
    '...bbaacc...',
    '...dddddd...',
    '.eeddddddee.',
    '..eeddddee..',
    '....eeee....',
    '.....gf.....',
    '.....gf.....',
    '.....fe.....',
    '.....gf.....',
    '.....gf.....',
    '.....fe.....',
    '.....gf.....',
    '.....gf.....',
    '.....fe.....',
    '.....gf.....',
    '....dddd....',
    '....edde....',
    '.....hh.....',
    '.....hh.....',
  ];

  /// 亮色主题配色
  static const Map<String, Color> _lightPalette = <String, Color>{
    'a': Color(0xFFE9F0FA),
    'b': Color(0xFFFFFFFF),
    'c': Color(0xFFAEBBD0),
    'd': Color(0xFFE0B24A),
    'e': Color(0xFFA8781F),
    'f': Color(0xFF7A3B2C),
    'g': Color(0xFFA2563F),
    'h': Color(0xFF2E6BD6),
  };

  /// 暗色主题配色
  static const Map<String, Color> _darkPalette = <String, Color>{
    'a': Color(0xFFC6D4E8),
    'b': Color(0xFFFFFFFF),
    'c': Color(0xFF8E9CB2),
    'd': Color(0xFFD9A94B),
    'e': Color(0xFF8E6520),
    'f': Color(0xFF6B3226),
    'g': Color(0xFF8E4632),
    'h': Color(0xFF6FA8FF),
  };

  /// 在光标位置绘制像素勇者之剑。
  ///
  /// [caretOffset] 为编辑器给出的插入点坐标：`dx` 是插入点的水平位置，
  /// `dy` 是该行的顶部；[lineHeight] 为当前行高。
  /// 剑身绘制在插入点左侧，剑刃右缘略微越过插入点，底部贴在基线附近。
  static void paint(
    Canvas canvas, {
    required Offset caretOffset,
    required double lineHeight,
    required bool dark,
    double opacity = 1.0,
  }) {
    if (lineHeight <= 6) {
      return;
    }
    final double alpha = opacity.clamp(0.0, 1.0).toDouble();
    if (alpha <= 0.01) {
      return;
    }

    final int rows = _sprite.length;
    final int cols = _sprite.first.length;
    final double height = lineHeight * _heightRatio;
    final double unit = height / rows;
    final double bottom = caretOffset.dy + lineHeight * _baselineRatio;
    final double top = bottom - height;
    final double right = caretOffset.dx + lineHeight * _rightOverhangRatio;
    final double left = right - unit * cols;

    final Map<String, Path> paths = <String, Path>{};
    for (int row = 0; row < rows; row++) {
      final String line = _sprite[row];
      for (int col = 0; col < line.length; col++) {
        final String key = line[col];
        if (key == '.') {
          continue;
        }
        (paths[key] ??= Path()).addRect(
          Rect.fromLTWH(
            left + col * unit,
            top + row * unit,
            unit,
            unit,
          ),
        );
      }
    }

    final Map<String, Color> palette = dark ? _darkPalette : _lightPalette;
    paths.forEach((String key, Path path) {
      final Color base = palette[key] ?? palette['a']!;
      final Color color = alpha >= 0.999
          ? base
          : base.withValues(
              alpha: (base.a * alpha).clamp(0.0, 1.0).toDouble(),
            );
      final Paint paint = Paint()
        ..color = color
        ..isAntiAlias = false;
      canvas.drawPath(path, paint);
    });
  }
}