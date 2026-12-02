import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:docx_to_text/docx_to_text.dart';
import 'package:flutter/material.dart';
import 'package:quick_write/core/constants/constants.dart';
import 'package:quick_write/core/models/chapter.dart';
import 'package:quick_write/core/models/volume.dart';
import 'package:quick_write/core/services/app_paths.dart';
import 'package:quick_write/core/services/book_import_source.dart';
import 'package:quick_write/core/utils/relative_path_utils.dart';
import 'package:quick_write/core/utils/text_parser.dart';
import 'package:quick_write/core/utils/word_count_utils.dart';
import 'package:uuid/uuid.dart';

/// 导入进度回调类型
typedef ProgressCallback = void Function(int current, int total, String status);

/// 导入结果
class ImportResult {
  /// 是否成功
  final bool success;
  
  /// 错误信息（失败时）
  final String? errorMessage;
  
  /// 书名
  final String bookTitle;
  
  /// 书籍文件夹路径
  final String bookFolderPath;
  
  /// 识别到的章节数量
  final int chapterCount;
  
  /// 识别到的分卷数量
  final int volumeCount;
  
  /// 总字数
  final int totalWordCount;
  
  /// 章节列表
  final List<ChapterModel> chapters;
  
  /// 分卷列表
  final List<VolumeModel> volumes;
  
  ImportResult({
    required this.success,
    this.errorMessage,
    this.bookTitle = '',
    this.bookFolderPath = '',
    this.chapterCount = 0,
    this.volumeCount = 0,
    this.totalWordCount = 0,
    this.chapters = const [],
    this.volumes = const [],
  });
}

/// 书籍导入服务
/// 
/// 负责处理书籍导入的核心逻辑：
/// - 读取 txt/docx 文件
/// - 解析文本内容，识别章节和分卷
/// - 创建书籍目录结构
/// - 保存章节文件
class BookImportService {
  /// 单例实例
  static final BookImportService instance = BookImportService._internal();
  BookImportService._internal();
  
  /// 文本解析器
  final TextParser _parser = TextParser();

  /// 单个导入文件的大小上限（64MB）
  ///
  /// 章节解析需要完整文本，超出该上限时直接拒绝，避免整文件读入内存导致 OOM。
  static const int maxImportFileBytes = 64 * 1024 * 1024;
  
  /// 导入单本书籍
  /// 
  /// [filePath] 文件路径（txt 或 docx）
  /// [bookTitle] 书名（可选，默认使用文件名）
  /// [onProgress] 进度回调
  Future<ImportResult> importBook({
    required String filePath,
    String? bookTitle,
    ProgressCallback? onProgress,
  }) async {
    try {
      // 1-3. 校验文件、读取正文并解析出章节结构
      final prepared = await _prepareParsedBook(
        filePath: filePath,
        bookTitle: bookTitle,
        onProgress: onProgress,
      );
      if (prepared.error != null) return prepared.error!;
      final title = prepared.title!;
      final parseResult = prepared.parseResult!;
      
      onProgress?.call(20, 100, '正在创建书籍目录...');
      
      // 4. 创建书籍目录结构
      final bookFolderPath = await _createBookDirectory(title);
      
      onProgress?.call(25, 100, '正在导入章节文件...');
      
      // 5. 导入章节文件并创建章节数据（主要耗时操作，占 25-90%）
      final chapters = <ChapterModel>[];
      final volumes = <VolumeModel>[];
      final volumeUuidMap = _buildVolumesFromParse(
        parseResult.volumes,
        volumes,
      );
      
      final totalWordCount = await _importParsedChapters(
        parsedChapters: parseResult.chapters,
        bookFolderPath: bookFolderPath,
        volumeUuidMap: volumeUuidMap,
        chapters: chapters,
        onProgress: onProgress,
      );
      
      onProgress?.call(100, 100, '导入完成');
      
      return ImportResult(
        success: true,
        bookTitle: title,
        bookFolderPath: bookFolderPath,
        chapterCount: chapters.length,
        volumeCount: parseResult.volumes.length,
        totalWordCount: totalWordCount,
        chapters: chapters,
        volumes: volumes,
      );
    } catch (e) {
      debugPrint('导入书籍失败: $e');
      return ImportResult(
        success: false,
        errorMessage: '导入失败: $e',
      );
    }
  }
  
