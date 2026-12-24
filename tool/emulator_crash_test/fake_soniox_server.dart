// Máy chủ Soniox GIẢ chạy trên máy tính, cho bài thử "đổi mạng thật" trên máy ảo Android
// (máy ảo gọi tới máy tính qua địa chỉ 10.0.2.2, đi qua Wi-Fi hoặc 4G giả lập của máy ảo).
//
//   dart run tool/emulator_crash_test/fake_soniox_server.dart [cổng=8765]
//
// Cư xử giống Soniox ở những điểm app cần: nhận âm thanh, gửi chữ, khung văn bản rỗng = kết thúc
// (trả "finished" rồi đóng). In ra: mỗi kết nối mở / đóng, và khoảng lâu nhất KHÔNG nhận được âm thanh.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

int now() => DateTime.now().millisecondsSinceEpoch;
final int t0 = now();
String ts() => ((now() - t0) / 1000).toStringAsFixed(1).padLeft(6);

Future<void> main(List<String> args) async {
  final port = args.isNotEmpty ? int.parse(args.first) : 8765;
  // Chỉ nghe trên 127.0.0.1: máy ảo tới được qua 10.0.2.2, không cần mở tường lửa.
  // App nối vào [port] = một proxy TCP; Soniox giả thật sự nằm ở port+1.
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port + 1);
  await _startBlackholeProxy(port, port + 1, port + 2);
  print('${ts()} SERVER|nghe cổng $port (điều khiển "mất internet": http://127.0.0.1:${port + 2}/on|off)');
  var index = 0;
  var open = 0;
  var chunks = 0;
  var lastAudio = 0;
  var maxGap = 0;
  var maxGapAt = '';
  var lowOpen = 0;
  Timer.periodic(const Duration(seconds: 5), (_) {
    print('${ts()} STAT|đang mở $open phiên, đã nhận $chunks gói âm thanh, ngắt lâu nhất ${maxGap}ms $maxGapAt '
        '| âm thanh nén: $lowOpen phiên');
  });
  await for (final req in server) {
    if (!WebSocketTransformer.isUpgradeRequest(req)) {
      req.response
        ..statusCode = 200
        ..write('fake soniox')
        ..close();
      continue;
    }
    // Không nén (permessage-deflate): âm thanh đi đúng dung lượng thật, nghẽn mạng mới giống thật
    final ws = await WebSocketTransformer.upgrade(req, compression: CompressionOptions.compressionOff);
    // Kết nối "chết" (mạng của máy ảo vừa mất) tự bị đóng sau ~30 giây không trả lời ping (không rõ Soniox thật
    // chờ bao lâu; app tự kiểm tra kết nối của nó nên phía máy chủ chỉ cần dọn kết nối chết)
    ws.pingInterval = const Duration(seconds: 15);
    final i = index++;
    open++;
    final from = req.connectionInfo?.remoteAddress.address ?? '?';
    print('${ts()} OPEN|phiên $i từ $from (đang mở $open)');
    var myChunks = 0;
    var myBytes = 0;
    var mulaw = false;
    var opusMs = 0;
    var opus = false; // âm thanh nhẹ 5.33: Ogg/Opus ("auto") – lưu ra file để kiểm tra bằng bộ giải mã thật
    // Ngôn ngữ của micro này (gợi ý đầu tiên trong gói cấu hình) – trả chữ đúng ngôn ngữ để app dịch
    var lang = 'vi';
    var both = false; // một máy, tự động: một luồng cho cả hai người → trả lần lượt câu Việt, câu Hàn
    var translate = false; // cấu hình có 'translation' (Soniox dịch thẳng): trả thêm chữ dịch sau chữ gốc
    ws.listen((m) {
      if (m is String && m.isNotEmpty) {
        try {
          final c = jsonDecode(m);
          if (c is Map && c['language_hints'] is List && (c['language_hints'] as List).isNotEmpty) {
            lang = '${(c['language_hints'] as List).first}';
            both = (c['language_hints'] as List).toSet().containsAll(['vi', 'ko']);
          }
          if (c is Map && c['translation'] is Map) translate = true;
          if (c is Map && c.containsKey('audio_format')) {
            mulaw = c['audio_format'] == 'mulaw';
            opus = c['audio_format'] == 'auto';
            if (mulaw || opus) lowOpen++;
            print('${ts()} CFG|phiên $i: ${c['audio_format']} ${c['sample_rate']} Hz');
          }
          if (c is Map && c['type'] == 'finalize') {
            ws.add(jsonEncode({'tokens': [{'text': '<fin>', 'is_final': true}]}));
          }
        } catch (_) {}
        return;
      }
      if (m is List<int>) {
        final t = now();
        if (lastAudio > 0) {
          final gap = t - lastAudio;
          if (gap > maxGap) {
            maxGap = gap;
            maxGapAt = '(lúc ${ts()}, phiên $i)';
          }
          if (gap > 600) print('${ts()} GAP|${gap}ms không có âm thanh, rồi phiên $i nhận tiếp');
        }
        lastAudio = t;
        chunks++;
        myChunks++;
        myBytes += m.length;
        // Giống Soniox thật: mỗi tin nhắn ghi đã xử lý tới mili giây âm thanh thứ mấy (app đo độ trễ bằng số này)
        if (opus) {
          final dir = Platform.environment['FAKE_SONIOX_DUMP'] ?? Directory.systemTemp.path;
          File('$dir/opus_$i.ogg').writeAsBytesSync(m, mode: FileMode.append);
          // Trang Ogg: vị trí (mẫu 48 kHz) ở byte 6–9; tin đầu có thêm hai trang đầu luồng (vị trí 0)
          final g = m[6] | (m[7] << 8) | (m[8] << 16) | (m[9] << 24);
          if (g > 0) opusMs = g ~/ 48;
        }
        final procMs = opus ? opusMs : (mulaw ? myBytes ~/ 8 : myBytes ~/ 32);
        if (myChunks % 20 != 0) {
          ws.add(jsonEncode({'tokens': [], 'total_audio_proc_ms': procMs}));
        }
        if (myChunks % 20 == 0) {
          // Một câu ngắn mỗi 2 giây âm thanh: chữ tạm → chữ chốt → hết câu
          if (both) lang = lang == 'vi' ? 'ko' : 'vi';
          final words = lang == 'ko' ? ['안녕', ' 하세요', ' 반가워요'] : ['xin', ' chào', ' anh'];
          ws.add(jsonEncode({'tokens': [{'text': words.first, 'is_final': false, 'language': lang}]}));
          ws.add(jsonEncode({
            'tokens': [
              for (final w in words) {'text': w, 'is_final': true, 'language': lang},
              {'text': ' p$i-$myChunks', 'is_final': true, 'language': lang},
              {'text': '<end>', 'is_final': true},
            ],
            'total_audio_proc_ms': procMs,
          }));
          if (translate) {
            // Chữ dịch tới sau chữ gốc, từng đoạn (giống Soniox thật); câu thứ 5 không được dịch (thử model dự phòng)
            final target = lang == 'ko' ? 'vi' : 'ko';
            final tr = lang == 'ko' ? ['Xin chào,', ' rất vui', ' được gặp. '] : ['안녕하세요,', ' 만나서', ' 반가워요. '];
            final n = myChunks ~/ 20;
            if (n % 5 != 0) {
              Timer(const Duration(milliseconds: 250), () {
                try {
                  ws.add(jsonEncode({
                    'tokens': [
                      for (final w in tr)
                        {'text': w, 'is_final': true, 'language': target, 'translation_status': 'translation'},
                    ],
                  }));
                } catch (_) {}
              });
            }
          }
        }
      } else if (m == '') {
        print('${ts()} END|phiên $i được app kết thúc (đã nhận $myChunks gói) → trả nốt chữ rồi đóng');
        ws.add(jsonEncode({'tokens': [{'text': 'đuôi-$i', 'is_final': true, 'language': 'vi'}]}));
        ws.add(jsonEncode({'tokens': [], 'finished': true}));
        ws.close();
      }
    }, onDone: () {
      open--;
      if (mulaw) lowOpen--;
      print('${ts()} CLOSE|phiên $i đóng (đã nhận $myChunks gói, còn mở $open)');
    }, onError: (Object e) => print('${ts()} ERR|phiên $i: $e'));
  }
}

