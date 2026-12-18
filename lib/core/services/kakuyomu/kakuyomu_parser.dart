import 'dart:convert';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:yunmeng/core/models/kakuyomu_models.dart';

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
  /// 默认按缓存里的实体顺序输出，与页面展示顺序一致；同一作品重复出现时只保留第一个。
  /// [ranked] 为真时按页面上的排名数字排序并只留下榜作品：榜单页的缓存里除了
  /// 上榜作品，还夹着编辑推荐位等区块的作品，按缓存顺序输出会把没上榜的作品
  /// 也混进榜单。
  static List<KakuyomuWorkSummary> parseWorkList(String html, {bool ranked = false}) {
    final Map<String, dynamic>? state = apolloStateOf(html);
    if (state == null) return const <KakuyomuWorkSummary>[];
    final Map<String, int> ranks = ranked ? parseRankingOrder(html) : const <String, int>{};
    final List<KakuyomuWorkSummary> works = <KakuyomuWorkSummary>[];
    final Set<String> seen = <String>{};
    for (final MapEntry<String, dynamic> entry in state.entries) {
      if (!entry.key.startsWith('Work:')) continue;
      final Object? value = entry.value;
      if (value is! Map<String, dynamic>) continue;
      final String keyId = entry.key.substring('Work:'.length);
      final int? rank = ranks[keyId];
      if (ranks.isNotEmpty && rank == null) continue;
      final KakuyomuWorkSummary? work = _toWorkSummary(state, value, entry.key, rank: rank);
      if (work == null || !seen.add(work.id)) continue;
      works.add(work);
    }
    if (ranks.isNotEmpty) {
      works.sort((KakuyomuWorkSummary a, KakuyomuWorkSummary b) =>
          (a.rank ?? 1 << 30).compareTo(b.rank ?? 1 << 30));
    }
    return works;
  }

  /// 解析榜单页的名次：作品 ID → 名次
  ///
  /// 名次数字在每条榜单条目的 `RankingWorkBox_rank` 容器里，作品链接在同一
  /// 条目的兄弟容器里。页面上的作品链接还有导航、推荐位等来源，只能按
  /// 「名次容器 → 同条目内的作品链接」这样成对取，不能全局扫链接顺序。
  static Map<String, int> parseRankingOrder(String html) {
    final Map<String, int> ranks = <String, int>{};
    if (html.isEmpty) return ranks;
    final dom.Document document = html_parser.parse(html);
    final List<dom.Element> marks =
        document.querySelectorAll('[class*="RankingWorkBox_rank"]');
    for (final dom.Element mark in marks) {
      final int? rank = int.tryParse(mark.text.trim());
      if (rank == null) continue;
      final String? id = _rankedWorkIdOf(mark);
      if (id == null || ranks.containsKey(id)) continue;
      ranks[id] = rank;
    }
    return ranks;
  }

  /// 从名次容器往上找同一条榜单条目里的作品链接
  ///
  /// 条目内容容器开头是评论推荐位（`RankingWorkBox_reviews`），里面 EyeCatch
  /// 的链接指向评论者自己的作品，条目真正的作品在后面的 `RankingWorkBox_workCard`
  /// 里。取条目内第一个 /works/ 链接会把名次整体错配到推荐位上的那本书，
  /// 所以只在作品卡片里取。
  ///
  /// 名次容器与作品卡片是兄弟节点，往上翻几层就能覆盖：
  /// 名次与内容同层，或名次包在更内层的布局容器里。
  static String? _rankedWorkIdOf(dom.Element mark) {
    dom.Element? node = mark.parent;
    for (int depth = 0; depth < 4 && node != null; depth++) {
      // 只在「这一层恰好只有一张作品卡片」时取值：升到列表层会出现上百张，
      // 那时取第一个必然错配到榜首那本，继续往上翻即可
      final List<dom.Element> cards =
          node.querySelectorAll('[class*="RankingWorkBox_workCard"]');
      if (cards.length == 1) {
        final String? id = _workIdOf(
          cards.first.querySelector('a[href^="/works/"]')?.attributes['href'],
        );
        if (id != null) return id;
      }
      node = node.parent;
    }
    return null;
  }

  static String? _workIdOf(String? href) {
    if (href == null) return null;
    final RegExpMatch? match = RegExp(r'^/works/(\d+)').firstMatch(href);
    return match?.group(1);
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
    String key, {
    int? rank,
  }) {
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
      rank: rank,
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
