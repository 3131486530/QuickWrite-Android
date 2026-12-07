import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:quick_write/core/utils/platform_capabilities.dart';

/// 发布资产（Release 中上传的文件）
class UpdateAsset {
  const UpdateAsset({
    required this.name,
    required this.downloadUrl,
    required this.size,
    required this.sourceName,
  });

  /// 文件名
  final String name;

  /// 下载地址
  final String downloadUrl;

  /// 文件大小（字节）
  final int size;

  /// 资产所属更新源的名称，用于当前源下载失败时切换到其他源兜底
  final String sourceName;
}

/// 更新源描述
///
/// 每个源提供最新发布查询接口
class _UpdateSource {
  const _UpdateSource({
    required this.name,
    required this.latestApi,
    this.headers,
  });

  /// 源名称
  final String name;

  /// 最新发布查询接口
  final String latestApi;

  /// 访问该源接口时附加的请求头
  final Map<String, String>? headers;
}

/// 更新检查结果
class UpdateCheckResult {
  const UpdateCheckResult({
    required this.hasUpdate,
    required this.latestVersion,
    required this.releaseUrl,
    required this.releaseNotes,
    this.asset,
  });

  /// 是否存在比当前版本更新的版本
  final bool hasUpdate;

  /// 最新版本号（已去掉前缀 v）
  final String latestVersion;

  /// 最新版本对应的发布页地址
  final String releaseUrl;

  /// 更新说明（Release 正文）
  final String releaseNotes;

  /// 适配当前平台的安装包，未匹配到时为 null
  final UpdateAsset? asset;
}

/// 更新检查异常
class UpdateException implements Exception {
  const UpdateException(this.message);

  /// 面向用户的错误说明
  final String message;

  @override
  String toString() => message;
}

/// 用户主动取消下载
class UpdateCancelledException implements Exception {
  const UpdateCancelledException();
}

/// 下载中止令牌
///
/// 包装底层网络库的中止能力，使界面层无须直接依赖网络库
class UpdateCancelToken {
  final CancelToken _token = CancelToken();

  /// 中止对应的下载任务
  void cancel() => _token.cancel();

  /// 底层网络库的中止令牌
  CancelToken get raw => _token;
}

/// 应用更新服务
///
/// 通过发布仓库 API 检查最新版本，并支持下载当前平台对应的安装包。
/// 优先使用 Gitee，国内访问更快更稳定，无法连接时自动切换到 GitHub 兜底。
class UpdateService {
  UpdateService._();

  /// 仓库所有者
  static const String _owner = '3131486530';

  /// GitHub 仓库名称
  static const String _githubRepo = 'QuickWrite-Android';

  /// 构建发布使用的 tag
  static const String _releaseTag = 'android-debug';

  /// 版本发布页地址
  static const String releasesPageUrl =
      'https://github.com/$_owner/$_githubRepo/releases/tag/$_releaseTag';

  /// GitHub 发布包的加速镜像前缀
  ///
  /// GitHub 直连在部分网络下速度极慢甚至超时，下载前会并行探测各镜像
  /// 是否可达，再按下面的优先级依次尝试，避免死等慢通道
  ///
  /// 顺序即实测优先级：gh-proxy.com 单连接可达 20MB/s 左右，
  /// 其余镜像依次递减，直连放在最后兜底
  static const List<String> _downloadMirrors = [
    'https://gh-proxy.com/',
    'https://hk.gh-proxy.com/',
    'https://edgeone.gh-proxy.com/',
    'https://ghfast.top/',
  ];

  /// 测速探测读取的分片大小（256KB）
  ///
  /// 太小会被 TCP 慢启动带偏，太大会浪费流量，256KB 足以拉开通道差距
  static const int _probeBytes = 256 * 1024;

  /// 判为慢通道的阈值（400KB/s）
  static const int _slowChannelBytesPerSecond = 400 * 1024;

