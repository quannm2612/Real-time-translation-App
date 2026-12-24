import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'protocol.dart';
import 'wifi_key_hash.dart';

/// Truyền gói tin giữa hai máy qua TCP trên Wi-Fi.
///
/// Mỗi gói (Packet.encode) được đóng khung: [độ dài 4 byte big-endian][nội dung].
/// Hai máy xác thực lẫn nhau bằng khóa ghép đôi (lấy từ mã QR) trong 3 giây đầu, xem [LinkAuth]; sai hoặc chậm thì
/// đóng kết nối.

int _nowMs() => DateTime.now().millisecondsSinceEpoch;

/// Bắt tay hai chiều (5.33). Bản cũ: máy khách gửi nguyên khóa, máy chủ trả "OK" – máy nào giả làm máy chủ (cùng tên
/// điểm phát) cũng đọc được khóa, và máy khách không biết mình có nối đúng máy chủ không.
///
/// 1. Máy khách → `auth` {v: 2, n: số ngẫu nhiên của máy khách}
/// 2. Máy chủ → `authOk` {v: 2, n: số ngẫu nhiên của máy chủ, p: HMAC(khóa, "kovi-host|nk|nc")}
/// 3. Máy khách kiểm p (sai → đóng, báo máy chủ lạ) rồi gửi `authProof` {p: HMAC(khóa, "kovi-guest|nk|nc")}
/// 4. Máy chủ kiểm p: đúng thì nhận kết nối.
/// Số ngẫu nhiên mới mỗi lần nối nên không dùng lại được bằng chứng cũ; khóa không bao giờ đi qua mạng.
class LinkAuth {
  static final Random _rnd = Random.secure();

  static String nonce() => List.generate(32, (_) => _rnd.nextInt(16).toRadixString(16)).join();
  static String hostProof(String secret, String guestNonce, String hostNonce) =>
      hmacSha256Hex(secret, 'kovi-host|$guestNonce|$hostNonce');
  static String guestProof(String secret, String guestNonce, String hostNonce) =>
      hmacSha256Hex(secret, 'kovi-guest|$guestNonce|$hostNonce');

  static Uint8List body(Map<String, Object?> m) => Uint8List.fromList(utf8.encode(jsonEncode(m)));

  /// Nội dung JSON của gói bắt tay; null nếu không phải dạng mới.
  static Map<String, dynamic>? parse(Uint8List body) {
    try {
      final m = jsonDecode(utf8.decode(body));
      if (m is Map<String, dynamic>) return m;
    } catch (_) {}
    return null;
  }

  static bool _isNonce(Object? v) => v is String && RegExp(r'^[0-9a-f]{32}$').hasMatch(v);
}

/// Gói tin lớn nhất chấp nhận (chặn dữ liệu hỏng làm tràn bộ nhớ).
const int maxFrameBytes = 2 * 1024 * 1024;

Uint8List encodeFrame(Uint8List payload) {
  final out = Uint8List(4 + payload.length);
  ByteData.sublistView(out, 0, 4).setUint32(0, payload.length);
  out.setRange(4, out.length, payload);
  return out;
}

/// Ghép các mẩu dữ liệu TCP (có thể bị cắt hoặc dính nhau) thành từng khung hoàn chỉnh.
class FrameDecoder {
  Uint8List _pending = Uint8List(0);

  /// Ném FormatException nếu gặp khung lớn bất thường (dữ liệu hỏng).
  List<Uint8List> add(Uint8List chunk) {
    final merged = Uint8List(_pending.length + chunk.length);
    merged.setRange(0, _pending.length, _pending);
    merged.setRange(_pending.length, merged.length, chunk);
    final frames = <Uint8List>[];
    var offset = 0;
    while (merged.length - offset >= 4) {
      final length = ByteData.sublistView(merged, offset, offset + 4).getUint32(0);
      if (length > maxFrameBytes) throw const FormatException('Gói tin quá lớn – dữ liệu hỏng');
      if (merged.length - offset - 4 < length) break;
      frames.add(Uint8List.fromList(Uint8List.sublistView(merged, offset + 4, offset + 4 + length)));
      offset += 4 + length;
    }
    _pending = Uint8List.fromList(Uint8List.sublistView(merged, offset));
    return frames;
  }
}