  /// 校验导入文件大小，超限时返回错误提示
  Future<String?> _checkFileSize(File file) async {
    int length = 0;
    try {
      length = await file.length();
    } catch (e) {
      debugPrint('读取文件大小失败: $e');
      return null;
    }
    if (length > maxImportFileBytes) {
      final double sizeMb = length / (1024 * 1024);
      final int limitMb = maxImportFileBytes ~/ (1024 * 1024);
      return '文件过大（${sizeMb.toStringAsFixed(1)} MB），单个文件不能超过 $limitMb MB，请拆分后再导入';
    }
    return null;
  }

  /// 读取文件头部字节，用于探测编码
  Future<Uint8List> _readHeadBytes(File file, int maxBytes) async {
    final raf = await file.open();
    try {
      final int length = await raf.length();
      final int size = length < maxBytes ? length : maxBytes;
      if (size <= 0) {
        return Uint8List(0);
      }
      return await raf.read(size);
    } finally {
      await raf.close();
    }
  }

  /// 头部字节能否按 UTF-8 正常解码（出现替换字符即视为不兼容）
  bool _isUtf8Compatible(Uint8List head) {
    if (head.isEmpty) {
      return true;
    }
    // 头部可能正好截断在多字节字符中间，最多回退 3 个字节再判定
    for (int cut = 0; cut <= 3 && cut < head.length; cut++) {
      final Uint8List probe = cut == 0
          ? head
          : Uint8List.sublistView(head, 0, head.length - cut);
      try {
        utf8.decode(probe);
        return true;
      } catch (_) {
        continue;
      }
    }
    return false;
  }

  /// 流式读取 txt 内容
  ///
  /// UTF-8 文件按块解码，避免一次性持有整份字节；编码探测不通过或流式
  /// 结果出现乱码时，回退到多编码整读逻辑 [_decodeTxtBytes]
  Future<String> _readTxtFileStreaming(
    File file, {
    ProgressCallback? onProgress,
  }) async {
    final int total = await file.length();
    final Uint8List head = await _readHeadBytes(file, 4096);

    if (_isUtf8Compatible(head)) {
      final buffer = StringBuffer();
      int readBytes = 0;
      String? streamError;
      try {
        final stream = file.openRead().map((chunk) {
          readBytes += chunk.length;
          return chunk;
        }).transform(utf8.decoder);
        await for (final chunk in stream) {
          buffer.write(chunk);
          if (onProgress != null && total > 0) {
            final int percent = (readBytes * 10 ~/ total).clamp(0, 10).toInt();
            onProgress(percent, 100, '正在读取文件...');
          }
        }
      } catch (e) {
        streamError = e.toString();
        debugPrint('流式读取 txt 失败，回退整读: $e');
      }
      if (streamError == null) {
        final String content = buffer.toString();
        if (!_hasGarbledText(content)) {
          return content;
        }
      }
    }

    return _decodeTxtBytes(await file.readAsBytes());
  }

  /// 解码 txt 文件字节内容
  ///
  /// 依次尝试 UTF-8、GBK、GB2312，检测到乱码时继续尝试下一种编码，
  /// 全部失败时退回 UTF-8 容错解码
  String _decodeTxtBytes(Uint8List bytes) {
    // 尝试 UTF-8
    try {
      final content = utf8.decode(bytes);
      // 检查是否有乱码字符
      if (!_hasGarbledText(content)) {
        return content;
      }
    } catch (_) {}
    
    // 尝试 GBK (简体中文)
    try {
      final content = _decodeGbk(bytes);
      if (!_hasGarbledText(content)) {
        return content;
      }
    } catch (_) {}
    
    // 尝试 GB2312
    try {
      final content = _decodeGb2312(bytes);
      if (!_hasGarbledText(content)) {
        return content;
      }
    } catch (_) {}
    
    // 默认使用 UTF-8，忽略错误
    return utf8.decode(bytes, allowMalformed: true);
  }
  
  /// 解码 docx 文件字节内容
  String _decodeDocxBytes(Uint8List bytes) {
    try {
      return docxToText(bytes, handleNumbering: true);
    } catch (e) {
      debugPrint('解析 docx 文件失败: $e');
      return '';
    }
  }
  
  /// 创建书籍目录结构
  Future<String> _createBookDirectory(String bookTitle) async {
    final worksPath = await AppPaths.instance.getBooksPath();
    final bookFolderPath = '$worksPath${Platform.pathSeparator}$bookTitle';
    
    final bookDirectory = Directory(bookFolderPath);
    if (!bookDirectory.existsSync()) {
      bookDirectory.createSync(recursive: true);
    }
    
    // 创建 chapters 文件夹
    final chaptersPath = '$bookFolderPath${Platform.pathSeparator}chapters';
    final chaptersDir = Directory(chaptersPath);
    if (!chaptersDir.existsSync()) {
      chaptersDir.createSync(recursive: true);
    }
    
    return bookFolderPath;
  }
  
