import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/services.dart';

import '../stt/ogg_opus.dart';

/// Thiết bị đang dùng để thu/phát, do phần Kotlin báo về.
class AudioRoute {
  final bool running;
  final String? input;
  final String? output;
  final bool bluetooth;
  final int queuedChunks;
  final int droppedChunks;

  /// Thiết bị có thể dùng cho micro/loa đàm thoại: {id, name, bluetooth, selected}
  final List<Map<Object?, Object?>> devices;
  final int sdk;

  /// Âm thanh đang ra tai nghe (không phải loa điện thoại)
  final bool headset;

  /// Bộ đọc (TTS) sẽ ra tai nghe: kênh đàm thoại đang ở tai nghe. Có thể khác [headset] trong lúc Android đang chuyển.
  final bool ttsHeadset;
  final bool pausedForCall;
  final String source;

  /// Số lần phần Kotlin tự mở lại micro/loa (micro "chết", sau cuộc gọi…)
  final int restarts;

  /// Đang thu bằng micro nào: 'headset' | 'device' | 'chosen' – xem [MicGate]. null = bản Android chưa báo.
  final String? micKind;

  const AudioRoute({
    required this.running,
    this.input,
    this.output,
    this.bluetooth = false,
    this.queuedChunks = 0,
    this.droppedChunks = 0,
    this.devices = const [],
    this.sdk = 0,
    this.headset = false,
    bool? ttsHeadset,
    this.pausedForCall = false,
    this.source = 'communication',
    this.restarts = 0,
    this.micKind,
  }) : ttsHeadset = ttsHeadset ?? headset;

  factory AudioRoute.fromMap(Map<Object?, Object?>? m) {
    if (m == null) return const AudioRoute(running: false);
    return AudioRoute(
      running: m['running'] == true,
      input: m['input'] as String?,
      output: m['output'] as String?,
      bluetooth: m['bluetooth'] == true,
      queuedChunks: (m['queued'] as num?)?.toInt() ?? 0,
      droppedChunks: (m['dropped'] as num?)?.toInt() ?? 0,
      devices: [for (final d in (m['devices'] as List?) ?? const []) if (d is Map) d.cast<Object?, Object?>()],
      sdk: (m['sdk'] as num?)?.toInt() ?? 0,
      headset: m['headset'] == true,
      ttsHeadset: m['tts_headset'] as bool?,
      pausedForCall: m['paused_for_call'] == true,
      source: (m['source'] as String?) ?? 'communication',
      restarts: (m['restarts'] as num?)?.toInt() ?? 0,
      micKind: m['mic_kind'] as String?,
    );
  }
}

/// Bộ mã hóa Opus của Android (OpusEncoders.kt). Mỗi đối tượng một số hiệu riêng.
class NativeOpusEncoder implements OpusEncoder {
  static int _next = 1;
  final int id;
  NativeOpusEncoder._(this.id);

