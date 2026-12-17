import 'package:material_ui/material_ui.dart';
import 'package:quick_write/core/models/kakuyomu_models.dart';
import 'package:quick_write/core/services/kakuyomu/kakuyomu_api.dart';
import 'package:quick_write/core/services/kakuyomu/kakuyomu_progress.dart';
import 'package:quick_write/core/utils/typography_extension.dart';
import 'package:quick_write/pages/home/kakuyomu/kakuyomu_status_badge.dart';
import 'package:quick_write/pages/home/kakuyomu/kakuyomu_text.dart';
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

  /// 本地记录的阅读进度，null 表示还没读过
  KakuyomuProgress? _progress;

  /// 译文进度的合并器：后台一批一批往前推，通知合并成 400ms 一次刷新
  late final KakuTranslationThrottle _translationThrottle =
      KakuTranslationThrottle(() {
    if (mounted) setState(() {});
  });

  /// 目录是否倒序（最新话在前）
  bool _descending = false;

  @override
  void initState() {
    super.initState();
    _load();
    // 缓存读完再刷一次，已译过的标题与简介首屏就能显示为中文
    warmUpKakuyomuTranslation().then((_) {
      if (mounted) setState(() {});
    });
    // 后台译完一批就重建一次，正文与简介逐段换成中文
    kakuyomuTranslationRevision.addListener(_handleTranslationUpdated);
  }

  @override
  void dispose() {
    kakuyomuTranslationRevision.removeListener(_handleTranslationUpdated);
    _translationThrottle.dispose();
    flushKakuyomuTranslation();
    super.dispose();
  }

  /// 后台翻译有进展时刷新界面
  void _handleTranslationUpdated() {
    _translationThrottle.schedule();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final KakuyomuWorkDetail detail =
          await KakuyomuApi.instance.fetchWorkDetail(widget.workId);
      KakuyomuProgress? progress;
      try {
        progress = await KakuyomuProgressStore.instance.read(widget.workId);
      } catch (_) {
        // 本地进度只是锦上添花，读不出来不影响目录与正文
        progress = null;
      }
      if (!mounted) return;
      setState(() {
        _detail = detail;
        _progress = progress;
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
  Future<void> _openReader(KakuyomuWorkDetail detail, int index) async {
    if (index < 0 || index >= detail.episodes.length) return;
    // 点进去先记一次，保证即使正文取回失败也能从这一话接着读
    await _saveProgress(detail.id, detail.episodes[index], index);
    if (!mounted) return Future<void>.value();
    // 正文按话懒加载，loadContent 被调用时就落一次进度，
    // 这样在阅读模式里往后翻也能被记住，退出后详情页直接续读最新那一话
    final List<ReaderChapter> chapters = <ReaderChapter>[];
    for (int i = 0; i < detail.episodes.length; i++) {
      final KakuyomuEpisode episode = detail.episodes[i];
      final int episodeIndex = i;
      chapters.add(
        ReaderChapter(
          title: kakuTranslate(episode.title, priority: true),
          loadContent: () async {
            await _saveProgress(detail.id, episode, episodeIndex);
            // 先把本地译文缓存读出来：命中缓存的段落直接是中文，
            // 没命中的先显示原文，再交给后台按段翻译
            await warmUpKakuyomuTranslation();
            // 这里只取原始正文，逐段换译文交给 localize：
            // 阅读页在译文就绪时会对同一份原文重新加工，不必再联网取一次
            return KakuyomuApi.instance.fetchEpisodeText(
              workId: detail.id,
              episodeId: episode.id,
            );
          },
          localize: _translateBody,
        ),
      );
    }
    return showReadingMode(
      context,
      bookTitle: kakuTranslate(detail.title, priority: true),
      chapters: chapters,
      initialChapterIndex: index,
      // 停在本页时译文陆续就绪：阅读页据此就地换成中文并重排，
      // 不用退出重进才看到翻译
      contentRevision: kakuyomuTranslationRevision,
    );
  }

  /// 正文逐段翻译
  ///
  /// 每段先查本地译文缓存，命中就直接是中文；
  /// 没命中的先返回日文原文并排进后台队列，译完由监听重建换成中文。
  String _translateBody(String text) {
    final List<String> lines = text.split(RegExp(r'\n+'));
    final List<String> translated = <String>[];
    for (final String line in lines) {
      final String trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      translated.add(kakuTranslate(trimmed));
    }
    return translated.join('\n\n');
  }

  /// 记一次阅读进度，失败只当没记
  Future<void> _saveProgress(String workId, KakuyomuEpisode episode, int index) async {
    final KakuyomuProgress progress = KakuyomuProgress(
      episodeId: episode.id,
      index: index,
      readAt: DateTime.now(),
    );
    try {
      await KakuyomuProgressStore.instance.save(workId, progress);
      if (mounted) {
        setState(() => _progress = progress);
      }
    } catch (_) {
      // 进度存不下不影响阅读
    }
  }

  /// 目录的展示顺序，倒序时最新话在前
  List<int> _orderedIndices(int count) {
    return _descending
        ? List<int>.generate(count, (int i) => count - 1 - i)
        : List<int>.generate(count, (int i) => i);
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
          kakuTranslate(
            detail?.title ??
                (widget.initialTitle.isEmpty ? '作品详情' : widget.initialTitle),
            priority: true,
          ),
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
    final List<int> order = _orderedIndices(detail.episodes.length);
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      itemCount: order.length + 1,
      itemBuilder: (BuildContext context, int index) {
        if (index == 0) return _buildIntro(context, detail);
        return _buildEpisodeTile(context, detail, order[index - 1]);
      },
    );
  }

  Widget _buildIntro(BuildContext context, KakuyomuWorkDetail detail) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    final List<String> metas = <String>[
      kakuTranslate(detail.authorName, priority: true),
      kakuTranslate(detail.genreLabel, priority: true),
      '共${detail.episodeCount}话',
      '${detail.characterCount}字',
    ];
    final String updatedAt = _formatDate(detail.updatedAt);
    final bool hasStatus = detail.serialStatusLabel.isNotEmpty && detail.serialStatusLabel != '状態不明';
    // 进度下标可能因为站点目录变化而越界，越界就退回第一话
    final KakuyomuProgress? progress = _progress;
    final int resumeIndex =
        (progress != null && progress.index < detail.episodes.length) ? progress.index : 0;
    final bool hasProgress =
        progress != null && progress.index < detail.episodes.length;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (detail.catchphrase.isNotEmpty) ...<Widget>[
            Text(
              kakuTranslate(detail.catchphrase, priority: true),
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
          // 阅读入口放在简介之前：读过就接着上次那话，没读过就从第一话开始
          if (detail.episodes.isNotEmpty) ...<Widget>[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                FilledButton.icon(
                  onPressed: () => _openReader(detail, resumeIndex),
                  icon: const Icon(Icons.play_arrow_rounded, size: 20),
                  label: Text(
                    hasProgress ? '继续阅读 · 第${resumeIndex + 1}话' : '开始阅读',
                  ),
                ),
                if (hasProgress && resumeIndex > 0)
                  OutlinedButton(
                    onPressed: () => _openReader(detail, 0),
                    child: const Text('从头开始'),
                  ),
              ],
            ),
          ],
          if (detail.introduction.isNotEmpty) ...<Widget>[
            const SizedBox(height: 12),
            Text(kakuTranslate(detail.introduction, priority: true),
                style: context.bodyMedium),
          ],
          if (detail.tags.isNotEmpty) ...<Widget>[
            const SizedBox(height: 12),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: detail.tags
                  .map(
                    (String tag) => InkWell(
                      borderRadius: BorderRadius.circular(10),
                      // 把标签交回列表页，由列表页按这个标签搜索
                      onTap: () => Navigator.of(context).pop<String>(tag),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(10),
                          color: colorScheme.secondaryContainer,
                        ),
                        child: Text(
                          kakuTranslate(tag, priority: true),
                          style: context.bodySmall?.copyWith(color: colorScheme.onSecondaryContainer),
                        ),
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
                '共${detail.episodes.length}话',
                style: context.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
              ),
              const Spacer(),
              if (detail.episodes.length > 1)
                TextButton.icon(
                  onPressed: () => setState(() => _descending = !_descending),
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  icon: Icon(
                    _descending ? Icons.arrow_downward_rounded : Icons.arrow_upward_rounded,
                    size: 16,
                  ),
                  label: Text(_descending ? '最新在前' : '最早在前'),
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
    final KakuyomuProgress? progress = _progress;
    final bool isResume = progress != null && progress.episodeId == episode.id;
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
                  Text(kakuTranslate(episode.title, priority: true),
                      style: context.bodyMedium),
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
            if (isResume) ...<Widget>[
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: colorScheme.primaryContainer,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  '上次读到',
                  style: context.bodySmall?.copyWith(color: colorScheme.onPrimaryContainer),
                ),
              ),
              const SizedBox(width: 4),
            ],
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
