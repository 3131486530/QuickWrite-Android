import 'dart:async';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
  static const String _githubRepo = 'Yunmeng';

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

  /// 判为慢通道的阈值（512KB/s）
  ///
  /// 实测正常通道 3 秒能跑到 8MB 以上，低于该值说明通道被限速或排队，
  /// 继续等下去不如换一个；阈值取 512KB/s 兼顾弱网环境
  static const int _slowChannelBytesPerSecond = 512 * 1024;

  /// 检查更新可用作兜底的代理前缀
  ///
  /// 移动网络直连 api.github.com 偶发超时，代理可直接转发同一个 API 地址
  static const List<String> _apiMirrors = [
    'https://gh-proxy.com/',
    'https://hk.gh-proxy.com/',
  ];

  /// 多段并行下载的段数
  ///
  /// 4 条连接足以绕开单连接限速，再多会加剧镜像侧的排队反而变慢
  static const int _segmentCount = 4;

  /// 启用多段并行下载的最小包体（4MB）
  ///
  /// 太小的包分段握手开销占比过高，不如单路直接下完
  static const int _segmentMinBytes = 4 * 1024 * 1024;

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
      headers: {'User-Agent': 'Yunmeng'},
    ),
  );

  // ================= 检查更新 =================

  /// 检查是否有新版本
  ///
  /// [currentVersion] 为当前应用版本号；按优先级依次尝试各更新源，
  /// 全部失败时抛出 [UpdateException]
  static Future<UpdateCheckResult> checkForUpdate(String currentVersion) async {
    // 每次检查更新顺手把以前下过、没装成的安装包清掉，避免越攒越多
    unawaited(cleanupStalePackages(currentVersion: currentVersion));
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
    // 形如 Yunmeng-5.2.0-android-debug.apk；历史安装包会一并留在发布页，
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
  ///
  /// 直连 api.github.com 在部分移动网络下会超时，失败后先重试一次，
  /// 仍失败则改用镜像代理转发同一个 API 地址，避免「检查更新失败」
  static Future<Response<Map<String, dynamic>>> _requestLatest(_UpdateSource source) async {
    final endpoints = <String>[
      source.latestApi,
      for (final mirror in _apiMirrors) '$mirror${source.latestApi}',
    ];

    UpdateException? lastError;
    for (var i = 0; i < endpoints.length; i++) {
      // 直连重试一次，镜像各试一次即可，避免检查更新耗时过长
      final attempts = i == 0 ? 2 : 1;
      for (var attempt = 0; attempt < attempts; attempt++) {
        try {
          return await _apiDio.get<Map<String, dynamic>>(
            endpoints[i],
            options: Options(headers: source.headers),
          );
        } on DioException catch (e) {
          if (CancelToken.isCancel(e)) throw const UpdateCancelledException();
          lastError = UpdateException(_describeError(e));
          // 资源不存在说明地址本身无效，换下一个地址
          if (e.response?.statusCode == 404) break;
          if (attempt + 1 < attempts) {
            await Future<void>.delayed(const Duration(milliseconds: 300));
          }
        }
      }
    }

    throw lastError ?? const UpdateException('请求失败，请稍后重试');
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
      final String path =
          await _downloadToFile(asset, onProgress: onProgress, cancelToken: cancelToken);
      await _rememberPackage(path);
      return path;
    } on UpdateException {
      // 当前源不可用时，改用其他源的同名资产重试
      final fallback = await _resolveFallbackAsset(asset);
      if (fallback == null) rethrow;
      final String path =
          await _downloadToFile(fallback, onProgress: onProgress, cancelToken: cancelToken);
      await _rememberPackage(path);
      return path;
    }
  }

  /// 上一次下载但可能还没安装的安装包路径
  static const String _pendingPackageKey = 'update.pendingPackage';

  /// 上一次下载的安装包对应的版本号
  static const String _pendingVersionKey = 'update.pendingVersion';

  /// 记下这次下到的包，供下次启动清理时判断留还是删
  static Future<void> _rememberPackage(String path) async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      await prefs.setString(_pendingPackageKey, path);
      await prefs.setString(_pendingVersionKey, _versionOfPackage(path));
    } catch (error) {
      debugPrint('记录安装包路径失败: $error');
    }
  }

  /// 从安装包文件名里取版本号，形如 Yunmeng-5.3.9900388-android-arm64.apk
  static String _versionOfPackage(String path) {
    final String name = path.split(Platform.pathSeparator).last;
    final RegExp pattern = RegExp(r'(?:quick-write|Yunmeng)-([0-9][^-]*)-');
    final RegExpMatch? match = pattern.firstMatch(name);
    return match?.group(1) ?? '';
  }

  /// 清理历史安装包
  ///
  /// 下载了却没安装的包会一直躺在下载目录里，下几次就攒成几百兆。
  /// 这里只删自己下的 `Yunmeng-*.apk`（含历史 `quick-write-*.apk`）与半截的 `.part`：
  /// 最新那份、且版本比当前应用高（说明还没装上）的留着，其余都清掉；
  /// 记录里的那份如果版本已经等于当前版本，说明装完了，同样清掉。
  /// 返回清掉的字节数。
  static Future<int> cleanupStalePackages({String? currentVersion}) async {
    int freed = 0;
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final String pending = prefs.getString(_pendingPackageKey) ?? '';
      final String pendingVersion = prefs.getString(_pendingVersionKey) ?? '';
      final String current = (currentVersion ?? '').trim();
      // 装完了：记录的版本和当前版本一致，那份包已经是垃圾
      final bool installed =
          pendingVersion.isNotEmpty && pendingVersion == current;
      for (final Directory dir in await _candidateDirectories()) {
        if (!await dir.exists()) continue;
        try {
          await for (final FileSystemEntity entity
              in dir.list(followLinks: false)) {
            if (entity is! File) continue;
            final String name = entity.path.split(Platform.pathSeparator).last;
            final bool isPackage =
                (name.startsWith('Yunmeng-') || name.startsWith('quick-write-')) &&
                (name.endsWith('.apk') || name.endsWith('.apk.part'));
            if (!isPackage) continue;
            if (!installed && entity.path == pending) continue;
            try {
              final int size = await entity.length();
              await entity.delete();
              freed += size;
            } catch (error) {
              debugPrint('删除安装包失败: ${entity.path}, $error');
            }
          }
        } catch (error) {
          debugPrint('列举下载目录失败: ${dir.path}, $error');
        }
      }
      if (installed && pending.isNotEmpty) {
        await prefs.remove(_pendingPackageKey);
        await prefs.remove(_pendingVersionKey);
      }
    } catch (error) {
      debugPrint('清理历史安装包失败: $error');
    }
    return freed;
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
  /// 按历史实测速率排出通道顺序后直接开下，慢通道由限速判定淘汰；
  /// 下载过程写入 `.part` 临时文件，换通道或中断后可断点续传
  static Future<String> _downloadToFile(
    UpdateAsset asset, {
    void Function(double? progress)? onProgress,
    UpdateCancelToken? cancelToken,
  }) async {
    final savePath = await _resolveSavePath(asset.name);
    final partPath = '$savePath.part';
    final urls = _rankDownloadUrls(asset.downloadUrl);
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

    // 所有通道都被判慢时先试多段并行：弱网下单连接往往被限速，
    // 多连接能叠加带宽；分段也没起色则放开限速用第一个通道跑完，
    // 避免明明能下却报错
    if (urls.isNotEmpty) {
      final segmentedSuccess = await _downloadSegmented(
        asset: asset,
        urls: urls,
        partPath: partPath,
        targetPath: savePath,
        onProgress: onProgress,
        cancelToken: cancelToken,
      );
      if (segmentedSuccess) return savePath;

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

  /// 多段并行下载（弱网兜底）
  ///
  /// 单连接在移动网络下常被限速，此时把安装包切成若干段、
  /// 用多条连接同时抓取，往往能把总吞吐拉起来。
  /// 分段会清空已有的 `.part` 文件，因此只在单路通道全部被判慢后才调用。
  ///
  /// 返回 true 表示已下载完成并改名为正式文件；
  /// 返回 false 表示分段方案不适用或失败（半成品已清理，调用方可回退单路续传）。
  static Future<bool> _downloadSegmented({
    required UpdateAsset asset,
    required List<String> urls,
    required String partPath,
    required String targetPath,
    void Function(double? progress)? onProgress,
    UpdateCancelToken? cancelToken,
  }) async {
    final total = asset.size;
    // 体积太小或服务端未给出大小时分段没有意义
    if (total <= 0 || total < _segmentMinBytes || urls.isEmpty) return false;

    final partFile = File(partPath);

    try {
      // 分段需要整块重写，先丢掉单路阶段留下的半截文件
      if (await partFile.exists()) {
        await partFile.delete();
      }

      final placeholder = await partFile.open(mode: FileMode.write);
      await placeholder.truncate(total);
      await placeholder.close();

      final per = (total + _segmentCount - 1) ~/ _segmentCount;
      final segments = <List<int>>[];
      for (var i = 0; i < _segmentCount; i++) {
        final start = i * per;
        if (start >= total) break;
        var end = start + per - 1;
        if (end >= total) end = total - 1;
        segments.add([start, end]);
      }
      if (segments.length < 2) return false;

      final dio = _downloadClientFor();
      final overall = Stopwatch()..start();
      var received = 0;
      var aborted = false;

      Future<void> runSegment(int index, List<int> segment) async {
        final start = segment[0];
        final end = segment[1];
        // 段数多于通道时循环复用通道，让每条连接都跑在已知较快的镜像上
        final url = urls[index % urls.length];
        RandomAccessFile? handle;

        try {
          final response = await dio.get<ResponseBody>(
            url,
            cancelToken: cancelToken?.raw,
            options: Options(
              responseType: ResponseType.stream,
              headers: {'Range': 'bytes=$start-$end'},
              receiveTimeout: const Duration(minutes: 30),
              validateStatus: (status) => status != null && status < 400,
            ),
          );

          // 镜像忽略 Range 时会返回 200 和整包内容，继续写会写坏文件，直接放弃分段
          if (response.statusCode != 206) {
            throw const UpdateException('当前通道不支持分段下载');
          }

          final body = response.data;
          if (body == null) {
            throw const UpdateException('下载响应为空，请稍后重试');
          }

          handle = await partFile.open(mode: FileMode.writeOnly);
          await handle.setPosition(start);

          var windowBytes = 0;
          final window = Stopwatch()..start();

          await for (final chunk in body.stream) {
            if (cancelToken?.raw.isCancelled ?? false) {
              throw const UpdateCancelledException();
            }

            await handle.writeFrom(chunk);
            received += chunk.length;
            windowBytes += chunk.length;
            onProgress?.call(received / total);

            // 每 3 秒结一次速：整体平均速率仍上不去就说明并行也没用，
            // 尽快退出交给单路放开限速跑完
            if (window.elapsedMilliseconds >= 3000) {
              final windowRate = windowBytes * 1000 / window.elapsedMilliseconds;
              final averageRate = received * 1000 / overall.elapsedMilliseconds;
              if (aborted ||
                  (overall.elapsedMilliseconds > 6000 &&
                      windowRate < _slowChannelBytesPerSecond &&
                      averageRate < _slowChannelBytesPerSecond)) {
                aborted = true;
                throw const UpdateException('多段并行下载仍然过慢');
              }
              windowBytes = 0;
              window.reset();
            }
          }
        } finally {
          await handle?.close();
        }
      }

      await Future.wait<void>([
        for (var i = 0; i < segments.length; i++) runSegment(i, segments[i]),
      ]);

      final length = await partFile.length();
      if (length != total) {
        await partFile.writeAsBytes(const <int>[], flush: true);
        return false;
      }

      onProgress?.call(1);
      await partFile.rename(targetPath);
      return true;
    } on UpdateCancelledException {
      rethrow;
    } catch (_) {
      // 分段不可用：清掉半成品，交回单路续传逻辑重下
      try {
        if (await partFile.exists()) {
          await partFile.delete();
        }
      } catch (_) {
        // 清理失败不影响后续重试
      }
      return false;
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

  /// 给出下载顺序：历史速率快的优先，直连放最后兜底
  ///
  /// 镜像速度一天内能从 20MB/s 掉到 50KB/s，且同一时刻各家快慢完全随机，
  /// 与其花几秒预探测（探测结果也未必代表持续速率），不如直接开下：
  /// 第一个通道跑满 3 秒若达不到阈值，由下载处自动换下一个接续
  static List<String> _rankDownloadUrls(String url) {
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

    // 并列时按配置里的先后顺序排，不能直接拿 indexOf 现算：
    // sort 过程中列表元素一直在被交换，indexOf 取到的是当时的排位，
    // 比较结果自相矛盾，排序后的通道顺序会变得随机
    final Map<String, int> configuredOrder = <String, int>{
      for (var i = 0; i < mirrors.length; i++) mirrors[i]: i,
    };
    mirrors.sort((a, b) {
      final speedA = _measuredSpeeds[a] ?? -1;
      final speedB = _measuredSpeeds[b] ?? -1;
      if (speedA != speedB) return speedB.compareTo(speedA);
      return (configuredOrder[a] ?? 0).compareTo(configuredOrder[b] ?? 0);
    });

    return [...mirrors, ...direct];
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
        headers: {'User-Agent': 'Yunmeng'},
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
      // 版本号段异常长时（外部工具改过的 tag、拼错的文件名）int.parse 会
      // 抛 FormatException，让整个检查更新直接失败，这里按 0 处理
      return digits == null ? 0 : int.tryParse(digits) ?? 0;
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
      // 未命中目标版本时不能直接取第一个：发布页保留着历史安装包，
      // 接口返回的资产顺序不保证由新到旧，取首个可能把旧包当成新包下载。
      return _latestVersionAsset(matched);
    }

    return assets.length == 1 ? assets.first : null;
  }

  /// 在候选资产中挑出文件名里版本号最大的一个
  ///
  /// 用于未命中目标版本时的兜底挑选；文件名不含版本号时退回列表首个，
  /// 保持与旧行为一致。
  static UpdateAsset _latestVersionAsset(List<UpdateAsset> assets) {
    UpdateAsset? latest;
    var latestVersion = '';
    for (final asset in assets) {
      final match = RegExp(r'(\d+\.\d+\.\d+)').firstMatch(asset.name);
      if (match == null) continue;
      final version = match.group(1)!;
      if (latest == null || compareVersion(version, latestVersion) > 0) {
        latest = asset;
        latestVersion = version;
      }
    }
    return latest ?? assets.first;
  }

  /// 安装包资产的文件名关键词
  static List<String> _platformKeywords() => const ['android', 'apk'];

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