  /// 保存章节文件
  /// 
  /// 返回相对于书籍 chapters 目录的相对路径
  Future<String> _saveChapterFile({
    required String bookFolderPath,
    required String volumeName,
    required String chapterTitle,
    required String content,
  }) async {
    final chaptersPath = '$bookFolderPath${Platform.pathSeparator}chapters';
    
    // 如果有分卷，创建分卷目录
    String targetPath;
    String relativePath;
    
    if (volumeName.isNotEmpty) {
      // 清理分卷名中的非法文件名字符
      final safeVolumeName = _sanitizeFileName(volumeName);
      targetPath = '$chaptersPath${Platform.pathSeparator}$safeVolumeName';
      relativePath = joinRelativePath([
        safeVolumeName,
        '${_sanitizeFileName(chapterTitle)}${GlobalConstants.chapterFileExtension}',
      ]);
    } else {
      targetPath = chaptersPath;
      relativePath = '${_sanitizeFileName(chapterTitle)}${GlobalConstants.chapterFileExtension}';
    }

    // 确保目录存在
    final targetDir = Directory(targetPath);
    if (!targetDir.existsSync()) {
      targetDir.createSync(recursive: true);
    }

    // 保存章节文件
    final filePath = '$targetPath${Platform.pathSeparator}${_sanitizeFileName(chapterTitle)}${GlobalConstants.chapterFileExtension}';
    final chapterFile = File(filePath);
    await chapterFile.writeAsString(content);
    
    return relativePath;
  }
  
  /// 清理文件名中的非法字符
  String _sanitizeFileName(String fileName) {
    // 移除 Windows 文件名中不允许的字符: \ / : * ? " < > |
    return fileName.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();
  }
  
  /// 计算字数
  int _countWords(String text) {
    return WordCountUtils.countWords(text);
  }
  
  /// 检查是否有乱码
  bool _hasGarbledText(String text) {
    // 检查常见的乱码模式
    final garbledPatterns = [
      RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]'), // 控制字符
      RegExp(r'锘'), // BOM 乱码
      RegExp(r'[\ufffd]{2,}'), // 替换字符
    ];
    
