part of re_editor;

/// 像素猫光标：用一只正脸像素猫替代默认竖条光标。
///
/// 造型为原创像素图（48 x 64 网格，共 3072 格），橘猫配色、深色描边，
/// 含双耳、大眼、鼻子、嘴与胡须、前爪，不使用任何第三方素材。
///
/// 占位约定：
/// 1. 猫的整体宽度约等于一个汉字宽（0.52 行高），高度 0.70 行高，
///    像文本流里独立的一个字符，而不是贴在字符缝里的细条；
/// 2. 绘制起点在插入点右侧并留出间隙，因此不会遮挡、也不紧贴插入点前的字符；
/// 3. 猫爪落在基线附近，顶部留出行内空隙。
class PixelCatCursor {
  const PixelCatCursor._();

  /// 猫高相对行高的比例
  static const double _heightRatio = 0.70;

  /// 猫底（前爪）相对行顶的位置比例，贴近文字基线
  static const double _baselineRatio = 0.90;

  /// 猫左侧相对插入点的间隙（行高比例）
  static const double _leftGapRatio = 0.04;

  /// 像素图案：'.' 透明，
  /// a 主毛 / b 亮毛 / c 描边 / d 内耳 / e 眼睛 / f 眼高光 / g 鼻子 / h 胡须
  static const List<String> _sprite = <String>[
    '................................................',
    '................................................',
    '................................................',
    '..............cccc............cccc..............',
    '.............ccaac............caacc.............',
    '.............caaac............caaac.............',
    '............ccaaacc..........ccaaacc............',
    '...........ccaaaaac..........caaaaacc...........',
    '..........ccaaadaac..........caadaaacc..........',
    '..........caaadddacc........ccadddaaac..........',
    '.........ccaaddddaaccccccccccaaddddaacc.........',
    '........ccaadddddaacaaaaaaaacaadddddaacc........',
    '........caaaadddaaaaaaaaaaaaaaaadddaaaac........',
    '........ccaaaaaaaaaaabbbbbbaaaaaaaaaaacc........',
    '.........ccccaaaaaaabbbbbbbbaaaaaaacccc.........',
    '.........ccaaaaaaaaabbbbbbbbaaaaaaaaacc.........',
    '........ccaaaaaaaaaaabbbbbbaaaaaaaaaaacc........',
    '........caaaaaaaaaaaaaaaaaaaaaaaaaaaaaac........',
    '.......ccaaaaaaaaaaaaaaaaaaaaaaaaaaaaaacc.......',
    '......ccaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaacc......',
    '......caaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaac......',
    '.....ccaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaacc.....',
    '.....caaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaac.....',
    '.....caaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaac.....',
    '.....caaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaac.....',
    '.....caaaaaaaaaeeeeeaaaaaaaaeeeeeaaaaaaaaac.....',
    '.....caaaaaaaaaeffeeaaaaaaaaeffeeaaaaaaaaac.....',
    '.....caaaaaaaaaeffeeaaaaaaaaeffeeaaaaaaaaac.....',
    '.....caaaaaaaaaeeeeeaaaaaaaaeeeeeaaaaaaaaac.....',
    '.....caaaaaaaaaeeeeeaaaaaaaaeeeeeaaaaaaaaac.....',
    'hhhhhhhaaaaaaaaeeeeeaaaaaaaaeeeeeaaaaaaaahhhhhhh',
    '.....caaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaac.....',
    '.....caaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaac.....',
    'hhhhhhhaaaaaaaaaaaaaaaaggaaaaaaaaaaaaaaaahhhhhhh',
    '......caaaaaaaaaaaaaaaaggaaaaaaaaaaaaaaaac......',
    '......caaaaaaaaaaaaaaaaacaaaaaaaaaaaaaaaac......',
    'hhhhhhhcaaaaaaaaaaaaacccccccaaaaaaaaaaaachhhhhhh',
    '.......ccaaaaaaaaaaaaaaaaaaaaaaaaaaaaaacc.......',
    '........caaaaaaaaaaaaaaaaaaaaaaaaaaaaaac........',
    '........ccaaaaaaaaaaaaaaaaaaaaaaaaaaaacc........',
    '.........ccaaaaaaaaaaaaaaaaaaaaaaaaaacc.........',
    '..........cccaaaaaaaaaaaaaaaaaaaaaaccc..........',
    '............ccaaaaaaaaaaaaaaaaaaaacc............',
    '.............cccaaaaaaaaaaaaaaaaccc.............',
    '...............cccccaaaaaaaaccccc...............',
    '..............cccaaaaaaaaaaaaaaccc..............',
    '.............ccaaaaaaaaaaaaaaaaaacc.............',
    '............ccaaaaaaaaaaaaaaaaaaaacc............',
    '...........ccaaaaaaaaaaaaaaaaaaaaaacc...........',
    '..........ccaaaaaaaaaaaaaaaaaaaaaaaacc..........',
    '..........caaaaaaaaaaaaaaaaaaaaaaaaaac..........',
    '.........ccaaaaaaaaaaaaaaaaaaaaaaaaaacc.........',
    '.........caaaaaaaaaaaaaaaaaaaaaaaaaaaac.........',
    '.........caaaaaaaaaaaaaaaaaaaaaaaaaaaac.........',
    '.........caaaaaaaaaaaaaaaaaaaaaaaaaaaac.........',
    '.........caaaaaaaaaaaaaaaaaaaaaaaaaaaac.........',
    '.........caaabbbbaaaaaaaaaaaaaabbbbaaac.........',
    '.........cabbbbbbbbaaaaaaaaaabbbbbbbbac.........',
    '.........cbbbbbbbbbbaaaaaaaabbbbbbbbbbc.........',
    '.........cbbbbbbbbbbaaaaaaaabbbbbbbbbbc.........',
    '.........cbbbbbbbbbbaaaaaaaabbbbbbbbbbc.........',
    '.........cbbbbbbbbbbaaaaaaaabbbbbbbbbbc.........',
    '.........ccbbbbbbbbaaaaaaaaaabbbbbbbbcc.........',
    '..........cccbbbbaaaaaaaaaaaaaabbbbccc..........',
  ];

