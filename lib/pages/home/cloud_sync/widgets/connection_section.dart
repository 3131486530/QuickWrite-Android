import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:quick_write/core/providers/cloud_sync_provider.dart';
import 'package:quick_write/core/services/cloud_sync/remote_storage.dart';
import 'package:quick_write/core/services/cloud_sync/sync_config_store.dart';
import 'package:quick_write/pages/home/cloud_sync/widgets/setting_input_tile.dart';
import 'package:quick_write/pages/home/settings/setting_widgets.dart';
import 'package:quick_write/shared/widgets/widgets.dart';

/// 云同步 - 服务连接分组
///
/// 提供 WebDAV 网盘（坚果云、Nextcloud 等）的连接配置
///
/// 分组内还会展示平台识别结果，说明章节将以归档包还是逐章的方式上传
class ConnectionSection extends StatefulWidget {
  const ConnectionSection({super.key});

  @override
  State<ConnectionSection> createState() => _ConnectionSectionState();
}

class _ConnectionSectionState extends State<ConnectionSection> {
  // ================= 状态属性 =================

  /// WebDAV 服务器地址输入控制器
  final TextEditingController _serverUrlController = TextEditingController();

  /// WebDAV 账号输入控制器
  final TextEditingController _usernameController = TextEditingController();

  /// WebDAV 密码输入控制器
  final TextEditingController _passwordController = TextEditingController();

  /// 远端目录输入控制器
  final TextEditingController _remoteDirController = TextEditingController(
    text: 'QuickWrite',
  );

  /// WebDAV 是否允许 http:// 明文连接（内网自建服务）
  bool _allowInsecureHttp = false;

  /// WebDAV 是否忽略证书错误（自签证书）
  bool _ignoreCertificateErrors = false;

  /// 密码是否以明文显示
  bool _obscurePassword = true;

  // ================= 生命周期 =================

  @override
  void initState() {
    super.initState();
    // 回填已保存的连接配置，便于快速重连
    final provider = context.read<CloudSyncProvider>();
    _serverUrlController.text = provider.serverUrl;
    _usernameController.text = provider.username;
    _allowInsecureHttp = provider.allowInsecureHttp;
    _ignoreCertificateErrors = provider.ignoreCertificateErrors;
    if (provider.remoteDir.isNotEmpty) {
      _remoteDirController.text = provider.remoteDir;
    }

    // 地址变化会改变平台识别结果（例如填入坚果云地址后章节改为打包上传），
    // 因此监听输入变化以实时刷新提示
    _serverUrlController.addListener(_onEndpointChanged);
  }

  @override
  void dispose() {
    // 释放输入控制器，避免内存泄漏
    _serverUrlController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    _remoteDirController.dispose();
    super.dispose();
  }

  /// 地址变化后刷新平台识别提示
  void _onEndpointChanged() {
    if (mounted) setState(() {});
  }

  // ================= 构建界面 =================

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<CloudSyncProvider>();

