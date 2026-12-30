/// Nhật ký theo PHIÊN: mỗi phiên dịch có một file sự kiện riêng (su_kien_may_chu_<giờ>.txt / su_kien_may_khach_…),
/// kèm biên bản (session_….md / .jsonl), độ trễ (metrics_….jsonl), âm thanh mẫu (mau_….wav) của phiên đó.
///
/// - Giữ mọi phiên trong [keepDays] ngày gần nhất (tối đa [maxSessions] phiên), và luôn giữ ít nhất [minSessions] phiên;
///   phiên cũ hơn bị xóa lúc bắt đầu phiên mới (cả các file đi kèm).
/// - File chung (crash_*.txt, loi_app.txt, ly_do_app_tat.txt) cũng được giới hạn để không phình mãi.
/// - "Gửi nhật ký lỗi" gửi MỘT phiên (mặc định phiên gần nhất) hoặc mọi phiên trong một khoảng ngày (5.41); logcat chỉ lấy
///   dòng trong khoảng đó và bỏ dòng hệ thống.
library;

import 'dart:convert';
import 'dart:io';

const int minSessions = 10;
const int maxSessions = 100;
const int keepDays = 14;
const int maxCrashFiles = 10;

class SessionLog {
  final File events;
  final DateTime start;

  /// Lần ghi cuối (≈ lúc phiên kết thúc, hoặc lúc app bị tắt đột ngột)
  final DateTime end;
  final bool isHost;

  SessionLog(this.events, this.start, this.end, this.isHost);

  String get name => events.uri.pathSegments.last;

  String get label {
    String two(int n) => n.toString().padLeft(2, '0');
    final mins = end.difference(start).inMinutes;
    return '${two(start.day)}/${two(start.month)} ${two(start.hour)}:${two(start.minute)} · '
        '${name.startsWith('su_kien_mot_may') ? 'một máy' : (isHost ? 'máy chủ' : 'máy khách')} · ${mins < 1 ? 'dưới 1 phút' : '$mins phút'}';
  }
}

final RegExp _isoStamp = RegExp(r'(\d{4})-(\d{2})-(\d{2})T(\d{2})-(\d{2})-(\d{2})');
final RegExp _compactStamp = RegExp(r'(\d{4})(\d{2})(\d{2})_(\d{2})(\d{2})(\d{2})');
final RegExp _dashStamp = RegExp(r'(\d{4})-(\d{2})-(\d{2})_(\d{2})-(\d{2})-(\d{2})');

/// Giờ ghi trong tên file (su_kien_…_2026-11-28T09-41-08, session_20261128_094109, crash_2026-11-28_09-41-08).
DateTime? stampOf(String name) {
  for (final re in [_isoStamp, _compactStamp, _dashStamp]) {
    final m = re.firstMatch(name);
    if (m != null) {
      final v = [for (var i = 1; i <= 6; i++) int.parse(m[i]!)];
      return DateTime(v[0], v[1], v[2], v[3], v[4], v[5]);
    }
  }
  return null;
}

DateTime _mtime(File f) {
  try {
    return f.lastModifiedSync();
  } catch (_) {
    return DateTime.fromMillisecondsSinceEpoch(0);
  }
}

String _nameOf(File f) => f.uri.pathSegments.last;

List<File> _list(Directory dir) {
  try {
    return dir.listSync().whereType<File>().toList();
  } catch (_) {
    return const [];
  }
}

/// Các phiên còn lưu, mới nhất trước.
List<SessionLog> listSessionLogs(String dir) {
  final out = <SessionLog>[];
  for (final f in _list(Directory(dir))) {
    final n = _nameOf(f);
    if (!n.startsWith('su_kien_') || !n.endsWith('.txt')) continue;
    final end = _mtime(f);
    final start = stampOf(n) ?? end;
    out.add(SessionLog(f, start.isAfter(end) ? end : start, end, !n.startsWith('su_kien_may_khach')));
  }
  out.sort((a, b) => b.start.compareTo(a.start));
  return out;
}

/// Đầu ngày (0 giờ) của [t], cộng [add] ngày.
DateTime dayOf(DateTime t, [int add = 0]) => DateTime(t.year, t.month, t.day + add);

