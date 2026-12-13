import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'protocol.dart';

/// Truyền gói tin giữa hai máy qua TCP trên Wi-Fi.
///
/// Mỗi gói (Packet.encode) được đóng khung: [độ dài 4 byte big-endian][nội dung].
/// Máy khách phải gửi gói `auth` chứa khóa phiên (lấy từ mã QR) trong 3 giây đầu,
/// nếu không máy chủ đóng kết nối. Máy chủ trả `authOk` thì mới coi là đã kết nối.

int _nowMs() => DateTime.now().millisecondsSinceEpoch;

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
    final authTimer = Timer(authTimeout, () {
      if (!authenticated) conn.close();
    });
    conn.onPacket = (packet) {
      if (!authenticated) {
        final ok = packet.type == PacketType.auth && utf8.decode(packet.body, allowMalformed: true) == secret;
        if (!ok) {
          conn.close();
          return;
        }
        authenticated = true;
        authTimer.cancel();
        _pending.remove(conn);
        final previous = _active;
        _active = conn;
        previous?.close();
        conn.send(Packet(PacketType.authOk, 0, _nowMs(), Uint8List(0)));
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

  /// Kết nối đã gửi khóa phiên, đang chờ máy chủ trả authOk (chưa phải [_conn]).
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
    } catch (_) {
      connected = null;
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
    conn.onPacket = (packet) {
      if (!authenticated) {
        if (packet.type == PacketType.authOk) {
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
    conn.send(Packet(PacketType.auth, 0, _nowMs(), Uint8List.fromList(utf8.encode(secret))));
    final ok = await authed.future.timeout(authTimeout, onTimeout: () => false);
    if (identical(_pendingConn, conn)) _pendingConn = null;
    // authOk đến sau khi Wi-Fi đã mất / đã đổi mạng: socket của mạng cũ, không công nhận
    if (!ok || !current()) {
      conn.close();
      return null;
    }
    _conn = conn;
    connectedHost = host;
    _lastGood = host;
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
