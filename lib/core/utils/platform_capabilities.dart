import 'dart:io';

import 'package:flutter/foundation.dart';

/// 平台检测
///
/// 项目仅维护安卓端，这里只保留安卓身份判断；
/// 桌面能力相关的开关统一保留为 false，便于历史调用点继续编译。
class PlatformCapabilities {
  PlatformCapabilities._();

  // ================= 平台身份 =================

  /// 是否为 Web 平台
  static bool get isWeb => kIsWeb;

  /// 是否为 Android 移动平台
  static bool get isAndroid => !kIsWeb && Platform.isAndroid;

  /// 是否为移动平台（Android / iOS）
  static bool get isMobile => !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  // ================= 平台能力 =================

  /// 是否支持在系统文件管理器中打开或定位目录（安卓端不支持）
  static bool get supportsFileManagerReveal => false;

  /// 是否支持枚举系统字体列表（安卓端无法枚举系统字体目录）
  static bool get supportsSystemFontEnumeration => false;

  /// 是否具备鼠标悬停交互（安卓端没有悬停状态）
  static bool get supportsHover => false;

  /// 是否具备键盘快捷键输入（安卓端默认只有软键盘）
  static bool get supportsKeyboardShortcuts => false;

  /// 是否需要修正输入法候选框位置（安卓端不需要）
  static bool get needsImeCursorFix => false;

  /// 是否需要主动向引擎回填光标矩形与编辑区变换（安卓端不需要）
  static bool get needsImeEngineRectSync => false;
}
