import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:quick_write/core/services/translation/mymemory_translator.dart';
import 'package:quick_write/core/services/translation/translation_cache.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 轻小说阅读页的翻译服务
///
/// 只有一条通道：MyMemory 免 key 公共接口。渲染期调用 [translateSync] 绝不阻塞：
/// 命中缓存直接返回译文，没命中先返回日文原文，同时把这段排进后台队列；
/// 后台译完一批就把 [revision] 自增一次，页面据此重建，正文逐段换成中文。
///
/// 请求串行 + 固定间隔，避免给公共接口打并发；连续失败到阈值或撞上当日额度
/// 上限时暂停一段时间，期间只显示原文，不做无效请求。
class TranslationService {
  TranslationService._();

  /// 全局单例，页面与顶层翻译函数共用
  static final TranslationService instance = TranslationService._();

  /// 译完一批自增，页面监听它刷新
  final ValueNotifier<int> revision = ValueNotifier<int>(0);

  /// 开关存 shared_preferences，默认打开（用户可以关）
  static const String _enabledKey = 'translation.mymemory.enabled';

  /// 两次请求之间的间隔
  static const Duration _requestGap = Duration(milliseconds: 80);

  /// 连续失败到这个数就歇一会儿，避免把时间耗在打不通的接口上
  static const int _maxConsecutiveFailures = 5;

  /// 普通失败后的冷却时间
  static const Duration _failureCooldown = Duration(minutes: 10);

  /// 额度用完后的冷却时间
  static const Duration _quotaCooldown = Duration(hours: 6);

  final MyMemoryTranslator _translator = MyMemoryTranslator();
  final TranslationCache _cache = TranslationCache();

  /// 待译队列：键是原文哈希，值保留插入顺序，天然就是先进先出
  final Map<String, String> _pending = <String, String>{};

  bool _enabled = true;
  bool _ready = false;
  bool _running = false;

  int _requestCount = 0;
  int _failureCount = 0;
  int _consecutiveFailures = 0;
  DateTime? _pausedUntil;

  /// 在线翻译是否打开
  bool get enabled => _enabled;

  /// 已缓存的译文条数
  int get cacheSize => _cache.length;

  /// 本次启动后发起的请求数
  int get requestCount => _requestCount;

  /// 本次启动后失败的请求数
  int get failureCount => _failureCount;

  /// 当前是否处于暂停状态（连续失败或额度用尽）
  bool get paused {
    final DateTime? until = _pausedUntil;
    return until != null && DateTime.now().isBefore(until);
  }

  /// 待译队列长度
  int get pendingCount => _pending.length;

  /// 读开关与磁盘缓存，重复调用只生效一次
  Future<void> warmUp() async {
    if (_ready) return;
    _ready = true;
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      _enabled = prefs.getBool(_enabledKey) ?? true;
    } catch (error) {
      debugPrint('读取翻译开关失败: $error');
    }
    await _cache.load();
  }

  /// 切换开关并落盘；关掉时清空待译队列，打开时让页面重画一次
  Future<void> setEnabled(bool value) async {
    _enabled = value;
    if (!value) _pending.clear();
    revision.value++;
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_enabledKey, value);
    } catch (error) {
      debugPrint('保存翻译开关失败: $error');
    }
  }

  /// 渲染期取译文
  ///
  /// 命中缓存返回中文；否则原样返回 [text] 并把这段排进后台队列，
  /// 下一次界面刷新时就会换成译文。
  String translateSync(String text) {
    final String source = text.trim();
    if (source.isEmpty) return text;
    if (!_enabled || paused) return text;

    final String key = _hashOf(source);
    final String? cached = _cache.get(key);
    if (cached != null) return cached;

    _enqueue(key, source);
    return text;
  }

  /// 把内存里的译文立刻写盘，页面退出时调用
  Future<void> flush() => _cache.flush();

  /// 清空译文缓存
  Future<void> clearCache() async {
    await _cache.clear();
    revision.value++;
  }

  static String _hashOf(String text) {
    return sha256.convert(utf8.encode(text)).toString();
  }

  void _enqueue(String key, String source) {
    if (_pending.containsKey(key)) return;
    _pending[key] = source;
    unawaited(_drain());
  }

  Future<void> _drain() async {
    if (_running) return;
    _running = true;
    try {
      while (_enabled && _pending.isNotEmpty) {
        final DateTime? until = _pausedUntil;
        if (until != null && DateTime.now().isBefore(until)) break;
        final List<String> keys = <String>[];
        final List<String> sources = <String>[];
        final StringBuffer buffer = StringBuffer();
        for (final String key in _pending.keys.toList()) {
          final String piece = _pending[key] ?? '';
          if (piece.isEmpty) {
            _pending.remove(key);
            continue;
          }
          final int next = buffer.length + piece.length + 1;
          if (buffer.isNotEmpty && next > MyMemoryTranslator.chunkLimit) break;
          if (buffer.isNotEmpty) buffer.write('\n');
          buffer.write(piece);
          keys.add(key);
          sources.add(piece);
          if (keys.length >= 20) break;
        }
        if (keys.isEmpty) break;
        for (final String key in keys) {
          _pending.remove(key);
        }
        await Future<void>.delayed(_requestGap);
        await _translateBatch(keys, sources, buffer.toString());
      }
    } finally {
      _running = false;
    }
  }

  Future<void> _translateBatch(
    List<String> keys,
    List<String> sources,
    String batch,
  ) async {
    if (keys.length == 1) {
      await _translateOne(keys.first, sources.first);
      return;
    }
    _requestCount++;
    try {
      final String translated = await _translator.translate(batch);
      final List<String> lines = translated.split('\n');
      if (lines.length == keys.length) {
        for (int i = 0; i < keys.length; i++) {
          final String line = lines[i].trim();
          if (line.isNotEmpty) _cache.put(keys[i], line);
        }
        _consecutiveFailures = 0;
        revision.value++;
        return;
      }
      for (int i = 0; i < keys.length; i++) {
        await Future<void>.delayed(_requestGap);
        await _translateOne(keys[i], sources[i]);
      }
    } on TranslationQuotaException {
      _pausedUntil = DateTime.now().add(_quotaCooldown);
    } on TranslationException {
      _fail();
    } catch (error) {
      _fail();
      debugPrint('批量翻译异常：$error');
    }
  }

  Future<void> _translateOne(String key, String source) async {
    _requestCount++;
    try {
      final String translated = await _translator.translate(source);
      if (translated.isEmpty) {
        _fail();
        return;
      }
      _cache.put(key, translated);
      _consecutiveFailures = 0;
      revision.value++;
      // 这一条虽然拿到了译文，但接口已经提示额度用完，后面的就别再发了
      if (_translator.quotaExhausted) {
        _pausedUntil = DateTime.now().add(_quotaCooldown);
      }
    } on TranslationQuotaException catch (error) {
      _pausedUntil = DateTime.now().add(_quotaCooldown);
      debugPrint('翻译暂停：${error.message}');
    } on TranslationException catch (error) {
      _fail();
      debugPrint('翻译失败：${error.message}');
    } catch (error) {
      _fail();
      debugPrint('翻译异常：$error');
    }
  }

  void _fail() {
    _failureCount++;
    _consecutiveFailures++;
    if (_consecutiveFailures >= _maxConsecutiveFailures) {
      _pausedUntil = DateTime.now().add(_failureCooldown);
      _consecutiveFailures = 0;
    }
  }
}