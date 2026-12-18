// kakuyomu 小说站的数据模型
//
// 站点的 SSR 页面把数据以 Apollo 规范化缓存（__APOLLO_STATE__）内联在
// `__NEXT_DATA__` 里，作品详情与章节目录则取自站点的 GraphQL 端点。
// 这里只保留阅读流程真正用得到的字段。

/// 作品题材的显示文案
///
/// 站点返回的是大写下划线的枚举值，未知值原样展示，避免新题材被吞掉。
String kakuyomuGenreLabel(String? genre) {
  if (genre == null || genre.isEmpty) return '未分类';
  switch (genre) {
    case 'FANTASY':
      return 'ファンタジー';
    case 'ROMANCE':
      return '恋愛';
    case 'DRAMA':
      return 'ドラマ';
    case 'MYSTERY':
      return 'ミステリー';
    case 'HORROR':
      return 'ホラー';
    case 'SF':
      return 'SF';
    case 'ACTION':
      return 'アクション';
    case 'COMEDY':
      return 'コメディ';
    case 'HISTORICAL':
      return '歴史・時代';
    case 'NONFICTION':
      return 'ノンフィクション';
    case 'ESSAY':
      return 'エッセイ';
    case 'POETRY':
      return '詩';
    case 'OTHER':
      return 'その他';
    default:
      return genre;
  }
}

/// 连载状态的显示文案
String kakuyomuSerialStatusLabel(String? status) {
  if (status == null || status.isEmpty) return '状態不明';
  switch (status) {
    case 'RUNNING':
      return '連載中';
    case 'COMPLETED':
      return '完結';
    case 'SUSPENDED':
      return '休載中';
    case 'CLOSED':
      return '公開終了';
    default:
      return status;
  }
}

/// 列表页里的作品条目
class KakuyomuWorkSummary {
  const KakuyomuWorkSummary({
    required this.id,
    required this.title,
    required this.authorName,
    required this.introduction,
    required this.episodeCount,
    required this.characterCount,
    required this.genreLabel,
    required this.serialStatusLabel,
    this.updatedAt,
    this.rank,
  });

  final String id;
  final String title;
  final String authorName;
  final String introduction;
  final int episodeCount;
  final int characterCount;
  final String genreLabel;
  final String serialStatusLabel;
  final DateTime? updatedAt;

  /// 榜单名次，来自榜单页条目上的排名数字
  ///
  /// 搜索结果没有名次，为 null；榜单第 2 页起名次接着往下排（101、102…）。
  final int? rank;

  /// 简介压成单行，供列表展示
  String get briefIntroduction {
    final String collapsed = introduction.replaceAll(RegExp(r'\s+'), ' ').trim();
    return collapsed;
  }
}

/// 作品里的一话
class KakuyomuEpisode {
  const KakuyomuEpisode({
    required this.id,
    required this.title,
    this.publishedAt,
  });

  final String id;
  final String title;
  final DateTime? publishedAt;
}

/// 目录里的一章
///
/// 站点把目录分成若干组，每组挂一个 chapter；本作没有分章时只有一组、
/// [title] 为 null，界面上不显示分组标题。
class KakuyomuChapterGroup {
  const KakuyomuChapterGroup({required this.title, required this.episodes});

  final String? title;
  final List<KakuyomuEpisode> episodes;

  int get length => episodes.length;
}

/// 作品详情（含完整章节目录）
class KakuyomuWorkDetail {
  const KakuyomuWorkDetail({
    required this.id,
    required this.title,
    required this.authorName,
    required this.catchphrase,
    required this.introduction,
    required this.genreLabel,
    required this.serialStatusLabel,
    required this.episodeCount,
    required this.characterCount,
    required this.episodes,
    required this.chapters,
    required this.tags,
    this.updatedAt,
  });

  final String id;
  final String title;
  final String authorName;
  final String catchphrase;
  final String introduction;
  final String genreLabel;
  final String serialStatusLabel;
  final int episodeCount;
  final int characterCount;
  final List<KakuyomuEpisode> episodes;

  /// 目录的章节分组，顺序与站点一致；没分章时只有一组且标题为 null
  ///
  /// [episodes] 是各组按顺序摊平后的结果，阅读进度只用扁平下标，
  /// 章节分组只用于目录展示。
  final List<KakuyomuChapterGroup> chapters;

  /// 作品标签，站点给的原文标签（日文），数量不定，可能为空
  final List<String> tags;
  final DateTime? updatedAt;
}

/// 列表页的一页数据
class KakuyomuFeedPage {
  const KakuyomuFeedPage({
    required this.works,
    required this.page,
    required this.hasNextPage,
  });

  final List<KakuyomuWorkSummary> works;
  final int page;
  final bool hasNextPage;
}

/// 站点访问失败的统一异常
///
/// 网络层不把 dio 的原始异常抛给界面，界面只展示这里的友好文案。
class KakuyomuException implements Exception {
  const KakuyomuException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 排行榜的统计周期，对应站点 /rankings/{题材}/{周期} 的路径段
enum KakuyomuRankingPeriod {
  daily('daily', '日間'),
  weekly('weekly', '週間'),
  monthly('monthly', '月間');

