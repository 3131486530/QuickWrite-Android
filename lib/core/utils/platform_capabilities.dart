import 'dart:io';

import 'package:flutter/foundation.dart';

/// 平台检测
///
/// 项目仅维护安卓端，这里只保留平台身份判断与能力开关。
class PlatformCapabilities {
  PlatformCapabilities._();

  // ================= 平台身份 =================

  /// 是否为 Android 移动平台
  static bool get isAndroid => !kIsWeb && Platform.isAndroid;

  // ================= 平台能力 =================

  /// 是否需要修正输入法候选框位置（安卓端不需要）
  static bool get needsImeCursorFix => false;

  /// 是否需要主动向引擎回填光标矩形与编辑区变换（安卓端不需要）
  static bool get needsImeEngineRectSync => false;
}
