/// Cài đặt của app. API key lưu trong kho khóa mã hóa của Android (flutter_secure_storage),
/// các cài đặt khác lưu bằng shared_preferences.
library;

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

class AppSettings {
  String sonioxKey;
  String anthropicKey;
  String openaiKey;
  String geminiKey;

  /// 'soniox' (Soniox dịch thẳng từ giọng nói) | 'anthropic' | 'openai' | 'gemini'. Dự phòng: không có 'soniox'.
  String primaryProvider;
  String primaryModel;
  bool fallbackEnabled;
  String fallbackProvider;
  String fallbackModel;

  /// 'accurate' | 'balanced' | 'fast'
  String endpointPreset;

  /// 'haeyo' | 'hamnida' | 'banmal'
  String koreanRegister;

  /// Xưng hô khi dịch sang tiếng Việt: 'anh_em' | 'em_anh' | 'minh_ban' | 'to_cau' | 'tao_may' | 'auto'
  String vietnameseAddress;

  /// Gửi kèm vài câu vừa nói để model hiểu đang nói về ai, cái gì.
  bool useContext;

  /// Tên người, nơi hay nhắc tới, ví dụ "Tuấn (뚜언), Minji (민지)": gửi cho cả nhận dạng lẫn model dịch.
  String knownNames;

  /// Model suy nghĩ trước khi dịch: 'off' (nhanh nhất) | 'low' | 'default' (theo mặc định của model).
  String thinkingMode;
  int firstTokenTimeoutS;

  /// Tốc độ đọc bản dịch (1.0 = bình thường)
  double ttsRate;

  /// Giữ màn hình sáng trong lúc dịch (tắt đi thì app vẫn chạy khi khóa màn hình)
  bool keepScreenOn;

  /// Đọc bản dịch ra loa điện thoại khi không có tai nghe (mặc định tắt: tránh đọc to giữa đường)
  bool speakWithoutHeadset;

  /// Micro nào nghe thêm tiếng Anh (5.45, trước đó một công tắc chung cho cả hai). Không nghe thêm thì Soniox chỉ được
  /// gợi ý đúng một tiếng, và câu hoàn toàn bằng tiếng Anh ở micro đó bị bỏ. Mặc định: máy chủ Việt + Anh, máy khách chỉ
  /// Hàn. Nhật ký thật 25–26/12: máy chủ 246/1.548 câu tiếng Anh, máy khách 21/1.017.
  bool recognizeEnglish;
  bool guestEnglish;

  bool englishFor(String speaker) => speaker == 'guest' ? guestEnglish : recognizeEnglish;

  /// Cách nối hai máy: 'tether' = Điểm phát di động của máy chủ (khuyên dùng: tên cố định, máy khách tự nối lại,
  /// không bị Samsung kéo khỏi mạng) | 'local' = điểm phát riêng của app (cách cũ, không cần nhập gì).
  String linkMode;

  /// Tên / mật khẩu / bảo mật của Điểm phát di động – nhập GIỐNG HỆT trong Cài đặt → Điểm phát di động
  /// (app không đọc được, Android không cho).
  String tetherSsid;
  String tetherPassword;

  /// 'wpa2' (WPA2 hoặc WPA2/WPA3) | 'wpa3' (chỉ WPA3) | 'open'
  String tetherSecurity;

  /// Không ai nói chừng này phút → tự nghỉ nhận dạng (đóng Soniox, micro vẫn nghe), có tiếng nói là chạy lại.
  /// 0 = không tự nghỉ.
  int autoSleepMin;

  /// Luôn nén âm thanh gửi đi bằng Opus 64 kbps (5.40): cả lên Soniox lẫn máy khách → máy chủ. false = gửi âm thanh gốc,
  /// chỉ nén khi mạng yếu. Chọn trên máy chủ, máy khách làm theo.
  bool compressAudio;

  /// Một máy: 'auto' (tự nghe cả hai người) | 'button' (bấm nút để nói) – lựa chọn lần trước.
  String soloMode;

  /// Một máy: đọc bản dịch ra loa (false = chỉ hiện chữ).
  bool soloSpeak;

