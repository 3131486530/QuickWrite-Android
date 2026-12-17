import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:quick_write/core/models/kakuyomu_models.dart';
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

/// 列表卡片里的简介摘录
///
/// 列表最多显示三行，榜单一次几十部作品，完整简介动辄几百字，会把一次请求
/// 的字符预算占满，标题这类决定页面骨架的短文本反而排不上。截到三行左右
/// 的长度，既够看懂，也让一个批次装得下更多作品。
String kakuIntroExcerpt(String text, {int maxChars = 120}) {
  final String source = text.trim();
  if (source.length <= maxChars) return source;
  int end = maxChars;
  // 别把代理对（emoji 之类）切成半个字符，切出来会是乱码方块
  final int last = source.codeUnitAt(end - 1);
  if (last >= 0xD800 && last <= 0xDBFF) end -= 1;
  return '${source.substring(0, end)}…';
}

/// 整页预热：拿到列表数据后一次把所有作品的骨架文本排进队列
///
/// 以前只有滚到屏幕里的条目才会走到 [kakuTranslate]，从顶部滚到底等于把
/// 整页几十部作品一条条塞进队列，队列越滚越长、翻得越来越慢。这里在数据
/// 到手时就把标题、作者、标签、简介摘录全部入队，后台按每分钟 9 次的额度
/// 连续发，用户不用滚到底也能等到中文。
void primeKakuyomuTranslations(Iterable<KakuyomuWorkSummary> works) {
  for (final KakuyomuWorkSummary work in works) {
    kakuTranslate(work.title, priority: true);
    kakuTranslate(work.authorName, priority: true);
    if (work.genreLabel.isNotEmpty) {
      kakuTranslate(work.genreLabel, priority: true);
    }
    if (work.introduction.isNotEmpty) {
      kakuTranslate(kakuIntroExcerpt(work.introduction), priority: true);
    }
  }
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