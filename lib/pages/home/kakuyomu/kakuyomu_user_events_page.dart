import 'package:material_ui/material_ui.dart';
import 'package:yunmeng/core/models/kakuyomu_models.dart';
import 'package:yunmeng/core/services/kakuyomu/kakuyomu_api.dart';
import 'package:yunmeng/core/utils/typography_extension.dart';
import 'package:yunmeng/pages/home/kakuyomu/kakuyomu_text.dart';
import 'package:yunmeng/pages/home/kakuyomu/kakuyomu_user_event_detail_page.dart';

/// 自主企划（/user_events）
///
/// 站点上的「自主企划」是普通用户自己开的征集活动：主办方写一段规则，别人把自己的
/// 作品挂上去互相读。它和官方赛事不是一回事——没有奖金、没有评委、没有截稿选考，
/// 所以单开一页，不硬塞进赛事那两个栏位里。
class KakuyomuUserEventsPage extends StatefulWidget {
  const KakuyomuUserEventsPage({super.key});

  @override
  State<KakuyomuUserEventsPage> createState() => _KakuyomuUserEventsPageState();
}

class _KakuyomuUserEventsPageState extends State<KakuyomuUserEventsPage> {
  KakuyomuUserEventFeed? _feed;
  bool _loading = true;
  String? _error;

  final TextEditingController _searchController = TextEditingController();
  String _keyword = '';

  /// 全部已结束的企划，首页那一栏只给最近几条，其余的按页往站点取
  final List<KakuyomuUserEventSummary> _moreEnded =
      <KakuyomuUserEventSummary>[];
  int _endedPage = 1;
  bool _endedLoading = false;
  bool _endedHasMore = true;
  int _endedTotal = 0;
  String? _endedError;

