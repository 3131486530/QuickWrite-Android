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