/// Các phiên có chạy trong những ngày [fromDay]…[toDay] (tính cả hai đầu). Phiên qua nửa đêm thuộc cả hai ngày.
List<SessionLog> sessionsInDays(List<SessionLog> all, DateTime fromDay, DateTime toDay) {
  final from = dayOf(fromDay), to = dayOf(toDay, 1);
  return [
    for (final s in all)
      if (s.start.isBefore(to) && !s.end.isBefore(from)) s,
  ];
}

/// Những ngày có phiên dịch, mới nhất trước.
List<DateTime> sessionDays(List<SessionLog> all) =>
    {for (final s in all) ...[dayOf(s.start), dayOf(s.end)]}.toList()..sort((a, b) => b.compareTo(a));

bool _isCompanion(String n) =>
    (n.startsWith('session_') && (n.endsWith('.md') || n.endsWith('.jsonl'))) ||
    (n.startsWith('metrics_') && n.endsWith('.jsonl')) ||
    (n.startsWith('mau_') && (n.endsWith('.wav') || n.endsWith('.ogg') || n.endsWith('.txt')));

/// File đi kèm (biên bản, độ trễ, âm thanh mẫu) mở trong khoảng [from, to).
List<File> companionFiles(String dir, DateTime from, DateTime? to) {
  final out = <File>[];
  for (final f in _list(Directory(dir))) {
    final n = _nameOf(f);
    if (!_isCompanion(n)) continue;
    final t = stampOf(n) ?? _mtime(f);
    if (t.isBefore(from)) continue;
    if (to != null && !t.isBefore(to)) continue;
    out.add(f);
  }
  out.sort((a, b) => _nameOf(a).compareTo(_nameOf(b)));
  return out;
}

/// Các đoạn ghi âm người dùng đã lưu khi thấy câu sai (5.42), cũ trước.
List<File> savedClips(String dir) => companionFiles(dir, DateTime.fromMillisecondsSinceEpoch(0), null)
    .where((f) => _nameOf(f).startsWith('mau_'))
    .toList();

/// Số lần người dùng đã lưu (mỗi lần có vài file cùng mốc giờ).
int clipCount(Iterable<String> paths) => {for (final p in paths) stampOf(File(p).uri.pathSegments.last)}.length;

void _trimText(File f, {int maxBytes = 128 * 1024, int keepLines = 400}) {
  try {
    if (!f.existsSync() || f.lengthSync() <= maxBytes) return;
    final lines = const LineSplitter().convert(utf8.decode(f.readAsBytesSync(), allowMalformed: true));
    final kept = lines.length > keepLines ? lines.sublist(lines.length - keepLines) : lines;
    f.writeAsStringSync('${kept.join('\n')}\n');
  } catch (_) {}
}

/// Xóa phiên cũ (xem đầu file) cùng các file đi kèm của chúng. Trả về số file đã xóa.
/// Gọi lúc mở phiên mới (file sự kiện của phiên mới đã có, nên phiên mới luôn được giữ).
int pruneSessionLogs(String dir, {DateTime? now}) {
  var deleted = 0;
  void del(File f) {
    try {
      f.deleteSync();
      deleted++;
    } catch (_) {}
  }

  final sessions = listSessionLogs(dir);
  final oldest = dayOf(now ?? DateTime.now(), 1 - keepDays);
  var keep = 0;
  while (keep < sessions.length &&
      keep < maxSessions &&
      (keep < minSessions || !sessions[keep].end.isBefore(oldest))) {
    keep++;
  }
  if (sessions.length > keep) {
    final cutoff = sessions[keep - 1].start; // phiên cũ nhất còn giữ
    for (final s in sessions.skip(keep)) {
      del(s.events);
    }
    for (final f in companionFiles(dir, DateTime.fromMillisecondsSinceEpoch(0), cutoff)) {
      del(f);
    }
  }
  final crashes = _list(Directory(dir)).where((f) {
    final n = _nameOf(f);
    return n.startsWith('crash_') && n.endsWith('.txt');
  }).toList()
    ..sort((a, b) => _mtime(b).compareTo(_mtime(a)));
  for (final f in crashes.skip(maxCrashFiles)) {
    del(f);
  }
  _trimText(File('$dir${Platform.pathSeparator}loi_app.txt'));
  _trimText(File('$dir${Platform.pathSeparator}ly_do_app_tat.txt'));
  return deleted;
}

