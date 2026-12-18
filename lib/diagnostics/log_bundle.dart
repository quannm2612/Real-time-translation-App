/// Gộp nhật ký của MỘT phiên thành một file chữ để người dùng gửi cho người hỗ trợ (Zalo, Gmail, KakaoTalk…).
///
/// Gồm: thông tin máy + cài đặt (không có API key / mật khẩu), trạng thái phiên đang chạy, nhật ký sự kiện của phiên
/// được chọn (mặc định phiên gần nhất), lý do Android đã tắt app / crash Kotlin / lỗi Dart xảy ra trong phiên đó,
/// logcat của app trong phiên đó (đã bỏ dòng hệ thống), danh sách các phiên còn lưu.
/// Nội dung hội thoại (câu nói + bản dịch) CHỈ có khi người dùng chọn kèm.
/// Mọi API key, mật khẩu Wi-Fi, chuỗi giống key ("sk-…", "Bearer …") đều bị che thành ***.
library;

import 'dart:convert';
import 'dart:io';

import '../settings/app_settings.dart';
import '../version.dart';
import 'session_logs.dart';

class LogBundleOptions {
  final String logDir;
  final String outDir;
  final Map<Object?, Object?> device;
  final String? logcat;
  final AppSettings? settings;
  final String? sessionSnapshot;
  final String? note;
  final bool includeConversation;
  final DateTime? now;

  /// Phiên cần gửi (tên file su_kien_…); null = phiên gần nhất
  final String? sessionFile;

  /// Chuỗi bí mật khác cần che (ví dụ mật khẩu Wi-Fi của máy chủ mà máy khách nhận qua mã QR)
  final List<String> extraSecrets;

  /// Giới hạn kích thước file (byte) – app nhắn tin thường nhận tới vài chục MB, giữ nhỏ cho dễ gửi.
  final int maxBytes;

  const LogBundleOptions({
    required this.logDir,
    required this.outDir,
    this.device = const {},
    this.logcat,
    this.settings,
    this.sessionSnapshot,
    this.note,
    this.includeConversation = false,
    this.now,
    this.sessionFile,
    this.extraSecrets = const [],
    this.maxBytes = 4 * 1024 * 1024,
  });
}

String _two(int n) => n.toString().padLeft(2, '0');

String _stamp(DateTime t) => '${t.year}-${_two(t.month)}-${_two(t.day)}_${_two(t.hour)}-${_two(t.minute)}-${_two(t.second)}';

String _human(DateTime t) =>
    '${t.year}-${_two(t.month)}-${_two(t.day)} ${_two(t.hour)}:${_two(t.minute)}:${_two(t.second)}';

/// Che API key, mật khẩu và chuỗi trông giống key.
String maskSecrets(String text, Iterable<String> secrets) {
  var out = text;
  for (final s in secrets) {
    final v = s.trim();
    if (v.length >= 6) out = out.replaceAll(v, '***');
  }
  out = out.replaceAllMapped(RegExp(r'\b(sk-[A-Za-z0-9_\-]{12,})'), (_) => 'sk-***');
  out = out.replaceAllMapped(RegExp(r'(Bearer\s+)[A-Za-z0-9._\-]{12,}'), (m) => '${m[1]}***');
  out = out.replaceAllMapped(RegExp(r'((?:api[_-]?key|x-api-key|password|passphrase)"?\s*[:=]\s*"?)[^\s",}]{6,}',
      caseSensitive: false), (m) => '${m[1]}***');
  return out;
}

/// [maxLines] dòng cuối của file (đọc tối đa [maxBytes] byte cuối nếu file lớn).
String tailFile(File f, int maxLines, {int maxBytes = 2 * 1024 * 1024}) {
  try {
    final len = f.lengthSync();
    String text;
    if (len > maxBytes) {
      final raf = f.openSync();
      try {
        raf.setPositionSync(len - maxBytes);
        text = utf8.decode(raf.readSync(maxBytes), allowMalformed: true);
        final nl = text.indexOf('\n');
        if (nl >= 0) text = text.substring(nl + 1); // bỏ dòng bị cắt dở
      } finally {
        raf.closeSync();
      }
    } else {
      text = utf8.decode(f.readAsBytesSync(), allowMalformed: true);
    }
    // App bị tắt đột ngột giữa lúc ghi → cuối file có thể toàn byte 0: bỏ đi để file gửi đi vẫn là chữ thường
    text = text.replaceAllMapped(RegExp('\u0000+'), (m) => '(${m[0]!.length} byte rỗng – file bị cắt khi app tắt đột ngột)');
    final lines = const LineSplitter().convert(text);
    if (lines.length <= maxLines) return lines.join('\n');
    return '… (bỏ ${lines.length - maxLines} dòng đầu)\n${lines.sublist(lines.length - maxLines).join('\n')}';
  } catch (e) {
    return '(không đọc được ${f.path}: $e)';
  }
}

