import 'package:material_ui/material_ui.dart';
import 'package:yunmeng/core/services/update_service.dart';
import 'package:yunmeng/core/utils/android_native.dart';
import 'package:yunmeng/core/utils/typography_extension.dart';
import 'package:yunmeng/core/utils/url_opener.dart';
import 'package:yunmeng/shared/widgets/release_notes_view.dart';
import 'package:yunmeng/shared/widgets/widgets.dart';

/// 检查更新对话框
///
/// 打开后自动向更新源查询最新版本，并按结果切换展示：
/// 检查中、已是最新、发现新版本、下载中、下载完成、检查失败
class UpdateDialog {
  UpdateDialog._();

  /// 打开检查更新对话框
  ///
  /// [currentVersion] 为当前应用版本号
  static Future<void> show(BuildContext context, {required String currentVersion}) {
    return showDialogBase(
      context: context,
      title: '检查更新',
      width: 440,
      height: 440,
      adaptiveHeight: true,
      // 各阶段均有操作按钮，关闭入口统一交由内容的 PopScope 控制
      showCloseButton: false,
      content: _UpdateDialogContent(currentVersion: currentVersion),
    );
  }
}

/// 对话框的当前阶段
enum _UpdateStage { checking, upToDate, available, downloading, downloaded, failed }

/// 检查更新对话框的内容区域
class _UpdateDialogContent extends StatefulWidget {
  const _UpdateDialogContent({required this.currentVersion});

  /// 当前应用版本号
  final String currentVersion;

  @override
  State<_UpdateDialogContent> createState() => _UpdateDialogContentState();
}

class _UpdateDialogContentState extends State<_UpdateDialogContent> {
  /// 当前所处的阶段
  _UpdateStage _stage = _UpdateStage.checking;

  /// 检查结果
  UpdateCheckResult? _result;

  /// 失败原因
  String? _errorMessage;

  /// 下载进度（0~1，总大小未知时为 null）
  double? _progress;

  /// 实时下载速度（字节/秒）
  double _bytesPerSecond = 0;

  /// 上一次进度采样的字节数与时间点
  int _lastProgressBytes = 0;
  DateTime? _lastProgressAt;

  /// 下载完成后的本地路径
  String? _savedPath;

  /// 当前下载任务的中止令牌
  UpdateCancelToken? _cancelToken;

  /// 当前使用的下载通道（镜像域名 / GitHub 直连 / 本地缓存）
  ///
  /// 由下载服务在切换线路时回调，界面据此提示实际走的线路，
  /// 下载变慢时用户能一眼看出是镜像本身慢还是自身网络问题
  String _channel = '';

  /// 本次失败是否发生在下载阶段（决定「重试」是重新检查还是直接重下）
  bool _failedWhileDownloading = false;

  /// 安装程序是否已成功启动
  bool _installerLaunched = false;

  @override
  void initState() {
    super.initState();
    _check();
  }

  // ================= 业务流程 =================

  /// 向更新源查询最新版本
  Future<void> _check() async {
    setState(() {
      _stage = _UpdateStage.checking;
      _errorMessage = null;
      _failedWhileDownloading = false;
    });

    // 版本号读不到时不能拿空串去比较：任何发布版本都会被判定为「有新版本」
    if (widget.currentVersion.isEmpty || widget.currentVersion == '0.0.0') {
      setState(() {
        _stage = _UpdateStage.failed;
        _errorMessage = '无法读取当前版本号，请前往发布页手动查看最新版本。';
      });
      return;
    }

    try {
      final result = await UpdateService.checkForUpdate(widget.currentVersion);
      if (!mounted) return;
      setState(() {
        _result = result;
        _stage = result.hasUpdate ? _UpdateStage.available : _UpdateStage.upToDate;
      });
    } on UpdateException catch (e) {
      if (!mounted) return;
      setState(() {
        _stage = _UpdateStage.failed;
        _errorMessage = e.message;
      });
    }
  }

