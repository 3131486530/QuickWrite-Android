import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quick_write/core/services/dictionary/offline_dictionary.dart';

/// 离线词典的状态快照
///
/// 只承载页面用得到的字段，词表原文与匹配索引留在引擎内部；
/// 每次变更整体重建一份快照，`==` 只比修订号，
/// 避免把上万条的词表做一次深比较。
class OfflineDictionaryState {
  const OfflineDictionaryState({
    required this.enabled,
    required this.isLoaded,
    required this.entryCount,
    required this.invalidLineCount,
    required this.duplicateCount,
    required this.rawText,
    required this.revision,
  });

  factory OfflineDictionaryState.fromEngine(
    OfflineDictionaryEngine engine, {
    int revision = 0,
  }) {
    return OfflineDictionaryState(
      enabled: engine.enabled,
      isLoaded: engine.isLoaded,
      entryCount: engine.entryCount,
      invalidLineCount: engine.invalidLineCount,
      duplicateCount: engine.duplicateCount,
      rawText: engine.rawText,
      revision: revision,
    );
  }

  /// 阅读时是否把日文替换为中文
  final bool enabled;

  /// 词表是否已从本地读出
  final bool isLoaded;

  /// 有效条目数
  final int entryCount;

  /// 格式无效（缺少分隔符）的行数
  final int invalidLineCount;

  /// 重复原文的条目数
  final int duplicateCount;

  /// 当前词表原文
  final String rawText;

  /// 修订号：引擎每次变更自增，供 `==` 判重
  final int revision;

  /// 词表是否为空
  bool get isEmpty => entryCount == 0;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is OfflineDictionaryState && other.revision == revision;

  @override
  int get hashCode => revision.hashCode;
}

/// 离线词典控制器
///
/// 全部读写都转发给 [OfflineDictionaryEngine]，引擎只保留解析与翻译逻辑，
/// 通知改由这里自增修订号并发布新的不可变快照。
final NotifierProvider<OfflineDictionaryController, OfflineDictionaryState>
offlineDictionaryProvider =
    NotifierProvider<OfflineDictionaryController, OfflineDictionaryState>(
      OfflineDictionaryController.new,
    );

/// 离线词典控制器实现
class OfflineDictionaryController extends Notifier<OfflineDictionaryState> {
  late final OfflineDictionaryEngine _engine = OfflineDictionaryEngine()
    ..onChanged = _publish;

  /// 引擎本体：供翻译等纯计算入口直接取用
  OfflineDictionaryEngine get engine => _engine;

  bool _ready = false;

  @override
  OfflineDictionaryState build() {
    _engine.onChanged = _publish;
    _ready = true;
    ref.onDispose(() {
      _ready = false;
      _engine.onChanged = null;
    });
    return OfflineDictionaryState.fromEngine(_engine);
  }

  /// 引擎有变更时发布新快照
  void _publish() {
    if (!_ready) return;
    state = OfflineDictionaryState.fromEngine(
      _engine,
      revision: state.revision + 1,
    );
  }

  /// 首次加载词典与开关状态
  Future<void> ensureLoaded() => _engine.ensureLoaded();

  /// 启用或停用译文
  Future<void> setEnabled(bool value) => _engine.setEnabled(value);

  /// 保存编辑后的词典文本
  Future<DictionaryParseResult> saveText(String text) => _engine.saveText(text);

  /// 恢复为示例词典
  Future<DictionaryParseResult> restoreSeed() => _engine.restoreSeed();

  /// 清空全部条目（保留开关状态）
  Future<DictionaryParseResult> clearEntries() => _engine.clearEntries();

  /// 仅测试用：清掉内存缓存
  void resetForTest() => _engine.resetForTest();

  /// 把文本中的日文按词典替换为中文
  String translate(String text) => _engine.translate(text);

  /// 无视开关直接按当前词典替换
  String applyDictionary(String text) => _engine.applyDictionary(text);

  /// 取走并清空本轮累积的未覆盖片段
  List<String> takeAutoGaps() => _engine.takeAutoGaps();

  /// 自动体检：一次调用给出整份词表的健康度
  Map<String, Object> autoDiagnose(String dictionaryText) =>
      _engine.autoDiagnose(dictionaryText);
}