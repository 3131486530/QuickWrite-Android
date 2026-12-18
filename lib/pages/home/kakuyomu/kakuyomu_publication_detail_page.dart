import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:yunmeng/core/models/kakuyomu_models.dart';
import 'package:yunmeng/core/services/kakuyomu/kakuyomu_api.dart';
import 'package:yunmeng/core/utils/typography_extension.dart';
import 'package:yunmeng/pages/home/kakuyomu/kakuyomu_text.dart';
import 'package:yunmeng/pages/home/kakuyomu/kakuyomu_work_page.dart';
import 'package:yunmeng/shared/widgets/qw_snackbar.dart';

/// 书籍化作品详情
///
/// 对应站点的 /publication/entry/{slug}。上半部分是封面与书目信息，下半部分是简介，
/// 站点给出原作连载时额外给一个直接进阅读模式的入口。
class KakuyomuPublicationDetailPage extends StatefulWidget {
  const KakuyomuPublicationDetailPage({
    super.key,
    required this.slug,
    this.initialTitle = '',
    this.initialCoverUrl = '',
    this.initialKind,
  });

  /// 详情页路径里的编号
  final String slug;

  /// 列表页已经拿到的标题，详情返回前先顶住版面
  final String initialTitle;

  /// 列表页已经拿到的封面，进页面第一眼就有图
  final String initialCoverUrl;

  final KakuyomuPublicationKind? initialKind;

  @override
  State<KakuyomuPublicationDetailPage> createState() =>
      _KakuyomuPublicationDetailPageState();
}