/// Một kết nối TCP đã đóng khung gói tin.
class FramedConnection {
  final Socket _socket;
  final FrameDecoder _decoder = FrameDecoder();
  final Completer<void> _closed = Completer<void>();
  late final StreamSubscription<Uint8List> _sub;
  bool _isClosed = false;

  void Function(Packet packet)? onPacket;

  FramedConnection(this._socket) {
    _sub = _socket.listen(
      _onData,
      onError: (Object _) => close(),
      onDone: close,
      cancelOnError: true,
    );
    // Lỗi ghi (mạng rớt) báo qua socket.done – bắt lại để không thành lỗi chưa xử lý.
    unawaited(_socket.done.then((_) {}, onError: (Object _) => close()));
  }

  Future<void> get closed => _closed.future;
  bool get isClosed => _isClosed;

  void _onData(Uint8List data) {
    List<Uint8List> frames = const [];
    try {
      frames = _decoder.add(data);
    } on FormatException {
      close();
      return;
    }
    for (final frame in frames) {
      final packet = Packet.decode(frame);
      if (packet != null) onPacket?.call(packet);
      if (_isClosed) return;
    }
  }

  bool send(Packet packet) {
    if (_isClosed) return false;
    try {
      _socket.add(encodeFrame(packet.encode()));
      return true;
    } catch (_) {
      close();
      return false;
    }
  }

  /// Chờ dữ liệu đã gửi được giao hết cho Android (tối đa [timeout]) – dùng trước khi đóng hẳn.
  Future<void> flush([Duration timeout = const Duration(milliseconds: 500)]) async {
    if (_isClosed) return;
    try {
      await _socket.flush().timeout(timeout);
    } catch (_) {}
  }

  void close() {
    if (_isClosed) return;
    _isClosed = true;
    unawaited(_sub.cancel());
    _socket.destroy();
    _closed.complete();
  }
}

/// Phía máy chủ: mở cổng TCP, chờ máy khách nối vào và xác thực.
/// Máy khách nối lại (sau khi rớt) sẽ thay thế kết nối cũ.
class TcpHostLink {
  final String secret;
  final Duration authTimeout;

  TcpHostLink({required this.secret, this.authTimeout = const Duration(seconds: 3)});

  /// Báo lỗi bắt tay đáng chú ý (máy khách bản cũ…) để ghi nhật ký; tối đa một lần mỗi 30 giây.
  void Function(String message)? onAuthProblem;
  int _lastProblemMs = 0;
  int legacyAuthRejected = 0;

  void _problem(String message) {
    final now = _nowMs();
    if (now - _lastProblemMs < 30000) return;
    _lastProblemMs = now;
    onAuthProblem?.call(message);
  }

  final StreamController<String> _states = StreamController<String>.broadcast();
  final StreamController<Packet> _packets = StreamController<Packet>.broadcast();
  ServerSocket? _server;
  FramedConnection? _active;
  bool _closed = false;

  /// Số kết nối chưa xác thực được mở cùng lúc (DE_XUAT_SUA_LOI_V523 mục 3). Đầy thì đóng kết nối chờ CŨ NHẤT
  /// để nhận kết nối mới: từ chối kết nối mới thì vài kết nối "nối rồi im lặng" chặn máy khách thật tới
  /// [authTimeout] (bài chaos_test "rác trước khi xác thực" bắt được).
  static int maxPendingAuth = 5;
  final Set<FramedConnection> _pending = <FramedConnection>{}; // giữ thứ tự nối vào
  int evictedPending = 0;

  /// 'waiting' | 'connected'
  Stream<String> get states => _states.stream;
  Stream<Packet> get packets => _packets.stream;
  int get port => _server?.port ?? 0;
  bool get connected => _active != null;

  Future<void> start({int port = 0, InternetAddress? address}) async {
    _server = await ServerSocket.bind(address ?? InternetAddress.anyIPv4, port);
    _server!.listen(_onClient, onError: (Object _) {});
    _emitState('waiting');
  }

