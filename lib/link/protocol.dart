import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

/// Giao thức gói tin giữa hai máy (phiên bản 1).
///
/// Đầu gói 14 byte (big-endian):
///   [0]      phiên bản giao thức (= 1)
///   [1]      loại gói (PacketType)
///   [2..5]   số thứ tự (uint32, đếm riêng cho từng loại gói)
///   [6..13]  mốc thời gian của máy gửi, mili giây (int64)
/// Phần còn lại là nội dung gói.
///
/// Các bước sau sẽ thêm loại gói (phụ đề, âm thanh bản dịch...) mà không đổi đầu gói.
const int protocolVersion = 1;
const int headerBytes = 14;

enum PacketType {
  /// Âm thanh micro: PCM 16-bit, 16 kHz, mono, 100 ms
  audio(1),

  /// Đo độ trễ: máy kia trả lại nguyên mốc thời gian trong gói pong
  ping(2),
  pong(3),

  /// Chào hỏi khi vừa nối: nội dung là JSON {role, protocol}. Từ 5.35 thêm: máy khách {stream} = tên luồng âm thanh
  /// của phiên; máy chủ {stream, last} = luồng và gói âm thanh cuối đã nhận, để máy khách gửi bù (audio_resend.dart).
  hello(4),

  /// Bắt tay hai chiều (5.33, xem [LinkAuth] trong tcp_link.dart): máy khách gửi số ngẫu nhiên, máy chủ trả số của
  /// mình + bằng chứng biết khóa (authOk), máy khách kiểm rồi gửi bằng chứng của mình (authProof). Khóa không đi qua
  /// mạng. Bản cũ gửi nguyên khóa trong gói auth: máy chủ 5.33 không nhận.
  auth(5),
  authOk(6),

  /// Máy chủ → máy khách: một dòng phụ đề (JSON của Caption)
  caption(7),

  /// Máy chủ → máy khách: chữ đang nghe được {speaker, text}
  live(8),

  /// Máy khách → máy chủ: điều khiển {ptt: bool, pressed: bool}; {resend: số gói cuối, ms} = sắp gửi bù âm thanh.
  /// Máy chủ → máy khách: {codec: 'pcm' | 'opus', kbps} = cách gửi âm thanh micro (5.40)
  control(9),

  /// Máy chủ → máy khách: thông báo trạng thái {text}
  notice(10),

  /// Máy khách → máy chủ: bằng chứng biết khóa (bước 3 của bắt tay hai chiều)
  authProof(11),

  /// Máy khách → máy chủ (5.40): âm thanh micro đã nén Opus (OpusChunk trong stt/ogg_opus.dart). Đếm số chung với
  /// [audio]. Chỉ gửi khi máy chủ xin bằng {codec: 'opus', kbps}; bản cũ không xin nên vẫn nhận PCM.
  audioOpus(12);

  const PacketType(this.code);
  final int code;

  static PacketType? fromCode(int code) {
    for (final t in PacketType.values) {
      if (t.code == code) return t;
    }
    return null;
  }
}

/// Gói có nội dung JSON.
Packet jsonPacket(PacketType type, int timeMs, Map<String, Object?> body) =>
    Packet(type, 0, timeMs, Uint8List.fromList(utf8.encode(jsonEncode(body))));

Map<String, dynamic>? packetJson(Packet p) {
  try {
    final v = jsonDecode(utf8.decode(p.body));
    return v is Map<String, dynamic> ? v : null;
  } catch (_) {
    return null;
  }
}

class Packet {
  final PacketType type;
  final int seq;
  final int timeMs;
  final Uint8List body;

  const Packet(this.type, this.seq, this.timeMs, this.body);

  Uint8List encode() {
    final out = Uint8List(headerBytes + body.length);
    final header = ByteData.sublistView(out, 0, headerBytes);
    header.setUint8(0, protocolVersion);
    header.setUint8(1, type.code);
    header.setUint32(2, seq & 0xFFFFFFFF);
    header.setInt64(6, timeMs);
    out.setRange(headerBytes, out.length, body);
    return out;
  }

  /// Trả về null nếu gói hỏng hoặc khác phiên bản.
  static Packet? decode(Uint8List bytes) {
    if (bytes.length < headerBytes) return null;
    final header = ByteData.sublistView(bytes, 0, headerBytes);
    if (header.getUint8(0) != protocolVersion) return null;
    final type = PacketType.fromCode(header.getUint8(1));
    if (type == null) return null;
    return Packet(
      type,
      header.getUint32(2),
      header.getInt64(6),
      Uint8List.sublistView(bytes, headerBytes),
    );
  }