class _KakuyomuPublicationDetailPageState
    extends State<KakuyomuPublicationDetailPage> {
  KakuyomuPublicationDetail? _detail;
  bool _loading = true;
  String? _error;
  Timer? _translationThrottle;

  @override
  void initState() {
    super.initState();
    kakuyomuTranslationRevision.addListener(_handleTranslationUpdated);
    _load();
  }

  @override
  void dispose() {
    _translationThrottle?.cancel();
    kakuyomuTranslationRevision.removeListener(_handleTranslationUpdated);
    super.dispose();
  }

  void _handleTranslationUpdated() {
    _translationThrottle?.cancel();
    _translationThrottle = Timer(const Duration(milliseconds: 400), () {
      if (mounted) setState(() {});
    });
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final KakuyomuPublicationDetail detail =
          await KakuyomuApi.instance.fetchPublicationDetail(widget.slug);
      if (!mounted) return;
      setState(() {
        _detail = detail;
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

  void _openSourceWork(KakuyomuPublicationDetail detail) {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (BuildContext context) => KakuyomuWorkPage(
          workId: detail.sourceWorkId,
          initialTitle: detail.sourceWorkTitle,
          initialTranslatedTitle: kakuCachedTranslation(detail.sourceWorkTitle),
        ),
      ),
    );
  }

  /// 购买链接交给浏览器或店铺 App 打开，打不开时提示一下
  Future<void> _openRetailer(KakuyomuPublicationRetailer retailer) async {
    final Uri? uri = Uri.tryParse(retailer.url);
    if (uri == null || !uri.hasScheme) {
      _showHint('这家店没有给出可用链接');
      return;
    }
    bool opened = false;
    try {
      opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } on Object {
      // 设备上既没有浏览器也没有对应店铺 App 时会抛，按没打开处理
      opened = false;
    }
    if (!opened) {
      _showHint('没有找到能打开 ${retailer.label} 的应用');
    }
  }

  void _showHint(String message) {
    if (!mounted) return;
    SnackBarService.show(context, message);
  }

  /// 站点给的是 #rrggbb，认不出就退回主题色
  Color? _parseHexColor(String value) {
    final String hex = value.trim().replaceFirst('#', '');
    if (hex.length != 6) return null;
    final int? rgb = int.tryParse(hex, radix: 16);
    if (rgb == null) return null;
    return Color(0xFF000000 | rgb);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('书籍化作品')),
      body: _buildBody(context),
    );
  }

  Widget _buildBody(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    final KakuyomuPublicationDetail? detail = _detail;
    if (detail == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(_error ?? '没有取到这本书的信息', textAlign: TextAlign.center),
              const SizedBox(height: 12),
              FilledButton(onPressed: _load, child: const Text('重试')),
            ],
          ),
        ),
      );
    }
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      children: <Widget>[
        _buildHeader(context, detail),
        if (detail.authors.isNotEmpty) ...<Widget>[
          const SizedBox(height: 14),
          for (final KakuyomuPublicationAuthor author in detail.authors)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                children: <Widget>[
                  if (author.role.isNotEmpty) ...<Widget>[
                    _buildRoleBadge(context, author.role),
                    const SizedBox(width: 8),
                  ],
                  Expanded(
                    child: Text(
                      kakuCachedTranslation(author.name),
                      style: context.bodyMedium,
                    ),
                  ),
                ],
              ),
            ),
        ],
        if (detail.hasProductInfo) ...<Widget>[
          const SizedBox(height: 14),
          _buildProductInfoCard(context, detail),
        ],
        if (detail.hasRetailers) ...<Widget>[
          const SizedBox(height: 10),
          _buildRetailerCard(context, detail),
        ],
        const SizedBox(height: 12),
        Divider(color: colorScheme.outline.withValues(alpha: 0.3)),
        const SizedBox(height: 8),
        Text(
          '简介',
          style: context.titleMedium?.copyWith(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        if (detail.introduction.isEmpty)
          Text(
            '站点没有提供简介',
            style:
                context.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
          )
        else
          SelectableText(
            kakuTranslate(detail.introduction, priority: true),
            style: context.bodyMedium?.copyWith(height: 1.7),
          ),
        if (detail.hasSourceWork) ...<Widget>[
          const SizedBox(height: 20),
          _buildSourceWorkCard(context, detail),
        ],
        if (detail.hasRelated) ...<Widget>[
          const SizedBox(height: 20),
          _buildRelatedSection(context, detail),
        ],
      ],
    );
  }

  Widget _buildHeader(
    BuildContext context,
    KakuyomuPublicationDetail detail,
  ) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    final Color? accent = _parseHexColor(detail.coverBackgroundColor);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        // 站点给封面配了主色，用它做一层淡淡的背景，比纯灰底更贴原作
        gradient: accent == null
            ? null
            : LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: <Color>[
                  accent.withValues(alpha: 0.22),
                  accent.withValues(alpha: 0.02),
                ],
              ),
        color: accent == null ? colorScheme.surfaceContainerHighest : null,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: 116,
            child: AspectRatio(
              aspectRatio: 0.703,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: _buildCover(context, detail.coverUrl),
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                _buildKindBadge(context, detail.kind),
                const SizedBox(height: 8),
                Text(
                  kakuTranslate(detail.title, priority: true),
                  style: context.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    height: 1.3,
                  ),
                ),
                if (detail.catchphrase.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 8),
                  Text(
                    kakuTranslate(detail.catchphrase, priority: true),
                    style: context.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                      height: 1.5,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 相关书籍横排，封面沿用详情页的 703x1000 比例
  Widget _buildRelatedSection(
    BuildContext context,
    KakuyomuPublicationDetail detail,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          '相关书籍',
          style: context.titleMedium?.copyWith(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: 196,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: detail.relatedPublications.length,
            separatorBuilder: (BuildContext context, int index) =>
                const SizedBox(width: 10),
            itemBuilder: (BuildContext context, int index) =>
                _buildRelatedTile(
              context,
              detail.relatedPublications[index],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildRelatedTile(
    BuildContext context,
    KakuyomuPublicationSummary publication,
  ) {
    return SizedBox(
      width: 96,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => _openPublication(publication),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            AspectRatio(
              aspectRatio: 0.703,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: _buildCover(context, publication.coverUrl),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              kakuTranslate(publication.title, priority: true),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: context.bodySmall?.copyWith(height: 1.3),
            ),
          ],
        ),
      ),
    );
  }

  void _openPublication(KakuyomuPublicationSummary publication) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (BuildContext context) => KakuyomuPublicationDetailPage(
          slug: publication.slug,
          initialTitle: publication.title,
          initialCoverUrl: publication.coverUrl,
          initialKind: publication.kind,
        ),
      ),
    );
  }

  Widget _buildCover(BuildContext context, String coverUrl) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    final Widget placeholder = Container(
      color: colorScheme.surfaceContainerHighest,
      alignment: Alignment.center,
      child: Icon(
        Icons.menu_book_outlined,
        color: colorScheme.onSurfaceVariant,
      ),
    );
    if (coverUrl.isEmpty) return placeholder;
    return Container(
      color: colorScheme.surfaceContainerHighest,
      child: Image.network(
        coverUrl,
        fit: BoxFit.cover,
        cacheWidth: 360,
        gaplessPlayback: true,
        errorBuilder: (BuildContext context, Object error, StackTrace? stack) =>
            placeholder,
      ),
    );
  }

  Widget _buildKindBadge(BuildContext context, KakuyomuPublicationKind kind) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: colorScheme.secondaryContainer,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        kind.label,
        style: context.labelSmall?.copyWith(
          color: colorScheme.onSecondaryContainer,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _buildProductInfoCard(
    BuildContext context,
    KakuyomuPublicationDetail detail,
  ) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    final List<Widget> rows = <Widget>[];
    void addRow(String label, String value) {
      final String text = value.trim();
      if (text.isEmpty) return;
      if (rows.isNotEmpty) rows.add(const SizedBox(height: 6));
      rows.add(
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            SizedBox(
              width: 64,
              child: Text(
                label,
                style: context.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            Expanded(child: Text(text, style: context.bodyMedium)),
          ],
        ),
      );
    }

    addRow('发售日', detail.releasedDateLabel);
    addRow('出版社', detail.publisherLabel);
    addRow('书系', detail.labelName);
    addRow('判型', detail.bookFormat);
    addRow('ISBN', detail.isbn);
    addRow('定价', detail.priceTag);
    if (rows.isEmpty) return const SizedBox.shrink();
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              '出版信息',
              style: context.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            ...rows,
          ],
        ),
      ),
    );
  }

  Widget _buildRetailerCard(
    BuildContext context,
    KakuyomuPublicationDetail detail,
  ) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    final List<KakuyomuPublicationRetailer> primary = detail.primaryRetailers
        .where((KakuyomuPublicationRetailer retailer) => retailer.isValid)
        .toList();
    final List<KakuyomuPublicationRetailer> secondary = detail
        .secondaryRetailers
        .where((KakuyomuPublicationRetailer retailer) => retailer.isValid)
        .toList();
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              '购买渠道',
              style: context.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
            if (primary.isNotEmpty) ...<Widget>[
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  for (final KakuyomuPublicationRetailer retailer in primary)
                    FilledButton(
                      onPressed: () => _openRetailer(retailer),
                      child: Text(retailer.label),
                    ),
                ],
              ),
            ],
            if (secondary.isNotEmpty) ...<Widget>[
              const SizedBox(height: 4),
              Wrap(
                spacing: 4,
                runSpacing: 0,
                children: <Widget>[
                  for (final KakuyomuPublicationRetailer retailer in secondary)
                    TextButton(
                      onPressed: () => _openRetailer(retailer),
                      child: Text(retailer.label),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 2),
            Text(
              '链接与价格由站点提供',
              style: context.labelSmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRoleBadge(BuildContext context, String role) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: colorScheme.outline.withValues(alpha: 0.4)),
      ),
      child: Text(
        role,
        style:
            context.labelSmall?.copyWith(color: colorScheme.onSurfaceVariant),
      ),
    );
  }

  Widget _buildSourceWorkCard(
    BuildContext context,
    KakuyomuPublicationDetail detail,
  ) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              '原作',
              style: context.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              kakuTranslate(detail.sourceWorkTitle, priority: true),
              style: context.titleSmall?.copyWith(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 4),
            Text(
              <String>[
                if (detail.sourceWorkAuthorName.isNotEmpty)
                  kakuCachedTranslation(detail.sourceWorkAuthorName),
                if (detail.sourceWorkEpisodeCount > 0)
                  '共${detail.sourceWorkEpisodeCount}话',
              ].join(' · '),
              style: context.bodySmall
                  ?.copyWith(color: colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.icon(
                onPressed: () => _openSourceWork(detail),
                icon: const Icon(Icons.auto_stories_outlined, size: 18),
                label: const Text('阅读原作'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}