  /// 亮色主题配色
  static const Map<String, Color> _lightPalette = <String, Color>{
    'a': Color(0xFFED9C4B),
    'b': Color(0xFFFFC98A),
    'c': Color(0xFF7A4A1E),
    'd': Color(0xFFF0A9A0),
    'e': Color(0xFF2E2E33),
    'f': Color(0xFFFFFFFF),
    'g': Color(0xFFF07A78),
    'h': Color(0xFFB9A48E),
  };

  /// 暗色主题配色
  static const Map<String, Color> _darkPalette = <String, Color>{
    'a': Color(0xFFF0AC5E),
    'b': Color(0xFFFFD79E),
    'c': Color(0xFF5C3A1C),
    'd': Color(0xFFE79A93),
    'e': Color(0xFF23232A),
    'f': Color(0xFFFFFFFF),
    'g': Color(0xFFF58A88),
    'h': Color(0xFFCBBBA8),
  };

  /// 在光标位置绘制像素猫。
  ///
  /// [caretOffset] 中 `dx` 是插入点的水平位置，`dy` 是该行的顶部；
  /// [lineHeight] 为当前行高。猫从插入点右侧起画，独占约一个字宽的位置。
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
    final double targetHeight = lineHeight * _heightRatio;
    // 把单个像素格的边长对齐到整数个物理像素，避免相邻像素格出现
    // 1px / 2px 交替的锯齿，像素画才能保持横平竖直、边缘锐利。
    double devicePixelRatio = 1.0;
    try {
      devicePixelRatio = WidgetsBinding
          .instance.platformDispatcher.views.first.devicePixelRatio;
    } catch (_) {
      devicePixelRatio = 1.0;
    }
    if (devicePixelRatio <= 0) {
      devicePixelRatio = 1.0;
    }
    final int devicePixelUnit =
        (targetHeight / rows * devicePixelRatio).round().clamp(1, 64).toInt();
    final double unit = devicePixelUnit / devicePixelRatio;
    final double height = unit * rows;
    final double bottom = caretOffset.dy + lineHeight * _baselineRatio;
    final double top = bottom - height;
    final double left = caretOffset.dx + lineHeight * _leftGapRatio;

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
