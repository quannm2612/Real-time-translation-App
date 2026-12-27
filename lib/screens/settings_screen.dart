import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:translator_core/translator_core.dart';

import '../l10n/l10n.dart';
import '../link/host_pairing.dart';
import '../native/native_bridge.dart';
import '../settings/app_settings.dart';
import '../translation/conversation_prompt.dart';
import '../translation/model_translators.dart';
import '../translation/number_words.dart';
import '../translation/translation_request.dart';
import '../translation/translation_router.dart';
import '../ui/kovi_theme.dart';
import '../ui/widgets.dart';

/// Cài đặt máy chủ: API key, model dịch chính / dự phòng, tốc độ chốt câu, văn phong tiếng Hàn.
enum SettingsSection { link, keys }

class SettingsScreen extends StatefulWidget {
  final AppSettings settings;

  /// Mở thẳng tới mục này.
  final SettingsSection? section;

  const SettingsScreen({super.key, required this.settings, this.section});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  AppSettings get s => widget.settings;

  late final TextEditingController _soniox = TextEditingController(text: s.sonioxKey);
  late final TextEditingController _anthropic = TextEditingController(text: s.anthropicKey);
  late final TextEditingController _openai = TextEditingController(text: s.openaiKey);
  late final TextEditingController _gemini = TextEditingController(text: s.geminiKey);
  late final TextEditingController _primaryModel = TextEditingController(text: s.primaryModel);
  late final TextEditingController _fallbackModel = TextEditingController(text: s.fallbackModel);
  late final TextEditingController _tetherSsid = TextEditingController(text: s.tetherSsid);
  late final TextEditingController _tetherPassword = TextEditingController(text: s.tetherPassword);
  late final TextEditingController _knownNames = TextEditingController(text: s.knownNames);
  bool _showTetherPassword = false;

  /// Có thay đổi chưa lưu
  bool _dirty = false;

  final Map<String, List<ModelInfo>> _models = {};
  final Map<String, String> _modelErrors = {};
  bool _testing = false;
  final List<String> _testResults = [];

  // ---------------- file từ khóa
  String? _glossaryPath;
  int _glossaryCount = 0;
  List<String> _glossaryWarnings = [];