  AppSettings({
    this.sonioxKey = '',
    this.anthropicKey = '',
    this.openaiKey = '',
    this.geminiKey = '',
    this.primaryProvider = 'anthropic',
    this.primaryModel = 'claude-haiku-5-5',
    this.fallbackEnabled = true,
    this.fallbackProvider = 'openai',
    this.fallbackModel = '',
    this.endpointPreset = 'balanced',
    this.koreanRegister = 'haeyo',
    this.vietnameseAddress = 'anh_em',
    this.useContext = true,
    this.knownNames = '',
    this.thinkingMode = 'off',
    this.firstTokenTimeoutS = 4,
    this.ttsRate = 1.1,
    this.keepScreenOn = true,
    this.speakWithoutHeadset = false,
    this.recognizeEnglish = true,
    this.guestEnglish = false,
    this.linkMode = 'tether',
    this.tetherSsid = '',
    this.tetherPassword = '',
    this.tetherSecurity = 'wpa2',
    this.autoSleepMin = 5,
    this.compressAudio = true,
    this.soloMode = 'auto',
    this.soloSpeak = true,
  });

  bool get tetherMode => linkMode == 'tether';

  /// Chế độ Điểm phát di động mà chưa nhập tên mạng → chưa nối được.
  String? get missingLinkSetup {
    if (!tetherMode) return null;
    if (tetherSsid.trim().isEmpty) return 'Chưa nhập tên Điểm phát di động (Cài đặt → Kết nối hai máy).';
    if (tetherSecurity != 'open' && tetherPassword.length < 8) {
      return 'Mật khẩu Điểm phát di động phải từ 8 ký tự (Cài đặt → Kết nối hai máy).';
    }
    return null;
  }

  String keyFor(String provider) => switch (provider) {
        'soniox' => sonioxKey,
        'openai' => openaiKey,
        'gemini' => geminiKey,
        _ => anthropicKey,
      };

  /// Soniox dịch thẳng từ giọng nói (không qua model chữ).
  bool get sonioxTranslates => primaryProvider == 'soniox';

  /// Tên model chính trong nhật ký / màn hình.
  String get primaryLabel => sonioxTranslates ? 'Soniox (dịch thẳng)' : primaryModel;

  /// Lý do chưa dịch được (null nếu đã đủ cài đặt).
  String? get missingSetup {
    if (sonioxKey.trim().isEmpty) return 'Chưa nhập API key Soniox (nhận dạng giọng nói).';
    if (sonioxTranslates) return null;
    if (keyFor(primaryProvider).trim().isEmpty) {
      return 'Chưa nhập API key ${providerLabel(primaryProvider)} cho model dịch chính.';
    }
    if (primaryModel.trim().isEmpty) return 'Chưa chọn model dịch chính.';
    return null;
  }

  /// Tên hãng trong thông báo (không phụ thuộc lib/translation để giữ file này độc lập).
  static String providerLabel(String provider) => switch (provider) {
        'soniox' => 'Soniox',
        'openai' => 'OpenAI',
        'gemini' => 'Google (Gemini)',
        _ => 'Anthropic',
      };

  /// Model dự phòng chỉ dùng khi đã bật, đã chọn model và có key.
  bool get fallbackUsable =>
      fallbackEnabled &&
      fallbackProvider != 'soniox' &&
      fallbackModel.trim().isNotEmpty &&
      keyFor(fallbackProvider).trim().isNotEmpty;

  static const FlutterSecureStorage _secure = FlutterSecureStorage();