List<File> _files(Directory dir, bool Function(String name) match) {
  try {
    final list = dir.listSync().whereType<File>().where((f) => match(f.uri.pathSegments.last)).toList();
    list.sort((a, b) => _mtime(b).compareTo(_mtime(a))); // mới nhất trước
    return list;
  } catch (_) {
    return const [];
  }
}

DateTime _mtime(File f) {
  try {
    return f.lastModifiedSync();
  } catch (_) {
    return DateTime.fromMillisecondsSinceEpoch(0);
  }
}

String _name(File f) => f.uri.pathSegments.last;

/// Hội thoại dạng dễ đọc từ file session_*.jsonl (mỗi dòng một bản ghi; một câu có thể có nhiều bản ghi khi đang
/// dịch dần → giữ bản ghi cuối của mỗi câu). Lấy [maxItems] câu cuối.
String transcriptFromJsonl(File f, {int maxItems = 300}) {
  final byId = <String, Map<String, dynamic>>{};
  final order = <String>[];
  for (final line in const LineSplitter().convert(tailFile(f, 5000))) {
    if (!line.startsWith('{')) continue;
    try {
      final m = jsonDecode(line);
      if (m is! Map<String, dynamic>) continue;
      final id = '${m['sentence_id'] ?? m['order'] ?? order.length}';
      if (!byId.containsKey(id)) order.add(id);
      byId[id] = m;
    } catch (_) {}
  }
  if (byId.isEmpty) return '(không có)';
  final items = [for (final id in order) byId[id]!]..sort((a, b) {
      final x = a['order'], y = b['order'];
      return (x is num && y is num) ? x.compareTo(y) : 0;
    });
  final shown = items.length > maxItems ? items.sublist(items.length - maxItems) : items;
  final out = StringBuffer();
  for (final m in shown) {
    final time = '${m['time'] ?? ''}';
    final clock = time.length >= 19 ? time.substring(11, 19) : time;
    final src = '${m['source_lang'] ?? ''}'.toUpperCase();
    final tgt = '${m['target_lang'] ?? ''}'.toUpperCase();
    final flags = (m['flags'] is List && (m['flags'] as List).isNotEmpty) ? ' — _${(m['flags'] as List).join(', ')}_' : '';
    out.writeln('**$clock · ${m['speaker'] ?? '?'} · ${tgt.isEmpty ? src : '$src→$tgt'}**$flags');
    out.writeln();
    out.writeln('> ${m['source_text'] ?? ''}');
    out.writeln();
    final tr = '${m['translated_text'] ?? ''}';
    final err = m['error_message'];
    if (tr.isNotEmpty) {
      out.writeln(tr);
    } else if (err != null && '$err'.isNotEmpty) {
      out.writeln('_(${err})_');
    }
    out.writeln();
  }
  return out.toString().trimRight();
}

String settingsSummary(AppSettings s) {
  String key(String v) => v.trim().isEmpty ? 'chưa nhập' : 'đã nhập (${v.trim().length} ký tự)';
  return [
    'Model dịch chính: ${s.primaryProvider} · ${s.primaryModel}',
    'Model dự phòng: ${s.fallbackEnabled ? '${s.fallbackProvider} · ${s.fallbackModel.isEmpty ? '(chưa chọn)' : s.fallbackModel}' : 'tắt'}'
        '${s.fallbackUsable ? '' : ' – KHÔNG dùng được'}',
    'API key: Soniox ${key(s.sonioxKey)}, Anthropic ${key(s.anthropicKey)}, OpenAI ${key(s.openaiKey)}, Google ${key(s.geminiKey)}',
    'Cách nối: ${s.linkMode}${s.tetherMode ? ' · Điểm phát "${s.tetherSsid}" · bảo mật ${s.tetherSecurity} · mật khẩu ${key(s.tetherPassword)}' : ''}',
    'Chốt câu: ${s.endpointPreset} · văn phong Hàn: ${s.koreanRegister} · chờ chữ đầu: ${s.firstTokenTimeoutS} giây',
    'Dịch: suy nghĩ ${s.thinkingMode} · ngữ cảnh: ${s.useContext ? 'bật' : 'tắt'} · xưng hô: ${s.vietnameseAddress}',
    'Đọc: tốc độ ${s.ttsRate} · đọc ra loa khi không tai nghe: ${s.speakWithoutHeadset} · nhận tiếng Anh: ${s.recognizeEnglish}',
    'Giữ màn hình sáng: ${s.keepScreenOn} · tự nghỉ sau: ${s.autoSleepMin == 0 ? 'không' : '${s.autoSleepMin} phút'}',
  ].join('\n');
}