  /// 下载当前平台对应的安装包，完成后自动启动安装程序
  Future<void> _download() async {
    final asset = _result?.asset;
    if (asset == null) return;

    final cancelToken = UpdateCancelToken();
    setState(() {
      _stage = _UpdateStage.downloading;
      _progress = 0;
      _cancelToken = cancelToken;
      _bytesPerSecond = 0;
      _lastProgressBytes = 0;
      _lastProgressAt = null;
      _channel = '';
      _failedWhileDownloading = false;
    });

    try {
      final path = await UpdateService.downloadAsset(
        asset,
        cancelToken: cancelToken,
        onChannel: (channel) {
          if (!mounted) return;
          setState(() => _channel = channel);
        },
        onProgress: (progress) {
          if (!mounted) return;
          setState(() {
            _progress = progress;
            _trackSpeed(progress, asset.size);
          });
        },
      );
      if (!mounted) return;
      setState(() {
        _stage = _UpdateStage.downloaded;
        _savedPath = path;
        _installerLaunched = false;
      });

    } on UpdateCancelledException {
      if (!mounted) return;
      setState(() {
        _stage = _UpdateStage.available;
        _channel = '';
      });
    } on UpdateException catch (e) {
      if (!mounted) return;
      setState(() {
        _stage = _UpdateStage.failed;
        _errorMessage = e.message;
        _failedWhileDownloading = true;
      });
    }
  }

  /// 用两次进度采样估算下载速度
  ///
  /// 采样间隔小于 300ms 时跳过，避免进度回调过于密集导致数值跳动
  void _trackSpeed(double? progress, int totalBytes) {
    if (progress == null || totalBytes <= 0) return;

    final bytes = (totalBytes * progress).round();
    final now = DateTime.now();
    final last = _lastProgressAt;
    if (last == null) {
      _lastProgressBytes = bytes;
      _lastProgressAt = now;
      return;
    }

    final elapsedMs = now.difference(last).inMilliseconds;
    if (elapsedMs < 300) return;

    final delta = bytes - _lastProgressBytes;
    if (delta > 0) {
      final instant = delta * 1000 / elapsedMs;
      _bytesPerSecond =
          _bytesPerSecond <= 0 ? instant : _bytesPerSecond * 0.5 + instant * 0.5;
    }
    _lastProgressBytes = bytes;
    _lastProgressAt = now;
  }

  /// 速度文案
  String _formatSpeed() {
    final speed = _bytesPerSecond;
    if (speed <= 0) return '';
    if (speed >= 1024 * 1024) {
      return '${(speed / 1024 / 1024).toStringAsFixed(1)} MB/s';
    }
    return '${(speed / 1024).toStringAsFixed(0)} KB/s';
  }

  /// 剩余时间文案
  String _formatEta(double? progress) {
    final totalBytes = _result?.asset?.size ?? 0;
    if (progress == null || progress <= 0 || progress >= 1) return '';
    if (_bytesPerSecond <= 0 || totalBytes <= 0) return '';

    final remainSeconds = totalBytes * (1 - progress) / _bytesPerSecond;
    if (remainSeconds < 1) return '即将完成';
    if (remainSeconds < 60) return '剩余 ${remainSeconds.round()} 秒';
    return '剩余 ${(remainSeconds / 60).ceil()} 分钟';
  }

  /// 下载状态文案：百分比 · 速度 · 剩余时间
  String _downloadStatusText(double? progress) {
    if (progress == null) return '下载中…';

    final parts = <String>['${(progress * 100).toStringAsFixed(0)}%'];
    final speed = _formatSpeed();
    if (speed.isNotEmpty) parts.add(speed);
    final eta = _formatEta(progress);
    if (eta.isNotEmpty) parts.add(eta);
    return parts.join(' · ');
  }

