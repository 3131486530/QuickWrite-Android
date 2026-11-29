import 'dart:io';
import 'package:archive/archive_io.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;

/// 导出内容保存服务（移动端）
///
/// 移动端受分区存储限制，无法通过真实文件路径直接写入公共目录，
/// 因此导出内容先落到应用私有的临时中转目录，再由本服务打包成单个文件，
/// 通过系统「保存」选择器写入用户指定的公共位置。
class ExportSaverService {
  /// 单例实例
  static final ExportSaverService instance = ExportSaverService._internal();
  ExportSaverService._internal();

  /// 创建导出中转目录
  ///
  /// 返回应用临时目录下的一个全新文件夹，供导出内容先落盘再打包
  Future<Directory> createStagingDirectory() async {
    return Directory.systemTemp.createTemp('quick_write_export_');
  }

  /// 将中转目录中的导出内容保存到公共存储
  ///
  /// - 内容只有一个文件时，直接保存该文件，不做多余的打包
  /// - 内容包含多个文件或目录结构时，统一打包成一个 zip 再保存
  ///
  /// [stagingDirectory] 导出中转目录
  /// [preferredName] 打包为 zip 时使用的默认文件名（不含扩展名）
  ///
  /// 返回保存后文件的路径；用户在系统保存框取消时返回 null
  Future<String?> saveToPublicStorage({
    required Directory stagingDirectory,
    required String preferredName,
  }) async {
    final contents = await stagingDirectory
        .list()
        .where((entity) => entity is File || entity is Directory)
        .toList();

    if (contents.isEmpty) {
      throw Exception('没有可保存的导出内容');
    }

    // 单个文件：直接保存原文件
    if (contents.length == 1 && contents.first is File) {
      final file = contents.first as File;
      return FilePicker.platform.saveFile(
        dialogTitle: '选择保存位置',
        fileName: _sanitizeFileName(p.basename(file.path)),
        bytes: await file.readAsBytes(),
      );
    }

    // 多个文件或目录结构：打包成一个 zip 便于保存
    //
    // 打包过程逐项写入磁盘上的 zip，而不是把全部内容堆在内存里再一次性编码：
    // 整本导出动辄几十兆，内存里同时保留原始内容与压缩结果，
    // 在中低端安卓机上很容易被系统直接杀掉
    final zipFile = File(
      p.join(stagingDirectory.path, '${_sanitizeFileName(preferredName)}.zip'),
    );
    final encoder = ZipFileEncoder();
    encoder.create(zipFile.path);
    try {
      for (final entity in contents) {
        final entryName = p.basename(entity.path);
        if (entity is File) {
          encoder.addFile(entity, entryName);
        } else if (entity is Directory) {
          _addDirectoryToEncoder(encoder, entity, entryName);
        }
      }
    } finally {
      // 无论打包是否中断都要收尾，否则 zip 尾部目录信息缺失、文件不可用
      encoder.closeSync();
    }

    if (!await zipFile.exists() || await zipFile.length() == 0) {
      throw Exception('打包失败');
    }

    // 保存框只接受内存字节，这里读的已是压缩后的单个文件，内存占用可控
    return FilePicker.platform.saveFile(
      dialogTitle: '选择保存位置',
      fileName: p.basename(zipFile.path),
      type: FileType.custom,
      allowedExtensions: ['zip'],
      bytes: await zipFile.readAsBytes(),
    );
  }

  /// 将目录（含子文件夹）中的文件加入压缩包
  ///
  /// [encoder] 正在写入的压缩包编码器
  /// [directory] 待加入的目录
  /// [archivePath] 该目录在压缩包内的根路径
  void _addDirectoryToEncoder(
    ZipFileEncoder encoder,
    Directory directory,
    String archivePath,
  ) {
    for (final entity in directory.listSync(recursive: true, followLinks: false)) {
      if (entity is! File) continue;
      // 压缩包内部统一使用 "/" 作为路径分隔符
      final relativePath = p
          .relative(entity.path, from: directory.path)
          .replaceAll(Platform.pathSeparator, '/');
      encoder.addFile(entity, '$archivePath/$relativePath');
    }
  }

  /// 清理中转目录
  Future<void> disposeStagingDirectory(Directory stagingDirectory) async {
    if (await stagingDirectory.exists()) {
      await stagingDirectory.delete(recursive: true);
    }
  }

  /// 清理文件名中的非法字符
  ///
  /// 标题可能以空格或非法字符为主，清洗后为空会导致保存框拿不到文件名，
  /// 因此统一兜底为 export
  String _sanitizeFileName(String fileName) {
    final cleaned = fileName.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();
    return cleaned.isEmpty ? 'export' : cleaned;
  }
}
