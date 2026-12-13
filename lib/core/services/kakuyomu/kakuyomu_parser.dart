import 'dart:convert';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:quick_write/core/models/kakuyomu_models.dart';

/// kakuyomu 页面解析
///
/// 站点是 Next.js 服务端渲染，列表数据在 `__NEXT_DATA__` 里的 Apollo 规范化
/// 缓存中；章节正文则是普通的 HTML 段落。这里全部做成纯函数，不依赖网络与
/// Flutter，便于单独校验解析结果。
class KakuyomuParser {
  KakuyomuParser._();

  /// 从页面 HTML 里取出 Apollo 规范化缓存
  ///
  /// 缓存是 `{"Work:123": {...}, "UserAccount:456": {...}}` 这种扁平表，
  /// 实体之间用 `{"__ref": "UserAccount:456"}` 互相引用。
  static Map<String, dynamic>? apolloStateOf(String html) {
    if (html.isEmpty) return null;
    final dom.Document document = html_parser.parse(html);
    final dom.Element? script = document.querySelector('script#__NEXT_DATA__');
    final String? raw = script?.text;
    if (raw == null || raw.isEmpty) return null;
    try {
      final Object? decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      final Object? props = decoded['props'];
      if (props is! Map<String, dynamic>) return null;
      final Object? pageProps = props['pageProps'];
      if (pageProps is! Map<String, dynamic>) return null;
      final Object? state = pageProps['__APOLLO_STATE__'];
      if (state is! Map<String, dynamic>) return null;
      return state;
    } catch (_) {
      return null;
    }
  }

  /// 解析列表页（搜索结果、排行榜）里的作品条目
  ///
  /// 按缓存里的实体顺序输出，与页面展示顺序一致；同一作品重复出现时只保留第一个。
  static List<KakuyomuWorkSummary> parseWorkList(String html) {
    final Map<String, dynamic>? state = apolloStateOf(html);
    if (state == null) return const <KakuyomuWorkSummary>[];
    final List<KakuyomuWorkSummary> works = <KakuyomuWorkSummary>[];
    final Set<String> seen = <String>{};
    for (final MapEntry<String, dynamic> entry in state.entries) {
      if (!entry.key.startsWith('Work:')) continue;
      final Object? value = entry.value;
      if (value is! Map<String, dynamic>) continue;
      final KakuyomuWorkSummary? work = _toWorkSummary(state, value, entry.key);
      if (work == null || !seen.add(work.id)) continue;
      works.add(work);
    }
    return works;
  }

  /// 解析章节正文
  ///
  /// 站点把正文按段落放在 `.widget-episodeBody` 里，空段落用 `class="blank"` 标记，
  /// 读音标注放在 `<ruby>` 的 `<rt>` 里。阅读模式按行分段，所以这里一段一行，
  /// 空段落保留为空行。
  static String parseEpisodeBody(String html) {
    if (html.isEmpty) return '';
    final dom.Document document = html_parser.parse(html);
    final dom.Element? body = document.querySelector('.widget-episodeBody');
    if (body == null) return '';
    final List<String> lines = <String>[];
    final List<dom.Element> paragraphs = body.querySelectorAll('p');
    if (paragraphs.isEmpty) {
      final String text = _nodeText(body).trim();
      return text;
    }
    for (final dom.Element paragraph in paragraphs) {
      final String text = _nodeText(paragraph).replaceAll('\u00a0', ' ').trimRight();
      lines.add(text.trim());
    }
    // 去掉首尾多余的空行，中间的空行是作者的分段意图，原样保留
    while (lines.isNotEmpty && lines.first.isEmpty) {
      lines.removeAt(0);
    }
    while (lines.isNotEmpty && lines.last.isEmpty) {
      lines.removeLast();
    }
    return lines.join('\n');
  }

  /// 取实体引用指向的真实对象
  static Map<String, dynamic>? _deref(
    Map<String, dynamic> state,
    Object? value,
  ) {
    if (value is Map<String, dynamic>) {
      final Object? ref = value['__ref'];
      if (ref is String) {
        final Object? target = state[ref];
        return target is Map<String, dynamic> ? target : null;
      }
      return value;
    }
    return null;
  }

  static KakuyomuWorkSummary? _toWorkSummary(
    Map<String, dynamic> state,
    Map<String, dynamic> work,
    String key,
  ) {
    final String id = _asString(work['id']) ?? key.substring('Work:'.length);
    final String title = _asString(work['title']) ?? '';
    if (id.isEmpty || title.isEmpty) return null;
    final Map<String, dynamic>? author = _deref(state, work['author']);
    final String authorName = _asString(author?['activityName']) ??
        _asString(author?['name']) ??
        _asString(work['alternateAuthorName']) ??
        '作者不明';
    return KakuyomuWorkSummary(
      id: id,
      title: title,
      authorName: authorName,
      introduction: _asString(work['introduction']) ?? '',
      episodeCount: _asInt(work['publicEpisodeCount']),
      characterCount: _asInt(work['totalCharacterCount']),
      genreLabel: kakuyomuGenreLabel(_asString(work['genre'])),
      serialStatusLabel: kakuyomuSerialStatusLabel(_asString(work['serialStatus'])),
      updatedAt: _asDateTime(work['lastEpisodePublishedAt']),
    );
  }

  /// 把节点拼成纯文本
  ///
  /// `<rt>`/`<rp>` 是注音，读起来会重复，直接丢掉；`<br>` 视为换行。
  static String _nodeText(dom.Node node) {
    if (node is dom.Text) return node.text;
    if (node is! dom.Element) {
      final List<dom.Node> children = node.nodes;
      final StringBuffer buffer = StringBuffer();
      for (final dom.Node child in children) {
        buffer.write(_nodeText(child));
      }
      return buffer.toString();
    }
    final String? tag = node.localName;
    if (tag == 'rt' || tag == 'rp') return '';
    if (tag == 'br') return '\n';
    final StringBuffer buffer = StringBuffer();
    for (final dom.Node child in node.nodes) {
      buffer.write(_nodeText(child));
    }
    return buffer.toString();
  }

  static String? _asString(Object? value) {
    if (value is String && value.isNotEmpty) return value;
    return null;
  }

  static int _asInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value) ?? 0;
    return 0;
  }

  static DateTime? _asDateTime(Object? value) {
    if (value is! String || value.isEmpty) return null;
    return DateTime.tryParse(value)?.toLocal();
  }
}
