import 'package:quick_write/core/services/dictionary/offline_dictionary.dart';
import 'package:quick_write/core/services/dictionary/translation_memory.dart';

/// 把 カクヨム 组件里的日文译成中文
///
/// 组件里所有会出现日文的地方都走这里：作品标题、标语、简介、作者名、
/// 题材、标签、章节名、连载状态与章节正文。
///
/// 翻译通道按顺序取：
/// 1. 本地检索翻译库：整段句子都在库里能检索到，直接给出已经校对好的中文；
/// 2. 离线词典：库里没有的句子退回逐词替换，保证任何日文都有输出；
/// 3. 两个开关都关掉时原样返回，用户看到的仍然是站点原文。
String kakuTranslate(String text) {
  if (text.isEmpty) return text;

  final TranslationMemoryService memory = TranslationMemoryService.instance;
  if (memory.enabled) {
    final String? hit = memory.translateParagraph(text);
    if (hit != null) return hit;
  }

  return OfflineDictionaryService.instance.translate(text);
}

/// 页面进入时先把检索库与词表加载好，避免首屏渲染时还没读出来
Future<void> warmUpKakuyomuDictionary() async {
  await TranslationMemoryService.instance.ensureLoaded();
  await OfflineDictionaryService.instance.ensureLoaded();
}