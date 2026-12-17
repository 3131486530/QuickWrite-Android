import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:quick_write/core/services/translation/translation_service.dart';

/// 日文假名（平假名 + 片假名）
final RegExp _kanaPattern = RegExp(r'[\u3040-\u309F\u30A0-\u30FF]');

/// 取一段轻小说文本的译文
///
/// 有缓存直接给中文，没有就返回原文并把这段排进后台队列，译完后通过
/// [kakuyomuTranslationRevision] 通知页面重建。
/// [priority] 给书名、简介、标签、目录标题这类骨架文本用，它们会插到
/// 正文段落前面先翻：每分钟只有 9 次请求，先让页面整体变成中文。
String kakuTranslate(String text, {bool priority = false}) {
  if (text.isEmpty) return text;
  // 不含假名的文本（数字、英文名、已经是中文的）不必占用请求额度
  if (!_kanaPattern.hasMatch(text)) return text;
  return TranslationService.instance.translateSync(text, priority: priority);
}

/// 译文进度的通知源
Listenable get kakuyomuTranslationRevision =>
    TranslationService.instance.revision;

Future<void> warmUpKakuyomuTranslation() async {
  await TranslationService.instance.warmUp();
}

void flushKakuyomuTranslation() {
  unawaited(TranslationService.instance.flush());
}

/// 译文进度监听的合并器
///
/// 后台每译完一批就推进一次 revision，批量与降级重发叠加时一秒内可能来好几次。
/// 列表页整页重建要重算几百个标题的指纹，通知一次就 setState 一次会明显掉帧。
/// 这里统一合并成 400ms 一次，肉眼仍然即时，重建次数降到十分之一。
class KakuTranslationThrottle {
  KakuTranslationThrottle(this._onChanged);

  static const Duration _interval = Duration(milliseconds: 400);

  final VoidCallback _onChanged;
  Timer? _timer;

  /// 请求刷新：间隔内的多次请求只算一次
  void schedule() {
    if (_timer != null) return;
    _timer = Timer(_interval, () {
      _timer = null;
      _onChanged();
    });
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
  }
}