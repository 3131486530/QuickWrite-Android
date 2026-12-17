import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:quick_write/core/services/translation/translation_service.dart';

/// 把 カクヨム 组件里的日文译成中文
///
/// 组件里所有会出现日文的地方都走这里：作品标题、标语、简介、作者名、
/// 题材、标签、章节名、连载状态与章节正文。
///
/// 通道只有一条：MyMemory 免 key 在线接口，译文按原文缓存在本地。
/// 渲染期不能等网络，所以命中缓存才返回中文；没命中先返回日文原文，
/// 把它排进后台队列，译完后通过 [kakuyomuTranslationRevision] 通知页面重建，
/// 同一段文字下一次 build 就变成中文了。
///
/// 关掉在线翻译开关、接口连续失败或当日额度用完时，看到的始终是站点原文，
/// 本地不再有词表兜底。
String kakuTranslate(String text) {
  if (text.isEmpty) return text;
  return TranslationService.instance.translateSync(text);
}

/// 后台每译完一批就通知一次，页面订阅它来重建
Listenable get kakuyomuTranslationRevision =>
    TranslationService.instance.revision;

/// 页面进入时把本地译文缓存读出来，已译过的句子首屏就能直接显示中文
Future<void> warmUpKakuyomuTranslation() async {
  await TranslationService.instance.warmUp();
}

/// 页面退出时把还没写盘的译文补上
///
/// 界面销毁时不能 await，这里异步发起后立即返回，缓存文件由服务内部写。
void flushKakuyomuTranslation() {
  unawaited(TranslationService.instance.flush());
}