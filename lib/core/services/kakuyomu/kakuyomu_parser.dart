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

  /// 页面 pageProps
  ///
  /// 书籍化作品挂在 props.pageProps 上，不在 Apollo 缓存里，这里单独取一层。
  static Map<String, dynamic>? pagePropsOf(String html) {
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
      return pageProps is Map<String, dynamic> ? pageProps : null;
    } catch (_) {
      return null;
    }
  }

  /// 书籍化作品列表
  ///
  /// 站点把这一页的数据整块放在 pageProps.mediaFranchisedWorks 里，封面在
  /// thumbnail.src（webp / jpg 都在同一字段），分页信息在 pagerProps。
  static KakuyomuPublicationFeed parsePublicationList(String html, {int page = 1}) {
    final Map<String, dynamic>? pageProps = pagePropsOf(html);
    if (pageProps == null) {
      return KakuyomuPublicationFeed(
        publications: const <KakuyomuPublicationSummary>[],
        page: page,
        totalCount: 0,
        hasNextPage: false,
      );
    }
    final List<KakuyomuPublicationSummary> publications =
        <KakuyomuPublicationSummary>[];
    final Set<String> seen = <String>{};
    final Object? rawList = pageProps['mediaFranchisedWorks'];
    if (rawList is List) {
      for (final Object? entry in rawList) {
        final KakuyomuPublicationSummary? publication = _toPublication(entry);
        if (publication == null || !seen.add(publication.slug)) continue;
        publications.add(publication);
      }
    }
    int totalCount = publications.length;
    int currentPage = page;
    bool hasNextPage = false;
    final Object? pager = pageProps['pagerProps'];
    if (pager is Map<String, dynamic>) {
      totalCount = _asInt(pager['totalCount']);
      final int sitePage = _asInt(pager['currentPage']);
      if (sitePage > 0) currentPage = sitePage;
      final Object? info = pager['pageInfo'];
      if (info is Map<String, dynamic>) {
        hasNextPage = info['hasNextPage'] == true;
      }
    }
    return KakuyomuPublicationFeed(
      publications: publications,
      page: currentPage,
      totalCount: totalCount,
      hasNextPage: hasNextPage,
    );
  }

  /// 书籍化作品详情
  ///
  /// 同一份数据站点放了两个位置：详情页在 pageProps.query.mediaFranchisedWorkV2，
  /// 直接请求时也可能平铺在 pageProps 上，两处都认。
  static KakuyomuPublicationDetail? parsePublicationDetail(String html) {
    final Map<String, dynamic>? pageProps = pagePropsOf(html);
    if (pageProps == null) return null;
    Map<String, dynamic>? work;
    final Object? query = pageProps['query'];
    if (query is Map<String, dynamic>) {
      final Object? nested = query['mediaFranchisedWorkV2'];
      if (nested is Map<String, dynamic>) work = nested;
    }
    if (work == null) {
      final Object? flat = pageProps['mediaFranchisedWorkV2'];
      if (flat is Map<String, dynamic>) work = flat;
    }
    if (work == null) return null;

    final String id = _asString(work['id']) ?? '';
    final String slug = _asString(work['slug']) ?? '';
    final String title = _asString(work['title']) ?? '無題';
    if (id.isEmpty && slug.isEmpty) return null;

    // 原作：works 里带 title 的那一项就是 kakuyomu 上的连载作品，
    // 「単行本」这类条目只有 name 没有 title，跳过
    String sourceWorkId = '';
    String sourceWorkTitle = '';
    String sourceWorkAuthorName = '';
    int sourceWorkEpisodeCount = 0;
    final Object? works = work['works'];
    if (works is List) {
      for (final Object? entry in works) {
        if (entry is! Map<String, dynamic>) continue;
        final String? workId = _asString(entry['id']);
        final String? workTitle = _asString(entry['title']);
        if (workId == null || workTitle == null) continue;
        sourceWorkId = workId;
        sourceWorkTitle = workTitle;
        final Object? author = entry['author'];
        if (author is Map<String, dynamic>) {
          sourceWorkAuthorName =
              _asString(author['activityName']) ?? _asString(author['name']) ?? '';
        }
        sourceWorkEpisodeCount = _asInt(entry['publicEpisodeCount']);
        break;
      }
    }

    String coverUrl = '';
    final Object? thumbnail = work['thumbnail'];
    if (thumbnail is Map<String, dynamic>) {
      coverUrl = _asString(thumbnail['src']) ?? '';
    }

    // 相关书籍：结构与列表条目一致，去掉自己和重复项后留前 12 条
    final List<KakuyomuPublicationSummary> related =
        <KakuyomuPublicationSummary>[];
    final Object? relatedRaw = work['relatedMediaFranchisedWorksV2'];
    if (relatedRaw is List) {
      for (final Object? entry in relatedRaw) {
        final KakuyomuPublicationSummary? item = _toPublication(entry);
        if (item == null || item.slug == slug) continue;
        if (related.any(
          (KakuyomuPublicationSummary known) => known.slug == item.slug,
        )) {
          continue;
        }
        related.add(item);
        if (related.length >= 12) break;
      }
    }

    // 书目信息：出版社只给代码，レーベル 在 label.name 里
    String labelName = '';
    final Object? label = work['label'];
    if (label is Map<String, dynamic>) {
      labelName = _asString(label['name']) ?? '';
    }

    return KakuyomuPublicationDetail(
      id: id,
      slug: slug,
      kind: kakuyomuPublicationKindOf(work['kind']),
      title: title,
      catchphrase: _asString(work['catchphrase']) ?? '',
      introduction: _asString(work['introduction']) ?? '',
      coverUrl: coverUrl,
      coverBackgroundColor: _asString(work['coverBackgroundColor']) ?? '',
      authors: _publicationAuthorsOf(work['authors']),
      sourceWorkId: sourceWorkId,
      sourceWorkTitle: sourceWorkTitle,
      sourceWorkAuthorName: sourceWorkAuthorName,
      sourceWorkEpisodeCount: sourceWorkEpisodeCount,
      publisher: _asString(work['publisher']) ?? '',
      releasedAt: _asString(work['releasedAt']) ?? '',
      labelName: labelName,
      bookFormat: _asString(work['bookFormat']) ?? '',
      isbn: _asString(work['isbn']) ?? '',
      priceTag: _asString(work['priceTag']) ?? '',
      relatedPublications: related,
    );
  }

  /// 列表条目：slug 与标题缺一不可，封面缺了保留空串由界面兜底
  static KakuyomuPublicationSummary? _toPublication(Object? entry) {
    if (entry is! Map<String, dynamic>) return null;
    final String? slug = _asString(entry['slug']);
    final String? title = _asString(entry['title']);
    if (slug == null || title == null) return null;
    String coverUrl = '';
    final Object? thumbnail = entry['thumbnail'];
    if (thumbnail is Map<String, dynamic>) {
      coverUrl = _asString(thumbnail['src']) ?? '';
    }
    return KakuyomuPublicationSummary(
      id: _asString(entry['id']) ?? slug,
      slug: slug,
      kind: kakuyomuPublicationKindOf(entry['kind']),
      title: title,
      catchphrase: _asString(entry['catchphrase']) ?? '',
      coverUrl: coverUrl,
      authors: _publicationAuthorsOf(entry['authors']),
      releasedAt: _asString(entry['releasedAt']) ?? '',
    );
  }

  /// 作品页顶部那块「書籍化情報」
  ///
  /// 这块只出现在页面 HTML 的 Apollo 缓存里：Work 实体带 hasPublication 与
  /// publicMediaFranchisedWorks 的引用，实体本身的字段形状和书籍化列表一致，
  /// 直接复用 [_toPublication]。没出过书的作品返回空列表。
  static List<KakuyomuPublicationSummary> parseWorkPublications(
    String html, {
    String workId = '',
  }) {
    final Map<String, dynamic>? state = apolloStateOf(html);
    if (state == null) return const <KakuyomuPublicationSummary>[];
    Map<String, dynamic>? work;
    if (workId.isNotEmpty) {
      final Object? exact = state['Work:' + workId];
      if (exact is Map<String, dynamic>) work = exact;
    }
    if (work == null) {
      // 页面里只有一部作品时按类型兜底取
      for (final MapEntry<String, dynamic> entry in state.entries) {
        if (!entry.key.startsWith('Work:')) continue;
        final Object? value = entry.value;
        if (value is Map<String, dynamic> && value['hasPublication'] == true) {
          work = value;
          break;
        }
      }
    }
    if (work == null) return const <KakuyomuPublicationSummary>[];
    final Object? paged = work['publicMediaFranchisedWorks'];
    if (paged is! Map<String, dynamic>) {
      return const <KakuyomuPublicationSummary>[];
    }
    final Object? nodes = paged['nodes'];
    if (nodes is! List) return const <KakuyomuPublicationSummary>[];
    final List<KakuyomuPublicationSummary> publications =
        <KakuyomuPublicationSummary>[];
    final Set<String> seen = <String>{};
    for (final Object? node in nodes) {
      final Map<String, dynamic>? entity = _deref(state, node);
      final KakuyomuPublicationSummary? publication = _toPublication(entity);
      if (publication == null || !seen.add(publication.slug)) continue;
      publications.add(publication);
    }
    return publications;
  }

  /// 作者列表：列表页只有姓名，详情页多一个担当
  /// 作者作品每页条数（站点 /users/{screenName}/works 固定 50 部）
  static const int authorWorksPageSize = 50;

  /// 解析作者的作品列表页
  ///
  /// 页面把作者账号与作品都放进 Apollo 缓存，作品用 author 的 __ref 指回作者；
  /// 展示顺序另从页面的 /works/{id} 锚点取，缓存里的实体顺序不保证是站点顺序。
  /// 取不到作者账号时返回 null，交给界面走错误态。
  static KakuyomuAuthorWorks? parseAuthorWorks(
    String html, {
    int page = 1,
    String fallbackScreenName = '',
  }) {
    final Map<String, dynamic>? state = apolloStateOf(html);
    if (state == null) return null;

    // 页面顶部那位作者是缓存里唯一带 totalPublicWorks 的账号实体
    Map<String, dynamic>? profile;
    for (final Object? value in state.values) {
      if (value is! Map<String, dynamic>) continue;
      if (_asString(value['__typename']) != 'UserAccount') continue;
      if (_asInt(value['totalPublicWorks']) == null) continue;
      profile = value;
      break;
    }

    final String authorKey = _asString(profile?['id']) ?? '';
    final String screenName = _asString(profile?['name']) ?? fallbackScreenName;
    final String activityName =
        _asString(profile?['activityName']) ?? _asString(profile?['name']) ?? '';
    final int totalWorks = _asInt(profile?['totalPublicWorks']) ?? 0;

    final Map<String, Map<String, dynamic>> byId = <String, Map<String, dynamic>>{};
    for (final MapEntry<String, dynamic> entry in state.entries) {
      if (!entry.key.startsWith('Work:')) continue;
      final Object? value = entry.value;
      if (value is! Map<String, dynamic>) continue;
      if (authorKey.isNotEmpty) {
        final Object? author = value['author'];
        final String? ref =
            author is Map<String, dynamic> ? _asString(author['__ref']) : null;
        // 同一位作者的主页也可能夹着别人的作品（联动、选集），按 ref 过滤掉
        if (ref != 'UserAccount:' + authorKey) continue;
      }
      final String id = _asString(value['id']) ?? entry.key.replaceFirst('Work:', '');
      byId[id] = value;
    }
    if (byId.isEmpty) return null;

    final List<String> ordered = <String>[];
    final dom.Document document = html_parser.parse(html);
    for (final dom.Element anchor in document.querySelectorAll('a[href^="/works/"]')) {
      final String? id = _workIdOf(anchor.attributes['href']);
      if (id == null || !byId.containsKey(id) || ordered.contains(id)) continue;
      ordered.add(id);
    }
    for (final String id in byId.keys) {
      if (!ordered.contains(id)) ordered.add(id);
    }

    final List<KakuyomuAuthorWork> works = <KakuyomuAuthorWork>[];
    for (final String id in ordered) {
      final KakuyomuAuthorWork? work = _toAuthorWork(id, byId[id]!);
      if (work != null) works.add(work);
    }

    return KakuyomuAuthorWorks(
      screenName: screenName,
      activityName: activityName,
      totalWorks: totalWorks,
      works: works,
      page: page,
      hasNextPage: totalWorks > 0 && page * authorWorksPageSize < totalWorks,
    );
  }

  static KakuyomuAuthorWork? _toAuthorWork(String id, Map<String, dynamic> work) {
    final String title = (_asString(work['title']) ?? '').trim();
    if (title.isEmpty) return null;
    return KakuyomuAuthorWork(
      id: id,
      title: title,
      catchphrase: _asString(work['catchphrase']) ?? '',
      genreLabel: kakuyomuGenreLabel(_asString(work['genre'])),
      serialStatusLabel: kakuyomuSerialStatusLabel(_asString(work['serialStatus'])),
      episodeCount: _asInt(work['publicEpisodeCount']) ?? 0,
      characterCount: _asInt(work['totalCharacterCount']) ?? 0,
      publicationSlug: _publicationSlugOf(_asString(work['publicationEntryPath'])),
      updatedAt: _asDateTime(work['lastEpisodePublishedAt']),
    );
  }

  /// /publication/entry/{slug} 取最后一段，没有书籍化时为空
  static String _publicationSlugOf(String? path) {
    final String value = (path ?? '').trim();
    if (value.isEmpty) return '';
    final List<String> parts = value.split('/');
    return parts.isEmpty ? '' : parts.last.trim();
  }

  static List<KakuyomuPublicationAuthor> _publicationAuthorsOf(Object? authors) {
    if (authors is! List) return const <KakuyomuPublicationAuthor>[];
    final List<KakuyomuPublicationAuthor> result = <KakuyomuPublicationAuthor>[];
    for (final Object? entry in authors) {
      if (entry is! Map<String, dynamic>) continue;
      final String? name = _asString(entry['name']);
      if (name == null) continue;
      result.add(
        KakuyomuPublicationAuthor(
          name: name,
          role: _asString(entry['role']) ?? '',
          url: _asString(entry['url']) ?? '',
        ),
      );
    }
    return result;
  }
  /// 赛事总览（/contests）
  ///
  /// 页面把赛事分成两段：開催中在 #inSelectionContests，結果発表在
  /// #closedContestsList，两段卡片结构一样，只是已结束的多一行结果发表日期。
  /// 段内没有翻页。
  static KakuyomuContestFeed parseContestFeed(String html) {
    if (html.isEmpty) {
      return const KakuyomuContestFeed(
        opened: <KakuyomuContestSummary>[],
        closed: <KakuyomuContestSummary>[],
      );
    }
    final dom.Document document = html_parser.parse(html);
    return KakuyomuContestFeed(
      opened: _contestUnitsOf(
        document.querySelectorAll('#inSelectionContests .widget-contestUnit'),
        closed: false,
      ),
      closed: _contestUnitsOf(
        document.querySelectorAll('#closedContestsList .widget-contestUnit'),
        closed: true,
      ),
    );
  }

  static List<KakuyomuContestSummary> _contestUnitsOf(
    List<dom.Element> units, {
    required bool closed,
  }) {
    final List<KakuyomuContestSummary> result = <KakuyomuContestSummary>[];
    final Set<String> seen = <String>{};
    for (final dom.Element unit in units) {
      final KakuyomuContestSummary? contest = _toContest(unit, closed: closed);
      if (contest == null || !seen.add(contest.slug)) {
        continue;
      }
      result.add(contest);
    }
    return result;
  }

  static KakuyomuContestSummary? _toContest(
    dom.Element unit, {
    required bool closed,
  }) {
    final String slug = _contestSlugOf(_metaContentOf(unit, 'location'));
    if (slug.isEmpty) {
      return null;
    }
    final String metaTitle = _metaContentOf(unit, 'name');
    final String title = metaTitle.isNotEmpty
        ? metaTitle
        : _elementText(unit.querySelector('.widget-contestUnit-title'));
    if (title.isEmpty) {
      return null;
    }
    final List<String> statusLabels = <String>[];
    final List<dom.Element> labelNodes = unit.querySelectorAll(
      '.widget-eventStatusLabel-inApplication, .widget-eventStatusLabel-inSelection',
    );
    for (final dom.Element label in labelNodes) {
      final String text = _elementText(label);
      if (text.isNotEmpty) {
        statusLabels.add(text);
      }
    }
    return KakuyomuContestSummary(
      slug: slug,
      title: title,
      catchphrase:
          _elementText(unit.querySelector('.widget-contestUnit-message-catchphrase')),
      description: _metaContentOf(unit, 'description'),
      coverUrl: _imageSourceOf(unit.querySelector('img[itemprop="image"]')),
      workCount: _countOf(
        _elementText(unit.querySelector('.widget-contestUnit-appliedWorkCount-count')),
      ),
      statusLabels: statusLabels,
      closedNote: _elementText(unit.querySelector('.widget-contestUnit-closedAt')),
      closed: closed,
    );
  }

  /// 赛事作品榜
  ///
  /// 这一页不是 Next.js 的数据页，作品条目就是普通 HTML：名次在
  /// widget-workBox-rank，书名在标题链接的 title 属性里（页面文本会被省略号
  /// 截断），参赛宣传语在 widget-workBox-catchphrase。部門与排序是两个下拉，
  /// 每页固定 100 个名次。
  static KakuyomuContestWorkFeed parseContestWorks(
    String html, {
    String slug = '',
    int page = 1,
  }) {
    if (html.isEmpty) {
      return KakuyomuContestWorkFeed(
        slug: slug,
        title: '',
        categories: <KakuyomuContestCategory>[],
        works: <KakuyomuContestWork>[],
        page: page,
        hasNextPage: false,
      );
    }
    final dom.Document document = html_parser.parse(html);
    final List<KakuyomuContestWork> works = <KakuyomuContestWork>[];
    final Set<String> seen = <String>{};
    int lastRank = 0;
    // 名次表都挂在 #appliedWorksList 里，先按容器取，取不到再退回全页
    List<dom.Element> boxes =
        document.querySelectorAll('#appliedWorksList .widget-workBox');
    if (boxes.isEmpty) {
      boxes = document.querySelectorAll('.widget-workBox');
    }
    for (final dom.Element box in boxes) {
      final dom.Element? link =
          box.querySelector('.widget-workBox-work .widget-workBox-titleLabel');
      if (link == null) {
        continue;
      }
      final String? id = _workIdOf(link.attributes['href']);
      if (id == null || !seen.add(id)) {
        continue;
      }
      final String rawTitle = _attributeOf(link, 'title');
      final String title = rawTitle.isNotEmpty ? rawTitle : _elementText(link);
      if (title.isEmpty) {
        continue;
      }
      final int rank =
          int.tryParse(_elementText(box.querySelector('.widget-workBox-rank'))) ??
              (lastRank + 1);
      lastRank = rank;
      final dom.Element? authorLink =
          box.querySelector('.widget-workBox-authorLabel');
      works.add(
        KakuyomuContestWork(
          id: id,
          title: title,
          authorName: _elementText(authorLink),
          authorScreenName: _userScreenNameOf(authorLink?.attributes['href']),
          catchphrase:
              _elementText(box.querySelector('.widget-workBox-catchphrase-title')),
          reviewPoints: _elementText(box.querySelector('.widget-work-reviewPoints')),
          genreLabel: _elementText(box.querySelector('.widget-workBox-genre')),
          statusLabel: _elementText(box.querySelector('.widget-workBox-statusLabel')),
          episodeCount: _countOf(
            _elementText(box.querySelector('.widget-workBox-episodeCount')),
          ),
          rank: rank,
          updatedAt: _dateTimeOf(box.querySelector('time[itemprop="dateModified"]')),
        ),
      );
    }
    return KakuyomuContestWorkFeed(
      slug: slug,
      title: _contestTitleOf(document),
      categories: _contestCategoriesOf(document),
      works: works,
      page: page,
      hasNextPage: document.querySelector('.widget-pagerNext') != null,
      workCount: _countOf(
        _elementText(document.querySelector('#contestHeader-appliedWorkCount-count')),
      ),
    );
  }

  /// 部門选项
  ///
  /// 站点把部門做成页签而不是下拉：#filter-categories 里是一串 li > a，
  /// 地址带 contest_category_number=N，総合 那一项不带参数记成 0，
  /// 当前所在部門的 li 挂 isActive。页签顺序就是编号顺序。
  static List<KakuyomuContestCategory> _contestCategoriesOf(dom.Document document) {
    final List<KakuyomuContestCategory> categories = <KakuyomuContestCategory>[];
    for (final dom.Element anchor
        in document.querySelectorAll('#filter-categories ul li a')) {
      final String label = _elementText(anchor);
      if (label.isEmpty) {
        continue;
      }
      final int number = _categoryNumberOf(_attributeOf(anchor, 'href'));
      bool duplicated = false;
      for (final KakuyomuContestCategory existing in categories) {
        if (existing.number == number) {
          duplicated = true;
          break;
        }
      }
      if (duplicated) {
        continue;
      }
      categories.add(KakuyomuContestCategory(number: number, label: label));
    }
    if (categories.isEmpty) {
      categories.add(const KakuyomuContestCategory(number: 0, label: '総合'));
    }
    categories.sort(
      (KakuyomuContestCategory a, KakuyomuContestCategory b) =>
          a.number.compareTo(b.number),
    );
    return categories;
  }

  static int _categoryNumberOf(String value) {
    if (value.isEmpty) {
      return 0;
    }
    const String key = 'contest_category_number=';
    final int index = value.indexOf(key);
    if (index < 0) {
      return 0;
    }
    final String rest = value.substring(index + key.length);
    final RegExpMatch? match = RegExp(r'^\d+').firstMatch(rest);
    if (match == null) {
      return 0;
    }
    return int.tryParse(match.group(0) ?? '') ?? 0;
  }

  static String _contestTitleOf(dom.Document document) {
    final String header = _elementText(document.querySelector('#contestHeader-title'));
    if (header.isNotEmpty) {
      return header;
    }
    String title = _elementText(document.querySelector('title'));
    if (title.isEmpty) {
      return '';
    }
    // 页面标题形如「カクヨムコンテスト12 週間ランキング - カクヨム」，只留赛事名
    final int dash = title.lastIndexOf(' - ');
    if (dash > 0) {
      title = title.substring(0, dash);
    }
    for (final String suffix in <String>[' 週間ランキング', ' 新着順']) {
      if (title.endsWith(suffix)) {
        title = title.substring(0, title.length - suffix.length);
      }
    }
    return title.trim();
  }

  static String _elementText(dom.Element? element) {
    if (element == null) {
      return '';
    }
    return _nodeText(element).replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static String _attributeOf(dom.Element element, String name) {
    return (element.attributes[name] ?? '').trim();
  }

  static String _metaContentOf(dom.Element scope, String property) {
    final dom.Element? meta = scope.querySelector('meta[itemprop="$property"]');
    if (meta == null) {
      return '';
    }
    return (meta.attributes['content'] ?? '').trim();
  }

  static String _imageSourceOf(dom.Element? image) {
    if (image == null) {
      return '';
    }
    final String src = (image.attributes['src'] ?? '').trim();
    if (src.isNotEmpty) {
      return src;
    }
    return (image.attributes['data-original'] ?? '').trim();
  }

  static int _countOf(String text) {
    if (text.isEmpty) {
      return 0;
    }
    return int.tryParse(text.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
  }

  static String _contestSlugOf(String url) {
    if (url.isEmpty) {
      return '';
    }
    const String key = '/contests/';
    final int index = url.indexOf(key);
    if (index < 0) {
      return '';
    }
    String rest = url.substring(index + key.length);
    final int query = rest.indexOf('?');
    if (query >= 0) {
      rest = rest.substring(0, query);
    }
    final int slash = rest.indexOf('/');
    if (slash >= 0) {
      rest = rest.substring(0, slash);
    }
    return rest.trim();
  }

  static String _userScreenNameOf(String? href) {
    if (href == null || href.isEmpty) {
      return '';
    }
    const String key = '/users/';
    final int index = href.indexOf(key);
    if (index < 0) {
      return '';
    }
    return href.substring(index + key.length).trim();
  }

  static DateTime? _dateTimeOf(dom.Element? element) {
    if (element == null) {
      return null;
    }
    final String raw = (element.attributes['datetime'] ?? '').trim();
    if (raw.isEmpty) {
      return null;
    }
    return DateTime.tryParse(raw)?.toLocal();
  }
}