  /// 更新源列表
  ///
  /// 只保留自建安卓构建仓库的固定 tag，避免误报上游版本
  static const List<_UpdateSource> _sources = [
    _UpdateSource(
      name: 'GitHub',
      latestApi: 'https://api.github.com/repos/$_owner/$_githubRepo/releases/tags/$_releaseTag',
      headers: {'Accept': 'application/vnd.github+json'},
    ),
  ];

  /// 查询更新所用的网络客户端
  static final Dio _apiDio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 12),
      receiveTimeout: const Duration(seconds: 12),
      headers: {'User-Agent': 'QuickWrite'},
    ),
  );

  // ================= 检查更新 =================

  /// 检查是否有新版本
  ///
  /// [currentVersion] 为当前应用版本号；按优先级依次尝试各更新源，
  /// 全部失败时抛出 [UpdateException]
  static Future<UpdateCheckResult> checkForUpdate(String currentVersion) async {
    UpdateException? lastError;

    for (final source in _sources) {
      try {
        final response = await _requestLatest(source);
        final data = response.data;
        if (data == null) throw const UpdateException('未获取到版本信息');
        return _buildResult(source, data, currentVersion);
      } on UpdateException catch (e) {
        lastError = e;
      }
    }

    throw lastError ?? const UpdateException('请求失败，请稍后重试');
  }

  /// 将某一更新源返回的发布信息转换为检查结果
  static UpdateCheckResult _buildResult(
    _UpdateSource source,
    Map<String, dynamic> data,
    String currentVersion,
  ) {
    final tag = (data['tag_name'] as String?)?.trim() ?? '';
    if (tag.isEmpty) throw const UpdateException('未获取到版本号');

    var latestVersion = _normalizeVersion(tag);
    // 固定构建 tag（android-debug）不含版本号时，退回到安装包文件名，
    // 形如 quick-write-5.2.0-android-debug.apk；历史安装包会一并留在发布页，
    // 因此取文件名中最大的版本号，避免误报成旧版本
    if (!RegExp(r'^\d').hasMatch(latestVersion)) {
      final String names = ((data['assets'] as List?) ?? const [])
          .whereType<Map>()
          .map((asset) => (asset['name'] as String?) ?? '')
          .join(' ');
      final Iterable<RegExpMatch> matches = RegExp(r'(\d+\.\d+\.\d+)').allMatches(names);
      for (final match in matches) {
        final candidate = match.group(1)!;
        if (compareVersion(candidate, latestVersion) > 0) {
          latestVersion = candidate;
        }
      }
    }

    return UpdateCheckResult(
      hasUpdate: compareVersion(latestVersion, currentVersion) > 0,
      latestVersion: latestVersion,
      releaseUrl: releasesPageUrl,
      releaseNotes: (data['body'] as String?)?.trim() ?? '',
      asset: _pickPlatformAsset(data['assets'], source.name, latestVersion),
    );
  }

  /// 请求指定更新源的最新发布
  static Future<Response<Map<String, dynamic>>> _requestLatest(_UpdateSource source) async {
    try {
      return await _apiDio.get<Map<String, dynamic>>(
        source.latestApi,
        options: Options(headers: source.headers),
      );
    } on DioException catch (e) {
      throw UpdateException(_describeError(e));
    }
  }

  // ================= 下载安装包 =================

  /// 下载指定资产到本地
  ///
  /// [asset] 待下载的发布资产；[onProgress] 为进度回调（0~1，总大小未知时传 null）；
  /// [cancelToken] 可用于中止下载。返回下载完成后的本地文件路径；
  /// 当前源下载失败时自动改用其他源的同名资产重试；
  /// 失败抛出 [UpdateException]，被中止抛出 [UpdateCancelledException]
  static Future<String> downloadAsset(
    UpdateAsset asset, {
    void Function(double? progress)? onProgress,
    UpdateCancelToken? cancelToken,
  }) async {
    try {
      return await _downloadToFile(asset, onProgress: onProgress, cancelToken: cancelToken);
    } on UpdateException {
      // 当前源不可用时，改用其他源的同名资产重试
      final fallback = await _resolveFallbackAsset(asset);
      if (fallback == null) rethrow;
      return await _downloadToFile(fallback, onProgress: onProgress, cancelToken: cancelToken);
    }
  }

  /// 下载专用网络客户端
  ///
  /// 全流程复用同一实例，连接池中的连接会被后续请求直接复用
  static Dio? _downloadClient;

  /// 各镜像的实测持续下载速率（字节/秒）
  ///
  /// 首片探测受 TCP 慢启动影响极大，测出的数字没有参考价值，
  /// 所以只记录真实下载过程中的平均速率，用于下次直接挑快的通道
  static final Map<String, double> _measuredSpeeds = <String, double>{};

  /// 将资产下载到本地并返回保存路径
  ///
  /// 先筛出可达镜像并按历史实测速率排序，再依次尝试；
  /// 下载过程写入 `.part` 临时文件，换通道或中断后可断点续传
  static Future<String> _downloadToFile(
    UpdateAsset asset, {
    void Function(double? progress)? onProgress,
    UpdateCancelToken? cancelToken,
  }) async {
    final savePath = await _resolveSavePath(asset.name);
    final partPath = '$savePath.part';
    final urls = await _rankDownloadUrls(asset.downloadUrl, cancelToken?.raw);
    final dio = _downloadClientFor();

    String? lastMessage;
    for (final url in urls) {
      if (cancelToken?.raw.isCancelled ?? false) {
        throw const UpdateCancelledException();
      }

      try {
        await _downloadWithResume(
          dio: dio,
          url: url,
          partPath: partPath,
          targetPath: savePath,
          asset: asset,
          onProgress: onProgress,
          cancelToken: cancelToken,
        );
        return savePath;
      } on UpdateCancelledException {
        rethrow;
      } on UpdateException catch (e) {
        // 换下一个通道续传，已下载的部分保留
        lastMessage = e.message;
      }
    }

    // 所有通道都因限速被判切换时，放开限速用第一个通道跑完，避免明明能下却报错
    if (urls.isNotEmpty) {
      try {
        await _downloadWithResume(
          dio: dio,
          url: urls.first,
          partPath: partPath,
          targetPath: savePath,
          asset: asset,
          onProgress: onProgress,
          cancelToken: cancelToken,
          enforceSpeed: false,
        );
        return savePath;
      } on UpdateCancelledException {
        rethrow;
      } on UpdateException catch (e) {
        lastMessage = e.message;
      }
    }

    throw UpdateException(lastMessage ?? '下载失败，请稍后重试');
  }

  /// 断点续传下载单个地址
  ///
  /// 已下载的分片以 `Range` 请求续传，镜像不支持时自动从头重来；
  /// [enforceSpeed] 为真时速率持续过低会主动中断，交给外层换更快的通道；
  /// 完成后校验文件长度再改名，避免留下半截安装包
  static Future<void> _downloadWithResume({
    required Dio dio,
    required String url,
    required String partPath,
    required String targetPath,
    required UpdateAsset asset,
    void Function(double? progress)? onProgress,
    UpdateCancelToken? cancelToken,
    bool enforceSpeed = true,
  }) async {
    final partFile = File(partPath);
    final initialLength = await partFile.exists() ? await partFile.length() : 0;
    var existing = initialLength;

    if (existing > 0 && asset.size > 0 && existing >= asset.size) {
      onProgress?.call(1);
      await partFile.rename(targetPath);
      return;
    }

    RandomAccessFile? raf;
    var received = existing;
    final overall = Stopwatch()..start();

    try {
      final response = await dio.get<ResponseBody>(
        url,
        cancelToken: cancelToken?.raw,
        options: Options(
          responseType: ResponseType.stream,
          headers: existing > 0 ? {'Range': 'bytes=$existing-'} : null,
          receiveTimeout: const Duration(minutes: 30),
          validateStatus: (status) => status != null && status < 400,
        ),
      );

      final status = response.statusCode ?? 0;
      if (existing > 0 && status != 206) {
        // 服务端不支持断点续传，丢弃已有的半截文件
        existing = 0;
        received = 0;
        await partFile.writeAsBytes(const <int>[], flush: true);
      }

      raf = await partFile.open(
        mode: existing > 0 ? FileMode.append : FileMode.write,
      );

      final body = response.data;
      if (body == null) {
        throw const UpdateException('下载响应为空，请稍后重试');
      }

      final totalBytes = asset.size > 0 ? asset.size : 0;
      var windowBytes = 0;
      final window = Stopwatch()..start();

      await for (final chunk in body.stream) {
        if (cancelToken?.raw.isCancelled ?? false) {
          throw const UpdateCancelledException();
        }

        await raf.writeFrom(chunk);
        received += chunk.length;
        windowBytes += chunk.length;
        if (totalBytes > 0) onProgress?.call(received / totalBytes);

        // 每 3 秒结一次速，过慢就换通道，别把时间耗在慢镜像上
        if (enforceSpeed && window.elapsedMilliseconds >= 3000) {
          final rate = windowBytes * 1000 / window.elapsedMilliseconds;
          if (rate < _slowChannelBytesPerSecond) {
            throw UpdateException('当前下载通道过慢，正在切换');
          }
          windowBytes = 0;
          window.reset();
        }
      }

      await raf.close();
      raf = null;

      final length = await partFile.length();
      if (asset.size > 0 && length != asset.size) {
        await partFile.writeAsBytes(const <int>[], flush: true);
        throw UpdateException('安装包不完整（$length/${asset.size} 字节），请重试');
      }

      onProgress?.call(1);
      await partFile.rename(targetPath);
    } on DioException catch (e) {
      if (CancelToken.isCancel(e)) throw const UpdateCancelledException();
      throw UpdateException(_describeError(e));
    } finally {
      await raf?.close();
      _recordSpeed(url, received - initialLength, overall.elapsedMilliseconds);
    }
  }

  /// 生成候选下载地址
  ///
  /// 仅 GitHub 发布包可套用加速镜像，其余地址原样使用
  static List<String> _candidateDownloadUrls(String url) {
    final isGithub = url.startsWith('https://github.com/') ||
        url.startsWith('http://github.com/');
    if (!isGithub) return [url];
    return [
      for (final mirror in _downloadMirrors) '$mirror$url',
      url,
    ];
  }

  /// 给出下载顺序：可达镜像中历史速率快的优先，直连放最后兜底
  ///
  /// 镜像速度一天内能从 20MB/s 掉到 300KB/s，固定顺序必然踩坑；
  /// 首次没有历史数据时按内置优先级排，下载过程中测得真实速率后自动修正
  static Future<List<String>> _rankDownloadUrls(
    String url,
    CancelToken? cancelToken,
  ) async {
    final candidates = _candidateDownloadUrls(url);
    if (candidates.length <= 1) return candidates;

    final mirrors = <String>[];
    final direct = <String>[];
    for (final candidate in candidates) {
      final isDirect = candidate.startsWith('http://github.com/') ||
          candidate.startsWith('https://github.com/');
      if (isDirect) {
        direct.add(candidate);
      } else {
        mirrors.add(candidate);
      }
    }

    if (mirrors.isEmpty) return [...direct, ...mirrors];

    final alive = <String>[];
    final dead = <String>[];
    final reachable = await Future.wait(
      mirrors.map((mirror) => _probeReachable(mirror, cancelToken)),
    );
    for (var index = 0; index < mirrors.length; index++) {
      if (reachable[index]) {
        alive.add(mirrors[index]);
      } else {
        dead.add(mirrors[index]);
      }
    }

    alive.sort((a, b) {
      final speedA = _measuredSpeeds[a] ?? -1;
      final speedB = _measuredSpeeds[b] ?? -1;
      if (speedA != speedB) return speedB.compareTo(speedA);
      return mirrors.indexOf(a).compareTo(mirrors.indexOf(b));
    });

    if (alive.isEmpty) return [...direct, ...mirrors];

    return [...alive, ...dead, ...direct];
  }

  /// 通道是否可达（能取到首片即视为可用）
  static Future<bool> _probeReachable(
    String url,
    CancelToken? cancelToken,
  ) async {
    final token = CancelToken();
    var received = 0;

    try {
      final response = await _downloadClientFor().get<ResponseBody>(
        url,
        cancelToken: token,
        options: Options(
          responseType: ResponseType.stream,
          headers: {'Range': 'bytes=0-${_probeBytes - 1}'},
          receiveTimeout: const Duration(seconds: 6),
          validateStatus: (status) => status != null && status < 400,
        ),
      );

      final stream = response.data?.stream;
      if (stream == null) return false;

      await for (final chunk in stream) {
        received += chunk.length;
        if (received >= _probeBytes) break;
        if (token.isCancelled || (cancelToken?.isCancelled ?? false)) break;
      }
    } on DioException {
      return false;
    } finally {
      token.cancel();
    }

    return received >= 1024;
  }

  /// 记录镜像的真实下载速率，供下次排序参考
  static void _recordSpeed(String url, int bytes, int elapsedMs) {
    if (bytes <= 0 || elapsedMs < 1000) return;

    for (final mirror in _downloadMirrors) {
      if (url.startsWith(mirror)) {
        _measuredSpeeds[mirror] = bytes * 1000 / elapsedMs;
        return;
      }
    }
  }

  /// 探测与下载共用的网络客户端
  static Dio _downloadClientFor() {
    return _downloadClient ??= Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 8),
        receiveTimeout: const Duration(minutes: 30),
        headers: {'User-Agent': 'QuickWrite'},
      ),
    );
  }

  /// 在其他更新源中查找与 [asset] 同名的资产
  ///
  /// 供下载兜底使用：找不到或源不可用时返回 null
  static Future<UpdateAsset?> _resolveFallbackAsset(UpdateAsset asset) async {
    for (final source in _sources) {
      if (source.name == asset.sourceName) continue;
      try {
        final response = await _requestLatest(source);
        final data = response.data;
        if (data == null) continue;
        for (final candidate in _parseAssets(data['assets'], source.name)) {
          if (candidate.name == asset.name) return candidate;
        }
      } on UpdateException {
        // 兜底源不可用时跳过，继续尝试其他源
      }
    }
    return null;
  }

  // ================= 版本比较 =================

  /// 比较两个版本号
  ///
  /// 返回正数表示 [a] 比 [b] 新，负数表示更旧，0 表示相同
  static int compareVersion(String a, String b) {
    final segmentsA = _versionSegments(a);
    final segmentsB = _versionSegments(b);
    final length = segmentsA.length > segmentsB.length ? segmentsA.length : segmentsB.length;

    for (var i = 0; i < length; i++) {
      final valueA = i < segmentsA.length ? segmentsA[i] : 0;
      final valueB = i < segmentsB.length ? segmentsB[i] : 0;
      if (valueA != valueB) return valueA > valueB ? 1 : -1;
    }
    return 0;
  }

  /// 将版本号拆分为可比较的整数序列，忽略非数字后缀
  static List<int> _versionSegments(String version) {
    return version.split('.').map((segment) {
      final digits = RegExp(r'^\d+').firstMatch(segment)?.group(0);
      return digits == null ? 0 : int.parse(digits);
    }).toList();
  }

  /// 规范化版本号：去掉前缀 v 与预发布/构建元数据
  static String _normalizeVersion(String raw) {
    var version = raw.trim();
    if (version.startsWith('v') || version.startsWith('V')) {
      version = version.substring(1);
    }
    final cutIndex = version.indexOf(RegExp(r'[-+]'));
    return cutIndex >= 0 ? version.substring(0, cutIndex) : version;
  }

  // ================= 内部辅助 =================

  /// 解析发布资产列表
  static List<UpdateAsset> _parseAssets(dynamic rawAssets, String sourceName) {
    if (rawAssets is! List) return const [];

    final assets = <UpdateAsset>[];
    for (final item in rawAssets) {
      if (item is! Map) continue;
      final name = item['name'] as String?;
      final url = item['browser_download_url'] as String?;
      if (name == null || url == null) continue;
      assets.add(UpdateAsset(
        name: name,
        downloadUrl: url,
        size: (item['size'] as num?)?.toInt() ?? 0,
        sourceName: sourceName,
      ));
    }
    return assets;
  }

  /// 从发布资产中挑选适配当前平台的文件
  ///
  /// 优先按平台关键词匹配；发布页会保留历史安装包，因此再优先选文件名里
  /// 带 [preferredVersion] 的那个，避免下载到旧版本；
  /// 仅有单个资产且未命中关键词时直接使用该资产。
  static UpdateAsset? _pickPlatformAsset(
    dynamic rawAssets,
    String sourceName, [
    String? preferredVersion,
  ]) {
    final assets = _parseAssets(rawAssets, sourceName);
    if (assets.isEmpty) return null;

    final keywords = _platformKeywords();
    final matched = assets
        .where((asset) => keywords.any(asset.name.toLowerCase().contains))
        .toList(growable: false);
    if (matched.isNotEmpty) {
      if (preferredVersion != null && preferredVersion.isNotEmpty) {
        for (final asset in matched) {
          if (asset.name.contains(preferredVersion)) return asset;
        }
      }
      return matched.first;
    }

    return assets.length == 1 ? assets.first : null;
  }

  /// 当前平台对应的资产文件名关键词
  static List<String> _platformKeywords() {
    if (PlatformCapabilities.isWindows) return const ['windows', 'exe', 'msi', 'setup'];
    if (PlatformCapabilities.isMacOS) return const ['mac', 'dmg', 'pkg'];
    if (PlatformCapabilities.isLinux) return const ['linux', 'appimage', 'deb', 'rpm'];
    if (PlatformCapabilities.isAndroid) return const ['android', 'apk'];
    return const [];
  }

  /// 解析安装包的保存路径
  ///
  /// 优先保存到系统下载目录，取不到或不可写时退回到文档目录；两者都不可写
  /// 时直接抛出可读提示，避免下载器在写入阶段才失败
  static Future<String> _resolveSavePath(String fileName) async {
    final candidates = await _candidateDirectories();

    for (final dir in candidates) {
      if (await _ensureWritableDir(dir)) {
        return '${dir.path}${Platform.pathSeparator}$fileName';
      }
    }

    throw const UpdateException('没有可写入的存储目录，请检查存储权限后重试');
  }

  /// 候选保存目录：系统下载目录优先，文档目录兜底
  static Future<List<Directory>> _candidateDirectories() async {
    final dirs = <Directory>[];
    try {
      final downloads = await getDownloadsDirectory();
      if (downloads != null) dirs.add(downloads);
    } catch (e) {
      debugPrint('获取下载目录失败: $e');
    }
    try {
      final documents = await getApplicationDocumentsDirectory();
      if (!dirs.any((d) => d.path == documents.path)) {
        dirs.add(documents);
      }
    } catch (e) {
      debugPrint('获取文档目录失败: $e');
    }
    return dirs;
  }

  /// 确保目录存在且可写
  ///
  /// 通过临时文件探测真实写入权限，探测文件用完即删。
  static Future<bool> _ensureWritableDir(Directory dir) async {
    final probe = File('${dir.path}${Platform.pathSeparator}.write_probe');
    try {
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      await probe.writeAsString('ok', flush: true);
      return true;
    } catch (e) {
      debugPrint('目录不可写: ${dir.path}, $e');
      return false;
    } finally {
      try {
        if (await probe.exists()) {
          await probe.delete();
        }
      } catch (_) {
        // 探测文件清理失败不影响下载流程
      }
    }
  }

  /// 将网络异常转换为面向用户的提示
  static String _describeError(DioException e) {
    switch (e.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
        return '连接超时，请检查网络后重试';
      case DioExceptionType.connectionError:
        return '网络连接失败，请检查网络后重试';
      case DioExceptionType.badResponse:
        final code = e.response?.statusCode;
        if (code == 404) return '仓库尚未发布任何版本';
        return '服务器返回异常（$code）';
      default:
        if (e.error is FileSystemException) {
          return '保存安装包失败，请检查存储空间与文件权限后重试';
        }
        return '请求失败，请稍后重试';
    }
  }
}