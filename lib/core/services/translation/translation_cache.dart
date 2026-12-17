import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:quick_write/core/services/app_paths.dart';

/// 译文缓存
///
/// 两级结构：内存里的近似 LRU，外加缓存目录下的一个 JSON 文件。
/// 内存保证渲染期取译文不碰磁盘，落盘保证退出应用后重进不用重译。
///
/// 键是原文的 sha256，值是译文；条目超过 [maxEntries] 时丢最久没被读过的那条。
class TranslationCache {
  TranslationCache({this.maxEntries = 6000});

  /// 最多保留的条目数
  final int maxEntries;

  static const String _fileName = 'kakuyomu_translation_cache.json';

  /// 落盘合并窗口：一段正文会连着产生几十条译文，攒一小会儿再写一次
  static const Duration _flushDelay = Duration(seconds: 2);

  /// 插入顺序即新旧顺序，取用时把命中项移到末尾
  final Map<String, String> _entries = <String, String>{};

  File? _file;
  bool _loaded = false;
  bool _dirty = false;
  Timer? _flushTimer;

  /// 当前缓存的条目数
  int get length => _entries.length;

  /// 从磁盘读回缓存，重复调用只生效一次
  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final String dir = await AppPaths.instance.getCachePath();
      final File file = File('$dir${Platform.pathSeparator}$_fileName');
      _file = file;
      if (!await file.exists()) return;
      final String raw = await file.readAsString();
      if (raw.trim().isEmpty) return;
      final Object? decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      decoded.forEach((Object? key, Object? value) {
        if (key is String && value is String && value.isNotEmpty) {
          _entries[key] = value;
        }
      });
      _trim();
    } catch (error) {
      debugPrint('读取翻译缓存失败: $error');
    }
  }

  /// 取译文，命中时顺便提到最新位置
  String? get(String key) {
    final String? value = _entries.remove(key);
    if (value == null) return null;
    _entries[key] = value;
    return value;
  }

  /// 写入一条译文，稍后合并落盘
  void put(String key, String value) {
    if (key.isEmpty || value.isEmpty) return;
    _entries.remove(key);
    _entries[key] = value;
    _trim();
    _dirty = true;
    _flushTimer?.cancel();
    _flushTimer = Timer(_flushDelay, () {
      unawaited(flush());
    });
  }

  /// 立即把内存里的内容写到磁盘
  Future<void> flush() async {
    if (!_dirty) return;
    final File? file = _file;
    if (file == null) return;
    _dirty = false;
    try {
      await file.writeAsString(jsonEncode(_entries));
    } catch (error) {
      debugPrint('写入翻译缓存失败: $error');
    }
  }

  /// 清空缓存，设置页的「清空译文缓存」用
  Future<void> clear() async {
    _entries.clear();
    _dirty = true;
    await flush();
  }

  void _trim() {
    while (_entries.length > maxEntries) {
      _entries.remove(_entries.keys.first);
    }
  }
}