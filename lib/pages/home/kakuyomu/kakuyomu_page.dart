import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:quick_write/core/models/kakuyomu_models.dart';
import 'package:quick_write/core/providers/home_state_provider.dart';
import 'package:quick_write/core/services/kakuyomu/kakuyomu_api.dart';
import 'package:quick_write/core/utils/typography_extension.dart';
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
    setState(() {
      _loading = true;
      _error = null;
      _page = 1;
      _hasNextPage = true;
    });
    try {
      final KakuyomuFeedPage feed =
          await KakuyomuApi.instance.fetchWorks(keyword: _keyword, page: 1);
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
      final KakuyomuFeedPage feed = await KakuyomuApi.instance
          .fetchWorks(keyword: _keyword, page: _page + 1);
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
        ],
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

  Widget _buildWorkTile(BuildContext context, KakuyomuWorkSummary work) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    final List<String> metas = <String>[
      work.authorName,
      '全${work.episodeCount}話',
      '${work.characterCount}字',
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
              Text(
                work.title,
                style: context.titleMedium?.copyWith(fontWeight: FontWeight.w600),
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