  const KakuyomuRankingPeriod(this.value, this.label);

  /// 站点路径段
  final String value;

  /// 界面文案
  final String label;
}

/// 排行榜的题材，对应站点 /rankings/{题材}/{周期} 的路径段
///
/// 站点把题材放在路径里而不是查询参数，取值按站点实际可访问的路径收集。
enum KakuyomuRankingGenre {
  all('all', '総合'),
  romance('romance', '恋愛'),
  fantasy('fantasy', 'ファンタジー'),
  drama('drama', 'ドラマ'),
  mystery('mystery', 'ミステリー'),
  horror('horror', 'ホラー'),
  sf('sf', 'SF'),
  action('action', 'アクション'),
  loveStory('love_story', 'ラブストーリー'),
  history('history', '歴史'),
  nonfiction('nonfiction', 'ノンフィクション');

  const KakuyomuRankingGenre(this.value, this.label);

  final String value;
  final String label;
}

/// 排行榜的作品篇幅，对应 work_variation 查询参数
enum KakuyomuRankingLength {
  long('long', '長編'),
  short('short', '短編');

  const KakuyomuRankingLength(this.value, this.label);

  final String value;
  final String label;
}

/// 搜索结果排序，对应搜索页的 order 查询参数
///
/// [relevance] 是站点的默认排序，不加 order 参数。
enum KakuyomuSearchOrder {
  relevance('', '相关度'),
  newest('new', '新着'),
  popular('popular', '人気');

  const KakuyomuSearchOrder(this.value, this.label);

  final String value;
  final String label;
}

/// 书籍化作品的介质类型
///
/// 站点在列表和详情里给的是 [value]（NOVEL / COMIC / MOVIE），界面只显示中文标签；
/// 站点以后加了新类型也不会解析失败，统一落到 [other]。
enum KakuyomuPublicationKind {
  novel('NOVEL', '小说'),
  comic('COMIC', '漫画'),
  movie('MOVIE', '影像'),
  other('OTHER', '书籍');

  const KakuyomuPublicationKind(this.value, this.label);

  final String value;
  final String label;
}

/// 站点给的介质类型串转枚举，认不出的按 [KakuyomuPublicationKind.other] 处理
KakuyomuPublicationKind kakuyomuPublicationKindOf(Object? value) {
  final String text = (value ?? '').toString().trim().toUpperCase();
  for (final KakuyomuPublicationKind kind in KakuyomuPublicationKind.values) {
    if (kind.value == text) return kind;
  }
  return KakuyomuPublicationKind.other;
}

/// 书籍化作品的分类
///
/// 分类直接对应站点的 /publication/category/{value} 页面。[japaneseLabel] 是站点
/// 给这个分类起的日文名，[label] 是界面上的中文名。影像化不属于题材轴，站点把它
/// 放在同一个入口下，这里一并列出来。
enum KakuyomuPublicationGenre {
  fantasy('fantasy', '异世界幻想', '異世界ファンタジー'),
  action('action', '现代幻想', '現代ファンタジー'),
  sf('sf', '科幻', 'SF'),
  loveStory('love_story', '恋爱', '恋愛'),
  romance('romance', '恋爱喜剧', 'ラブコメ'),
  drama('drama', '现代剧情', '現代ドラマ'),
  horror('horror', '恐怖', 'ホラー'),
  mystery('mystery', '悬疑', 'ミステリー'),
  movie('movie', '影像化', '映像');

  const KakuyomuPublicationGenre(this.value, this.label, this.japaneseLabel);

  final String value;
  final String label;
  final String japaneseLabel;
}

/// 书籍化作品的作者或绘师
class KakuyomuPublicationAuthor {
  const KakuyomuPublicationAuthor({
    required this.name,
    this.role = '',
    this.url = '',
  });

  final String name;

  /// 担当：著 / 画 / 原作 / 漫画，站点没给时为空
  final String role;

  /// 作者在站点的主页，没有时为空
  final String url;
}

/// 书籍化作品的列表条目
class KakuyomuPublicationSummary {
  const KakuyomuPublicationSummary({
    required this.id,
    required this.slug,
    required this.kind,
    required this.title,
    required this.catchphrase,
    required this.coverUrl,
    required this.authors,
  });

  final String id;

  /// 详情页路径里的编号（ISBN 一类的数字串）
  final String slug;
  final KakuyomuPublicationKind kind;
  final String title;
  final String catchphrase;

  /// 站点 CDN 上的封面地址，可能为空
  final String coverUrl;
  final List<KakuyomuPublicationAuthor> authors;

