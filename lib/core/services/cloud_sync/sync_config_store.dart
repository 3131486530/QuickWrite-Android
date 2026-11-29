import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:quick_write/core/services/app_paths.dart';
import 'package:quick_write/core/services/cloud_sync/remote_storage.dart';
import 'package:quick_write/core/services/cloud_sync/s3_client.dart';
import 'package:quick_write/core/services/cloud_sync/sync_models.dart';

/// 云同步配置存储
///
/// 负责云同步配置在本机上的持久化，配置分为两部分存放：
/// - 非敏感配置（平台类型、服务器地址、账号、远端目录、同步开关等）
///   写入 {应用根目录}/sync/config.json
/// - 密钥（WebDAV 密码、S3 Secret Key）写入系统安全存储，避免以明文形式落盘
///
/// 该配置属于设备私有数据，不参与云端同步
class SyncConfigStore {
  // ================= 单例模式 =================

  static final SyncConfigStore instance = SyncConfigStore._internal();
  SyncConfigStore._internal();

  // ================= 常量定义 =================

  /// 配置文件名
  static const String _configFileName = 'config.json';

  /// WebDAV 密码在系统安全存储中的键名
  static const String _passwordKey = 'cloud_sync_password';

  /// S3 Secret Key 在系统安全存储中的键名
  static const String _s3SecretKeyKey = 'cloud_sync_s3_secret_key';

  /// 默认远端目录名
  static const String defaultRemoteDir = 'QuickWrite';

  /// 默认自动同步间隔（分钟）
  static const int defaultSyncIntervalMinutes = 30;

  /// 表示「实时同步」的间隔取值
  ///
  /// 间隔为 0 时不启动周期性定时器，改为在每次本地保存后立即同步
  static const int realtimeSyncIntervalMinutes = 0;

  // ================= 状态属性 =================

  /// 存储平台（WebDAV / S3）
  RemoteStorageKind storageKind = RemoteStorageKind.webDav;

  /// 服务器地址（WebDAV）或服务端点（S3）
  String serverUrl = '';

  /// 登录账号（WebDAV）或 Access Key（S3）
  String username = '';

  /// S3 区域
  String s3Region = kS3DefaultRegion;

  /// S3 存储桶
  String s3Bucket = '';

  /// S3 是否使用路径风格访问
  bool s3PathStyle = false;

  /// WebDAV 是否允许 http:// 明文连接（内网自建服务）
  bool allowInsecureHttp = false;

  /// WebDAV 是否忽略证书错误（自签证书）
  bool ignoreCertificateErrors = false;

  /// 云端同步数据存放目录（S3 下作为对象键前缀）
  String remoteDir = defaultRemoteDir;

  /// 是否已建立连接
  bool isConnected = false;

  /// 上次同步完成时间
  DateTime? lastSyncTime;

  /// 是否启用自动同步
  bool autoSyncEnabled = false;

  /// 自动同步间隔（分钟），0 表示实时同步
  int syncIntervalMinutes = defaultSyncIntervalMinutes;

  /// 应用启动时自动同步
  bool syncOnStartup = false;

  /// 应用退出时自动同步
  bool syncOnExit = false;

  /// 是否启用实时同步
  bool get isRealtimeSync => syncIntervalMinutes <= realtimeSyncIntervalMinutes;

  /// WebDAV 登录密码（仅保存在内存与系统安全存储中）
  String _password = '';
  String get password => _password;

  /// S3 Secret Key（仅保存在内存与系统安全存储中）
  String _s3SecretKey = '';
  String get s3SecretKey => _s3SecretKey;

  /// 系统安全存储实例
  final FlutterSecureStorage _secureStorage = const FlutterSecureStorage();

  /// 配置文件完整路径
  String? _configFilePath;

  /// 是否已初始化
  bool _isInitialized = false;
  bool get isInitialized => _isInitialized;

  // ================= 初始化方法 =================

  /// 初始化配置存储
  ///
  /// 从本机读取已保存的云同步配置，应在应用启动时调用
  Future<void> initialize() async {
    if (_isInitialized) {
      debugPrint('SyncConfigStore 已经初始化，跳过重复初始化');
      return;
    }

    // 确保 AppPaths 已初始化
    if (!AppPaths.instance.isInitialized) {
      await AppPaths.instance.initialize();
    }

    // 构建配置文件路径
    final syncPath = await AppPaths.instance.getSyncPath();
    _configFilePath = '$syncPath${Platform.pathSeparator}$_configFileName';

    await _load();
    _isInitialized = true;
    debugPrint('SyncConfigStore 初始化完成');
  }

