import 'package:quick_write/core/services/settings_service.dart';

/// 段落整理的断行规则
///
/// 规则来自排版设置中的「段落整理」三项（是否按标点断行、断行标点、
/// 是否忽略原有换行整篇重排），以及排版设置里的首行缩进与自动空行。
class ParagraphFormatOptions {
  const ParagraphFormatOptions({
    required this.breakEnabled,
    required this.breakMarks,
    required this.reflow,
    required this.useCharIndent,
    required this.blankLineBetween,
  });

  /// 是否在句末标点后换行
  final bool breakEnabled;

  /// 句末标点集合，每个字符视为一种标点
  final String breakMarks;

  /// 是否忽略原有换行、把整篇当作一段重新断句
  final bool reflow;

  /// 是否用两个全角空格实现首行缩进
  final bool useCharIndent;

  /// 段落之间是否插入空行
  final bool blankLineBetween;

  /// 读取当前设置中的整理规则
  factory ParagraphFormatOptions.fromSettings() {
    final settings = SettingsService.instance;
    return ParagraphFormatOptions(
      breakEnabled: settings.paragraphBreakEnabled,
      breakMarks: settings.paragraphBreakMarks,
      reflow: settings.paragraphReflowEnabled,
      // 首行缩进是否由字符实现；由排版实现时不写入缩进字符
      useCharIndent:
          settings.isFirstLineIndentEnabled &&
          settings.isFullWidthSpaceIndentEnabled,
      blankLineBetween: settings.autoLineBreak,
    );
  }
}

/// 段落格式化工具
///
/// 对已有正文按设置进行段落整理：按句末标点断句、统一首行缩进与段落间空行。
/// 键入过程中的实时缩进由编辑器的缩进策略负责，不在此处理。
class ParagraphFormatter {
  ParagraphFormatter._();

  /// 卡片上可选的句末标点（顺序即写入设置的顺序）
  static const List<String> breakMarkOptions = <String>[
    '。',
    '！',
    '？',
    '…',
    '；',
  ];

  /// 紧跟句末标点、应留在同一行内的收尾符号
  static const String _breakClosers = '”’」』）】》';

  /// 对文本进行段落格式化
  ///
  /// [options] 为空时读取当前设置。若断行规则关闭，则只做首行缩进与空行整理。
  static String formatText(String text, {ParagraphFormatOptions? options}) {
    final ParagraphFormatOptions opts =
        options ?? ParagraphFormatOptions.fromSettings();

    // 整篇重排时先抹掉原有换行，让句末标点成为唯一定界；否则按原有行逐行断句
    final List<String> segments = opts.reflow
        ? <String>[text.replaceAll('\n', '')]
        : text.split('\n');

    final List<String> formattedLines = <String>[];

    for (final String segment in segments) {
      final String broken = opts.breakEnabled && opts.breakMarks.isNotEmpty
          ? _breakSentences(segment, opts.breakMarks)
          : segment;

      for (final String rawLine in broken.split('\n')) {
        // 跳过空行（含只有全角空格的行）
        if (rawLine.trim().isEmpty) {
          continue;
        }

        // 去掉行首已有的空白字符，再按需补两个全角空格
        String formattedLine = rawLine.replaceFirst(
          RegExp(r'^[\u{3000}\s]+'),
          '',
        );
        if (opts.useCharIndent) {
          formattedLine = '\u{3000}\u{3000}$formattedLine';
        }
        formattedLines.add(formattedLine);
      }
    }

    return opts.blankLineBetween
        ? formattedLines.join('\n\n')
        : formattedLines.join('\n');
  }

  /// 在句末标点之后插入换行
  ///
  /// 连续的同类标点（如「……」「？！」）按一处句末处理，紧随其后的右引号、
  /// 右括号留在本行末尾，避免出现以引号开头的孤立行。
  static String _breakSentences(String text, String marks) {
    if (text.isEmpty) {
      return text;
    }

    final StringBuffer buffer = StringBuffer();
    final int length = text.length;
    int index = 0;

    while (index < length) {
      final String char = text[index];
      buffer.write(char);
      index++;
      if (!marks.contains(char)) {
        continue;
      }

      // 吸收连续的句末标点
      while (index < length && marks.contains(text[index])) {
        buffer.write(text[index]);
        index++;
      }
      // 吸收紧跟的收尾符号
      while (index < length && _breakClosers.contains(text[index])) {
        buffer.write(text[index]);
        index++;
      }
      if (index < length) {
        buffer.write('\n');
      }
    }

    return buffer.toString();
  }
}