  /// 作者行：带担当，多作者用斜杠隔开
  String get authorsText {
    if (authors.isEmpty) return '';
    return authors
        .map(
          (KakuyomuPublicationAuthor author) => author.role.isEmpty
              ? author.name
              : '${author.name}（${author.role}）',
        )
        .join(' / ');
  }
}

/// 书籍化作品的一页数据
class KakuyomuPublicationFeed {
  const KakuyomuPublicationFeed({
    required this.publications,
    required this.page,
    required this.totalCount,
    required this.hasNextPage,
  });

  final List<KakuyomuPublicationSummary> publications;
  final int page;

  /// 站点给出的该分类总数，列表只翻到已经加载的条数
  final int totalCount;
  final bool hasNextPage;
}

/// 一个购买渠道
///
/// 站点给的 [label] 是店铺展示名，[url] 是带追踪参数的购买链接，[logoUrl] 是店铺
/// 横幅图，个别店铺没有图。
class KakuyomuPublicationRetailer {
  const KakuyomuPublicationRetailer({
    required this.label,
    required this.url,
    this.logoUrl = '',
  });

  final String label;
  final String url;
  final String logoUrl;

  bool get isValid => label.isNotEmpty && url.isNotEmpty;
  bool get hasLogo => logoUrl.isNotEmpty;
}

/// 站点给的出版社是代码（kadokawa），界面上按站点自己的写法展示
String kakuyomuPublisherLabelOf(String code) {
  final String key = code.trim().toLowerCase();
  if (key.isEmpty) return '';
  const Map<String, String> known = <String, String>{
    'kadokawa': 'KADOKAWA',
  };
  final String? label = known[key];
  return label ?? key.toUpperCase();
}

/// 书籍化作品详情
class KakuyomuPublicationDetail {
  const KakuyomuPublicationDetail({
    required this.id,
    required this.slug,
    required this.kind,
    required this.title,
    required this.catchphrase,
    required this.introduction,
    required this.coverUrl,
    required this.coverBackgroundColor,
    required this.authors,
    required this.sourceWorkId,
    required this.sourceWorkTitle,
    required this.sourceWorkAuthorName,
    required this.sourceWorkEpisodeCount,
    required this.publisher,
    required this.releasedAt,
    required this.labelName,
    required this.bookFormat,
    required this.isbn,
    required this.priceTag,
    required this.primaryRetailers,
    required this.secondaryRetailers,
    this.relatedPublications = const <KakuyomuPublicationSummary>[],
  });

  final String id;
  final String slug;
  final KakuyomuPublicationKind kind;
  final String title;
  final String catchphrase;
  final String introduction;
  final String coverUrl;

  /// 站点给封面配的主色（#rrggbb），没有时为空
  final String coverBackgroundColor;
  final List<KakuyomuPublicationAuthor> authors;

  /// 原作在 kakuyomu 上的作品 id，空表示站点没有给出可读的原作
  final String sourceWorkId;
  final String sourceWorkTitle;
  final String sourceWorkAuthorName;
  final int sourceWorkEpisodeCount;

  final String publisher;

  /// 发售日，站点给的是 ISO 时间串，展示走 [releasedDateLabel]
  final String releasedAt;

  /// レーベル：単行本 / MFブックス 这类丛书名
  final String labelName;

  /// 判型，站点给 B6判 这类
  final String bookFormat;
  final String isbn;

  /// 定价，站点原样给「本体1,850円＋税」
  final String priceTag;
  final List<KakuyomuPublicationRetailer> primaryRetailers;
  final List<KakuyomuPublicationRetailer> secondaryRetailers;

  /// 站点详情页给的相关书籍（同系列或同作者的其他卷），最多取前若干条
  final List<KakuyomuPublicationSummary> relatedPublications;

  String get publisherLabel => kakuyomuPublisherLabelOf(publisher);

  /// 发售日按站点写法「2026年12月28日」；站点给的是 UTC 零点，日期直接取 UTC 那天，
  /// 换算成本地时区会往前提一天
  String get releasedDateLabel {
    final DateTime? date = DateTime.tryParse(releasedAt);
    if (date == null) return '';
    final DateTime utc = date.toUtc();
    return '${utc.year}年${utc.month}月${utc.day}日';
  }

  /// 书目信息里任意一项有值就展示这块
  bool get hasProductInfo =>
      publisherLabel.trim().isNotEmpty ||
      releasedDateLabel.isNotEmpty ||
      labelName.trim().isNotEmpty ||
      bookFormat.trim().isNotEmpty ||
      isbn.trim().isNotEmpty ||
      priceTag.trim().isNotEmpty;

  /// 主渠道在前，二手渠道在后，没链接的丢掉
  List<KakuyomuPublicationRetailer> get retailers =>
      <KakuyomuPublicationRetailer>[
        for (final KakuyomuPublicationRetailer retailer in primaryRetailers)
          if (retailer.isValid) retailer,
        for (final KakuyomuPublicationRetailer retailer in secondaryRetailers)
          if (retailer.isValid) retailer,
      ];

  bool get hasRetailers => retailers.isNotEmpty;

  bool get hasSourceWork => sourceWorkId.isNotEmpty;

  bool get hasRelated => relatedPublications.isNotEmpty;
}