    return SettingSectionCard(
      title: '服务连接',
      children: [
        _buildProviderTile(),
        _buildServerUrlTile(),
        _buildUsernameTile(),
        _buildPasswordTile(),
        _buildAllowInsecureTile(),
        _buildIgnoreCertificateTile(),
        _buildRemoteDirTile(),
        _buildStrategyTile(),
        _buildActionRow(context, provider.isConnected, provider.isBusy),
      ],
    );
  }

  /// 服务提供商：当前仅支持 WebDAV
  Widget _buildProviderTile() {
    return SettingTile(
      icon: Icons.cloud_outlined,
      title: '服务提供商',
      subtitle: 'WebDAV 适配坚果云等网盘',
      trailing: const Text('WebDAV'),
    );
  }

  /// 服务器地址：填写 WebDAV 服务器地址
  Widget _buildServerUrlTile() {
    return SettingInputTile(
      icon: Icons.dns_outlined,
      title: '服务器地址',
      subtitle: _allowInsecureHttp
          ? 'http:// 或 https:// 开头的完整 WebDAV 地址'
          : '以 https:// 开头的完整 WebDAV 地址',
      controller: _serverUrlController,
      hintText: 'https://dav.jianguoyun.com/dav/',
    );
  }

  /// 账号：填写 WebDAV 登录账号
  Widget _buildUsernameTile() {
    return SettingInputTile(
      icon: Icons.person_outline,
      title: '账号',
      subtitle: '坚果云为你的登录账号',
      controller: _usernameController,
      hintText: '请输入账号',
    );
  }

  /// 密码：填写 WebDAV 密码或应用密码
  Widget _buildPasswordTile() {
    return SettingInputTile(
      icon: Icons.lock_outline,
      title: '密码',
      subtitle: '坚果云请使用「安全选项」中生成的应用密码',
      controller: _passwordController,
      hintText: '请输入密码',
      obscureText: _obscurePassword,
      suffixIcon: IconButton(
        icon: Icon(
          _obscurePassword
              ? Icons.visibility_outlined
              : Icons.visibility_off_outlined,
          size: 18,
        ),
        onPressed: () => setState(() => _obscurePassword = !_obscurePassword),
      ),
    );
  }

  /// 允许 HTTP 连接：内网自建服务多数没有 HTTPS
  Widget _buildAllowInsecureTile() {
    return SettingTile(
      icon: Icons.lock_open_outlined,
      title: '允许 HTTP 连接',
      subtitle: '内网自建服务（NAS 等）没有 HTTPS 时开启，账号密码将以明文传输',
      trailing: QwSwitch(
        value: _allowInsecureHttp,
        onChanged: (value) => setState(() => _allowInsecureHttp = value),
      ),
    );
  }

  /// 忽略证书错误：自签证书的服务器需要开启
  Widget _buildIgnoreCertificateTile() {
    return SettingTile(
      icon: Icons.verified_user_outlined,
      title: '忽略证书错误',
      subtitle: '服务器使用自签证书时开启，仅建议在自有服务器上使用',
      trailing: QwSwitch(
        value: _ignoreCertificateErrors,
        onChanged: (value) => setState(() => _ignoreCertificateErrors = value),
      ),
    );
  }

  /// 远端目录：云端的同步数据存放目录
  Widget _buildRemoteDirTile() {
    return SettingInputTile(
      icon: Icons.folder_open_outlined,
      title: '远端目录',
      subtitle: '同步数据在网盘中的存放目录',
      controller: _remoteDirController,
      hintText: 'QuickWrite',
    );
  }

  /// 平台识别结果：说明章节将以归档包还是逐章的方式上传
  Widget _buildStrategyTile() {
    final config = _formConfig;
    final packsChapters = config.packsChapters;

    return SettingTile(
      icon: Icons.info_outline,
      title: '识别结果：${config.platformLabel}',
      subtitle: packsChapters
          ? '该平台限制请求次数，章节每 100 章打包为一个文件，并直接覆盖写入以减少请求'
          : '章节将逐章上传，每次同步只传输改动过的章节',
    );
  }

  /// 底部操作按钮行：未连接时提供测试与连接，已连接时提供断开
  Widget _buildActionRow(BuildContext context, bool isConnected, bool isBusy) {
    /// 操作进行中显示的加载指示器
    const loadingIndicator = SizedBox(
      width: 16,
      height: 16,
      child: CircularProgressIndicator(strokeWidth: 2),
    );

    if (isConnected) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            if (isBusy) ...[loadingIndicator, const SizedBox(width: 12)],
            OutlinedButton.icon(
              onPressed: isBusy ? null : () => _disconnect(context),
              icon: const Icon(Icons.link_off, size: 16),
              label: const Text('断开连接'),
            ),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          if (isBusy) ...[loadingIndicator, const SizedBox(width: 12)],
          OutlinedButton.icon(
            onPressed: isBusy ? null : () => _testConnection(context),
            icon: const Icon(Icons.wifi_tethering, size: 16),
            label: const Text('测试连接'),
          ),
          const SizedBox(width: 12),
          FilledButton.icon(
            onPressed: isBusy ? null : () => _connect(context),
            icon: const Icon(Icons.link, size: 16),
            label: const Text('连接'),
          ),
        ],
      ),
    );
  }

  // ================= 操作处理 =================

  /// 由当前表单内容构造连接参数
  CloudConnectionConfig get _formConfig => CloudConnectionConfig(
    kind: RemoteStorageKind.webDav,
    endpoint: _serverUrlController.text,
    account: _usernameController.text,
    secret: _passwordController.text,
    remoteDir: _remoteDirController.text,
    allowInsecureHttp: _allowInsecureHttp,
    ignoreCertificateErrors: _ignoreCertificateErrors,
  );

  /// 测试连接：验证地址与凭据是否可用
  Future<void> _testConnection(BuildContext context) async {
    final config = _normalizedFormConfig;
    _syncFormWithConfig(config);
    final result = await context.read<CloudSyncProvider>().testConnection(
      config,
    );
    if (!context.mounted) return;
    SnackBarService.show(context, result.message);
  }

  /// 建立连接：保存配置并连接云服务
  Future<void> _connect(BuildContext context) async {
    final config = _normalizedFormConfig;
    _syncFormWithConfig(config);
    final result = await context.read<CloudSyncProvider>().connect(config);
    if (!context.mounted) return;
    SnackBarService.show(context, result.message);
  }

  /// 规范化后的连接参数
  ///
  /// 地址补齐协议、去掉末尾斜杠，远端目录去掉多余层级；
  /// 用户手工粘贴的地址也能直接使用，不会因斜杠拼接出错
  CloudConnectionConfig get _normalizedFormConfig {
    final config = _formConfig;
    return CloudConnectionConfig(
      kind: RemoteStorageKind.webDav,
      endpoint: SyncConfigStore.normalizeServerUrl(config.endpoint),
      account: config.account,
      secret: config.secret,
      remoteDir: SyncConfigStore.normalizeRemoteDir(config.remoteDir),
      allowInsecureHttp: config.allowInsecureHttp,
      ignoreCertificateErrors: config.ignoreCertificateErrors,
    );
  }

  /// 把规范化后的地址回填到输入框，让界面与真正生效的配置保持一致
  void _syncFormWithConfig(CloudConnectionConfig config) {
    setState(() {
      _serverUrlController.text = config.endpoint;
      _remoteDirController.text = config.remoteDir;
    });
  }

  /// 断开连接：清除连接状态
  ///
  /// 断开只停自动同步，不会把本地改动推上去。本地还有未推送的改动或
  /// 待确认的大改动时，必须先把这层后果说出来并改用警告样式，
  /// 否则用户会以为断开只是停掉定时器、内容已经安全
  void _disconnect(BuildContext context) {
    final provider = context.read<CloudSyncProvider>();
    final unsynced = provider.hasUnsyncedChanges;
    final hasPendingRisk = provider.pendingRisk != null;

    final notes = <String>['断开后将停止自动同步，云端数据会被保留。'];
    if (unsynced) {
      notes.add('本机仍有未同步的改动，断开后这些改动不会再上传到云端，建议先点「立即同步」推送一次。');
    }
    if (hasPendingRisk) {
      notes.add('还有一次改动较大的同步待确认，断开后需要重新连接才能继续。');
    }
    notes.add('确定要断开连接吗？');

    showConfirmDialog(
      context: context,
      title: '断开连接',
      description: notes.join(''),
      type: unsynced || hasPendingRisk ? ConfirmType.warning : ConfirmType.info,
      confirmText: '断开',
      cancelText: '取消',
      onConfirm: () {
        context.read<CloudSyncProvider>().disconnect();
      },
    );
  }
}
