import 'package:material_ui/material_ui.dart';
import 'package:yunmeng/core/models/kakuyomu_models.dart';
import 'package:yunmeng/core/services/kakuyomu/kakuyomu_api.dart';
import 'package:yunmeng/core/utils/typography_extension.dart';
import 'package:yunmeng/pages/home/kakuyomu/kakuyomu_contest_detail_page.dart';
import 'package:yunmeng/pages/home/kakuyomu/kakuyomu_contest_works_page.dart';
import 'package:yunmeng/pages/home/kakuyomu/kakuyomu_cover_image.dart';
import 'package:yunmeng/pages/home/kakuyomu/kakuyomu_text.dart';

/// 小说赛事总览
///
/// 站点的赛事作品榜藏在 /contests 里：先选赛事，再按部門看参赛作品的排名。
/// 这块内容和作品搜索、排行榜都不相通——週間ランキング 只收全站前 100 名，
/// 赛事榜只收参加该赛事的作品，按部門分开排名，所以单独给一个入口。
class KakuyomuContestPage extends StatefulWidget {
  const KakuyomuContestPage({super.key});

  @override
  State<KakuyomuContestPage> createState() => _KakuyomuContestPageState();
}

class _KakuyomuContestPageState extends State<KakuyomuContestPage> {
  KakuyomuContestFeed? _feed;
  bool _loading = true;
  String? _error;

  /// 结果公布赛事单独一页，取到的第 1 页与后续追加的页都放这里
  List<KakuyomuContestSummary> _closed = <KakuyomuContestSummary>[];
  int _closedPage = 1;
  bool _hasMoreClosed = false;
  bool _loadingMoreClosed = false;

  /// 译文进度的合并器：赛事名与宣传语在后台一批批翻，400ms 合并刷新一次
  late final KakuTranslationThrottle _translationThrottle =
      KakuTranslationThrottle(() {
    if (mounted) setState(() {});
  });

  @override
  void initState() {
    super.initState();
    kakuyomuTranslationRevision.addListener(_handleTranslationUpdated);
    _load();
  }

  @override
  void dispose() {
    kakuyomuTranslationRevision.removeListener(_handleTranslationUpdated);
    _translationThrottle.dispose();
    super.dispose();
  }

  void _handleTranslationUpdated() {
    _translationThrottle.schedule();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    // 两个请求先发出去再等，别串成两趟
    final Future<KakuyomuContestFeed> openedFuture =
        KakuyomuApi.instance.fetchContests();
    final Future<KakuyomuContestClosedFeed> closedFuture =
        KakuyomuApi.instance.fetchClosedContests();
    KakuyomuContestFeed? feed;
    String? error;
    List<KakuyomuContestSummary> closed = <KakuyomuContestSummary>[];
    int closedPage = 1;
    bool hasMoreClosed = false;
    try {
      feed = await openedFuture;
    } on KakuyomuException catch (exception) {
      error = exception.message;
    }
    // 结果公布这一段取失败不该把进行中的赛事一起废掉，留空就行
    try {
      final KakuyomuContestClosedFeed closedFeed = await closedFuture;
      closed = closedFeed.contests;
      closedPage = closedFeed.page;
      hasMoreClosed = closedFeed.hasNextPage;
    } on KakuyomuException {
      closed = <KakuyomuContestSummary>[];
    }
    if (!mounted) return;
    setState(() {
      _feed = feed;
      _closed = closed;
      _closedPage = closedPage;
      _hasMoreClosed = hasMoreClosed;
      _loading = false;
      _error = error;
    });
  }

  /// 结果公布赛事：/contests/closed 取到的排前面，总览页若还带旧式結果発表段就并上
  List<KakuyomuContestSummary> _closedContestsOf(KakuyomuContestFeed feed) {
    if (_closed.isEmpty) return feed.closed;
    if (feed.closed.isEmpty) return _closed;
    final Set<String> seen = _closed.map((KakuyomuContestSummary e) => e.slug).toSet();
    return <KakuyomuContestSummary>[
      ..._closed,
      ...feed.closed.where((KakuyomuContestSummary e) => seen.add(e.slug)),
    ];
  }