  // ================= 读取方法 =================

  /// 从本机加载配置
  Future<void> _load() async {
    // 读取非敏感配置
    if (_configFilePath != null) {
      final configFile = File(_configFilePath!);
      if (await configFile.exists()) {
        try {
          final jsonMap =
              json.decode(await configFile.readAsString())
                  as Map<String, dynamic>;
          storageKind = RemoteStorageKind.fromId(
            _readConfigString(jsonMap, 'storageKind'),
          );
          serverUrl = _readConfigString(jsonMap, 'serverUrl') ?? '';
          username = _readConfigString(jsonMap, 'username') ?? '';
          s3Region = _readConfigString(jsonMap, 's3Region') ?? kS3DefaultRegion;
          s3Bucket = _readConfigString(jsonMap, 's3Bucket') ?? '';
          s3PathStyle = _readConfigBool(jsonMap, 's3PathStyle') ?? false;
          allowInsecureHttp = _readConfigBool(jsonMap, 'allowInsecureHttp') ?? false;
          ignoreCertificateErrors =
              _readConfigBool(jsonMap, 'ignoreCertificateErrors') ?? false;
          remoteDir = _readConfigString(jsonMap, 'remoteDir') ?? defaultRemoteDir;
          isConnected = _readConfigBool(jsonMap, 'isConnected') ?? false;
          final String? rawLastSyncTime =
              _readConfigString(jsonMap, 'lastSyncTime');
          lastSyncTime = rawLastSyncTime == null
              ? null
              : DateTime.tryParse(rawLastSyncTime);
          autoSyncEnabled = _readConfigBool(jsonMap, 'autoSyncEnabled') ?? false;
          final int rawInterval =
              _readConfigInt(jsonMap, 'syncIntervalMinutes') ??
                  defaultSyncIntervalMinutes;
          // 负数间隔没有意义，且 isRealtimeSync 用 <= 0 判定，
          // 脏数据会让同步被误判为实时模式而高频请求，坚果云配额很快耗尽
          syncIntervalMinutes =
              rawInterval < 0 ? defaultSyncIntervalMinutes : rawInterval;
          syncOnStartup = _readConfigBool(jsonMap, 'syncOnStartup') ?? false;
          syncOnExit = _readConfigBool(jsonMap, 'syncOnExit') ?? false;
        } catch (e) {
          debugPrint('读取云同步配置失败: $e');
        }
      }
    }

    // 只有在确实保存过连接配置时才访问系统密钥环。
    //
    // Linux 上密钥由 gnome-keyring 保管，登录密钥环未解锁时（例如开启了自动登录，
    // PAM 拿不到密码就无法解锁），任何读取都会弹出「需要认证」的系统对话框。
    // 没用过云同步的用户不该被要求输入系统密码，否则会误以为应用在越权取密钥。
    if (serverUrl.isEmpty && s3Bucket.isEmpty) {
      return;
    }

    // 读取密钥
    try {
      _password = await _secureStorage.read(key: _passwordKey) ?? '';
    } catch (e) {
      debugPrint('读取云同步密码失败: $e');
    }
    try {
      _s3SecretKey = await _secureStorage.read(key: _s3SecretKeyKey) ?? '';
    } catch (e) {
      debugPrint('读取 S3 密钥失败: $e');
    }
  }

  // ================= 保存方法 =================

  /// 保存非敏感配置
  ///
  /// 返回是否保存成功
  Future<bool> saveConfig() async {
    if (_configFilePath == null) {
      debugPrint('云同步配置路径为空，无法保存');
      return false;
    }

    try {
      final jsonMap = <String, dynamic>{
        'storageKind': storageKind.id,
        'serverUrl': serverUrl,
        'username': username,
        's3Region': s3Region,
        's3Bucket': s3Bucket,
        's3PathStyle': s3PathStyle,
        'allowInsecureHttp': allowInsecureHttp,
        'ignoreCertificateErrors': ignoreCertificateErrors,
        'remoteDir': remoteDir,
        'isConnected': isConnected,
        'lastSyncTime': lastSyncTime?.toIso8601String(),
        'autoSyncEnabled': autoSyncEnabled,
        'syncIntervalMinutes': syncIntervalMinutes,
        'syncOnStartup': syncOnStartup,
        'syncOnExit': syncOnExit,
      };
      final content = const JsonEncoder.withIndent('  ').convert(jsonMap);
      final String configPath = _configFilePath!;
      await File(configPath).parent.create(recursive: true);
      final File configTempFile = File('$configPath$kSyncTempSuffix');
      await configTempFile.writeAsString(content, flush: true);
      await configTempFile.rename(configPath);
      return true;
    } catch (e) {
      debugPrint('保存云同步配置失败: $e');
      return false;
    }
  }

