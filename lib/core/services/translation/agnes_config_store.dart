import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Agnes 通道配置：访问串存安全存储，模型与地址存轻量偏好。
class AgnesConfigStore {
  static const String _keySlot = 'translation.agnes.key';
  static const String _modelSlot = 'translation.agnes.model';
  static const String _baseSlot = 'translation.agnes.base';

  /// 旧版默认基址，读到即视为未设置，让设置页回落到新的默认地址
  static const String _legacyBase = 'https://apihub.agnes-ai.com/v1';

  final FlutterSecureStorage _secure = const FlutterSecureStorage();

  Future<String> readKey() async {
    final String? value = await _secure.read(key: _keySlot);
    return value == null ? '' : value.trim();
  }

  Future<void> writeKey(String value) async {
    final String trimmed = value.trim();
    if (trimmed.isEmpty) {
      await _secure.delete(key: _keySlot);
      return;
    }
    await _secure.write(key: _keySlot, value: trimmed);
  }

  Future<String> readModel() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final String? value = prefs.getString(_modelSlot);
    return value == null ? '' : value.trim();
  }

  Future<void> writeModel(String value) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setString(_modelSlot, value.trim());
  }

  Future<String> readBase() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final String? value = prefs.getString(_baseSlot);
    final String base = value == null ? '' : value.trim();
    return base == _legacyBase ? '' : base;
  }

  Future<void> writeBase(String value) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setString(_baseSlot, value.trim());
  }
}