  void _onClient(Socket socket) {
    if (_closed) {
      socket.destroy();
      return;
    }
    try {
      socket.setOption(SocketOption.tcpNoDelay, true);
    } catch (_) {}
    final conn = FramedConnection(socket);
    while (_pending.length >= maxPendingAuth && _pending.isNotEmpty) {
      final oldest = _pending.first;
      _pending.remove(oldest);
      evictedPending++;
      oldest.close();
    }
    _pending.add(conn);
    var authenticated = false;
    String? guestNonce, hostNonce;
    final authTimer = Timer(authTimeout, () {
      if (!authenticated) conn.close();
    });
    conn.onPacket = (packet) {
      if (!authenticated) {
        if (packet.type == PacketType.auth && guestNonce == null) {
          final m = LinkAuth.parse(packet.body);
          if (m == null || m['v'] != 2 || !LinkAuth._isNonce(m['n'])) {
            if (utf8.decode(packet.body, allowMalformed: true) == secret) {
              legacyAuthRejected++;
              _problem('Máy khách dùng bản app cũ (bắt tay kiểu cũ) – cài cùng một bản cho cả hai máy');
            }
            conn.close();
            return;
          }
          guestNonce = m['n'] as String;
          hostNonce = LinkAuth.nonce();
          conn.send(Packet(PacketType.authOk, 0, _nowMs(),
              LinkAuth.body({'v': 2, 'n': hostNonce, 'p': LinkAuth.hostProof(secret, guestNonce!, hostNonce!)})));
          return;
        }
        final Object? proof =
            (packet.type == PacketType.authProof && guestNonce != null) ? (LinkAuth.parse(packet.body)?['p']) : null;
        if (proof is! String || !constantTimeEquals(proof, LinkAuth.guestProof(secret, guestNonce!, hostNonce!))) {
          conn.close();
          return;
        }
        authenticated = true;
        authTimer.cancel();
        _pending.remove(conn);
        final previous = _active;
        _active = conn;
        previous?.close();
        _emitState('connected');
        return;
      }
      if (identical(conn, _active)) _emitPacket(packet);
    };
    unawaited(conn.closed.then((_) {
      authTimer.cancel();
      _pending.remove(conn);
      if (identical(_active, conn)) {
        _active = null;
        if (!_closed) _emitState('waiting');
      }
    }));
  }

  bool send(Packet packet) => _active?.send(packet) ?? false;

  Future<void> flush() => _active?.flush() ?? Future<void>.value();

  /// Đóng kết nối hiện tại (khi phát hiện kẹt); máy khách sẽ tự nối lại.
  void dropConnection() => _active?.close();

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _active?.close();
    _active = null;
    for (final c in _pending.toList()) {
      c.close();
    }
    _pending.clear();
    await _server?.close();
    await _states.close();
    await _packets.close();
  }

  void _emitState(String s) {
    if (!_states.isClosed) _states.add(s);
  }

  void _emitPacket(Packet p) {
    if (!_packets.isClosed) _packets.add(p);
  }
}

/// Phía máy khách: liên tục thử nối tới máy chủ cho tới khi được, rớt thì tự nối lại.
/// Có thể có nhiều địa chỉ ứng viên (IP trong mã QR, địa chỉ cổng mạng của Wi-Fi).
class TcpGuestLink {
  final String secret;
  final int port;
  final Duration retryDelay;
  final Duration connectTimeout;
  final Duration authTimeout;
  final List<String> _candidates;

  /// Đặt true khi đã vào được Wi-Fi của máy chủ (trong test để true ngay từ đầu).
  /// Mất Wi-Fi (true → false): lần nối đang dở thuộc mạng cũ – đóng ngay, trả lời đến muộn của nó bị bỏ (5.28).
  bool get networkReady => _networkReady;
  set networkReady(bool ready) {
    if (_networkReady && !ready) {
      _networkEpoch++;
      _pendingConn?.close();
    }
    _networkReady = ready;
  }

  bool _networkReady;

  /// Tăng mỗi lần mất Wi-Fi. Lần nối bắt đầu ở số cũ thì không được công nhận.
  int _networkEpoch = 0;

  /// Máy chủ không chứng minh được nó biết khóa ghép đôi (máy lạ cùng tên điểm phát, hoặc máy chủ bản cũ).
  void Function(String message)? onAuthProblem;
  int hostProofFailed = 0;
  int _lastProblemMs = 0;

