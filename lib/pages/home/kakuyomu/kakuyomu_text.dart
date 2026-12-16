import 'package:quick_write/core/providers/riverpod/translation_memory_controller.dart';
import 'package:quick_write/core/providers/riverpod/offline_dictionary_controller.dart';

/// 本地检索翻译库控制器（供下方的顶层翻译函数取用）
///
/// 翻译函数是顶层函数，拿不到 `ref`；由 App 根组件启动时注入，
/// 避免给三十多个调用点逐一补参数。
TranslationMemoryController? _memoryController;

/// 离线词典控制器（供下方的顶层翻译函数取用）
OfflineDictionaryController? _dictionaryController;

/// 注入本地检索翻译库控制器（App 根组件启动时调用）
void bindTranslationMemoryController(TranslationMemoryController controller) {
  _memoryController = controller;
}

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

  final TranslationMemoryController? memory = _memoryController;
  if (memory != null && memory.isEnabled) {
    final String? hit = memory.translateParagraph(text);
    if (hit != null) return hit;
  }

  final OfflineDictionaryController? dictionary = _dictionaryController;
  if (dictionary == null) return text;
  return dictionary.translate(text);
}

/// 注入离线词典控制器（App 根组件启动时调用）
void bindOfflineDictionaryController(OfflineDictionaryController controller) {
  _dictionaryController = controller;
}

/// 页面进入时先把检索库与词表加载好，避免首屏渲染时还没读出来
Future<void> warmUpKakuyomuDictionary() async {
  await _memoryController?.ensureLoaded();
  await _dictionaryController?.ensureLoaded();
}