    for (final pattern in garbledPatterns) {
      if (pattern.hasMatch(text)) {
        return true;
      }
    }
    return false;
  }
  
  /// GBK 解码（简化实现）
  String _decodeGbk(List<int> bytes) {
    // 由于 Flutter 没有内置 GBK 编码支持，这里使用简化方案
    // 实际项目中建议使用 gbk_codec 包
    return String.fromCharCodes(bytes);
  }
  
  /// GB2312 解码（简化实现）
  String _decodeGb2312(List<int> bytes) {
    return String.fromCharCodes(bytes);
  }

  /// 从文件夹导入书籍
  ///
  /// [source] 文件夹数据来源（桌面端本地路径或安卓端 SAF 授权目录）
  /// [bookTitle] 书名（可选，默认使用文件夹名）
  /// [onProgress] 进度回调
  ///
  /// 文件夹结构规则：
  /// - 选择的文件夹名称作为书名
  /// - 子目录作为分卷（目录名作为分卷名）
  /// - txt/docx 文件作为章节（文件名作为章节名）
  Future<ImportResult> importFromFolder({
    required ImportFolderSource source,
    String? bookTitle,
    ProgressCallback? onProgress,
  }) async {
    try {
      // 使用传入的书名或文件夹名
      final title = bookTitle ?? source.folderName;

      onProgress?.call(0, 100, '正在扫描文件夹...');

      // 1. 扫描文件夹结构
      final scanResult = await source.listFiles();
      if (scanResult.isEmpty) {
        return ImportResult(
          success: false,
          errorMessage: '未找到有效的章节文件（txt/docx）',
        );
      }

      onProgress?.call(10, 100, '正在创建书籍目录...');

      // 2. 创建书籍目录结构
      final bookFolderPath = await _createBookDirectory(title);

      onProgress?.call(15, 100, '正在导入章节文件...');

      // 3. 导入章节文件并创建章节数据
      final chapters = <ChapterModel>[];
      final volumes = <VolumeModel>[];
      final volumeInfo = _collectFolderVolumes(scanResult, volumes);

      final totalWordCount = await _importFolderChapters(
        entries: scanResult,
        bookFolderPath: bookFolderPath,
        volumeUuidMap: volumeInfo.uuids,
        chapters: chapters,
        onProgress: onProgress,
      );

      if (chapters.isEmpty) {
        return ImportResult(
          success: false,
          errorMessage: '所有章节文件内容为空',
        );
      }

      // 4. 为章节设置正确的分卷排序索引
      _assignVolumeOrderIndex(chapters);

      onProgress?.call(100, 100, '导入完成');

      return ImportResult(
        success: true,
        bookTitle: title,
        bookFolderPath: bookFolderPath,
        chapterCount: chapters.length,
        volumeCount: volumeInfo.names.length,
        totalWordCount: totalWordCount,
        chapters: chapters,
        volumes: volumes,
      );
    } on FolderUnavailableException {
      return ImportResult(
        success: false,
        errorMessage: '文件夹不存在',
      );
    } catch (e) {
      debugPrint('从文件夹导入书籍失败: $e');
      return ImportResult(
        success: false,
        errorMessage: '导入失败: $e',
      );
    }
  }

  /// 为章节分配分卷排序索引
  /// 校验导入文件、读取正文并解析为章节结构
  ///
  /// 任一步失败时通过 [prepared.error] 返回可直接上抛的失败结果。
  Future<({ImportResult? error, String? title, ParseResult? parseResult})>
  _prepareParsedBook({
    required String filePath,
    String? bookTitle,
    ProgressCallback? onProgress,
  }) async {
    final file = File(filePath);
    if (!await file.exists()) {
      return (
        error: ImportResult(success: false, errorMessage: '文件不存在'),
        title: null,
        parseResult: null,
      );
    }

    final fileName = file.path.split(Platform.pathSeparator).last;
    final extension = fileName.split('.').last.toLowerCase();
    if (extension != 'txt' && extension != 'docx') {
      return (
        error: ImportResult(
          success: false,
          errorMessage: '不支持的文件格式，仅支持 txt 和 docx',
        ),
        title: null,
        parseResult: null,
      );
    }

    // 使用传入的书名或文件名（去除扩展名）
    final title = bookTitle ?? fileName.replaceAll(RegExp(r'\.[^.]+$'), '');

    onProgress?.call(0, 100, '正在读取文件...');

    final sizeError = await _checkFileSize(file);
    if (sizeError != null) {
      return (
        error: ImportResult(success: false, errorMessage: sizeError),
        title: null,
        parseResult: null,
      );
    }

    // txt 走流式解码，docx 需要整包解析
    final content = extension == 'docx'
        ? _decodeDocxBytes(await file.readAsBytes())
        : await _readTxtFileStreaming(file, onProgress: onProgress);
    if (content.isEmpty) {
      return (
        error: ImportResult(success: false, errorMessage: '文件内容为空'),
        title: null,
        parseResult: null,
      );
    }

    onProgress?.call(10, 100, '正在解析文本...');
    final parseResult = _parser.parse(content);
    if (parseResult.chapters.isEmpty) {
      return (
        error: ImportResult(success: false, errorMessage: '未能识别到章节内容'),
        title: null,
        parseResult: null,
      );
    }
    return (error: null, title: title, parseResult: parseResult);
  }

  /// 为解析出的分卷创建卷模型，返回 卷名 -> uuid 映射
  Map<String, String> _buildVolumesFromParse(
    List<String> volumeNames,
    List<VolumeModel> volumes,
  ) {
    final map = <String, String>{};
    for (final volumeName in volumeNames) {
      final volumeUuid = const Uuid().v4();
      map[volumeName] = volumeUuid;
      volumes.add(VolumeModel()
        ..uuid = volumeUuid
        ..bookUuid = '' // 稍后在 Provider 中设置
        ..name = volumeName
        ..orderIndex = map.length - 1
        ..createdAt = DateTime.now()
        ..updatedAt = DateTime.now());
    }
    return map;
  }

  /// 逐章落盘解析结果并生成章节模型，返回全书总字数
  Future<int> _importParsedChapters({
    required List<ParsedChapter> parsedChapters,
    required String bookFolderPath,
    required Map<String, String> volumeUuidMap,
    required List<ChapterModel> chapters,
    ProgressCallback? onProgress,
  }) async {
    int totalWordCount = 0;
    final totalChapters = parsedChapters.length;
    for (int i = 0; i < totalChapters; i++) {
      final parsedChapter = parsedChapters[i];
      final progress = 25 + (i / totalChapters * 65).toInt();
      onProgress?.call(progress, 100, '正在导入: ${parsedChapter.title}');
      final wordCount = _countWords(parsedChapter.content);
      totalWordCount += wordCount;
      final chapterFilePath = await _saveChapterFile(
        bookFolderPath: bookFolderPath,
        volumeName: parsedChapter.volumeName,
        chapterTitle: parsedChapter.title,
        content: parsedChapter.content,
      );
      final volumeUuid = volumeUuidMap[parsedChapter.volumeName] ?? '';
      chapters.add(ChapterModel()
        ..uuid = const Uuid().v4()
        ..bookUuid = '' // 稍后在 Provider 中设置
        ..title = parsedChapter.title
        ..volumeUuid = volumeUuid
        ..orderIndex = parsedChapter.orderIndex
        ..volumeOrderIndex = parsedChapter.volumeOrderIndex
        ..wordCount = wordCount
        ..filePath = chapterFilePath
        ..createdAt = DateTime.now()
        ..updatedAt = DateTime.now());
    }
    return totalWordCount;
  }

  /// 收集文件夹扫描结果中的分卷，创建卷模型并返回卷名集合与 uuid 映射
  ({Set<String> names, Map<String, String> uuids}) _collectFolderVolumes(
    List<ImportFileEntry> entries,
    List<VolumeModel> volumes,
  ) {
    final names = <String>{};
    final uuids = <String, String>{};
    for (final entry in entries) {
      if (entry.volumeName.isNotEmpty && !names.contains(entry.volumeName)) {
        names.add(entry.volumeName);
        final volumeUuid = const Uuid().v4();
        uuids[entry.volumeName] = volumeUuid;
        volumes.add(VolumeModel()
          ..uuid = volumeUuid
          ..bookUuid = ''
          ..name = entry.volumeName
          ..orderIndex = volumes.length
          ..createdAt = DateTime.now()
          ..updatedAt = DateTime.now());
      }
    }
    return (names: names, uuids: uuids);
  }

  /// 逐章导入文件夹条目并生成章节模型，返回全书总字数
  Future<int> _importFolderChapters({
    required List<ImportFileEntry> entries,
    required String bookFolderPath,
    required Map<String, String> volumeUuidMap,
    required List<ChapterModel> chapters,
    ProgressCallback? onProgress,
  }) async {
    int totalWordCount = 0;
    int orderIndex = 0;
    final totalFiles = entries.length;
    for (int i = 0; i < totalFiles; i++) {
      final fileInfo = entries[i];
      final progress = 15 + (i / totalFiles * 75).toInt();
      onProgress?.call(progress, 100, '正在导入: ${fileInfo.chapterTitle}');
      final expectedSize = await fileInfo.size();
      if (expectedSize != null && expectedSize > maxImportFileBytes) continue;
      final bytes = await fileInfo.readBytes();
      if (bytes == null) continue;
      if (bytes.length > maxImportFileBytes) continue;
      final content = fileInfo.extension == 'docx'
          ? _decodeDocxBytes(bytes)
          : _decodeTxtBytes(bytes);
      if (content.isEmpty) continue;
      final wordCount = _countWords(content);
      totalWordCount += wordCount;
      final chapterFilePath = await _saveChapterFile(
        bookFolderPath: bookFolderPath,
        volumeName: fileInfo.volumeName,
        chapterTitle: fileInfo.chapterTitle,
        content: content,
      );
      final volumeUuid = volumeUuidMap[fileInfo.volumeName] ?? '';
      chapters.add(ChapterModel()
        ..uuid = const Uuid().v4()
        ..bookUuid = ''
        ..title = fileInfo.chapterTitle
        ..volumeUuid = volumeUuid
        ..orderIndex = orderIndex
        ..volumeOrderIndex = 0
        ..wordCount = wordCount
        ..filePath = chapterFilePath
        ..createdAt = DateTime.now()
        ..updatedAt = DateTime.now());
      orderIndex++;
    }
    return totalWordCount;
  }

  void _assignVolumeOrderIndex(List<ChapterModel> chapters) {
    // 按分卷分组
    final volumeGroups = <String, List<ChapterModel>>{};

    for (final chapter in chapters) {
      final volumeKey = chapter.volumeUuid.isEmpty ? '' : chapter.volumeUuid;
      volumeGroups.putIfAbsent(volumeKey, () => []).add(chapter);
    }

    // 为每个分卷内的章节设置分卷排序索引
    for (final group in volumeGroups.values) {
      for (int i = 0; i < group.length; i++) {
        group[i].volumeOrderIndex = i;
      }
    }
  }
}