  /// 完成页的补充说明：安装包来源与校验结果
  ///
  /// 走的是镜像还是复用本地文件、有没有通过摘要校验，都在这里交代清楚，
  /// 免得用户不确定下到的包是否可信
  String _completedHint() {
    final parts = <String>[];
    if (_channel == '本地缓存') {
      parts.add('沿用上次已下载的安装包');
    } else if (_channel.isNotEmpty) {
      parts.add('下载通道：$_channel');
    }
    final asset = _result?.asset;
    if (asset != null && asset.hasDigest) parts.add('SHA-256 校验通过');
    return parts.join(' · ');
  }

  /// 中止正在进行的下载
  void _cancelDownload() {
    _cancelToken?.cancel();
  }

  /// 拉起安装程序安装已下载的安装包
  ///
  /// 安卓端需先确认「安装未知应用」授权，
  /// 未授权时引导用户前往系统设置开启后再回到本对话框发起安装
  Future<void> _launchInstaller() async {
    final path = _savedPath;
    if (path == null) return;

    if (!await AndroidNative.canInstallPackages()) {
      await AndroidNative.openInstallPermissionSettings();
      if (!mounted) return;
      setState(() => _installerLaunched = false);
      SnackBarService.show(context, '请先允许「云云梦梦」安装未知应用，返回后可再次点击「立即安装」');
      return;
    }

    final success = await AndroidNative.installApk(path);
    if (!mounted) return;
    setState(() => _installerLaunched = success);
  }

  /// 判断下载的文件是否为安卓安装包
  bool _isInstaller(String fileName) {
    const extensions = ['.apk'];
    final lowerName = fileName.toLowerCase();
    return extensions.any(lowerName.endsWith);
  }

  /// 在浏览器中打开版本发布页
  Future<void> _openReleasePage() async {
    await UrlOpener.open(_result?.releaseUrl ?? UpdateService.releasesPageUrl);
  }

  // ================= 界面构建 =================