  /// Vì sao chưa nối được (5.36) – để ghi nhật ký. Báo khi lý do đổi, còn cùng lý do thì mỗi 15 giây một lần.
  void Function(String message)? onConnectFail;
  final Map<String, ({int count, int loggedMs})> _fails = {}; // theo từng "địa chỉ: lý do"

  void _noteFail(String host, String why) {
    final now = _nowMs();
    final reason = '$host: $why';
    final last = _fails[reason];
    final count = (last?.count ?? 0) + 1;
    final log = last == null || now - last.loggedMs >= 15000;
    _fails[reason] = (count: count, loggedMs: log ? now : last.loggedMs);
    if (log) onConnectFail?.call('Chưa nối được tới $reason${count > 1 ? ' (lần $count)' : ''}');
  }

  static String _connectError(Object e) {
    if (e is! SocketException) return '$e';
    final os = e.osError;
    if (os?.errorCode == 110 || e.message.contains('timed out')) return 'không trả lời, hết giờ chờ';
    return os == null ? e.message : '${os.message} (${os.errorCode})';
  }

  /// Kết nối đang bắt tay, chờ máy chủ trả authOk (chưa phải [_conn]).
  FramedConnection? _pendingConn;

  TcpGuestLink({
    required this.secret,
    required this.port,
    List<String> candidates = const [],
    bool networkReady = false,
    this.retryDelay = const Duration(milliseconds: 800),
    this.connectTimeout = const Duration(seconds: 2),
    this.authTimeout = const Duration(seconds: 3),
  })  : _candidates = List<String>.of(candidates),
        _fromQr = candidates.isEmpty ? null : candidates.first,
        _networkReady = networkReady;

  /// Địa chỉ ghi trong mã QR, và địa chỉ nối được gần nhất – luôn được giữ khi bỏ bớt địa chỉ cũ.
  final String? _fromQr;
  String? _lastGood;

  /// Mỗi địa chỉ chết tốn tới [connectTimeout] mỗi vòng thử → chỉ giữ chừng này.
  static const int maxCandidates = 3;

  final StreamController<String> _states = StreamController<String>.broadcast();
  final StreamController<Packet> _packets = StreamController<Packet>.broadcast();
  FramedConnection? _conn;
  bool _closed = false;
  bool _started = false;

  /// Địa chỉ máy chủ đang nối tới.
  String? connectedHost;

  /// 'connecting' | 'connected'
  Stream<String> get states => _states.stream;
  Stream<Packet> get packets => _packets.stream;
  bool get connected => _conn != null && !_conn!.isClosed && connectedHost != null;
  List<String> get candidates => List.unmodifiable(_candidates);

  /// Thêm địa chỉ máy chủ để thử. [preferred]: đưa lên đầu (địa chỉ cổng mạng vừa nhận từ Wi-Fi – đúng nhất,
  /// vì Điểm phát di động có thể đổi dải IP mỗi lần bật lại; địa chỉ cũ để sau, khỏi chờ hết thời gian nối).
  void addCandidate(String? ip, {bool preferred = false}) {
    if (ip == null || ip.isEmpty) return;
    if (preferred) {
      _candidates.remove(ip);
      _candidates.insert(0, ip);
    } else if (!_candidates.contains(ip)) {
      _candidates.add(ip);
    }
    // Bỏ địa chỉ cũ nhất (ở cuối) không phải địa chỉ vừa thêm / vừa nối được / trong mã QR
    for (var i = _candidates.length - 1; i >= 0 && _candidates.length > maxCandidates; i--) {
      final c = _candidates[i];
      if (c != ip && c != _lastGood && c != _fromQr) _candidates.removeAt(i);
    }
  }

  void start() {
    if (_started) return;
    _started = true;
    unawaited(_loop());
  }

  Future<void> _loop() async {
    _emitState('connecting');
    while (!_closed) {
      if (!networkReady || _candidates.isEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
        continue;
      }
      final epoch = _networkEpoch;
      var wasConnected = false;
      for (final host in List<String>.of(_candidates)) {
        if (_closed) return;
        // Wi-Fi vừa rớt: thôi thử nốt các địa chỉ cũ (mỗi địa chỉ chờ tới [connectTimeout]) – quay lại chờ mạng,
        // có Wi-Fi lại là thử ngay với địa chỉ mới.
        if (!networkReady || epoch != _networkEpoch) break;
        final conn = await _tryConnect(host);
        if (conn == null) continue;
        wasConnected = true;
        await conn.closed;
        _conn = null;
        connectedHost = null;
        if (!_closed) _emitState('connecting');
        break;
      }
      if (_closed) return;
      // Vừa rớt kết nối hoặc vừa đổi mạng thì thử lại ngay; nối không được thì chờ một chút
      if (!wasConnected && epoch == _networkEpoch) await Future<void>.delayed(retryDelay);
    }
  }