/// Tạo file nhật ký trong [LogBundleOptions.outDir]; trả về file đã tạo.
Future<File> buildLogBundle(LogBundleOptions o) async {
  final now = o.now ?? DateTime.now();
  final logDir = Directory(o.logDir);
  final d = o.device;
  final model = '${d['model'] ?? 'may'}'.replaceAll(RegExp(r'[^A-Za-z0-9_\-]+'), '-');
  final secrets = <String>[
    if (o.settings != null) ...[
      o.settings!.sonioxKey,
      o.settings!.anthropicKey,
      o.settings!.openaiKey,
      o.settings!.geminiKey,
      o.settings!.tetherPassword,
    ],
    ...o.extraSecrets,
  ];

  final sections = <(String, String)>[];
  sections.add((
    'KoVi Talk – nhật ký gửi hỗ trợ',
    [
      'Tạo lúc: ${_human(now)}',
      'App: $appVersion (bản cài ${d['app_version'] ?? '?'}+${d['app_build'] ?? '?'})',
      'Máy: ${d['manufacturer'] ?? '?'} ${d['model'] ?? '?'} (${d['device'] ?? '?'}), Android ${d['android'] ?? '?'} '
          '(API ${d['sdk'] ?? '?'}, bản vá ${d['security_patch'] ?? '?'})',
      'RAM: ${d['ram_free_mb'] ?? '?'}/${d['ram_total_mb'] ?? '?'} MB trống${d['low_ram'] == true ? ' – ĐANG THIẾU RAM' : ''}',
      'Bỏ tối ưu pin: ${d['battery_exempt'] ?? '?'} · Tiết kiệm pin đang bật: ${d['power_save'] ?? '?'}',
      if ((o.note ?? '').trim().isNotEmpty) '\nNgười dùng ghi chú: ${o.note!.trim()}',
      if (o.settings != null) '\n${settingsSummary(o.settings!)}',
      if (!o.includeConversation) '\n(Không kèm nội dung hội thoại.)',
    ].join('\n'),
  ));
  // MỘT phiên (mặc định phiên gần nhất): file gửi đi ngắn, chỉ có đúng lúc xảy ra lỗi.
  final sessions = listSessionLogs(o.logDir);
  final idx = o.sessionFile == null ? 0 : sessions.indexWhere((s) => s.name == o.sessionFile);
  final chosen = sessions.isEmpty ? null : sessions[idx < 0 ? 0 : idx];
  final chosenIdx = chosen == null ? -1 : sessions.indexOf(chosen);
  final from = chosen?.start;
  // Phiên kết thúc ở đâu: lúc phiên sau bắt đầu (app bị tắt giữa phiên thì Android ghi lý do lúc mở lại app)
  final DateTime? to = chosenIdx > 0 ? sessions[chosenIdx - 1].start : null;
  bool inWindow(DateTime? t) => from == null || (t != null && !t.isBefore(from) && (to == null || t.isBefore(to)));

  if (chosenIdx == 0 && (o.sessionSnapshot ?? '').isNotEmpty) {
    sections.add(('Phiên đang chạy (lúc tạo file)', o.sessionSnapshot!));
  }

  sections.add((
    chosen == null ? 'Nhật ký sự kiện' : 'Nhật ký sự kiện phiên ${chosen.label} (${chosen.name})',
    chosen == null ? '(chưa có phiên nào)' : tailFile(chosen.events, 3000),
  ));

  final exitFile = File('${o.logDir}${Platform.pathSeparator}ly_do_app_tat.txt');
  if (exitFile.existsSync()) {
    final lines = const LineSplitter().convert(tailFile(exitFile, 400)).where((l) {
      final m = RegExp(r'^(\d{4})-(\d\d)-(\d\d) (\d\d):(\d\d):(\d\d)').firstMatch(l);
      if (m == null) return from == null;
      final v = [for (var i = 1; i <= 6; i++) int.parse(m[i]!)];
      return inWindow(DateTime(v[0], v[1], v[2], v[3], v[4], v[5]));
    }).toList();
    sections.add(('Lý do Android đã tắt app${from == null ? '' : ' trong phiên này'}',
        lines.isEmpty ? '(không có)' : lines.join('\n')));
  }

  final crashes = _files(logDir, (n) => n.startsWith('crash_') && n.endsWith('.txt'))
      .where((f) => inWindow(stampOf(_name(f)) ?? _mtime(f)))
      .toList();
  sections.add((
    'Crash phía Android${from == null ? '' : ' trong phiên này'}',
    crashes.isEmpty ? '(không có)' : crashes.take(5).map((f) => '--- ${_name(f)}\n${tailFile(f, 500)}').join('\n\n'),
  ));

  final dartErr = File('${o.logDir}${Platform.pathSeparator}loi_app.txt');
  if (dartErr.existsSync()) {
    // Mỗi lỗi: "<giờ ISO> [nguồn] lỗi" + vài dòng stack, cách nhau một dòng trống
    final entries = tailFile(dartErr, 600).split(RegExp(r'\n\s*\n')).where((e) {
      if (e.trim().isEmpty) return false;
      final t = DateTime.tryParse(e.trim().split(' ').first);
      return t == null || inWindow(t); // dòng hỏng (không đọc được giờ): cứ kèm, ít khi có
    }).toList();
    sections.add(('Lỗi Dart${from == null ? '' : ' trong phiên này'}', entries.isEmpty ? '(không có)' : entries.join('\n\n')));
  }

  if ((o.logcat ?? '').isNotEmpty) {
    final (lines, dropped) = filterLogcat(o.logcat!, from: from, to: to);
    final shown = lines.length > 1500 ? lines.sublist(lines.length - 1500) : lines;
    sections.add((
      'Logcat của app${from == null ? '' : ' trong phiên này'} (${shown.length} dòng; đã bỏ $dropped dòng hệ thống / ngoài phiên)',
      shown.isEmpty ? '(không có – logcat chỉ còn của lần mở app hiện tại)' : shown.join('\n'),
    ));
  }

  if (o.includeConversation) {
    final files = from == null
        ? <File>[]
        : companionFiles(o.logDir, from, to).where((f) => !_name(f).endsWith('.wav')).toList();
    final md = files.where((f) => _name(f).startsWith('session_') && _name(f).endsWith('.md')).toList();
    // Bản .md chỉ được xuất lúc kết thúc phiên bình thường. Gửi nhật ký giữa phiên, hoặc phiên bị Android tắt /
    // app crash (máy thật 29/11 18:21: "Hội thoại (không có)" dù đã nói cả chục câu) → đọc từ .jsonl (ghi ngay từng câu).
    final jsonl = files.where((f) => _name(f).startsWith('session_') && _name(f).endsWith('.jsonl')).toList();
    if (md.isNotEmpty) {
      sections.add(('Hội thoại của phiên (${_name(md.last)})', tailFile(md.last, 600)));
    } else if (jsonl.isNotEmpty) {
      sections.add(('Hội thoại của phiên (${_name(jsonl.last)} – phiên chưa kết thúc bình thường)',
          transcriptFromJsonl(jsonl.last)));
    } else {
      sections.add(('Hội thoại của phiên (không có)', '(không có)'));
    }
    final metrics = files.where((f) => _name(f).startsWith('metrics_')).toList();
    sections.add(('Độ trễ từng câu (${metrics.isEmpty ? 'không có' : _name(metrics.last)})',
        metrics.isEmpty ? '(không có)' : tailFile(metrics.last, 400)));
  }

  sections.add((
    'Các phiên còn lưu trên máy (${sessions.length}/$maxSessions, phiên cũ nhất tự xóa)',
    sessions.isEmpty
        ? (logDir.existsSync() ? '(chưa có)' : '(trống hoặc không đọc được: ${o.logDir})')
        : sessions.map((s) => '${identical(s, chosen) ? '→ ' : '  '}${s.label}  (${s.name})').join('\n'),
  ));

  final out = StringBuffer();
  var bytes = 0;
  for (final (title, body) in sections) {
    var text = '\n===== $title =====\n${maskSecrets(body, secrets)}\n';
    final size = utf8.encode(text).length;
    if (bytes + size > o.maxBytes) {
      final room = o.maxBytes - bytes - 200;
      if (room <= 0) {
        out.write('\n===== $title =====\n(bỏ – file đã quá lớn)\n');
        continue;
      }
      // Giữ phần CUỐI (mới nhất) của mục
      final b = utf8.encode(text);
      text = '\n===== $title (cắt bớt) =====\n…${utf8.decode(b.sublist(b.length - room), allowMalformed: true)}';
    }
    out.write(text);
    bytes += utf8.encode(text).length;
  }

  final dir = Directory(o.outDir)..createSync(recursive: true);
  // Dọn file cũ (giữ 3 file gần nhất)
  for (final f in _files(dir, (n) => n.startsWith('kovi_nhat_ky_')).skip(3)) {
    try {
      f.deleteSync();
    } catch (_) {}
  }
  final file = File('${o.outDir}${Platform.pathSeparator}kovi_nhat_ky_${model}_${_stamp(now)}.txt');
  await file.writeAsString(out.toString(), flush: true);
  return file;
}
