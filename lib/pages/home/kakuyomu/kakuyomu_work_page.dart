import 'package:material_ui/material_ui.dart';
import 'package:quick_write/core/models/kakuyomu_models.dart';
import 'package:quick_write/core/services/kakuyomu/kakuyomu_api.dart';
import 'package:quick_write/core/utils/typography_extension.dart';
import 'package:quick_write/pages/home/kakuyomu/kakuyomu_status_badge.dart';
import 'package:quick_write/pages/workspace/reader/reading_mode_page.dart';

/// カクヨム作品详情页
///
/// 展示作品简介与完整章节目录，点任意一话直接用应用内的阅读模式打开。
class KakuyomuWorkPage extends StatefulWidget {
  const KakuyomuWorkPage({
    super.key,
    required this.workId,
    this.initialTitle = '',
  });

  /// 作品 ID，取自作品页地址
  final String workId;

  /// 进入页面时先展示的标题，详情加载完成后替换为站点返回的标题
  final String initialTitle;

  @override
  State<KakuyomuWorkPage> createState() => _KakuyomuWorkPageState();
}

class _KakuyomuWorkPageState extends State<KakuyomuWorkPage> {
  KakuyomuWorkDetail? _detail;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final KakuyomuWorkDetail detail =
          await KakuyomuApi.instance.fetchWorkDetail(widget.workId);
      if (!mounted) return;
      setState(() {
        _detail = detail;
        _loading = false;
      });
    } on KakuyomuException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _loading = false;
      });
    }
  }

  /// 用阅读模式打开指定话
  Future<void> _openReader(KakuyomuWorkDetail detail, int index) {
    final List<ReaderChapter> chapters = detail.episodes
        .map(
          (KakuyomuEpisode episode) => ReaderChapter(
            title: episode.title,
            loadContent: () => KakuyomuApi.instance.fetchEpisodeText(
              workId: detail.id,
              episodeId: episode.id,
            ),
          ),
        )
        .toList();
    return showReadingMode(
      context,
      bookTitle: detail.title,
      chapters: chapters,
      initialChapterIndex: index,
    );
  }

  String _formatDate(DateTime? value) {
    if (value == null) return '';
    final DateTime local = value.toLocal();
    final String month = local.month.toString().padLeft(2, '0');
    final String day = local.day.toString().padLeft(2, '0');
    return '${local.year}/$month/$day';
  }

  @override
  Widget build(BuildContext context) {
    final KakuyomuWorkDetail? detail = _detail;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          detail?.title ?? (widget.initialTitle.isEmpty ? '作品详情' : widget.initialTitle),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      body: _buildBody(context),
    );
  }

  Widget _buildBody(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    final String? error = _error;
    if (error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(error, textAlign: TextAlign.center, style: context.bodyMedium),
              const SizedBox(height: 12),
              FilledButton.tonal(onPressed: _load, child: const Text('重试')),
            ],
          ),
        ),
      );
    }
    final KakuyomuWorkDetail? detail = _detail;
    if (detail == null) {
      return const SizedBox.shrink();
    }
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      itemCount: detail.episodes.length + 1,
      itemBuilder: (BuildContext context, int index) {
        if (index == 0) return _buildIntro(context, detail);
        final int episodeIndex = index - 1;
        return _buildEpisodeTile(context, detail, episodeIndex);
      },
    );
  }

  Widget _buildIntro(BuildContext context, KakuyomuWorkDetail detail) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    final List<String> metas = <String>[
      detail.authorName,
      detail.genreLabel,
      '全${detail.episodeCount}話',
      '${detail.characterCount}字',
    ];
    final String updatedAt = _formatDate(detail.updatedAt);
    final bool hasStatus = detail.serialStatusLabel.isNotEmpty && detail.serialStatusLabel != '状態不明';
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (detail.catchphrase.isNotEmpty) ...<Widget>[
            Text(
              detail.catchphrase,
              style: context.titleMedium?.copyWith(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
          ],
          Text(
            metas.where((String item) => item.isNotEmpty).join(' · '),
            style: context.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
          ),
          // 连载状态与最近更新单独占一行并放大加粗，进详情页第一眼就能看到
          if (hasStatus || updatedAt.isNotEmpty) ...<Widget>[
            const SizedBox(height: 10),
            Wrap(
              spacing: 10,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                if (hasStatus) KakuyomuStatusBadge(label: detail.serialStatusLabel),
                if (updatedAt.isNotEmpty)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Icon(Icons.schedule_rounded, size: 15, color: colorScheme.primary),
                      const SizedBox(width: 4),
                      Text(
                        '最近更新 $updatedAt',
                        style: context.bodyMedium?.copyWith(
                          fontSize: 15,
                          color: colorScheme.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ],
          if (detail.introduction.isNotEmpty) ...<Widget>[
            const SizedBox(height: 12),
            Text(detail.introduction, style: context.bodyMedium),
          ],
          if (detail.tags.isNotEmpty) ...<Widget>[
            const SizedBox(height: 12),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: detail.tags
                  .map(
                    (String tag) => Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(10),
                        color: colorScheme.secondaryContainer,
                      ),
                      child: Text(
                        tag,
                        style: context.bodySmall?.copyWith(color: colorScheme.onSecondaryContainer),
                      ),
                    ),
                  )
                  .toList(),
            ),
          ],
          const SizedBox(height: 16),
          Row(
            children: <Widget>[
              Text(
                '章节目录',
                style: context.titleMedium?.copyWith(fontWeight: FontWeight.w600),
              ),
              const SizedBox(width: 8),
              Text(
                '共${detail.episodes.length}話',
                style: context.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildEpisodeTile(BuildContext context, KakuyomuWorkDetail detail, int index) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    final KakuyomuEpisode episode = detail.episodes[index];
    final String publishedAt = _formatDate(episode.publishedAt);
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () => _openReader(detail, index),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(episode.title, style: context.bodyMedium),
                  if (publishedAt.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 2),
                    Text(
                      publishedAt,
                      style: context.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
                    ),
                  ],
                ],
              ),
            ),
            Icon(
              Icons.chevron_right_rounded,
              size: 20,
              color: colorScheme.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }
}