  @override
  Widget build(BuildContext context) {
    // 下载过程中拦截关闭操作，避免误触关闭后丢失进度与完成提示
    return PopScope(
      canPop: _stage != _UpdateStage.downloading,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        SnackBarService.show(context, '安装包正在下载中，请稍候或点击「取消下载」');
      },
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
        child: switch (_stage) {
          _UpdateStage.checking => _buildChecking(context),
          _UpdateStage.upToDate => _buildUpToDate(context),
          _UpdateStage.available => _buildAvailable(context),
          _UpdateStage.downloading => _buildDownloading(context),
          _UpdateStage.downloaded => _buildDownloaded(context),
          _UpdateStage.failed => _buildFailed(context),
        },
      ),
    );
  }

  /// 检查中
  Widget _buildChecking(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(
            width: 28,
            height: 28,
            child: CircularProgressIndicator(strokeWidth: 2.5),
          ),
          const SizedBox(height: 16),
          Text('正在检查更新…', style: context.bodyMedium),
        ],
      ),
    );
  }

  /// 已是最新版本
  Widget _buildUpToDate(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.check_circle_outline_rounded, size: 40, color: colorScheme.primary),
        const SizedBox(height: 14),
        Text(
          '当前已是最新版本',
          style: context.titleMedium?.copyWith(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 6),
        Text(
          'v${widget.currentVersion}',
          style: context.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: 20),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            TextButton(onPressed: _openReleasePage, child: const Text('前往发布页')),
            const SizedBox(width: 8),
            FilledButton(onPressed: _check, child: const Text('重新检查')),
          ],
        ),
      ],
    );
  }

  /// 发现新版本
  Widget _buildAvailable(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final result = _result!;
    final asset = result.asset;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.new_releases_outlined, size: 22, color: colorScheme.primary),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '发现新版本 v${result.latestVersion}',
                style: context.titleMedium?.copyWith(fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          '当前版本 v${widget.currentVersion}',
          style: context.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
        ),

        // 更新说明
        if (result.releaseNotes.isNotEmpty) ...[
          const SizedBox(height: 14),
          Container(
            width: double.infinity,
            constraints: const BoxConstraints(maxHeight: 160),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
              borderRadius: BorderRadius.circular(10),
            ),
            child: SingleChildScrollView(
              child: ReleaseNotesView(markdown: result.releaseNotes),
            ),
          ),
        ],
        const SizedBox(height: 18),

        // 下载入口：优先下载适配当前平台的安装包
        if (asset != null)
          Row(
            children: [
              Expanded(
                child: Text(
                  asset.size > 0 ? '安装包大小 ${_formatSize(asset.size)}' : asset.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
                ),
              ),
              const SizedBox(width: 12),
              FilledButton.icon(
                onPressed: _download,
                icon: const Icon(Icons.download_rounded, size: 18),
                label: const Text('下载安装包'),
              ),
            ],
          )
        else ...[
          Text(
            '未找到适配当前平台的安装包，请前往发布页手动下载。',
            style: context.bodyMedium?.copyWith(color: colorScheme.onSurfaceVariant),
          ),
          const SizedBox(height: 14),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton(
              onPressed: _openReleasePage,
              child: const Text('前往发布页'),
            ),
          ),
        ],
      ],
    );
  }

  /// 下载中
  Widget _buildDownloading(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final progress = _progress;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '正在下载安装包…',
          style: context.titleMedium?.copyWith(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 6),
        Text(
          _result?.asset?.name ?? '',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: context.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: 18),
        ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: LinearProgressIndicator(
            value: progress,
            minHeight: 6,
            backgroundColor: colorScheme.surfaceContainerHighest,
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: Text(
                _downloadStatusText(progress),
                style: context.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
              ),
            ),
            TextButton(onPressed: _cancelDownload, child: const Text('取消下载')),
          ],
        ),
        // 显示当前实际使用的线路：慢的时候能立刻分辨是镜像问题还是本机网络
        if (_channel.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              '下载通道：$_channel',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant.withValues(alpha: 0.75),
              ),
            ),
          ),
      ],
    );
  }

  /// 下载完成
  Widget _buildDownloaded(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final assetName = _result?.asset?.name ?? '';
    final isInstaller = _isInstaller(assetName);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.check_circle_outline_rounded, size: 22, color: colorScheme.primary),
            const SizedBox(width: 8),
            Text(
              '下载完成',
              style: context.titleMedium?.copyWith(fontWeight: FontWeight.w600),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Text(
          _installerLaunched
              ? '已启动安装程序，请按提示完成安装。'
              : isInstaller
                  ? '安装包已下载完成，点击「立即安装」完成更新。'
                  : '安装包已下载完成。',
          style: context.bodyMedium?.copyWith(color: colorScheme.onSurfaceVariant),
        ),
        if (_completedHint().isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
            _completedHint(),
            style: context.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant.withValues(alpha: 0.75),
            ),
          ),
        ],
        const SizedBox(height: 18),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            if (isInstaller) ...[
              FilledButton.icon(
                onPressed: _launchInstaller,
                icon: const Icon(Icons.install_mobile_outlined, size: 18),
                label: const Text('立即安装'),
              ),
            ],
          ],
        ),
      ],
    );
  }

  /// 检查或下载失败
  Widget _buildFailed(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    // 下载失败时重试直接续传（.part 还在，能从断点接着下），
    // 不必先重新走一遍检查更新
    final bool retryDownload =
        _failedWhileDownloading && _result?.asset != null;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.error_outline_rounded, size: 22, color: colorScheme.error),
            const SizedBox(width: 8),
            Text(
              retryDownload ? '下载安装包失败' : '检查更新失败',
              style: context.titleMedium?.copyWith(fontWeight: FontWeight.w600),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Text(
          _errorMessage ?? '请稍后重试',
          style: context.bodyMedium?.copyWith(color: colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: 18),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            TextButton(onPressed: _openReleasePage, child: const Text('前往发布页')),
            const SizedBox(width: 8),
            FilledButton(
              onPressed: retryDownload ? _download : _check,
              child: Text(retryDownload ? '继续下载' : '重试'),
            ),
          ],
        ),
      ],
    );
  }

  /// 将字节数格式化为可读大小
  String _formatSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}