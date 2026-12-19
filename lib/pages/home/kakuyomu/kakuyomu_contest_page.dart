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
    try {
      final KakuyomuContestFeed feed =
          await KakuyomuApi.instance.fetchContests();
      if (!mounted) return;
      setState(() {
        _feed = feed;
        _loading = false;
      });
    } on KakuyomuException catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = error.message;
      });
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
    return RefreshIndicator(
      onRefresh: _load,
      child: CustomScrollView(
        slivers: <Widget>[
          SliverToBoxAdapter(child: _buildIntro(context, feed)),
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
          if (feed.closed.isNotEmpty) ...<Widget>[
            SliverToBoxAdapter(
              child: _buildSectionHeader(context, '结果公布', feed.closed.length),
            ),
            SliverList(
              delegate: SliverChildBuilderDelegate(
                (BuildContext context, int index) =>
                    _buildTicket(context, feed.closed[index]),
                childCount: feed.closed.length,
              ),
            ),
          ],
          const SliverToBoxAdapter(child: SizedBox(height: 24)),
        ],
      ),
    );
  }

  Widget _buildIntro(BuildContext context, KakuyomuContestFeed feed) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    final int opened = feed.opened.length;
    final int closed = feed.closed.length;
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
            '共 $opened 场进行中、$closed 场已公布结果。'
            '点进去按部門看参赛作品的周间排名，名次是赛事内的位置，'
            '和全站週間ランキング不是同一份榜。',
            style: context.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
              height: 1.5,
            ),
          ),
        ],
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