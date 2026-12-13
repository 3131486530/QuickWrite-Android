import 'package:quick_write/core/services/dictionary/offline_dictionary.dart';

/// 把 カクヨム 组件里的日文按离线词典译成中文
///
/// 组件里所有会出现日文的地方都走这里：作品标题、标语、简介、作者名、
/// 题材、标签、章节名、连载状态与章节正文。词典开关关掉时原样返回，
/// 用户看到的仍然是站点原文。
String kakuTranslate(String text) {
  if (text.isEmpty) return text;
  return OfflineDictionaryService.instance.translate(text);
}

/// 页面进入时先把词表加载好，避免首屏渲染时词表还没读出来
Future<void> warmUpKakuyomuDictionary() =>
    OfflineDictionaryService.instance.ensureLoaded();