  /// null = máy không có bộ mã hóa Opus.
  static Future<OpusEncoder?> create(int bitrate) async {
    final e = NativeOpusEncoder._(_next++);
    try {
      return await NativeBridge.opusOpen(e.id, bitrate: bitrate) ? e : null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<List<Uint8List>?> encode(Uint8List pcm) async {
    try {
      return await NativeBridge.opusEncode(id, pcm);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<List<Uint8List>> flush() async {
    try {
      return await NativeBridge.opusFlush(id);
    } catch (_) {
      return const [];
    }
  }

  @override
  void close() => unawaited(NativeBridge.opusClose(id).catchError((Object _) {}));
}

/// Gọi phần Kotlin: âm thanh (AudioEngine.kt) và Wi-Fi (WifiLink.kt).
class NativeBridge {
  NativeBridge._();

  static const MethodChannel _method = MethodChannel('kovi/native');
  static const EventChannel _mic = EventChannel('kovi/mic');
  static const EventChannel _wifiEvents = EventChannel('kovi/wifi_events');
  static const EventChannel _ttsEvents = EventChannel('kovi/tts_events');
  static const EventChannel _audioEvents = EventChannel('kovi/audio_events');
  static const EventChannel _serviceEvents = EventChannel('kovi/service_events');
  static Stream<String>? _serviceEventStream;

  /// 'stop' khi người dùng bấm "Kết thúc" trên thông báo (kể cả lúc app đang ở ngoài màn hình).
  static Stream<String> get serviceEvents =>
      _serviceEventStream ??= _serviceEvents.receiveBroadcastStream().map((e) => '$e');

  /// Đưa app xuống chạy nền (giống bấm Home), phiên dịch vẫn tiếp tục.
  static Future<void> moveToBack() => _quiet(_method.invokeMethod<void>('moveToBack'));

  /// Lệnh "mở màn hình khác" bấm từ giao diện: lỗi (máy không có màn hình đó…) thì thôi, không ném ra giao diện.
  static Future<void> _quiet(Future<void> f) => f.catchError((Object _) {});
  static Stream<String>? _audioEventStream;

  /// Trạng thái âm thanh: phone_call | resumed | mic_silenced | mic_ok
  static Stream<String> get audioEvents =>
      _audioEventStream ??= _audioEvents.receiveBroadcastStream().map((e) => '$e');

  // ---- Opus (chế độ âm thanh nhẹ gửi Soniox, 5.33 – OpusEncoders.kt)
  /// Mở bộ mã hóa Opus 16 kHz số [id]; false = máy không có (Android < 10).
  static Future<bool> opusOpen(int id, {int bitrate = 32000}) async =>
      (await _method.invokeMethod<bool>('opusOpen', {'id': id, 'bitrate': bitrate})) ?? false;

  /// PCM 16 kHz → các gói Opus; null = lỗi.
  static Future<List<Uint8List>?> opusEncode(int id, Uint8List pcm) async {
    final r = await _method.invokeMethod<List<Object?>>('opusEncode', {'id': id, 'pcm': pcm});
    return r?.whereType<Uint8List>().toList();
  }

  /// Xả phần còn trong bộ mã hóa rồi đóng nó.
  static Future<List<Uint8List>> opusFlush(int id) async {
    final r = await _method.invokeMethod<List<Object?>>('opusFlush', {'id': id});
    return r?.cast<Uint8List>() ?? const [];
  }

  static Future<void> opusClose(int id) => _method.invokeMethod<void>('opusClose', {'id': id});

  /// Bật dịch vụ chạy nền (thông báo thường trực, giữ CPU và Wi-Fi).
  /// [wifiScan]: máy khách dùng Điểm phát di động – cho phép dò lại Wi-Fi cả khi tắt màn hình.
  static Future<bool> serviceStart(String text, {bool wifiScan = false, String? stopLabel}) async =>
      (await _method.invokeMethod<bool>('serviceStart', {'text': text, 'wifi_scan': wifiScan, 'stop': stopLabel})) ?? false;

  static Future<void> serviceStop() => _method.invokeMethod<void>('serviceStop');

  /// Kiểu chạy nền đang dùng: 'microphone' (đủ) | 'connected_device' (micro có thể bị tắt khi khóa màn hình)
  /// | 'plain' (Android cũ) | null (dịch vụ chưa / không chạy).
  static Future<String?> serviceMode() => _method.invokeMethod<String>('serviceMode');

  // ---- nhật ký gửi hỗ trợ
  /// Hãng, đời máy, bản Android, phiên bản app, RAM, tối ưu pin…
  static Future<Map<Object?, Object?>?> deviceInfo() => _method.invokeMethod<Map<Object?, Object?>>('deviceInfo');

  /// [lines] dòng logcat cuối của chính app (lần chạy này).
  static Future<String?> ownLogcat([int lines = 2000]) => _method.invokeMethod<String>('ownLogcat', lines);

  /// Thư mục tạm để chia sẻ file (cache/share).
  static Future<String?> shareDir() => _method.invokeMethod<String>('shareDir');

  /// Gộp các file thành một .zip để gửi; trả về đường dẫn, null nếu không được.
  static Future<String?> zipFiles(List<String> paths, String name) =>
      _method.invokeMethod<String>('zipFiles', {'paths': paths, 'name': name});

  /// Mở bảng "Chia sẻ" của Android cho file (Zalo, Gmail, KakaoTalk, Quick Share…).
  static Future<bool> shareFile(String path, String title) async =>
      (await _method.invokeMethod<bool>('shareFile', {'path': path, 'title': title})) ?? false;

  /// Chép file vào Tải về/KoVi Talk (Android 10+). Trả về chỗ đã lưu, null nếu không được.
  static Future<String?> saveToDownloads(String path) => _method.invokeMethod<String>('saveToDownloads', {'path': path});

  /// Các lần app bị tắt bất thường chưa báo cho người dùng (null = không có).
  static Future<String?> abnormalExit() => _method.invokeMethod<String>('abnormalExit');
  static Future<void> ackAbnormalExit() => _method.invokeMethod<void>('ackAbnormalExit');

  /// Pin / nhiệt độ: {level, charging, temp_c, thermal, volt_mv, current, screen_on}.
  static Future<Map<Object?, Object?>?> deviceHealth() => _method.invokeMethod<Map<Object?, Object?>>('deviceHealth');

  /// App đã được bỏ khỏi "tối ưu pin" chưa (Samsung hay cho app chạy nền lâu "ngủ" → phiên dịch bị tắt).
  /// Wi-Fi + màn hình lúc này: {sta_enabled, rssi, freq, link_mbps, screen_on, doze} (ghi nhật ký khi mất kết nối).
  static Future<Map<Object?, Object?>?> wifiInfo() => _method.invokeMethod<Map<Object?, Object?>>('wifiInfo');

  static Future<bool> batteryExempt() async => (await _method.invokeMethod<bool>('batteryExempt')) ?? true;

  /// Mở hộp thoại xin bỏ tối ưu pin cho app.
  static Future<void> requestBatteryExempt() => _method.invokeMethod<void>('requestBatteryExempt');

  /// Báo Android: mạng đang dùng có vẻ không vào được internet → Android kiểm tra lại ngay, hỏng thì chuyển sang 4G.
  /// Trả về false nếu không có mạng nào để báo.
  static Future<bool> reportBadNetwork() async => (await _method.invokeMethod<bool>('reportBadNetwork')) ?? false;

  /// Báo lỗi cho người đang đeo tai nghe: rung máy và (nếu [tone]) phát hai tiếng bíp vào tai nghe – cùng đường
  /// với giọng đọc bản dịch. Đang có cuộc gọi điện thoại thì phần Android tự bỏ tiếng bíp, chỉ rung.
  /// Trả về chuỗi mô tả đã làm gì (để ghi nhật ký).
  static Future<String?> alertError({bool tone = true}) => _method.invokeMethod<String>('alertError', {'tone': tone});

  /// Theo dõi internet của máy (sự kiện {type: internet} trên [wifiEvents]).
  static Future<void> internetWatch() => _method.invokeMethod<void>('internetWatch');

  /// Mở trình chọn file của Android. Trả về {name, bytes} hoặc null nếu bỏ chọn.
  static Future<Map<Object?, Object?>?> pickFile() => _method.invokeMethod<Map<Object?, Object?>>('pickFile');

  /// Thư mục riêng của app (lưu file từ khóa).
  static Future<String> appDir() async => (await _method.invokeMethod<String>('appDir')) ?? '';
  static Stream<Map<Object?, Object?>>? _ttsEventStream;

  /// Sự kiện đọc: {id, state: start|done|error}
  static Stream<Map<Object?, Object?>> get ttsEvents =>
      _ttsEventStream ??= _ttsEvents
          .receiveBroadcastStream()
          .where((e) => e is Map)
          .map((e) => (e as Map).cast<Object?, Object?>());

  /// Chọn ngôn ngữ đọc ('vi' hoặc 'ko'). Trả về 'ok' | 'missing_data' | 'not_supported' | 'no_engine'.
  static Future<String> ttsPrepare(String lang) async =>
      (await _method.invokeMethod<String>('ttsPrepare', lang)) ?? 'no_engine';

  /// Xếp câu vào hàng đọc (đọc lần lượt, ra tai nghe đang dùng).
  static Future<void> ttsSpeak(String text, String id, double rate, {bool allowSpeaker = false}) =>
      _method.invokeMethod<void>('ttsSpeak', {'text': text, 'id': id, 'rate': rate, 'allowSpeaker': allowSpeaker});

  static Future<void> ttsStop() => _method.invokeMethod<void>('ttsStop');

  /// Giọng đọc đã cài cho ngôn ngữ: [{name, network, quality, selected}]
  static Future<List<Map<Object?, Object?>>> ttsVoices(String lang) async {
    final list = await _method.invokeMethod<List<Object?>>('ttsVoices', lang) ?? const [];
    return [for (final v in list) if (v is Map) v.cast<Object?, Object?>()];
  }

  static Future<bool> ttsSetVoice(String name) async =>
      (await _method.invokeMethod<bool>('ttsSetVoice', name)) ?? false;

  static Future<void> ttsPreview(String text, double rate) =>
      _method.invokeMethod<void>('ttsPreview', {'text': text, 'rate': rate});

  /// Tự chọn thiết bị âm thanh (null = tự động ưu tiên tai nghe Bluetooth).
  static Future<AudioRoute> audioSelect(int? id) async =>
      AudioRoute.fromMap(await _method.invokeMethod<Map<Object?, Object?>>('audioSelect', id));

  static Future<AudioRoute> audioReselect() async =>
      AudioRoute.fromMap(await _method.invokeMethod<Map<Object?, Object?>>('audioReselect'));

  static Stream<Uint8List>? _micStream;
  static Stream<Map<Object?, Object?>>? _wifiEventStream;

  /// Gói thu âm 100 ms: PCM 16-bit, 16 kHz, mono (3.200 byte).
  static Stream<Uint8List> get micFrames =>
      _micStream ??= _mic.receiveBroadcastStream().where((e) => e is Uint8List).cast<Uint8List>();

  /// Sự kiện Wi-Fi: {type: hotspot, state: stopped|failed, message}
  /// hoặc {type: wifi, state: available|lost|unavailable|wifi_off, gateway, message}.
  static Stream<Map<Object?, Object?>> get wifiEvents =>
      _wifiEventStream ??= _wifiEvents
          .receiveBroadcastStream()
          .where((e) => e is Map)
          .map((e) => (e as Map).cast<Object?, Object?>());

  static Future<bool> requestPermissions() async {
    try {
      return (await _method.invokeMethod<bool>('requestPermissions')) ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Chỉ xin quyền micro (chế độ một máy).
  static Future<bool> requestMicPermission() async {
    try {
      return (await _method.invokeMethod<bool>('requestMicPermission')) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> keepScreenOn(bool on) => _method.invokeMethod<void>('keepScreenOn', on);

  /// source: 'communication' (lọc ồn + khử vọng) hoặc 'recognition' (âm thanh gốc, thường nhận dạng tốt hơn)
  /// [speaker]: luôn dùng loa ngoài và micro điện thoại, kể cả khi đang nối tai nghe (chế độ một máy).
  static Future<AudioRoute> audioStart([String source = 'communication', bool speaker = false]) async =>
      AudioRoute.fromMap(await _method
          .invokeMethod<Map<Object?, Object?>>('audioStart', {'source': source, 'speaker': speaker}));

  static Future<void> audioStop() => _method.invokeMethod<void>('audioStop');

  static Future<void> audioPlay(Uint8List pcm) => _method.invokeMethod<void>('audioPlay', pcm);

  static Future<AudioRoute> audioRoute() async =>
      AudioRoute.fromMap(await _method.invokeMethod<Map<Object?, Object?>>('audioRoute'));

  /// Thư mục lưu biên bản hội thoại (Android/data/com.kovi.kovi_talk/files/logs).
  static Future<String?> logDir() => _method.invokeMethod<String>('logDir');

  static Future<int> sdkInt() async => (await _method.invokeMethod<int>('sdkInt')) ?? 0;

  /// Bật điểm phát Wi-Fi nội bộ. Trả về {ssid, passphrase, security, ip}.
  /// Ném PlatformException (message là lời giải thích tiếng Việt) nếu không bật được.
  static Future<Map<Object?, Object?>> hotspotStart() async =>
      (await _method.invokeMethod<Map<Object?, Object?>>('hotspotStart')) ?? const {};

  static Future<void> hotspotStop() => _method.invokeMethod<void>('hotspotStop');

  /// Xin vào Wi-Fi của máy chủ (Android hiện hộp thoại xác nhận). Kết quả báo qua [wifiEvents].
  static Future<void> wifiJoin(String ssid, String? passphrase, String security) =>
      _method.invokeMethod<void>('wifiJoin', {'ssid': ssid, 'passphrase': passphrase, 'security': security});

  static Future<void> wifiLeave() => _method.invokeMethod<void>('wifiLeave');

  /// Máy đang nối một Wi-Fi khác có internet (có thể bị Samsung kéo về mạng đó).
  static Future<bool> otherWifiWithInternet() async {
    final m = await _method.invokeMethod<Map<Object?, Object?>>('wifiCheck');
    return m?['other_wifi_with_internet'] == true;
  }

  static Future<void> openWifiSettings() => _quiet(_method.invokeMethod<void>('openWifiSettings'));

  // ---------------- chế độ "Điểm phát di động"

  /// Máy chủ: IP trên Điểm phát di động đang bật (null = điểm phát đang tắt).
  static Future<String?> tetherIp() => _method.invokeMethod<String>('tetherIp');

  /// Máy chủ: mở trang cài đặt Điểm phát di động (app không tự bật được – Android không cho).
  static Future<void> openTetherSettings() => _quiet(_method.invokeMethod<void>('openTetherSettings'));

  /// Máy khách: theo dõi Wi-Fi máy đang nối (sự kiện {type: wifi, state: available|lost|wifi_off, gateway}
  /// trên [wifiEvents]). Dừng bằng [wifiLeave].
  /// [ssid]: tên điểm phát của máy chủ, để báo có thấy nó không khi máy khách rớt mạng (sự kiện 'wifi_scan').
  static Future<void> wifiWatch([String? ssid]) => _method.invokeMethod<void>('wifiWatch', ssid);

  /// Máy khách đang ở trong Wi-Fi nhưng không thấy máy chủ: nhờ Android tiếp tục dò điểm phát.
  static Future<void> wifiSearch(bool on) => _method.invokeMethod<void>('wifiSearch', on);

  /// Máy khách đang ở Wi-Fi khác / chưa có Wi-Fi: xin Android chuyển sang điểm phát của máy chủ (lần đầu Android hỏi).
  /// true = đã xin; kết quả tới qua sự kiện {type: host_join, state: joined | unavailable}.
  static Future<bool> wifiJoinHost(String ssid, String? passphrase, String security) async =>
      (await _method.invokeMethod<bool>(
          'wifiJoinHost', {'ssid': ssid, 'passphrase': passphrase, 'security': security})) ??
      false;

  /// Thôi chờ [wifiJoinHost] (đã nối được bằng cách khác).
  static Future<void> wifiCancelJoinHost() => _method.invokeMethod<void>('wifiCancelJoinHost');

  /// Máy khách: hộp thoại "Lưu mạng Wi-Fi này?" của Android 11+. Lưu xong Android tự nối lại mãi về sau.
  /// Trả về 'saved' | 'rejected' | 'unsupported' (Android 10) | 'no_screen'.
  static Future<String> wifiSave(String ssid, String? passphrase, String security) async =>
      (await _method.invokeMethod<String>(
          'wifiSave', {'ssid': ssid, 'passphrase': passphrase, 'security': security})) ??
      'unsupported';
}