// ---------------------------------------------------------------- logcat

final RegExp _logcatLine = RegExp(r'^(\d\d)-(\d\d) (\d\d):(\d\d):(\d\d)\.(\d{3})\s+(?:\d+\s+\d+\s+)?([VDIWEF])[/ ]\s*([^:(]+?)\s*(?:\(\s*\d+\))?:');

/// Thẻ của app / phần âm thanh, đọc, mạng mà app dùng: giữ cả dòng thông tin.
final RegExp _appTags = RegExp(r'^(flutter|Kovi\w*|CrashGuard|AndroidRuntime|TextToSpeech|AudioManager|AudioTrack|'
    r'AudioRecord|ActivityManager|Choreographer|DEBUG)$');

/// Dòng hệ thống chỉ làm dài file (vẽ giao diện, nạp thư viện, card đồ họa…): bỏ, kể cả mức cảnh báo / lỗi.
final RegExp _noiseTags = RegExp(r'^(ViewRootImpl.*|SurfaceView.*|BLASTBufferQueue|DecorView|InsetsController|'
    r'Adreno.*|OpenGLRenderer|vulkan|nativeloader|skia|GraphicsEnvironment|NetworkSecurityConfig|MSHandlerLifeCycle|'
    r'InputMethodManager|OnBackInvokedCallback|PhoneWindow|ProfileInstaller|CompatibilityChangeReporter|ActivityThread|'
    r'BufferQueueProducer|Parcel|libc|NativeCustomFrequencyManager|ConnectivityManager|\.kovi\.kovi_talk|'
    r'HWUI|Gralloc.*|qdgralloc|AppCompatDelegate|IInputConnectionWrapper|ImeTracker|InsetsSourceConsumer)$');

/// Lọc logcat: chỉ dòng trong khoảng [from, to) (nếu có), bỏ dòng hệ thống không liên quan.
/// Trả về (các dòng giữ lại, số dòng đã bỏ).
(List<String>, int) filterLogcat(String raw, {DateTime? from, DateTime? to}) {
  final kept = <String>[];
  var dropped = 0;
  var lastKept = false;
  for (final line in const LineSplitter().convert(raw)) {
    final m = _logcatLine.firstMatch(line);
    if (m == null) {
      // Dòng tiếp nối của lỗi (stack trace "  at …") đi theo dòng trước nếu dòng trước được giữ
      if (lastKept && (line.startsWith('\t') || line.startsWith('  ') || line.startsWith('Caused by'))) {
        kept.add(line);
      } else {
        dropped++;
        lastKept = false;
      }
      continue;
    }
    lastKept = false;
    if (from != null || to != null) {
      // Logcat không ghi năm. Phiên chạy qua giao thừa (bắt đầu tháng 12, dòng log tháng 1) → dòng đó thuộc năm sau;
      // ngược lại mốc là tháng 1 mà dòng log tháng 12 → năm trước.
      final ref = (from ?? to)!;
      final month = int.parse(m[1]!);
      final year = ref.month == 12 && month == 1
          ? ref.year + 1
          : (ref.month == 1 && month == 12 ? ref.year - 1 : ref.year);
      final t = DateTime(year, month, int.parse(m[2]!), int.parse(m[3]!), int.parse(m[4]!),
          int.parse(m[5]!), int.parse(m[6]!));
      if ((from != null && t.isBefore(from.subtract(const Duration(seconds: 5)))) || (to != null && !t.isBefore(to))) {
        dropped++;
        continue;
      }
    }
    final level = m[7]!;
    final tag = m[8]!.trim();
    final keep = !_noiseTags.hasMatch(tag) && (level == 'W' || level == 'E' || level == 'F' || _appTags.hasMatch(tag));
    if (keep) {
      kept.add(line);
      lastKept = true;
    } else {
      dropped++;
    }
  }
  return (kept, dropped);
}