/// "Wi-Fi có sóng mà không có internet": khi bật, proxy vẫn nhận kết nối nhưng KHÔNG chuyển byte nào
/// (cả hai chiều, kể cả ping/pong) – điện thoại vẫn tưởng mạng tốt, chỉ là gửi đi không bao giờ có hồi âm.
/// Không đụng tới mạng của máy ảo nên adb và đường nối hai máy vẫn chạy bình thường.
bool blackhole = false;

/// "Sóng yếu" (xuống hầm): giới hạn băng thông gửi lên CHUNG cho mọi kết nối (byte/giây, 0 = không giới hạn) và
/// thêm độ trễ hai chiều. (Lệnh `network speed` của máy ảo không tác động lên đường này nên giới hạn ở đây.)
int slowUpBytesPerSec = 0;
int slowDelayMs = 0;

class _Conn {
  final Socket client;
  final Socket upstream;
  final List<int> queue = [];

  /// Lúc dự kiến tới của gói trước (mỗi chiều): gói sau không được tới trước gói trước (mạng thật không đảo thứ tự
  /// byte trong một kết nối TCP, kể cả khi độ trễ vừa đổi)
  int upAt = 0;
  int downAt = 0;
  late StreamSubscription<List<int>> sub;
  bool closed = false;
  _Conn(this.client, this.upstream);
}