  /// 首屏只给前这么多条排翻译队，剩下的滚到视口再说
  static const int _primeTitles = 12;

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
    _searchController.dispose();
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
      final KakuyomuUserEventFeed feed = await KakuyomuApi.instance
          .fetchUserEvents();
      if (!mounted) return;
      setState(() {
        _feed = feed;
        _loading = false;
        _moreEnded.clear();
        _endedPage = 1;
        _endedHasMore = feed.ended.isNotEmpty;
        _endedError = null;
      });
    } on KakuyomuException catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = error.message;
      });
    }
  }

  Future<void> _loadMoreEnded() async {
    if (_endedLoading || !_endedHasMore) {
      return;
    }
    setState(() {
      _endedLoading = true;
      _endedError = null;
    });
    try {
      final KakuyomuUserEventClosedFeed feed = await KakuyomuApi.instance
          .fetchClosedUserEvents(page: _endedPage);
      if (!mounted) return;
      // 首页那几条和 closed 第一页是同一批，按 id 去掉重复
      final Set<String> seen = <String>{};
      for (final KakuyomuUserEventSummary item
          in _feed?.ended ?? const <KakuyomuUserEventSummary>[]) {
        seen.add(item.id);
      }
      for (final KakuyomuUserEventSummary item in _moreEnded) {
        seen.add(item.id);
      }
      final List<KakuyomuUserEventSummary> fresh =
          <KakuyomuUserEventSummary>[];
      for (final KakuyomuUserEventSummary item in feed.items) {
        if (seen.add(item.id)) {
          fresh.add(item);
        }
      }
      setState(() {
        _moreEnded.addAll(fresh);
        _endedLoading = false;
        _endedTotal = feed.total;
        _endedHasMore = feed.hasMore;
        if (feed.hasMore) {
          _endedPage = feed.page + 1;
        }
      });
    } on KakuyomuException catch (error) {
      if (!mounted) return;
      setState(() {
        _endedLoading = false;
        _endedError = error.message;
      });
    }
  }

  bool _matches(KakuyomuUserEventSummary item) {
    final String key = _keyword.trim().toLowerCase();
    if (key.isEmpty) {
      return true;
    }
    if (item.title.toLowerCase().contains(key) ||
        item.briefDescription.toLowerCase().contains(key)) {
      return true;
    }
    // 日文原文搜不到时，用已经译好的中文再对一遍，中日文两种输入都能命中
    return kakuCachedTranslation(item.title).toLowerCase().contains(key);
  }

  List<KakuyomuUserEventSummary> _openedOf() {
    final List<KakuyomuUserEventSummary> items = <KakuyomuUserEventSummary>[];
    for (final KakuyomuUserEventSummary item
        in _feed?.opened ?? const <KakuyomuUserEventSummary>[]) {
      if (_matches(item)) {
        items.add(item);
      }
    }
    // 站点按开企划的时间排，快到期的混在中间看不出来；这里按剩余天数往前提
    items.sort((KakuyomuUserEventSummary a, KakuyomuUserEventSummary b) {
      final int? left = a.daysLeft;
      final int? right = b.daysLeft;
      if (left == null && right == null) {
        return 0;
      }
      if (left == null) {
        return 1;
      }
      if (right == null) {
        return -1;
      }
      return left.compareTo(right);
    });
    return items;
  }

  List<KakuyomuUserEventSummary> _endedOf() {
    final List<KakuyomuUserEventSummary> items = <KakuyomuUserEventSummary>[];
    for (final KakuyomuUserEventSummary item
        in _feed?.ended ?? const <KakuyomuUserEventSummary>[]) {
      if (_matches(item)) {
        items.add(item);
      }
    }
    for (final KakuyomuUserEventSummary item in _moreEnded) {
      if (_matches(item)) {
        items.add(item);
      }
    }
    return items;
  }

  void _openDetail(KakuyomuUserEventSummary item) {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (BuildContext context) => KakuyomuUserEventDetailPage(
          id: item.id,
          initialTitle: item.title,
          initialTranslatedTitle: kakuCachedTranslation(item.title),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('自主企划'),
        actions: <Widget>[
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            tooltip: '刷新企划',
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
    final KakuyomuUserEventFeed? feed = _feed;
    if (error != null && feed == null) {
      return _buildError(context, error);
    }
    if (feed == null) {
      return _buildError(context, '没有取到自主企划');
    }
    final List<KakuyomuUserEventSummary> opened = _openedOf();
    final List<KakuyomuUserEventSummary> ended = _endedOf();
    return RefreshIndicator(
      onRefresh: _load,
      child: CustomScrollView(
        slivers: <Widget>[
          SliverToBoxAdapter(child: _buildIntro(context, feed)),
          SliverToBoxAdapter(child: _buildSearch(context)),
          SliverToBoxAdapter(
            child: _buildSectionHeader(
              context,
              '開催中',
              opened.length,
              opened: true,
            ),
          ),
          if (opened.isEmpty)
            SliverToBoxAdapter(
              child: _buildEmpty(context, '没有匹配的进行中企划'),
            )
          else
            SliverList(
              delegate: SliverChildBuilderDelegate(
                (BuildContext context, int index) => _buildCard(
                  context,
                  opened[index],
                  index,
                  opened: true,
                ),
                childCount: opened.length,
              ),
            ),
          SliverToBoxAdapter(
            child: _buildSectionHeader(
              context,
              '終了',
              ended.length,
              opened: false,
            ),
          ),
          if (ended.isEmpty)
            SliverToBoxAdapter(child: _buildEmpty(context, '没有匹配的已结束企划'))
          else
            SliverList(
              delegate: SliverChildBuilderDelegate(
                (BuildContext context, int index) => _buildCard(
                  context,
                  ended[index],
                  index,
                  opened: false,
                ),
                childCount: ended.length,
              ),
            ),
          SliverToBoxAdapter(child: _buildMoreEnded(context)),
          const SliverToBoxAdapter(child: SizedBox(height: 28)),
        ],
      ),
    );
  }

  Widget _buildIntro(
    BuildContext context,
    KakuyomuUserEventFeed feed,
  ) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          color: colorScheme.secondaryContainer.withValues(alpha: 0.35),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              '自主企划',
              style: context.titleSmall?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            Text(
              '站点上由用户自己开的征集活动：主办方定规则，参加的人把作品挂上去互相读。'
              '没有奖金与评委，和官方赛事分开看。',
              style: context.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
                height: 1.55,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '開催中 ${feed.opened.length} 项 · 首页列出最近结束的 ${feed.ended.length} 项',
              style: context.labelSmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSearch(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 4),
      child: TextField(
        controller: _searchController,
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          isDense: true,
          hintText: '搜企划名或征集内容',
          prefixIcon: const Icon(Icons.search, size: 20),
          suffixIcon: _keyword.isEmpty
              ? null
              : IconButton(
                  icon: const Icon(Icons.close, size: 18),
                  tooltip: '清空',
                  onPressed: () {
                    _searchController.clear();
                    setState(() {
                      _keyword = '';
                    });
                  },
                ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
          ),
        ),
        onChanged: (String value) {
          setState(() {
            _keyword = value;
          });
        },
      ),
    );
  }

  Widget _buildSectionHeader(
    BuildContext context,
    String title,
    int count, {
    required bool opened,
  }) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
      child: Row(
        children: <Widget>[
          Container(
            width: 4,
            height: 16,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(2),
              color: opened
                  ? colorScheme.primary
                  : colorScheme.onSurfaceVariant.withValues(alpha: 0.5),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            title,
            style: context.titleSmall?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(width: 8),
          Text(
            '$count 项',
            style: context.labelSmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCard(
    BuildContext context,
    KakuyomuUserEventSummary item,
    int index, {
    required bool opened,
  }) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    final String title = index < _primeTitles
        ? kakuTranslate(item.title, priority: true)
        : kakuCachedTranslation(item.title);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
      child: Material(
        color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _openDetail(item),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: context.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                          height: 1.4,
                        ),
                      ),
                    ),
                    if (item.workCountLabel.isNotEmpty) ...<Widget>[
                      const SizedBox(width: 8),
                      Text(
                        item.workCountLabel,
                        style: context.labelSmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    _buildStatusLabel(context, item),
                    if (item.hasDeadline)
                      Text(
                        item.deadlineNote,
                        style: context.labelSmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      )
                    else
                      Text(
                        item.ended ? '已结束' : '',
                        style: context.labelSmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    if (opened && item.daysLeft != null)
                      Text(
                        '还有 ${item.daysLeft} 天',
                        style: context.labelSmall?.copyWith(
                          color: colorScheme.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                  ],
                ),
                if (item.hasDescription) ...<Widget>[
                  const SizedBox(height: 8),
                  Text(
                    kakuCachedTranslation(item.briefDescription),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: context.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                      height: 1.5,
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

  Widget _buildStatusLabel(
    BuildContext context,
    KakuyomuUserEventSummary item,
  ) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    final bool opened = !item.ended;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(6),
        color: opened
            ? colorScheme.tertiaryContainer
            : colorScheme.surfaceContainerHighest,
      ),
      child: Text(
        kakuTranslate(item.statusLabel, priority: true, force: true),
        style: context.labelSmall?.copyWith(
          color: opened
              ? colorScheme.onTertiaryContainer
              : colorScheme.onSurfaceVariant,
          fontWeight: opened ? FontWeight.w700 : FontWeight.w500,
        ),
      ),
    );
  }

  Widget _buildMoreEnded(BuildContext context) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    final String? error = _endedError;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (error != null) ...<Widget>[
            Text(
              error,
              style: context.labelSmall?.copyWith(color: colorScheme.error),
            ),
            const SizedBox(height: 6),
          ],
          if (_endedHasMore)
            OutlinedButton.icon(
              onPressed: _endedLoading ? null : _loadMoreEnded,
              icon: _endedLoading
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.expand_more, size: 18),
              label: Text(
                _endedLoading
                    ? '取已结束企划…'
                    : _endedTotal > 0
                        ? '加载更多已结束企划（共 $_endedTotal 项）'
                        : '加载更多已结束企划',
              ),
            )
          else
            Text(
              _endedTotal > 0 ? '已结束企划共 $_endedTotal 项，已取完' : '已结束企划已取完',
              textAlign: TextAlign.center,
              style: context.labelSmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildEmpty(BuildContext context, String message) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
      child: Text(
        message,
        style: context.bodySmall?.copyWith(
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }

  Widget _buildError(BuildContext context, String message) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(
              Icons.groups_outlined,
              size: 40,
              color: colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 10),
            Text(
              message,
              textAlign: TextAlign.center,
              style: context.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 14),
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