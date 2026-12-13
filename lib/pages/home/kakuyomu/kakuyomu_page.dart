import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:quick_write/core/models/kakuyomu_models.dart';
import 'package:quick_write/core/providers/home_state_provider.dart';
import 'package:quick_write/core/services/kakuyomu/kakuyomu_api.dart';
import 'package:quick_write/core/utils/typography_extension.dart';
import 'package:quick_write/pages/home/kakuyomu/kakuyomu_status_badge.dart';
import 'package:quick_write/pages/home/kakuyomu/kakuyomu_work_page.dart';

/// カクヨム（kakuyomu.jp）入口页
///
/// 顶部关键词搜索，下方展示搜索结果；关键词为空时展示站点周榜。
/// 列表滚动到接近底部时自动加载下一页。
class KakuyomuPage extends StatefulWidget {
  const KakuyomuPage({super.key});

  @override
  State<KakuyomuPage> createState() => _KakuyomuPageState();
}

class _KakuyomuPageState extends State<KakuyomuPage> {
  final TextEditingController _searchController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final List<KakuyomuWorkSummary> _works = <KakuyomuWorkSummary>[];

  String _keyword = '';
  int _page = 1;

  /// 排行榜与搜索的筛选条件：切到哪一项就用哪一项重新拉第一页
  KakuyomuRankingGenre _genre = KakuyomuRankingGenre.all;
  KakuyomuRankingPeriod _period = KakuyomuRankingPeriod.weekly;
  KakuyomuRankingLength _length = KakuyomuRankingLength.long;
  KakuyomuSearchOrder _order = KakuyomuSearchOrder.relevance;
  bool _loading = false;
  bool _loadingMore = false;
  bool _hasNextPage = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_handleScroll);
    _loadFirstPage();
  }

  @override
  void dispose() {
    _scrollController.removeListener(_handleScroll);
    _scrollController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _handleScroll() {
    if (!_scrollController.hasClients) return;
    final double threshold = _scrollController.position.maxScrollExtent - 240;
    if (_scrollController.position.pixels < threshold) return;
    _loadNextPage();
  }

  Future<void> _loadFirstPage() async {
    // 换关键词或换筛选条件后回到顶部，避免沿用上一次的滚动位置
    if (_scrollController.hasClients) {
      _scrollController.jumpTo(0);
    }
    setState(() {
      _loading = true;
      _error = null;
      _page = 1;
      _hasNextPage = true;
    });
    try {
      final KakuyomuFeedPage feed = await KakuyomuApi.instance.fetchWorks(
        keyword: _keyword,
        page: 1,
        genre: _genre,
        period: _period,
        length: _length,
        order: _order,
      );
      if (!mounted) return;
      setState(() {
        _works
          ..clear()
          ..addAll(feed.works);
        _hasNextPage = feed.hasNextPage;
        _loading = false;
      });
    } on KakuyomuException catch (error) {
      if (!mounted) return;
      setState(() {
        _works.clear();
        _error = error.message;
        _loading = false;
        _hasNextPage = false;
      });
    }
  }

  Future<void> _loadNextPage() async {
    if (_loading || _loadingMore || !_hasNextPage) return;
    setState(() => _loadingMore = true);
    try {
      final KakuyomuFeedPage feed = await KakuyomuApi.instance.fetchWorks(
        keyword: _keyword,
        page: _page + 1,
        genre: _genre,
        period: _period,
        length: _length,
        order: _order,
      );
      if (!mounted) return;
      setState(() {
        _page += 1;
        _works.addAll(feed.works);
        _hasNextPage = feed.hasNextPage;
        _loadingMore = false;
      });
    } on KakuyomuException {
      if (!mounted) return;
      setState(() {
        _hasNextPage = false;
        _loadingMore = false;
      });
    }
  }

  void _submitSearch(String value) {
    _keyword = value.trim();
    _loadFirstPage();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _buildHeader(context),
        Expanded(child: _buildBody(context)),
      ],
    );
  }

  Widget _buildHeader(BuildContext context) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              IconButton(
                icon: const Icon(Icons.arrow_back_rounded),
                tooltip: '返回',
                onPressed: () => context.read<HomeStateProvider>().backToRootPage(),
              ),
              const SizedBox(width: 4),
              Text(
                'カクヨム',
                style: context.headlineMedium?.copyWith(fontWeight: FontWeight.bold),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '搜索 kakuyomu.jp 的作品，直接用阅读模式打开章节',
            style: context.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _searchController,
            textInputAction: TextInputAction.search,
            onSubmitted: _submitSearch,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              hintText: '输入作品名或作者，留空看周榜',
              isDense: true,
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: IconButton(
                icon: const Icon(Icons.arrow_forward_rounded),
                tooltip: '搜索',
                onPressed: () => _submitSearch(_searchController.text),
              ),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
            ),
          ),
          const SizedBox(height: 10),
          _buildFilterBar(context),
        ],
      ),
    );
  }

  /// 筛选条：排行榜模式下列出周期 / 篇幅 / 题材，搜索模式下列出排序
  ///
  /// 站点的排行榜把题材写进路径，所以切换题材等于换一个页面，这里整条横向滚动，
  /// 选中项用高亮区分，点已选项不做重复请求。
  Widget _buildFilterBar(BuildContext context) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    final bool searching = _searchController.text.trim().isNotEmpty;
    final List<Widget> chips = <Widget>[];
    if (searching) {
      for (final KakuyomuSearchOrder order in KakuyomuSearchOrder.values) {
        chips.add(
          _buildFilterChip(
            context,
            label: order.label,
            selected: _order == order,
            onTap: () {
              if (_order == order) return;
              setState(() => _order = order);
              _loadFirstPage();
            },
          ),
        );
      }
    } else {
      for (final KakuyomuRankingPeriod period in KakuyomuRankingPeriod.values) {
        chips.add(
          _buildFilterChip(
            context,
            label: period.label,
            selected: _period == period,
            onTap: () {
              if (_period == period) return;
              setState(() => _period = period);
              _loadFirstPage();
            },
          ),
        );
      }
      chips.add(_buildFilterSeparator(colorScheme));
      for (final KakuyomuRankingLength length in KakuyomuRankingLength.values) {
        chips.add(
          _buildFilterChip(
            context,
            label: length.label,
            selected: _length == length,
            onTap: () {
              if (_length == length) return;
              setState(() => _length = length);
              _loadFirstPage();
            },
          ),
        );
      }
      chips.add(_buildFilterSeparator(colorScheme));
      for (final KakuyomuRankingGenre genre in KakuyomuRankingGenre.values) {
        chips.add(
          _buildFilterChip(
            context,
            label: genre.label,
            selected: _genre == genre,
            onTap: () {
              if (_genre == genre) return;
              setState(() => _genre = genre);
              _loadFirstPage();
            },
          ),
        );
      }
    }
    return SizedBox(
      height: 34,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(children: chips),
      ),
    );
  }

  Widget _buildFilterChip(
    BuildContext context, {
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            color: selected ? colorScheme.secondaryContainer : null,
            border: Border.all(
              color: selected
                  ? colorScheme.secondaryContainer
                  : colorScheme.outline.withValues(alpha: 0.4),
            ),
          ),
          child: Text(
            label,
            style: context.bodySmall?.copyWith(
              color: selected ? colorScheme.onSecondaryContainer : colorScheme.onSurfaceVariant,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFilterSeparator(ColorScheme colorScheme) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Center(
        child: Container(
          width: 1,
          height: 16,
          color: colorScheme.outline.withValues(alpha: 0.3),
        ),
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    final String? error = _error;
    if (error != null) {
      return _buildMessage(context, error, retryable: true);
    }
    if (_works.isEmpty) {
      return _buildMessage(context, '没有找到作品，换个关键词试试', retryable: false);
    }
    return ListView.builder(
      controller: _scrollController,
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      itemCount: _works.length + 1,
      itemBuilder: (BuildContext context, int index) {
        if (index >= _works.length) return _buildFooter(context);
        return _buildWorkTile(context, _works[index]);
      },
    );
  }

  Widget _buildMessage(BuildContext context, String message, {required bool retryable}) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(
              message,
              textAlign: TextAlign.center,
              style: context.bodyMedium?.copyWith(color: colorScheme.onSurfaceVariant),
            ),
            if (retryable) ...<Widget>[
              const SizedBox(height: 12),
              FilledButton.tonal(
                onPressed: _loadFirstPage,
                child: const Text('重试'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildFooter(BuildContext context) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    if (_loadingMore) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 16),
        child: Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))),
      );
    }
    if (_hasNextPage) return const SizedBox(height: 16);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Center(
        child: Text(
          '没有更多了',
          style: context.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
        ),
      ),
    );
  }

  /// 列表卡片里的最近更新时间，卡片空间有限只留月日
  String _updatedText(DateTime value) {
    final DateTime local = value.toLocal();
    return '更新 ${local.month}/${local.day}';
  }

  Widget _buildWorkTile(BuildContext context, KakuyomuWorkSummary work) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    // 状态未知的条目不塞徽标，避免整列表都是灰标
    final bool hasStatus = work.serialStatusLabel.isNotEmpty && work.serialStatusLabel != '状態不明';
    final List<String> metas = <String>[
      work.authorName,
      if (work.genreLabel.isNotEmpty) work.genreLabel,
      '全${work.episodeCount}話',
      '${work.characterCount}字',
      if (work.updatedAt != null) _updatedText(work.updatedAt!),
    ];
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () {
          Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (BuildContext context) =>
                  KakuyomuWorkPage(workId: work.id, initialTitle: work.title),
            ),
          );
        },
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Expanded(
                    child: Text(
                      work.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: context.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ),
                  if (hasStatus) ...<Widget>[
                    const SizedBox(width: 8),
                    KakuyomuStatusBadge(label: work.serialStatusLabel, compact: true),
                  ],
                ],
              ),
              const SizedBox(height: 6),
              Text(
                metas.join(' · '),
                style: context.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
              ),
              if (work.introduction.isNotEmpty) ...<Widget>[
                const SizedBox(height: 8),
                Text(
                  work.introduction,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: context.bodySmall,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