final List<_Conn> _conns = [];

int _nowMs() => DateTime.now().millisecondsSinceEpoch;

/// Chuyển sau độ trễ hiện tại, giữ đúng thứ tự với gói trước cùng chiều ([last] = lúc tới của gói trước).
int _ordered(int last, void Function() f) {
  final now = _nowMs();
  var at = now + slowDelayMs;
  if (at < last) at = last;
  if (at <= now) {
    f();
  } else {
    Timer(Duration(milliseconds: at - now), f);
  }
  return at;
}

void _safeAdd(Socket s, List<int> d) {
  try {
    s.add(d);
  } catch (_) {}
}

Future<void> _startBlackholeProxy(int listen, int target, int control) async {
  final proxy = await ServerSocket.bind(InternetAddress.loopbackIPv4, listen);
  // Chia băng thông gửi lên mỗi 50 ms, lần lượt cho các kết nối đang có dữ liệu chờ
  const tick = 50;
  var rr = 0;
  Timer.periodic(const Duration(milliseconds: tick), (_) {
    _conns.removeWhere((c) => c.closed && c.queue.isEmpty);
    if (_conns.isEmpty) return;
    var budget = slowUpBytesPerSec <= 0 ? 1 << 30 : slowUpBytesPerSec * tick ~/ 1000;
    for (var k = 0; k < _conns.length && budget > 0; k++) {
      final c = _conns[(rr + k) % _conns.length];
      if (c.queue.isEmpty) continue;
      final n = c.queue.length < budget ? c.queue.length : budget;
      final part = c.queue.sublist(0, n);
      c.queue.removeRange(0, n);
      budget -= n;
      if (!blackhole) c.upAt = _ordered(c.upAt, () => _safeAdd(c.upstream, part));
      if (c.sub.isPaused && c.queue.length < 32 * 1024) c.sub.resume();
      if (c.closed && c.queue.isEmpty) c.upAt = _ordered(c.upAt, c.upstream.destroy);
    }
    rr++;
  });
  proxy.listen((client) async {
    Socket upstream;
    try {
      upstream = await Socket.connect(InternetAddress.loopbackIPv4, target);
    } catch (_) {
      client.destroy();
      return;
    }
    unawaited(client.done.catchError((Object _) {}));
    unawaited(upstream.done.catchError((Object _) {}));
    final c = _Conn(client, upstream);
    _conns.add(c);
    c.sub = client.listen((d) {
      if (blackhole) return;
      c.queue.addAll(d);
      if (c.queue.length > 64 * 1024) c.sub.pause(); // nghẽn thật: dữ liệu dồn lại phía điện thoại
    }, onDone: () => c.closed = true, onError: (_) => c.closed = true);
    upstream.listen((d) {
      if (!blackhole) c.downAt = _ordered(c.downAt, () => _safeAdd(client, d));
    }, onDone: () => c.downAt = _ordered(c.downAt, client.destroy), onError: (_) => c.downAt = _ordered(c.downAt, client.destroy));
  });
  final ctl = await HttpServer.bind(InternetAddress.loopbackIPv4, control);
  ctl.listen((req) {
    final q = req.uri.queryParameters;
    if (req.uri.path == '/on') blackhole = true;
    if (req.uri.path == '/off') blackhole = false;
    if (req.uri.path == '/slow') {
      slowUpBytesPerSec = int.tryParse(q['up'] ?? '') ?? 0;
      slowDelayMs = int.tryParse(q['delay'] ?? '') ?? 0;
    }
    print('${ts()} NET|mất internet = $blackhole, gửi lên tối đa ${slowUpBytesPerSec == 0 ? 'không giới hạn' : '$slowUpBytesPerSec B/s'}, trễ ${slowDelayMs}ms');
    req.response
      ..write('blackhole=$blackhole up=$slowUpBytesPerSec delay=$slowDelayMs')
      ..close();
  });
}
