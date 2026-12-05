import 'package:flutter/material.dart';

/// 蓝鲸光标配色：固定鲸蓝，保证「鲸鱼」在任何自定义光标颜色下都保持蓝鲸形象。
class WhaleCursorColors {
  const WhaleCursorColors._();

  /// 亮色主题下的鲸蓝
  static const Color light = Color(0xFF1F63D6);

  /// 暗色主题下的浅鲸蓝
  static const Color dark = Color(0xFF7FB3FF);

  /// 按当前主题亮度取鲸蓝
  static Color of(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? dark : light;
}