  @override
  void initState() {
    super.initState();
    _loadGlossaryInfo();
    if (widget.section != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final target = _sectionKeys[widget.section]!.currentContext;
        if (target != null) Scrollable.ensureVisible(target);
      });
    }
  }

  final Map<SettingsSection, GlobalKey> _sectionKeys = {for (final s in SettingsSection.values) s: GlobalKey()};

  Future<void> _loadGlossaryInfo() async {
    try {
      final dir = await NativeBridge.appDir();
      final path = '$dir${Platform.pathSeparator}glossary.csv';
      var count = 0;
      var warnings = <String>[];
      if (File(path).existsSync()) {
        final (g, w) = loadGlossary(path);
        count = g.length;
        warnings = w;
      }
      if (mounted) {
        setState(() {
          _glossaryPath = path;
          _glossaryCount = count;
          _glossaryWarnings = warnings;
        });
      }
    } catch (_) {}
  }

  Future<void> _pickGlossary() async {
    final path = _glossaryPath;
    if (path == null) return;
    try {
      final picked = await NativeBridge.pickFile();
      if (picked == null || !mounted) return;
      final bytes = picked['bytes'];
      if (bytes is! Uint8List) return;
      final (g, warnings) = parseGlossaryBytes(bytes);
      if (g.length == 0) {
        setState(() => _glossaryWarnings = ['Không đọc được từ khóa nào từ file này.', ...warnings]);
        return;
      }
      await File(path).writeAsBytes(bytes, flush: true);
      if (!mounted) return;
      setState(() {
        _glossaryCount = g.length;
        _glossaryWarnings = warnings;
      });
    } catch (e) {
      if (mounted) setState(() => _glossaryWarnings = ['${tr('Lỗi', '오류')}: $e']);
    }
  }

  Future<void> _clearGlossary() async {
    final path = _glossaryPath;
    if (path == null) return;
    try {
      final f = File(path);
      if (f.existsSync()) await f.delete();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _glossaryCount = 0;
      _glossaryWarnings = [];
    });
  }

  static Map<String, String> get _providers => {
        'soniox': tr('Soniox – dịch thẳng từ giọng nói', 'Soniox – 음성에서 바로 번역'),
        'anthropic': 'Claude (Anthropic)',
        'openai': 'ChatGPT (OpenAI)',
        'gemini': 'Gemini (Google)',
      };
  static Map<String, String> get _presets => {
    'fast': tr('Nhanh', '빠름', stack: true),
    'balanced': tr('Cân bằng', '균형', stack: true),
    'accurate': tr('Chính xác', '정확', stack: true),
  };
  static Map<String, String> get _presetHints => {
    'fast': tr('Chốt câu sớm – dịch nhanh nhất nhưng có thể cắt ngang câu.', '문장을 빨리 끊어요. 가장 빠르지만 문장이 중간에 잘릴 수 있어요.'),
    'balanced': tr('Khuyên dùng – cân bằng giữa tốc độ và trọn câu.', '추천 – 속도와 문장 완성도의 균형.'),
    'accurate': tr('Chờ người nói ngừng lâu hơn – câu trọn vẹn, dịch chậm hơn.', '말이 끝나기를 더 기다려요. 문장은 온전하지만 번역이 늦어요.'),
  };
  static Map<String, String> get _registers => {
    'haeyo': tr('Lịch sự thông thường (해요체)', '일반 존댓말 (해요체)'),
    'hamnida': tr('Trang trọng (합니다체)', '격식체 (합니다체)'),
    'banmal': tr('Thân mật (반말)', '반말'),
  };
  static Map<String, String> get _thinkingModes => {
    'off': tr('Tắt – dịch nhanh nhất', '끄기 – 가장 빨라요'),
    'low': tr('Ít', '조금'),
    'default': tr('Theo mặc định của model', '모델 기본값'),
  };

  @override
  void dispose() {
    for (final c in [_soniox, _anthropic, _openai, _gemini, _primaryModel, _fallbackModel, _tetherSsid, _tetherPassword, _knownNames]) {
      c.dispose();
    }
    super.dispose();
  }

  void _collect() {
    s
      ..sonioxKey = _soniox.text.trim()
      ..anthropicKey = _anthropic.text.trim()
      ..openaiKey = _openai.text.trim()
      ..geminiKey = _gemini.text.trim()
      ..primaryModel = _primaryModel.text.trim()
      ..fallbackModel = _fallbackModel.text.trim()
      ..tetherSsid = _tetherSsid.text.trim()
      ..tetherPassword = _tetherPassword.text
      ..knownNames = _knownNames.text.trim();
  }

  static Map<String, String> get _securities => {
    'wpa2': tr('WPA2 hoặc WPA2/WPA3 (thường gặp)', 'WPA2 또는 WPA2/WPA3 (일반적)'),
    'wpa3': tr('Chỉ WPA3', 'WPA3만'),
    'open': tr('Không mật khẩu (không nên)', '비밀번호 없음 (권장하지 않음)'),
  };

  Future<void> _save() async {
    _collect();
    try {
      await s.save();
    } catch (e) {
      // Kho khóa mã hóa của Android lỗi (hiếm): báo rõ thay vì im lặng như đã lưu
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Không lưu được cài đặt: $e', '설정을 저장하지 못했어요: $e'))));
      }
      return;
    }
    if (!mounted) return;
    setState(() => _dirty = false);
    // Mở từ màn hình chuẩn bị: dấu ✓ ở đó đã cho thấy là đã lưu, còn thông báo này sẽ che mất nút chính
    if (widget.section == null) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Đã lưu cài đặt', '설정을 저장했어요'))));
    Navigator.of(context).pop();
  }

  Future<void> _loadModels(String provider) async {
    _collect();
    final key = s.keyFor(provider);
    if (key.isEmpty) {
      setState(() => _modelErrors[provider] = tr('Nhập API key trước', 'API 키를 먼저 입력하세요'));
      return;
    }
    setState(() => _modelErrors.remove(provider));
    final t = createTranslator(provider, key, 'x');
    try {
      final list = await t.listModels();
      if (mounted) setState(() => _models[provider] = list);
    } catch (e) {
      if (mounted) setState(() => _modelErrors[provider] = '$e');
    } finally {
      t.close();
    }
  }

  Future<void> _quickTest() async {
    _collect();
    setState(() {
      _testing = true;
      _testResults.clear();
    });
    // Câu cuối chỉ dịch đúng khi hiểu câu trước (quán hôm qua, không phải "chỗ đó")
    const samples = [
      ('깨워줄게.', 'ko', 'vi', <ContextLine>[]),
      ('입장료는 1인당 3만 5천 원이래.', 'ko', 'vi', <ContextLine>[]),
      (
        '거기 말고 다른 데 가자.',
        'ko',
        'vi',
        [
          ContextLine(sameSpeaker: false, text: 'Tối nay đi ăn thịt nướng không?'),
          ContextLine(sameSpeaker: true, text: '어제 갔던 식당?'),
          ContextLine(sameSpeaker: false, text: 'Ừ.'),
        ]
      ),
      ('Em chờ anh một chút nhé, anh sắp tới rồi.', 'vi', 'ko', <ContextLine>[]),
    ];
    // Model chính là Claude / Gemini: thử cả hai mức suy nghĩ để so tốc độ và chất lượng
    final claude = switch (s.primaryProvider) {
      'anthropic' => claudeThinkingParams(s.primaryModel, 'off').isNotEmpty,
      'gemini' => geminiThinkingLadder(s.primaryModel, 'off').first != null,
      _ => false,
    };
    final soniox = s.sonioxTranslates;
    if (soniox) {
      _testResults.add(tr(
          'Soniox dịch thẳng từ giọng nói nên không thử bằng chữ được – hãy bắt đầu phiên và nói thử. '
              '${s.fallbackUsable ? 'Dưới đây là model dự phòng (dịch bù khi Soniox bỏ sót câu).' : 'Nên bật model dự phòng để dịch bù những câu Soniox bỏ sót.'}',
          'Soniox는 음성에서 바로 번역하므로 글자로는 테스트할 수 없어요. 세션을 시작해 말해 보세요. '
              '${s.fallbackUsable ? '아래는 예비 모델이에요 (Soniox가 놓친 문장 번역).' : 'Soniox가 놓친 문장을 번역하도록 예비 모델을 켜 두세요.'}'));
    }
    final targets = <(String, String, String)>[
      if (!soniox) (s.primaryProvider, s.primaryModel, s.thinkingMode),
      if (claude && !soniox) (s.primaryProvider, s.primaryModel, s.thinkingMode == 'default' ? 'off' : 'default'),
      if (s.fallbackUsable) (s.fallbackProvider, s.fallbackModel, s.thinkingMode),
    ];
    // Rời màn hình Cài đặt giữa chừng thì dừng, không gọi API cho các câu còn lại (DE_XUAT_SUA_LOI_V523 mục 3)
    for (final (provider, model, thinking) in targets) {
      if (!mounted) break;
      final translator = createTranslator(provider, s.keyFor(provider), model, thinkingMode: thinking);
      final name = provider == s.primaryProvider && claude && !soniox
          ? tr('${translator.displayName} (suy nghĩ: ${_thinkingModes[thinking] ?? thinking})', '${translator.displayName} (생각: ${_thinkingModes[thinking] ?? thinking})')
          : translator.displayName;
      final router = TranslationRouter(primary: translator, firstTokenTimeout: const Duration(seconds: 10));
      try {
        for (final (text, src, tgt, lines) in samples) {
          if (!mounted) break;
          final context = s.useContext ? lines : const <ContextLine>[];
          final msg = buildTranslationMessage(text, src, tgt,
              koreanRegister: s.koreanRegister,
              address: s.vietnameseAddress,
              speakerIsHost: src == 'vi',
              context: context,
              knownNames: s.knownNames);
          try {
            final r = await router.translate(msg,
                validate: (t) => suspiciousTranslation(text, t, tgt, withContext: context.isNotEmpty));
            final check = checkNumbersSpoken(text, src, r.text, tgt);
            _testResults.add('$name: ${tr('${r.firstTokenMs} ms chữ đầu, ${r.totalMs} ms xong', '첫 글자 ${r.firstTokenMs} ms, 완료 ${r.totalMs} ms')}'
                '${check.ok ? '' : ' ⚠ ${tr('số không khớp', '숫자 불일치')}'}\n  $text\n  → ${r.text}');
          } on TranslationError catch (e) {
            _testResults.add('$name: ${tr('LỖI', '오류')} – ${loc(e.message)}');
            if (e.fatal) break;
          }
          if (mounted) setState(() {});
        }
      } finally {
        router.close();
      }
    }
    if (mounted) setState(() => _testing = false);
  }

  // ------------------------------------------------------------------ giao diện

  /// Đánh dấu có thay đổi chưa lưu (để hỏi lại khi thoát).
  void _touch() {
    if (!_dirty) setState(() => _dirty = true);
  }

  void _set(VoidCallback f) => setState(() {
        f();
        _dirty = true;
      });

  /// Thoát khi còn thay đổi chưa lưu → hỏi Lưu / Bỏ / Ở lại (bản cũ bấm Back là mất hết, không báo).
  Future<void> _confirmLeave() async {
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Lưu thay đổi?', '변경 사항을 저장할까요?')),
        content: Text(tr('Bạn đã sửa cài đặt nhưng chưa lưu.', '설정을 바꿨지만 저장하지 않았어요.')),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop('discard'), child: Text(tr('Bỏ thay đổi', '변경 취소'))),
          TextButton(onPressed: () => Navigator.of(ctx).pop('stay'), child: Text(tr('Ở lại', '계속 편집'))),
          FilledButton(onPressed: () => Navigator.of(ctx).pop('save'), child: Text(tr('Lưu', '저장'))),
        ],
      ),
    );
    if (!mounted) return;
    if (choice == 'save') {
      await _save();
    } else if (choice == 'discard') {
      setState(() => _dirty = false);
      Navigator.of(context).pop();
    }
  }

  Widget _group(List<Widget> children) => Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Gap.lg, Gap.md, Gap.lg, Gap.lg),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
        ),
      );

  Widget _label(String text) => Padding(
        padding: const EdgeInsets.only(top: Gap.md, bottom: Gap.sm),
        child: Text(text, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
      );

  Widget _help(String text) => Padding(
        padding: const EdgeInsets.only(top: Gap.xs),
        child: Text(text,
            style: TextStyle(fontSize: 13, height: 1.4, color: Theme.of(context).colorScheme.onSurfaceVariant)),
      );

  Widget _linkSection() => _group([
        RadioListTile<String>(
          contentPadding: EdgeInsets.zero,
          value: 'tether',
          groupValue: s.linkMode,
          onChanged: (v) => _set(() => s.linkMode = v ?? 'tether'),
          title: Text(tr('Điểm phát di động của máy này (khuyên dùng)', '이 휴대폰의 모바일 핫스팟 (추천)')),
          subtitle: Text(tr('Tên mạng cố định: máy khách tự nối lại khi mất sóng, không phải quét lại mã, '
              'không bị Samsung kéo sang mạng khác. Máy khách dùng chung internet của máy này.', '네트워크 이름이 고정돼요. 신호가 끊겨도 게스트가 자동으로 다시 연결되고 다시 스캔할 필요가 없어요. 게스트는 이 휴대폰의 인터넷을 함께 써요.')),
        ),
        RadioListTile<String>(
          contentPadding: EdgeInsets.zero,
          value: 'local',
          groupValue: s.linkMode,
          onChanged: (v) => _set(() => s.linkMode = v ?? 'local'),
          title: Text(tr('Điểm phát riêng của app (cách cũ)', '앱 자체 핫스팟 (이전 방식)')),
          subtitle: Text(tr('Không cần nhập gì, nhưng tên mạng đổi mỗi lần và dễ rớt hơn.', '입력할 것은 없지만 이름이 매번 바뀌고 더 잘 끊겨요.')),
        ),
        if (s.linkMode == 'tether') ...[
          const Divider(height: Gap.xl),
          Notice(
            level: NoticeLevel.info,
            dense: true,
            title: tr('Nhập GIỐNG HỆT trong Cài đặt của điện thoại', '휴대폰 설정과 똑같이 입력하세요'),
            body: tr('Cài đặt → Kết nối → Điểm truy cập di động (app không tự đọc được). '
                'Trong đó nên chỉnh "Tự tắt khi không dùng" = Không bao giờ.', '설정 → 연결 → 모바일 핫스팟 (앱이 직접 읽을 수 없어요). "사용하지 않을 때 자동으로 끄기"는 "안 함"으로 두는 게 좋아요.'),
          ),
          const SizedBox(height: Gap.lg),
          TextField(
            controller: _tetherSsid,
            autocorrect: false,
            onChanged: (_) => _touch(),
            decoration: InputDecoration(labelText: tr('Tên mạng', '네트워크 이름'), prefixIcon: Icon(Icons.wifi_tethering)),
          ),
          const SizedBox(height: Gap.md),
          TextField(
            controller: _tetherPassword,
            obscureText: !_showTetherPassword,
            autocorrect: false,
            enableSuggestions: false,
            onChanged: (_) => _touch(),
            decoration: InputDecoration(
              labelText: tr('Mật khẩu', '비밀번호'),
              helperText: tr('Ít nhất 8 ký tự', '8자 이상'),
              prefixIcon: const Icon(Icons.lock_outline),
              suffixIcon: IconButton(
                tooltip: _showTetherPassword ? tr('Ẩn mật khẩu', '비밀번호 숨기기') : tr('Hiện mật khẩu', '비밀번호 보기'),
                icon: Icon(_showTetherPassword ? Icons.visibility_off : Icons.visibility),
                onPressed: () => setState(() => _showTetherPassword = !_showTetherPassword),
              ),
            ),
          ),
          const SizedBox(height: Gap.md),
          DropdownButtonFormField<String>(
            itemHeight: null,
            initialValue: s.tetherSecurity,
            isExpanded: true,
            decoration: InputDecoration(labelText: tr('Kiểu bảo mật', '보안 방식'), prefixIcon: Icon(Icons.shield_outlined)),
            items: [for (final e in _securities.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
            onChanged: (v) => _set(() => s.tetherSecurity = v ?? 'wpa2'),
          ),
          const SizedBox(height: Gap.sm),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => NativeBridge.openTetherSettings(),
              icon: const Icon(Icons.open_in_new),
              label: Text(tr('Mở cài đặt Điểm phát di động', '모바일 핫스팟 설정 열기')),
            ),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: _resetPairing,
              icon: const Icon(Icons.key_off_outlined),
              label: Text(tr('Đổi mã ghép đôi', '페어링 코드 바꾸기')),
            ),
          ),
        ],
      ]);

  /// Máy khách đã ghép đôi (nhớ mã của máy chủ) sẽ không nối được nữa, phải quét mã QR mới.
  Future<void> _resetPairing() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Đổi mã ghép đôi?', '페어링 코드를 바꿀까요?')),
        content: Text(tr(
            'Máy khách đã ghép đôi sẽ không tự nối được nữa và phải quét mã QR mới. Dùng khi đổi máy khách hoặc nghi '
                'có người lạ biết mã.',
            '이미 페어링된 게스트는 더 이상 자동으로 연결되지 않고 새 QR 코드를 스캔해야 해요. 게스트 기기를 바꾸거나 '
                '다른 사람이 코드를 알게 된 것 같을 때 사용하세요.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Thôi', '취소'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Đổi mã', '코드 바꾸기'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      final (code, _) = await HostPairing.reset();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(tr('Đã đổi mã ghép đôi ($code). Phiên sau máy khách quét mã QR mới.',
              '페어링 코드를 바꿨어요 ($code). 다음 통역에서 게스트가 새 QR 코드를 스캔해야 해요.'))));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tr('Không đổi được mã ghép đôi: $e', '페어링 코드를 바꾸지 못했어요: $e'))));
    }
  }

  Widget _keyField(String label, TextEditingController c, IconData icon) => Padding(
        padding: const EdgeInsets.only(top: Gap.md),
        child: TextField(
          controller: c,
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          onChanged: (_) => _touch(),
          decoration: InputDecoration(labelText: label, prefixIcon: Icon(icon)),
        ),
      );

  Widget _modelPicker({
    required String title,
    required String provider,
    required ValueChanged<String> onProvider,
    required TextEditingController model,
    bool allowSoniox = false,
  }) {
    final list = _models[provider];
    final cs = Theme.of(context).colorScheme;
    final providers = {
      for (final e in _providers.entries)
        if (allowSoniox || e.key != 'soniox') e.key: e.value,
    };
    if (!providers.containsKey(provider)) provider = providers.keys.last;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _label(title),
        DropdownButtonFormField<String>(
          key: ValueKey('$title-$provider'),
          itemHeight: null,
          initialValue: provider,
          isExpanded: true,
          decoration: InputDecoration(labelText: tr('Hãng', '회사')),
          items: [for (final e in providers.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
          onChanged: (v) {
            if (v == null) return;
            _set(() {
              onProvider(v);
              model.text = suggestedModels[v] ?? '';
            });
          },
        ),
        if (provider == 'soniox')
          _help(tr(
              'Soniox dịch ngay trong lúc nhận dạng giọng nói: không cần thêm API key, thường nhanh nhất. '
                  'Không dùng được ngữ cảnh, xưng hô, văn phong và bảng từ khóa khi dịch. Nên bật model dự phòng '
                  '(Claude / ChatGPT / Gemini) để dịch bù câu Soniox bỏ sót.',
              'Soniox는 음성 인식과 동시에 번역해요. 다른 API 키가 필요 없고 보통 가장 빨라요. '
                  '문맥, 호칭, 말투, 용어집은 번역에 쓰이지 않아요. Soniox가 놓친 문장을 위해 예비 모델 '
                  '(Claude / ChatGPT / Gemini)을 켜 두세요.')),
        if (provider != 'soniox') ...[
        const SizedBox(height: Gap.md),
        TextField(
          controller: model,
          onChanged: (_) => _touch(),
          decoration: InputDecoration(
            helperMaxLines: 3,
            labelText: tr('Tên model', '모델 이름'),
            helperText: tr('Chọn từ danh sách bên dưới hoặc gõ tay', '아래 목록에서 고르거나 직접 입력하세요'),
          ),
        ),
        const SizedBox(height: Gap.sm),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            onPressed: () => _loadModels(provider),
            icon: const Icon(Icons.download),
            label: Text(tr('Tải danh sách model', '모델 목록 불러오기')),
          ),
        ),
        if (_modelErrors[provider] != null)
          Padding(
            padding: const EdgeInsets.only(top: Gap.sm),
            child: Text(loc(_modelErrors[provider]!), style: TextStyle(color: cs.error)),
          ),
        if (list != null) ...[
          const SizedBox(height: Gap.sm),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              for (final m in list.take(40))
                ChoiceChip(
                  avatar: m.recommended ? const Icon(Icons.bolt, size: 18) : null,
                  label: Text(m.id),
                  selected: model.text == m.id,
                  onSelected: (_) => _set(() => model.text = m.id),
                ),
            ],
          ),
          _help(tr('Biểu tượng tia sét = model nhanh, nên dùng để dịch trực tiếp', '번개 아이콘 = 빠른 모델, 실시간 통역에 추천')),
        ],
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _confirmLeave();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(tr('Cài đặt', '설정')),
          actions: [
            TextButton(onPressed: _save, child: Text(tr('Lưu', '저장'))),
            const SizedBox(width: Gap.sm),
          ],
        ),
        bottomNavigationBar: _dirty
            ? Material(
                color: cs.surfaceContainerLow,
                child: SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(Gap.lg, Gap.sm, Gap.lg, Gap.md),
                    child: FilledButton.icon(
                      onPressed: _save,
                      icon: const Icon(Icons.check),
                      label: Text(tr('Lưu cài đặt', '설정 저장')),
                    ),
                  ),
                ),
              )
            : null,
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            // Không dùng ListView: cần dựng sẵn mọi mục để cuộn thẳng tới mục được yêu cầu
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(Gap.lg, Gap.sm, Gap.lg, Gap.xxl),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Notice(
                  level: NoticeLevel.info,
                  dense: true,
                  icon: Icons.smartphone,
                  title: tr('Chỉ máy của bạn (máy chủ) cần cài đặt', '호스트에서만 설정하면 돼요'),
                  body: tr('Máy đối tác chỉ cần bấm "Tham gia" và quét mã QR.', '게스트는 QR 코드만 스캔하면 돼요.'),
                ),
                // ---------------- kết nối
                SectionHeader(
                  key: _sectionKeys[SettingsSection.link],
                  icon: Icons.wifi_tethering,
                  title: tr('Kết nối hai máy', '두 기기 연결'),
                  subtitle: tr('Cách máy khách nối vào máy này', '게스트가 이 휴대폰에 연결하는 방법'),
                ),
                _linkSection(),
                // ---------------- API key + model
                SectionHeader(
                  key: _sectionKeys[SettingsSection.keys],
                  icon: Icons.translate,
                  title: tr('Nhận dạng & dịch', '음성 인식과 번역'),
                  subtitle: tr('API key chỉ lưu trên máy này, đã mã hóa', 'API 키는 암호화해서 이 휴대폰에만 저장해요'),
                ),
                _group([
                  _keyField(tr('Soniox (nhận dạng giọng nói)', 'Soniox (음성 인식)'), _soniox, Icons.mic_none),
                  _keyField('Anthropic (Claude)', _anthropic, Icons.key),
                  _keyField('OpenAI (ChatGPT)', _openai, Icons.key),
                  _keyField('Google (Gemini)', _gemini, Icons.key),
                  const Divider(height: Gap.xxl),
                  _modelPicker(
                    title: tr('Model dịch chính', '기본 번역 모델'),
                    provider: s.primaryProvider,
                    onProvider: (v) => s.primaryProvider = v,
                    model: _primaryModel,
                    allowSoniox: true,
                  ),
                ]),
                const SizedBox(height: Gap.md),
                Card(
                  clipBehavior: Clip.antiAlias,
                  child: Theme(
                    data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
                    child: ExpansionTile(
                      leading: Icon(Icons.tune, color: cs.primary),
                      title: Text(tr('Model dự phòng & nâng cao', '예비 모델과 고급 설정'), style: TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: Text(
                        s.fallbackEnabled ? tr('Dự phòng: đang bật', '예비 모델: 켜짐') : tr('Dự phòng: đang tắt', '예비 모델: 꺼짐'),
                        style: TextStyle(color: cs.onSurfaceVariant),
                      ),
                      childrenPadding: const EdgeInsets.fromLTRB(Gap.lg, 0, Gap.lg, Gap.lg),
                      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(tr('Dùng model dự phòng', '예비 모델 사용')),
                          subtitle: Text(tr('Model chính lỗi hoặc chậm thì tự chuyển sang model này', '기본 모델이 오류가 나거나 느리면 자동으로 바꿔요')),
                          value: s.fallbackEnabled,
                          onChanged: (v) => _set(() => s.fallbackEnabled = v),
                        ),
                        if (s.fallbackEnabled) ...[
                          _modelPicker(
                            title: tr('Model dự phòng (nên chọn hãng còn lại)', '예비 모델 (다른 회사를 추천)'),
                            provider: s.fallbackProvider,
                            onProvider: (v) => s.fallbackProvider = v,
                            model: _fallbackModel,
                          ),
                          const SizedBox(height: Gap.lg),
                          DropdownButtonFormField<int>(
                            itemHeight: null,
                            initialValue: s.firstTokenTimeoutS,
                            decoration: InputDecoration(
                              labelText: tr('Chuyển sang dự phòng nếu chưa có chữ sau', '이 시간 안에 응답이 없으면 예비 모델로'),
                            ),
                            items: [
                              for (final v in [2, 3, 4, 6, 8]) DropdownMenuItem(value: v, child: Text(tr('$v giây', '$v초'))),
                            ],
                            onChanged: (v) => _set(() => s.firstTokenTimeoutS = v ?? 4),
                          ),
                        ],
                        const SizedBox(height: Gap.lg),
                        DropdownButtonFormField<String>(
                          itemHeight: null,
                          initialValue: _thinkingModes.containsKey(s.thinkingMode) ? s.thinkingMode : 'default',
                          isExpanded: true,
                          decoration: InputDecoration(
                            labelText: tr('Model suy nghĩ trước khi dịch (Claude, Gemini)', '번역 전 모델의 생각 (Claude, Gemini)'),
                            helperText: tr('Suy nghĩ làm mỗi câu chậm hơn. Bấm "Thử nhanh" ở cuối trang để so hai mức.', '생각을 켜면 문장마다 느려져요. 맨 아래 "빠른 테스트"로 비교해 보세요.'),
                            helperMaxLines: 6,
                          ),
                          items: [
                            for (final e in _thinkingModes.entries) DropdownMenuItem(value: e.key, child: Text(e.value)),
                          ],
                          onChanged: (v) => _set(() => s.thinkingMode = v ?? 'off'),
                        ),
                      ],
                    ),
                  ),
                ),
                // ---------------- hội thoại
                SectionHeader(
                  icon: Icons.record_voice_over_outlined,
                  title: tr('Hội thoại & giọng đọc', '대화와 음성'),
                ),
                _group([
                  DropdownButtonFormField<bool>(
                    itemHeight: null,
                    initialValue: s.recognizeEnglish,
                    isExpanded: true,
                    decoration: InputDecoration(labelText: tr('Tôi (máy chủ) nói', '나 (호스트)의 언어')),
                    items: [
                      DropdownMenuItem(value: true, child: Text(tr('Tiếng Việt + tiếng Anh', '베트남어 + 영어'))),
                      DropdownMenuItem(value: false, child: Text(tr('Chỉ tiếng Việt', '베트남어만'))),
                    ],
                    onChanged: (v) => _set(() => s.recognizeEnglish = v ?? true),
                  ),
                  const SizedBox(height: Gap.lg),
                  DropdownButtonFormField<bool>(
                    itemHeight: null,
                    initialValue: s.guestEnglish,
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: tr('Đối tác (máy khách) nói', '상대방 (게스트)의 언어'),
                      helperMaxLines: 6,
                      helperText: tr(
                          'Chọn đúng tiếng mỗi người hay nói để nghe chính xác hơn. Bên nào không chọn tiếng Anh thì câu nói '
                              'hoàn toàn bằng tiếng Anh của bên đó không được dịch. Có tác dụng từ phiên sau.',
                          '각자 자주 쓰는 언어를 고르면 더 정확하게 들어요. 영어를 고르지 않은 쪽은 영어로만 말한 문장이 번역되지 않아요. 다음 통역부터 적용돼요.'),
                    ),
                    items: [
                      DropdownMenuItem(value: false, child: Text(tr('Chỉ tiếng Hàn', '한국어만'))),
                      DropdownMenuItem(value: true, child: Text(tr('Tiếng Hàn + tiếng Anh', '한국어 + 영어'))),
                    ],
                    onChanged: (v) => _set(() => s.guestEnglish = v ?? false),
                  ),
                  const SizedBox(height: Gap.lg),
                  _label(tr('Chốt câu', '문장 끊기')),
                  SegmentedButton<String>(
                    showSelectedIcon: false,
                    segments: [
                      for (final e in _presets.entries) ButtonSegment(value: e.key, label: Text(e.value)),
                    ],
                    selected: {s.endpointPreset},
                    onSelectionChanged: (v) => _set(() => s.endpointPreset = v.first),
                  ),
                  _help(_presetHints[s.endpointPreset] ?? ''),
                  const SizedBox(height: Gap.lg),
                  DropdownButtonFormField<String>(
                    itemHeight: null,
                    initialValue: s.koreanRegister,
                    isExpanded: true,
                    decoration: InputDecoration(labelText: tr('Văn phong khi dịch sang tiếng Hàn', '한국어 번역 말투')),
                    items: [for (final e in _registers.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
                    onChanged: (v) => _set(() => s.koreanRegister = v ?? 'haeyo'),
                  ),
                  const SizedBox(height: Gap.lg),
                  DropdownButtonFormField<String>(
                    itemHeight: null,
                    initialValue: vietnameseAddressLabels.containsKey(s.vietnameseAddress) ? s.vietnameseAddress : 'auto',
                    isExpanded: true,
                    decoration: InputDecoration(labelText: tr('Xưng hô khi dịch sang tiếng Việt', '베트남어 번역 호칭')),
                    items: [
                      for (final e in vietnameseAddressLabels.entries)
                        DropdownMenuItem(value: e.key, child: Text(tr(e.value, vietnameseAddressLabelsKo[e.key] ?? e.value))),
                    ],
                    onChanged: (v) => _set(() => s.vietnameseAddress = v ?? 'anh_em'),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(tr('Dịch theo ngữ cảnh', '문맥을 보고 번역')),
                    subtitle: Text(tr('Gửi kèm tối đa 12 câu vừa nói (trong 3 phút) để dịch đúng "cái đó", "chỗ đó", '
                        'ai làm gì.', '"그거", "거기" 같은 말을 바르게 번역하도록 최근 3분 안의 문장을 최대 12개 함께 보내요.')),
                    value: s.useContext,
                    onChanged: (v) => _set(() => s.useContext = v),
                  ),
                  const SizedBox(height: Gap.sm),
                  TextField(
                    controller: _knownNames,
                    autocorrect: false,
                    minLines: 1,
                    maxLines: 4,
                    maxLength: maxKnownNamesChars,
                    onChanged: (_) => _touch(),
                    decoration: InputDecoration(
                      labelText: tr('Tên người, nơi hay nhắc tới', '자주 말하는 이름과 장소'),
                      hintText: tr('Tuấn (뚜언), Minji (민지)', '민지 (Minji), 준호 (Junho)'),
                      helperMaxLines: 6,
                      helperText: tr('Giúp nghe và dịch đúng tên. Cách nhau bằng dấu phẩy, nên ghi cả hai cách viết. Chỉ '
                              'ghi tên, đừng ghi cả câu. Có tác dụng từ phiên sau.',
                          '이름을 바르게 듣고 번역하는 데 도움이 돼요. 쉼표로 구분하고 두 언어로 함께 적어 주세요. 문장 말고 이름만 적으세요. 다음 통역부터 적용돼요.'),
                    ),
                  ),
                  const SizedBox(height: Gap.sm),
                  _label(tr('Tốc độ đọc bản dịch', '번역 읽기 속도')),
                  Wrap(
                    spacing: Gap.sm,
                    runSpacing: Gap.xs,
                    children: [
                      for (final v in const [0.9, 1.0, 1.1, 1.2, 1.3, 1.5])
                        ChoiceChip(
                          label: Text(v == 1.0 ? tr('1.0× (thường)', '1.0× (보통)') : '$v×'),
                          selected: s.ttsRate == v,
                          onSelected: (_) => _set(() => s.ttsRate = v),
                        ),
                    ],
                  ),
                  const SizedBox(height: Gap.lg),
                  DropdownButtonFormField<int>(
                    itemHeight: null,
                    initialValue: const [0, 2, 5, 10, 20].contains(s.autoSleepMin) ? s.autoSleepMin : 5,
                    isExpanded: true,
                    decoration: InputDecoration(
                      helperMaxLines: 8,
                      labelText: tr('Tự nghỉ khi không ai nói', '말이 없으면 자동으로 쉬기'),
                      helperText: tr('Ngừng gửi âm thanh lên Soniox (đỡ tốn pin, dữ liệu, tiền). Micro vẫn nghe: '
                          'có người nói là tự chạy lại, câu đầu chậm hơn 1–2 giây.', 'Soniox로 음성을 보내지 않아 배터리, 데이터, 요금을 아껴요. 말하면 자동으로 다시 시작하고 첫 문장만 1~2초 늦어요.'),
                    ),
                    items: [
                      for (final v in const [0, 2, 5, 10, 20])
                        DropdownMenuItem(value: v, child: Text(v == 0 ? tr('Không tự nghỉ', '쉬지 않음') : tr('Sau $v phút im lặng', '$v분 동안 말이 없으면'))),
                    ],
                    onChanged: (v) => _set(() => s.autoSleepMin = v ?? 5),
                  ),
                  const SizedBox(height: Gap.lg),
                  DropdownButtonFormField<bool>(
                    itemHeight: null,
                    initialValue: s.compressAudio,
                    isExpanded: true,
                    decoration: InputDecoration(
                      helperMaxLines: 8,
                      labelText: tr('Âm thanh gửi đi', '보내는 음성'),
                      helperText: tr('Nén đỡ dữ liệu và pin máy chủ. Chọn trên máy chủ, máy khách tự làm theo. Chọn Không nén thì app vẫn tự nén khi mạng yếu.',
                          '압축하면 호스트의 데이터와 배터리를 아껴요. 호스트에서 고르면 게스트도 따라가요. 압축 안 함이어도 신호가 약하면 자동으로 압축해요.'),
                    ),
                    items: [
                      DropdownMenuItem(value: true, child: Text(tr('Nén (~60 MB/giờ)', '압축 (시간당 약 60MB)'))),
                      DropdownMenuItem(value: false, child: Text(tr('Không nén (~230 MB/giờ)', '압축 안 함 (시간당 약 230MB)'))),
                    ],
                    onChanged: (v) => _set(() => s.compressAudio = v ?? true),
                  ),
                  const SizedBox(height: Gap.sm),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(tr('Giữ màn hình sáng khi dịch', '통역 중 화면 켜 두기')),
                    subtitle: Text(tr('Tắt đi thì app vẫn dịch khi khóa màn hình (tiết kiệm pin hơn)', '꺼도 화면을 잠근 채 통역돼요 (배터리 절약). 한 대로 대화할 때는 화면이 켜져 있어야 해요.')),
                    value: s.keepScreenOn,
                    onChanged: (v) => _set(() => s.keepScreenOn = v),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(tr('Đọc ra loa điện thoại khi không có tai nghe', '이어폰이 없으면 스피커로 읽기')),
                    subtitle: Text(tr('Mặc định tắt: tránh đọc to giữa đường và tránh tiếng vọng', '기본은 꺼짐: 밖에서 크게 읽거나 소리가 울리는 것을 막아요. (두 대로 대화할 때만)')),
                    value: s.speakWithoutHeadset,
                    onChanged: (v) => _set(() => s.speakWithoutHeadset = v),
                  ),
                ]),
                // ---------------- từ khóa
                SectionHeader(
                  icon: Icons.menu_book_outlined,
                  title: tr('Từ khóa (glossary.csv)', '용어 (glossary.csv)'),
                  subtitle: tr('Cùng định dạng với bản Windows: cột ko, vi, ghi_chu. Giúp nhận dạng và dịch đúng '
                      'thuật ngữ.', 'Windows 버전과 같은 형식: ko, vi, ghi_chu 열. 용어를 바르게 인식하고 번역해요.'),
                ),
                _group([
                  Row(
                    children: [
                      Icon(_glossaryCount == 0 ? Icons.info_outline : Icons.check_circle_outline,
                          color: _glossaryCount == 0 ? cs.onSurfaceVariant : KoviColors.of(context).success),
                      const SizedBox(width: Gap.sm),
                      Expanded(
                        child: Text(_glossaryCount == 0 ? tr('Có sẵn địa danh Hàn – Việt. Chưa thêm từ khóa riêng', '한국·베트남 지명 기본 포함. 추가한 용어 없음') : tr('Đang dùng $_glossaryCount từ khóa', '용어 $_glossaryCount개 사용 중'),
                            style: const TextStyle(fontWeight: FontWeight.w600)),
                      ),
                    ],
                  ),
                  for (final w in _glossaryWarnings.take(5))
                    Padding(
                      padding: const EdgeInsets.only(top: Gap.xs),
                      child: Text('• ${loc(w)}', style: TextStyle(color: KoviColors.of(context).warning, fontSize: 13)),
                    ),
                  const SizedBox(height: Gap.md),
                  Wrap(
                    spacing: Gap.sm,
                    children: [
                      OutlinedButton.icon(
                        onPressed: _pickGlossary,
                        icon: const Icon(Icons.upload_file),
                        label: Text(_glossaryCount == 0 ? tr('Chọn file', '파일 선택') : tr('Đổi file', '파일 변경')),
                      ),
                      if (_glossaryCount > 0)
                        TextButton(
                          style: TextButton.styleFrom(foregroundColor: cs.error),
                          onPressed: _clearGlossary,
                          child: Text(tr('Xóa từ khóa', '용어 삭제')),
                        ),
                    ],
                  ),
                ]),
                // ---------------- thử
                SectionHeader(
                  icon: Icons.speed,
                  title: tr('Thử nhanh', '빠른 테스트'),
                  subtitle: tr('Dịch 4 câu mẫu bằng model đã chọn để xem tốc độ và chất lượng', '고른 모델로 예문 4개를 번역해 속도와 품질을 확인해요'),
                ),
                _group([
                  FilledButton.tonalIcon(
                    onPressed: _testing ? null : _quickTest,
                    icon: _testing
                        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.play_arrow),
                    label: Text(_testing ? tr('Đang thử…', '테스트 중…') : tr('Thử nhanh model đã chọn', '고른 모델 테스트')),
                  ),
                  for (final r in _testResults)
                    Padding(
                      padding: const EdgeInsets.only(top: Gap.md),
                      child: Text(r, style: const TextStyle(fontSize: 13.5, height: 1.4)),
                    ),
                ]),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