  /// 保存密码到系统安全存储
  ///
  /// 返回是否保存成功
  Future<bool> savePassword(String value) async {
    _password = value;
    try {
      await _secureStorage.write(key: _passwordKey, value: value);
      return true;
    } catch (e) {
      debugPrint('保存云同步密码失败: $e');
      return false;
    }
  }

  /// 保存 S3 Secret Key 到系统安全存储
  ///
  /// 返回是否保存成功
  Future<bool> saveS3SecretKey(String value) async {
    _s3SecretKey = value;
    try {
      await _secureStorage.write(key: _s3SecretKeyKey, value: value);
      return true;
    } catch (e) {
      debugPrint('保存 S3 密钥失败: $e');
      return false;
    }
  }

  // ================= 工具方法 =================

  /// 由当前保存的配置构造连接参数
  CloudConnectionConfig get connectionConfig => CloudConnectionConfig(
    kind: storageKind,
    endpoint: serverUrl,
    account: username,
    secret: storageKind == RemoteStorageKind.s3 ? s3SecretKey : password,
    remoteDir: remoteDir,
    region: s3Region,
    bucket: s3Bucket,
    pathStyle: s3PathStyle,
    allowInsecureHttp: allowInsecureHttp,
    ignoreCertificateErrors: ignoreCertificateErrors,
  );

  /// 规范化远端目录
  ///
  /// 去除首尾多余的斜杠与重复分隔符，丢弃 `.`、`..` 这类会逃出同步根目录的层级，
  /// 为空时使用默认目录
  static String normalizeRemoteDir(String dir) {
    final segments = <String>[];
    for (final segment in dir.trim().split('/')) {
      final value = segment.trim();
      // 空段来自重复的斜杠，`.` 与 `..` 会跳出同步根目录，一律忽略
      if (value.isEmpty || value == '.' || value == '..') continue;
      segments.add(value);
    }
    return segments.isEmpty ? defaultRemoteDir : segments.join('/');
  }

  /// 规范化服务器地址
  ///
  /// 用户经常直接粘贴域名或带尾部斜杠的地址，这里补齐 https:// 并去掉末尾斜杠，
  /// 避免地址校验通过、拼接出来的请求路径却多出斜杠；
  /// 坚果云的 WebDAV 入口固定为 dav.jianguoyun.com/dav，只填了主域名或漏了
  /// /dav 时一并纠正，否则后续所有请求都会落到 404
  static String normalizeServerUrl(String url) {
    var value = url.trim();
    if (value.isEmpty) return value;
    if (!value.contains('://')) value = 'https://$value';

    final uri = Uri.tryParse(value);
    if (uri == null || uri.host.isEmpty) return value;

    var host = uri.host;
    if (host.toLowerCase() == kJianguoyunHost) host = 'dav.$kJianguoyunHost';

    var path = uri.path;
    while (path.endsWith('/')) {
      path = path.substring(0, path.length - 1);
    }
    if (isJianguoyunHost(host) && path.isEmpty) path = '/dav';

    return uri.replace(host: host, path: path).toString();
  }
}


// ================= 配置字段读取辅助 =================
//
// 配置 JSON 可能被外部改写（手工编辑、同步冲突副本、旧版本不兼容字段），
// 单个字段类型异常时若直接使用 `as String?` 会抛 TypeError，
// 导致外层 catch 丢弃整份配置——用户的服务器地址、账号等连接信息会整体"消失"。
// 这里逐字段做类型校验，脏字段只回落默认值，其余字段照常生效。

String? _readConfigString(Map<String, dynamic> map, String key) {
  final Object? value = map[key];
  return value is String ? value : null;
}

bool? _readConfigBool(Map<String, dynamic> map, String key) {
  final Object? value = map[key];
  return value is bool ? value : null;
}

int? _readConfigInt(Map<String, dynamic> map, String key) {
  final Object? value = map[key];
  if (value is int) return value;
  // 兼容被写成字符串的数字（旧版本或手工编辑常见）
  if (value is String) return int.tryParse(value.trim());
  return null;
}