  Future<FramedConnection?> _tryConnect(String host) async {
    final epoch = _networkEpoch;
    bool current() => !_closed && _networkReady && epoch == _networkEpoch;
    Socket? connected;
    try {
      connected = await Socket.connect(host, port, timeout: connectTimeout);
    } catch (e) {
      connected = null;
      if (current()) _noteFail(host, _connectError(e));
    }
    final socket = connected;
    if (socket == null) return null;
    // Wi-Fi mất (hoặc bấm Kết thúc) trong lúc đang mở TCP: không gửi khóa phiên qua socket này
    if (!current()) {
      socket.destroy();
      return null;
    }
    try {
      socket.setOption(SocketOption.tcpNoDelay, true);
    } catch (_) {}
    final conn = FramedConnection(socket);
    final authed = Completer<bool>();
    var authenticated = false;
    final guestNonce = LinkAuth.nonce();
    conn.onPacket = (packet) {
      if (!authenticated) {
        if (packet.type == PacketType.authOk) {
          final m = LinkAuth.parse(packet.body);
          final hostNonce = m?['n'];
          final proof = m?['p'];
          if (!LinkAuth._isNonce(hostNonce) ||
              proof is! String ||
              !constantTimeEquals(proof, LinkAuth.hostProof(secret, guestNonce, hostNonce as String))) {
            hostProofFailed++;
            final now = _nowMs();
            if (now - _lastProblemMs >= 30000) {
              _lastProblemMs = now;
              onAuthProblem?.call('Máy ở $host không chứng minh được khóa ghép đôi (máy lạ trùng tên điểm phát, '
                  'hoặc máy chủ dùng bản app cũ) – không nối');
            }
            if (!authed.isCompleted) authed.complete(false);
            conn.close();
            return;
          }
          conn.send(Packet(PacketType.authProof, 0, _nowMs(),
              LinkAuth.body({'p': LinkAuth.guestProof(secret, guestNonce, hostNonce)})));
          authenticated = true;
          if (!authed.isCompleted) authed.complete(true);
        }
        return;
      }
      _emitPacket(packet);
    };
    unawaited(conn.closed.then((_) {
      if (!authed.isCompleted) authed.complete(false);
    }));
    _pendingConn = conn;
    conn.send(Packet(PacketType.auth, 0, _nowMs(), LinkAuth.body({'v': 2, 'n': guestNonce})));
    var timedOut = false;
    final ok = await authed.future.timeout(authTimeout, onTimeout: () {
      timedOut = true;
      return false;
    });
    if (!ok && current()) {
      _noteFail(host, timedOut ? 'mở được kết nối nhưng app máy chủ không trả lời' : 'máy kia đóng kết nối lúc bắt tay');
    }
    if (identical(_pendingConn, conn)) _pendingConn = null;
    // authOk đến sau khi Wi-Fi đã mất / đã đổi mạng: socket của mạng cũ, không công nhận
    if (!ok || !current()) {
      conn.close();
      return null;
    }
    _conn = conn;
    connectedHost = host;
    _lastGood = host;
    _fails.clear();
    _emitState('connected');
    return conn;
  }

  bool send(Packet packet) {
    final conn = _conn;
    if (conn == null || connectedHost == null) return false;
    return conn.send(packet);
  }

  Future<void> flush() => _conn?.flush() ?? Future<void>.value();

  /// Đóng kết nối hiện tại để nối lại ngay (khi phát hiện kẹt).
  void reconnectNow() => _conn?.close();

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _pendingConn?.close();
    _conn?.close();
    _conn = null;
    connectedHost = null;
    await _states.close();
    await _packets.close();
  }

  void _emitState(String s) {
    if (!_states.isClosed) _states.add(s);
  }

  void _emitPacket(Packet p) {
    if (!_packets.isClosed) _packets.add(p);
  }
}
