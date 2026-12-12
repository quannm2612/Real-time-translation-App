/// TranscriptLogger: lưu hội thoại song ngữ của mỗi phiên (chuyển từ src/pipeline/transcript_logger.py).
///
/// - session_YYYYMMDD_HHMMSS.jsonl: mỗi câu một dòng JSON, ghi ngay khi có (không mất dữ liệu khi app tắt đột ngột).
/// - session_YYYYMMDD_HHMMSS.md: bản dễ đọc, xuất khi kết thúc phiên.
/// Định dạng hai file giống hệt bản Windows.
library;

import 'dart:io';

import '../i18n.dart';
import '../py_compat.dart';
import 'subtitle_item.dart';

const List<String> transcriptFlags = [
  'number_mismatch',
  'incomplete',
  'unknown_lang',
  'translation_error',
  'truncated',
];

String _join(String directory, String name) {
  final sep = Platform.pathSeparator;
  if (directory.isEmpty) return name;
  if (directory.endsWith(sep) || directory.endsWith('/')) return '$directory$name';
  return '$directory$sep$name';
}

class TranscriptLogger {
  bool enabled;
  final String directory;
  final DateTimeConverter _toDateTime;
  final List<SubtitleItem> _items = [];
  late final double _sessionStarted;
  late final String jsonlPath;
  late final String markdownPath;
  RandomAccessFile? _file;

  /// [toDateTime] đổi mốc thời gian sang giờ hiển thị; mặc định là giờ của máy.
  TranscriptLogger(
    this.directory, {
    this.enabled = true,
    double? sessionStarted,
    DateTimeConverter? toDateTime,
  }) : _toDateTime = toDateTime ?? localDateTime {
    _sessionStarted = sessionStarted ?? nowSeconds();
    final stamp = pyStrftime('%Y%m%d_%H%M%S', _toDateTime(_sessionStarted));
    jsonlPath = _join(directory, 'session_$stamp.jsonl');
    markdownPath = _join(directory, 'session_$stamp.md');
    if (enabled) _openFile();
  }

  void _openFile() {
    try {
      Directory(directory).createSync(recursive: true);
      _file = File(jsonlPath).openSync(mode: FileMode.append);
      coreLog('INFO', 'Lưu hội thoại vào: $jsonlPath');
    } catch (err) {
      coreLog('ERROR', 'Không tạo được file log hội thoại ($err). Tắt lưu hội thoại.');
      enabled = false;
    }
  }

  /// Bật/tắt lưu hội thoại khi đang chạy (từ màn hình cài đặt).
  void setEnabled(bool value) {
    if (value && _file == null) {
      enabled = true;
      _openFile();
    } else if (!value) {
      enabled = false;
    }
  }

  /// Một dòng JSON của file .jsonl (không có ký tự xuống dòng ở cuối).
  static String formatRecord(SubtitleItem item, {DateTimeConverter? toDateTime, double? now}) {
    final convert = toDateTime ?? localDateTime;
    final record = item.toDict();
    final ts = item.timestamp != 0 ? item.timestamp : (now ?? nowSeconds());
    record['time'] = pyStrftime('%Y-%m-%d %H:%M:%S', convert(ts));
    return pyJsonDumps(record);
  }

  void write(SubtitleItem item) {
    final file = _file;
    if (!enabled || file == null) return;
    try {
      file.writeStringSync('${formatRecord(item, toDateTime: _toDateTime)}\n');
      file.flushSync();
      _items.add(item);
    } catch (err) {
      coreLog('ERROR', 'Lỗi ghi log hội thoại: $err');
    }
  }

  /// Đóng file và xuất bản Markdown. Trả về đường dẫn file Markdown (nếu có).
  String? close() {
    final file = _file;
    if (file != null) {
      try {
        file.closeSync();
      } catch (_) {}
      _file = null;
    }
    if (_items.isEmpty) return null;
    try {
      File(markdownPath).writeAsStringSync(
        renderMarkdown(_items, _sessionStarted, toDateTime: _toDateTime),
        flush: true,
      );
      coreLog('INFO', 'Đã xuất biên bản hội thoại: $markdownPath');
      return markdownPath;
    } catch (err) {
      coreLog('ERROR', 'Lỗi xuất file Markdown: $err');
      return null;
    }
  }

  static String renderMarkdown(
    List<SubtitleItem> items,
    double sessionStarted, {
    DateTimeConverter? toDateTime,
  }) {
    final convert = toDateTime ?? localDateTime;
    final titleTime = pyStrftime('%d/%m/%Y %H:%M', convert(sessionStarted));
    final lines = <String>['# ${t('md_title', {'time': titleTime})}', ''];

    // Sắp xếp ổn định theo order (giống sorted() của Python)
    final indexed = [for (var i = 0; i < items.length; i++) (i, items[i])];
    indexed.sort((a, b) {
      final c = a.$2.order.compareTo(b.$2.order);
      return c != 0 ? c : a.$1.compareTo(b.$1);
    });

    for (final (_, item) in indexed) {
      final clock = pyStrftime('%H:%M:%S', convert(item.timestamp != 0 ? item.timestamp : sessionStarted));
      final target = item.targetLang;
      final direction = (target != null && target.isNotEmpty)
          ? '${item.sourceLang.toUpperCase()}→${target.toUpperCase()}'
          : item.sourceLang.toUpperCase();
      final flags = item.flags.map((f) => transcriptFlags.contains(f) ? t('badge_$f') : f).join(', ');
      final header = '**$clock · ${item.speaker} · $direction**${flags.isNotEmpty ? ' — _${flags}_' : ''}';
      lines.add(header);
      lines.add('');
      lines.add('> ${item.sourceText}');
      lines.add('');
      final error = item.errorMessage;
      if (item.translatedText.isNotEmpty) {
        lines.add(item.translatedText);
      } else if (error != null && error.isNotEmpty) {
        lines.add('_(${error})_');
      }
      lines.add('');
    }
    return lines.join('\n');
  }
}