  static Packet hello(String role, int timeMs, {Map<String, Object?> extra = const {}}) => Packet(
        PacketType.hello,
        0,
        timeMs,
        Uint8List.fromList(utf8.encode(jsonEncode({'role': role, 'protocol': protocolVersion, ...extra}))),
      );
}

/// Đếm gói mất dựa trên số thứ tự (Nearby đảm bảo thứ tự, nên khoảng trống = gói bị mất).
class SequenceTracker {
  int? _last;
  int received = 0;
  int lost = 0;

  void add(int seq) {
    final last = _last;
    if (last != null && seq > last + 1) lost += seq - last - 1;
    if (last == null || seq > last) _last = seq;
    received++;
  }

  /// Máy kia khởi động lại phiên (số thứ tự quay về 0)
  void reset() => _last = null;
}

/// Độ lớn âm thanh của một gói PCM 16-bit, quy về 0..1 (0 = dưới -60 dBFS, 1 = 0 dBFS).
double pcmLevel(Uint8List pcm) {
  final n = pcm.length ~/ 2;
  if (n == 0) return 0;
  final data = ByteData.sublistView(pcm);
  var sum = 0.0;
  for (var i = 0; i < n; i++) {
    final s = data.getInt16(i * 2, Endian.little);
    sum += s * s;
  }
  final rms = sqrt(sum / n);
  if (rms < 1) return 0;
  final db = 20 * log(rms / 32768) / ln10;
  return ((db + 60) / 60).clamp(0.0, 1.0);
}

/// Mã phiên 6 ký tự (bỏ các chữ dễ nhầm như O/0, I/1) và khóa bí mật 16 ký tự hex.
(String code, String secret) newSessionKeys() {
  final rnd = Random.secure();
  const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  final code = String.fromCharCodes(List.generate(6, (_) => alphabet.codeUnitAt(rnd.nextInt(alphabet.length))));
  final secret = List.generate(16, (_) => rnd.nextInt(16).toRadixString(16)).join();
  return (code, secret);
}

/// Thông tin ghép đôi in trong mã QR của máy chủ.
class PairingInfo {
  final String ssid;
  final String? passphrase;

  /// 'wpa2' | 'wpa3' | 'open'
  final String security;

  /// IP của máy chủ trên điểm phát (có thể null – khi đó máy khách dùng địa chỉ cổng mạng)
  final String? hostIp;
  final int port;
  final String secret;
  final String code;

  /// Cách nối hai máy: 'tether' (Điểm phát di động của máy chủ, tên cố định, có internet)
  /// | 'local' (điểm phát riêng của app, tên ngẫu nhiên mỗi phiên – cách cũ).
  final String mode;

  bool get isTether => mode == 'tether';

  const PairingInfo({
    required this.ssid,
    required this.passphrase,
    required this.security,
    required this.hostIp,
    required this.port,
    required this.secret,
    required this.code,
    this.mode = 'local',
  });

  static const String prefix = 'KOVI2:';

  /// "KOVI2:" + base64url(JSON) – tên mạng/mật khẩu có ký tự lạ cũng không vỡ mã.
  String toQr() {
    final json = jsonEncode({
      's': ssid,
      'p': passphrase,
      'k': security,
      'i': hostIp,
      'o': port,
      'x': secret,
      'c': code,
      if (isTether) 'm': 'tether',
    });
    return '$prefix${base64Url.encode(utf8.encode(json))}';
  }

  static PairingInfo? fromQr(String? raw) {
    if (raw == null) return null;
    final text = raw.trim();
    if (!text.startsWith(prefix)) return null;
    try {
      final decoded = utf8.decode(base64Url.decode(base64Url.normalize(text.substring(prefix.length))));
      final m = jsonDecode(decoded) as Map<String, dynamic>;
      final ssid = m['s'];
      final port = m['o'];
      final secret = m['x'];
      final code = m['c'];
      if (ssid is! String || ssid.isEmpty) return null;
      if (port is! int || port <= 0 || port > 65535) return null;
      if (secret is! String || !RegExp(r'^[0-9a-f]{16}$').hasMatch(secret)) return null;
      if (code is! String || !RegExp(r'^[A-Z0-9]{6}$').hasMatch(code)) return null;
      final security = m['k'];
      final pass = m['p'];
      final ip = m['i'];
      return PairingInfo(
        ssid: ssid,
        passphrase: pass is String ? pass : null,
        security: (security == 'wpa3' || security == 'open') ? security as String : 'wpa2',
        hostIp: (ip is String && ip.isNotEmpty) ? ip : null,
        port: port,
        secret: secret,
        code: code,
        mode: m['m'] == 'tether' ? 'tether' : 'local',
      );
    } catch (_) {
      return null;
    }
  }
}
