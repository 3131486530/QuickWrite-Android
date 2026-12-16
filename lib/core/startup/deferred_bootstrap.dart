import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:quick_write/core/services/cache_services/chapter_cursor_cache_service.dart';
import 'package:quick_write/core/services/cache_services/custom_color_cache_service.dart';
import 'package:quick_write/core/services/cache_services/name_gen_cache_service.dart';
import 'package:quick_write/core/services/cache_services/outline_last_edit_cache_service.dart';
import 'package:quick_write/core/services/cache_services/workspace_session_cache_service.dart';
import 'package:quick_write/core/services/font_service.dart';
import 'package:quick_write/core/services/settings_service.dart';
import 'package:quick_write/core/services/workspace/sensitive_word_service.dart';

/// 首帧之后才需要的服务初始化
///
/// 章节光标位置、大纲上次编辑节点、自定义颜色、敏感词词库、随机取名词典、
/// 工作台会话恢复、系统字体枚举，这些只在进入工作台或设置页后才用到。
/// 若都放在 runApp() 之前串行 await，冷启动时首帧会被一路推迟，
/// 表现出来就是打开应用先停在一屏空白启动页上。

Future<void>? _deferredBootstrap;

/// 等待延迟启动的服务全部就绪
///
/// 进入工作台前必须 await 本方法：编辑器依赖的章节光标位置、大纲定位节点、
/// 自定义颜色、敏感词词库、系统字体都由这些服务提供，提前进入会先按空数据渲染一次。
Future<void> get deferredBootstrapReady =>
    _deferredBootstrap ??= Future<void>.value();

/// 启动延迟服务初始化（幂等，重复调用复用同一份 Future）
void startDeferredBootstrap() {
  _deferredBootstrap ??= _bootstrapDeferredServices();
}

/// 并行初始化首帧不必需的服务
///
/// 各服务彼此独立，用 Future.wait 并行以缩短总耗时；
/// 单个服务失败只记日志，不阻断其余服务，也不阻断后续启动流程。
Future<void> _bootstrapDeferredServices() async {
  final List<Future<void> Function()> tasks = <Future<void> Function()>[
    ChapterCursorCacheService.instance.initialize,
    OutlineLastEditCacheService.instance.initialize,
    CustomColorCacheService.instance.initialize,
    SensitiveWordService.instance.initialize,
    NameGenCacheService.instance.initialize,
    WorkspaceSessionCacheService.instance.initialize,
    () => FontService().initialize(),
  ];

  await Future.wait<void>(tasks.map((Future<void> Function() task) async {
    try {
      await task();
    } catch (e) {
      debugPrint('延迟启动服务初始化失败: $e');
    }
  }));

  // 字体列表加载完成后再校验，避免与本机字体枚举相互竞争
  try {
    await SettingsService.instance.validateFontAvailability();
  } catch (e) {
    debugPrint('字体可用性校验失败: $e');
  }
}