  /// 往下翻一页结果公布赛事
  Future<void> _loadMoreClosed() async {
    if (_loadingMoreClosed || !_hasMoreClosed) return;
    setState(() {
      _loadingMoreClosed = true;
    });
    try {
      final KakuyomuContestClosedFeed feed = await KakuyomuApi.instance
          .fetchClosedContests(page: _closedPage + 1);
      if (!mounted) return;
      final Set<String> seen =
          _closed.map((KakuyomuContestSummary e) => e.slug).toSet();
      setState(() {
        _closed = <KakuyomuContestSummary>[
          ..._closed,
          ...feed.contests.where((KakuyomuContestSummary e) => seen.add(e.slug)),
        ];
        _closedPage = feed.page;
        _hasMoreClosed = feed.hasNextPage;
        _loadingMoreClosed = false;
      });
    } on KakuyomuException {
      if (!mounted) return;
      setState(() {
        _loadingMoreClosed = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('没取到更多已结束赛事，稍后再点一次')),
      );
    }
  }

  void _openContest(KakuyomuContestSummary contest) {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (BuildContext context) => KakuyomuContestWorksPage(
          slug: contest.slug,
          initialTitle: contest.title,
          initialTranslatedTitle: kakuTranslate(contest.title, priority: true),
        ),
      ),
    );
  }

  void _openDetail(KakuyomuContestSummary contest) {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (BuildContext context) => KakuyomuContestDetailPage(
          slug: contest.slug,
          initialTitle: contest.title,
          initialTranslatedTitle: kakuTranslate(contest.title, priority: true),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('小说赛事'),
        actions: <Widget>[
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            tooltip: '刷新赛事',
            onPressed: _loading ? null : _load,
          ),
        ],
      ),
      body: _buildBody(context),
    );
  }

  Widget _buildBody(BuildContext context) {
    if (_loading && _feed == null) {
      return const Center(child: CircularProgressIndicator());
    }
    final String? error = _error;
    final KakuyomuContestFeed? feed = _feed;
    if (error != null && feed == null) {
      return _buildError(context, error);
    }
    if (feed == null) {
      return _buildError(context, '没有取到赛事列表');
    }
    final List<KakuyomuContestSummary> closed = _closedContestsOf(feed);
    return RefreshIndicator(
      onRefresh: _load,
      child: CustomScrollView(
        slivers: <Widget>[
          SliverToBoxAdapter(
            child: _buildIntro(context, feed, closed.length),
          ),
          if (feed.opened.isNotEmpty) ...<Widget>[
            SliverToBoxAdapter(
              child: _buildSectionHeader(context, '进行中', feed.opened.length),
            ),
            SliverList(
              delegate: SliverChildBuilderDelegate(
                (BuildContext context, int index) =>
                    _buildTicket(context, feed.opened[index]),
                childCount: feed.opened.length,
              ),
            ),
          ],
          if (closed.isNotEmpty) ...<Widget>[
            SliverToBoxAdapter(
              child: _buildSectionHeader(context, '结果公布', closed.length),
            ),
            SliverList(
              delegate: SliverChildBuilderDelegate(
                (BuildContext context, int index) =>
                    _buildTicket(context, closed[index]),
                childCount: closed.length,
              ),
            ),
            SliverToBoxAdapter(child: _buildClosedFooter(context)),
          ],
          const SliverToBoxAdapter(child: SizedBox(height: 24)),
        ],
      ),
    );
  }

  Widget _buildIntro(
    BuildContext context,
    KakuyomuContestFeed feed,
    int closedCount,
  ) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    final int opened = feed.opened.length;
    final int closed = closedCount;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        color: colorScheme.secondaryContainer.withValues(alpha: 0.35),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            '赛事作品榜',
            style: context.titleSmall?.copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 4),
          Text(
            '共 $opened 场进行中、$closed 场已公布结果'
            '${_hasMoreClosed ? '（还有更早的，列表底部可继续加载）' : ''}。'
            '进行中的赛事点进去按部門看参赛作品的周间排名，名次是赛事内的位置，'
            '和全站週間ランキング不是同一份榜；已公布结果的赛事换成一列受賞作，'
            '条目上标着拿的是哪个奖。',
            style: context.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
              height: 1.5,
            ),
          ),
        ],
      ),
    );
  }

  /// 结果公布列表底部：还有下一页就给按钮，取全了就说一句已到底
  Widget _buildClosedFooter(BuildContext context) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    if (!_hasMoreClosed) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
        child: Text(
          '已加载全部 ${_closed.length} 场已公布结果的赛事',
          style: context.bodySmall?.copyWith(
            color: colorScheme.onSurfaceVariant,
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Align(
        alignment: Alignment.centerLeft,
        child: FilledButton.tonal(
          onPressed: _loadingMoreClosed ? null : _loadMoreClosed,
          child: Text(
            _loadingMoreClosed
                ? '正在加载…'
                : '继续加载更早的赛事（已加载 ${_closed.length} 场）',
          ),
        ),
      ),
    );
  }

  Widget _buildSectionHeader(BuildContext context, String title, int count) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
      child: Row(
        children: <Widget>[
          Text(
            title,
            style: context.titleSmall?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(width: 6),
          Text(
            '$count',
            style: context.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTicket(BuildContext context, KakuyomuContestSummary contest) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    final String note = contest.closed
        ? contest.closedNote
        : (contest.hasCatchphrase ? contest.catchphrase : contest.description);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Material(
        color: colorScheme.secondaryContainer.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _openContest(contest),
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                if (contest.hasCover) ...<Widget>[
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: AspectRatio(
                      // 站点海报都是横幅图，按 16:9 裁；缺失时留一块底色，别撑坏版面
                      aspectRatio: 16 / 9,
                      child: KakuyomuCoverImage(
                        url: kakuyomuCoverThumbUrl(contest.coverUrl),
                        decodeWidth: 720,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        kakuTranslate(contest.title, priority: true),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: context.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 20,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ],
                ),
                if (note.trim().isNotEmpty) ...<Widget>[
                  const SizedBox(height: 6),
                  Text(
                    // 宣传语与结果发表文案都只吃已缓存译文，不给这里单独排队
                    kakuCachedTranslation(note),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: context.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                      height: 1.45,
                    ),
                  ),
                ],
                if (contest.hasStatus || contest.workCount > 0) ...<Widget>[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: <Widget>[
                      for (final String label in contest.statusLabels)
                        _buildStatusLabel(context, label),
                      if (contest.workCount > 0)
                        Text(
                          '${_thousandsOf(contest.workCount)} 部参赛',
                          style: context.labelSmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                ],
                if (!contest.closed) ...<Widget>[
                  const SizedBox(height: 2),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      onPressed: () => _openDetail(contest),
                      icon: const Icon(Icons.article_outlined, size: 16),
                      label: const Text('赛事要项'),
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        minimumSize: const Size(0, 32),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        visualDensity: VisualDensity.compact,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildStatusLabel(BuildContext context, String label) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        color: colorScheme.primaryContainer.withValues(alpha: 0.7),
      ),
      child: Text(
        kakuTranslate(label, priority: true, force: true),
        style: context.labelSmall?.copyWith(
          color: colorScheme.onPrimaryContainer,
        ),
      ),
    );
  }

  Widget _buildError(BuildContext context, String message) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(
              Icons.cloud_off_rounded,
              size: 40,
              color: colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 12),
            Text(
              message,
              textAlign: TextAlign.center,
              style: context.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            FilledButton.tonal(
              onPressed: _load,
              child: const Text('重试'),
            ),
          ],
        ),
      ),
    );
  }
}

/// 给作品数加千分位：12211 → 12,211
String _thousandsOf(int value) {
  final String text = value.toString();
  final StringBuffer buffer = StringBuffer();
  for (int i = 0; i < text.length; i += 1) {
    if (i > 0 && (text.length - i) % 3 == 0) {
      buffer.write(',');
    }
    buffer.write(text[i]);
  }
  return buffer.toString();
}