  static Future<AppSettings> load() async {
    final p = await SharedPreferences.getInstance();
    final s = AppSettings(
      primaryProvider: p.getString('primaryProvider') ?? 'anthropic',
      primaryModel: p.getString('primaryModel') ?? 'claude-haiku-5-5',
      fallbackEnabled: p.getBool('fallbackEnabled') ?? true,
      fallbackProvider: p.getString('fallbackProvider') ?? 'openai',
      fallbackModel: p.getString('fallbackModel') ?? '',
      endpointPreset: p.getString('endpointPreset') ?? 'balanced',
      koreanRegister: p.getString('koreanRegister') ?? 'haeyo',
      vietnameseAddress: p.getString('vietnameseAddress') ?? 'anh_em',
      useContext: p.getBool('useContext') ?? true,
      knownNames: p.getString('knownNames') ?? '',
      thinkingMode: p.getString('thinkingMode') ?? 'off',
      firstTokenTimeoutS: p.getInt('firstTokenTimeoutS') ?? 4,
      ttsRate: p.getDouble('ttsRate') ?? 1.1,
      keepScreenOn: p.getBool('keepScreenOn') ?? true,
      speakWithoutHeadset: p.getBool('speakWithoutHeadset') ?? false,
      recognizeEnglish: p.getBool('recognizeEnglish') ?? true,
      guestEnglish: p.getBool('guestEnglish') ?? false,
      linkMode: p.getString('linkMode') ?? 'tether',
      tetherSsid: p.getString('tetherSsid') ?? '',
      tetherSecurity: p.getString('tetherSecurity') ?? 'wpa2',
      autoSleepMin: p.getInt('autoSleepMin') ?? 5,
      compressAudio: p.getBool('compressAudio') ?? true,
      soloMode: p.getString('soloMode') ?? 'auto',
      soloSpeak: p.getBool('soloSpeak') ?? true,
    );
    try {
      s.sonioxKey = await _secure.read(key: 'sonioxKey') ?? '';
      s.anthropicKey = await _secure.read(key: 'anthropicKey') ?? '';
      s.openaiKey = await _secure.read(key: 'openaiKey') ?? '';
      s.geminiKey = await _secure.read(key: 'geminiKey') ?? '';
      s.tetherPassword = await _secure.read(key: 'tetherPassword') ?? '';
    } catch (_) {
      // Kho khóa hỏng (hiếm gặp, ví dụ sau khi khôi phục máy): coi như chưa có key
    }
    return s;
  }

  /// Nhớ lựa chọn của chế độ một máy (lưu ngay khi chọn, không qua màn hình Cài đặt).
  Future<void> saveSolo() async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString('soloMode', soloMode);
      await p.setBool('soloSpeak', soloSpeak);
    } catch (_) {}
  }

  Future<void> save() async {
    final p = await SharedPreferences.getInstance();
    await p.setString('primaryProvider', primaryProvider);
    await p.setString('primaryModel', primaryModel.trim());
    await p.setBool('fallbackEnabled', fallbackEnabled);
    await p.setString('fallbackProvider', fallbackProvider);
    await p.setString('fallbackModel', fallbackModel.trim());
    await p.setString('endpointPreset', endpointPreset);
    await p.setString('koreanRegister', koreanRegister);
    await p.setString('vietnameseAddress', vietnameseAddress);
    await p.setBool('useContext', useContext);
    await p.setString('knownNames', knownNames.trim());
    await p.setString('thinkingMode', thinkingMode);
    await p.setInt('firstTokenTimeoutS', firstTokenTimeoutS);
    await p.setDouble('ttsRate', ttsRate);
    await p.setBool('keepScreenOn', keepScreenOn);
    await p.setBool('speakWithoutHeadset', speakWithoutHeadset);
    await p.setBool('recognizeEnglish', recognizeEnglish);
    await p.setBool('guestEnglish', guestEnglish);
    await p.setString('linkMode', linkMode);
    await p.setString('tetherSsid', tetherSsid.trim());
    await p.setString('tetherSecurity', tetherSecurity);
    await p.setInt('autoSleepMin', autoSleepMin);
    await p.setBool('compressAudio', compressAudio);
    await _secure.write(key: 'tetherPassword', value: tetherPassword);
    await _secure.write(key: 'sonioxKey', value: sonioxKey.trim());
    await _secure.write(key: 'anthropicKey', value: anthropicKey.trim());
    await _secure.write(key: 'openaiKey', value: openaiKey.trim());
    await _secure.write(key: 'geminiKey', value: geminiKey.trim());
  }
}
