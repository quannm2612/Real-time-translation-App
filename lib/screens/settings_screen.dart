import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:translator_core/translator_core.dart';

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
class SettingsScreen extends StatefulWidget {
  final AppSettings settings;

  const SettingsScreen({super.key, required this.settings});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  AppSettings get s => widget.settings;

  late final TextEditingController _soniox = TextEditingController(text: s.sonioxKey);
  late final TextEditingController _anthropic = TextEditingController(text: s.anthropicKey);
  late final TextEditingController _openai = TextEditingController(text: s.openaiKey);
  late final TextEditingController _primaryModel = TextEditingController(text: s.primaryModel);
  late final TextEditingController _fallbackModel = TextEditingController(text: s.fallbackModel);
  late final TextEditingController _tetherSsid = TextEditingController(text: s.tetherSsid);
  late final TextEditingController _tetherPassword = TextEditingController(text: s.tetherPassword);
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
  }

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
      if (mounted) setState(() => _glossaryWarnings = ['Lỗi: $e']);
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

  static const Map<String, String> _providers = {'anthropic': 'Claude (Anthropic)', 'openai': 'GPT (OpenAI)'};
  static const Map<String, String> _presets = {
    'fast': 'Nhanh',
    'balanced': 'Cân bằng',
    'accurate': 'Chính xác',
  };
  static const Map<String, String> _presetHints = {
    'fast': 'Chốt câu sớm – dịch nhanh nhất nhưng có thể cắt ngang câu.',
    'balanced': 'Khuyên dùng – cân bằng giữa tốc độ và trọn câu.',
    'accurate': 'Chờ người nói ngừng lâu hơn – câu trọn vẹn, dịch chậm hơn.',
  };
  static const Map<String, String> _registers = {
    'haeyo': 'Lịch sự thông thường (해요체)',
    'hamnida': 'Trang trọng (합니다체)',
    'banmal': 'Thân mật (반말)',
  };
  static const Map<String, String> _thinkingModes = {
    'off': 'Tắt – dịch nhanh nhất',
    'low': 'Ít',
    'default': 'Theo mặc định của model',
  };

  @override
  void dispose() {
    for (final c in [_soniox, _anthropic, _openai, _primaryModel, _fallbackModel, _tetherSsid, _tetherPassword]) {
      c.dispose();
    }
    super.dispose();
  }

  void _collect() {
    s
      ..sonioxKey = _soniox.text.trim()
      ..anthropicKey = _anthropic.text.trim()
      ..openaiKey = _openai.text.trim()
      ..primaryModel = _primaryModel.text.trim()
      ..fallbackModel = _fallbackModel.text.trim()
      ..tetherSsid = _tetherSsid.text.trim()
      ..tetherPassword = _tetherPassword.text;
  }

  static const Map<String, String> _securities = {
    'wpa2': 'WPA2 hoặc WPA2/WPA3 (thường gặp)',
    'wpa3': 'Chỉ WPA3',
    'open': 'Không mật khẩu (không nên)',
  };

  Future<void> _save() async {
    _collect();
    try {
      await s.save();
    } catch (e) {
      // Kho khóa mã hóa của Android lỗi (hiếm): báo rõ thay vì im lặng như đã lưu
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Không lưu được cài đặt: $e')));
      }
      return;
    }
    if (!mounted) return;
    setState(() => _dirty = false);
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Đã lưu cài đặt')));
    Navigator.of(context).pop();
  }

  Future<void> _loadModels(String provider) async {
    _collect();
    final key = s.keyFor(provider);
    if (key.isEmpty) {
      setState(() => _modelErrors[provider] = 'Nhập API key trước');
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
    // Model chính là Claude: thử cả hai mức suy nghĩ để so tốc độ và chất lượng
    final claude = claudeThinkingParams(s.primaryModel, 'off').isNotEmpty && s.primaryProvider == 'anthropic';
    final targets = <(String, String, String)>[
      (s.primaryProvider, s.primaryModel, s.thinkingMode),
      if (claude) (s.primaryProvider, s.primaryModel, s.thinkingMode == 'default' ? 'off' : 'default'),
      if (s.fallbackUsable) (s.fallbackProvider, s.fallbackModel, s.thinkingMode),
    ];
    // Rời màn hình Cài đặt giữa chừng thì dừng, không gọi API cho các câu còn lại (DE_XUAT_SUA_LOI_V523 mục 3)
    for (final (provider, model, thinking) in targets) {
      if (!mounted) break;
      final translator = createTranslator(provider, s.keyFor(provider), model, thinkingMode: thinking);
      final name = provider == 'anthropic' && claude
          ? '${translator.displayName} (suy nghĩ: ${_thinkingModes[thinking] ?? thinking})'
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
              context: context);
          try {
            final r = await router.translate(msg,
                validate: (t) => suspiciousTranslation(text, t, tgt, withContext: context.isNotEmpty));
            final check = checkNumbersSpoken(text, src, r.text, tgt);
            _testResults.add('$name: ${r.firstTokenMs} ms chữ đầu, ${r.totalMs} ms xong'
                '${check.ok ? '' : ' ⚠ số không khớp'}\n  $text\n  → ${r.text}');
          } on TranslationError catch (e) {
            _testResults.add('$name: LỖI – ${e.message}');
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
        title: const Text('Lưu thay đổi?'),
        content: const Text('Bạn đã sửa cài đặt nhưng chưa lưu.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop('discard'), child: const Text('Bỏ thay đổi')),
          TextButton(onPressed: () => Navigator.of(ctx).pop('stay'), child: const Text('Ở lại')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop('save'), child: const Text('Lưu')),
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
          title: const Text('Điểm phát di động của máy này (khuyên dùng)'),
          subtitle: const Text('Tên mạng cố định: máy khách tự nối lại khi mất sóng, không phải quét lại mã, '
              'không bị Samsung kéo sang mạng khác. Máy khách dùng chung internet của máy này.'),
        ),
        RadioListTile<String>(
          contentPadding: EdgeInsets.zero,
          value: 'local',
          groupValue: s.linkMode,
          onChanged: (v) => _set(() => s.linkMode = v ?? 'local'),
          title: const Text('Điểm phát riêng của app (cách cũ)'),
          subtitle: const Text('Không cần nhập gì, nhưng tên mạng đổi mỗi lần và dễ rớt hơn.'),
        ),
        if (s.linkMode == 'tether') ...[
          const Divider(height: Gap.xl),
          const Notice(
            level: NoticeLevel.info,
            dense: true,
            title: 'Nhập GIỐNG HỆT trong Cài đặt của điện thoại',
            body: 'Cài đặt → Kết nối → Điểm truy cập di động (app không tự đọc được). '
                'Trong đó nên chỉnh "Tự tắt khi không dùng" = Không bao giờ.',
          ),
          const SizedBox(height: Gap.lg),
          TextField(
            controller: _tetherSsid,
            autocorrect: false,
            onChanged: (_) => _touch(),
            decoration: const InputDecoration(labelText: 'Tên mạng', prefixIcon: Icon(Icons.wifi_tethering)),
          ),
          const SizedBox(height: Gap.md),
          TextField(
            controller: _tetherPassword,
            obscureText: !_showTetherPassword,
            autocorrect: false,
            enableSuggestions: false,
            onChanged: (_) => _touch(),
            decoration: InputDecoration(
              labelText: 'Mật khẩu',
              helperText: 'Ít nhất 8 ký tự',
              prefixIcon: const Icon(Icons.lock_outline),
              suffixIcon: IconButton(
                tooltip: _showTetherPassword ? 'Ẩn mật khẩu' : 'Hiện mật khẩu',
                icon: Icon(_showTetherPassword ? Icons.visibility_off : Icons.visibility),
                onPressed: () => setState(() => _showTetherPassword = !_showTetherPassword),
              ),
            ),
          ),
          const SizedBox(height: Gap.md),
          DropdownButtonFormField<String>(
            initialValue: s.tetherSecurity,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Kiểu bảo mật', prefixIcon: Icon(Icons.shield_outlined)),
            items: [for (final e in _securities.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
            onChanged: (v) => _set(() => s.tetherSecurity = v ?? 'wpa2'),
          ),
          const SizedBox(height: Gap.sm),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => NativeBridge.openTetherSettings(),
              icon: const Icon(Icons.open_in_new),
              label: const Text('Mở cài đặt Điểm phát di động'),
            ),
          ),
        ],
      ]);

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
  }) {
    final list = _models[provider];
    final cs = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _label(title),
        DropdownButtonFormField<String>(
          key: ValueKey('$title-$provider'),
          initialValue: provider,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Hãng'),
          items: [for (final e in _providers.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
          onChanged: (v) {
            if (v == null) return;
            _set(() {
              onProvider(v);
              model.text = '';
            });
          },
        ),
        const SizedBox(height: Gap.md),
        TextField(
          controller: model,
          onChanged: (_) => _touch(),
          decoration: const InputDecoration(
            labelText: 'Tên model',
            helperText: 'Chọn từ danh sách bên dưới hoặc gõ tay',
          ),
        ),
        const SizedBox(height: Gap.sm),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            onPressed: () => _loadModels(provider),
            icon: const Icon(Icons.download),
            label: const Text('Tải danh sách model'),
          ),
        ),
        if (_modelErrors[provider] != null)
          Padding(
            padding: const EdgeInsets.only(top: Gap.sm),
            child: Text(_modelErrors[provider]!, style: TextStyle(color: cs.error)),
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
          _help('Biểu tượng tia sét = model nhanh, nên dùng để dịch trực tiếp'),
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
          title: const Text('Cài đặt'),
          actions: [
            TextButton(onPressed: _save, child: const Text('Lưu')),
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
                      label: const Text('Lưu cài đặt'),
                    ),
                  ),
                ),
              )
            : null,
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(Gap.lg, Gap.sm, Gap.lg, Gap.xxl),
              children: [
                const Notice(
                  level: NoticeLevel.info,
                  dense: true,
                  icon: Icons.smartphone,
                  title: 'Chỉ máy của bạn (máy chủ) cần cài đặt',
                  body: 'Máy đối tác chỉ cần bấm "Tham gia" và quét mã QR.',
                ),
                // ---------------- kết nối
                const SectionHeader(
                  icon: Icons.wifi_tethering,
                  title: 'Kết nối hai máy',
                  subtitle: 'Cách máy đối tác nối vào máy của bạn',
                ),
                _linkSection(),
                // ---------------- API key + model
                const SectionHeader(
                  icon: Icons.translate,
                  title: 'Nhận dạng & dịch',
                  subtitle: 'API key chỉ lưu trên máy này, đã mã hóa',
                ),
                _group([
                  _keyField('Soniox (nhận dạng giọng nói)', _soniox, Icons.mic_none),
                  _keyField('Anthropic (Claude)', _anthropic, Icons.key),
                  _keyField('OpenAI (GPT)', _openai, Icons.key),
                  const Divider(height: Gap.xxl),
                  _modelPicker(
                    title: 'Model dịch chính',
                    provider: s.primaryProvider,
                    onProvider: (v) => s.primaryProvider = v,
                    model: _primaryModel,
                  ),
                ]),
                const SizedBox(height: Gap.md),
                Card(
                  clipBehavior: Clip.antiAlias,
                  child: Theme(
                    data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
                    child: ExpansionTile(
                      leading: Icon(Icons.tune, color: cs.primary),
                      title: const Text('Model dự phòng & nâng cao', style: TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: Text(
                        s.fallbackEnabled ? 'Dự phòng: đang bật' : 'Dự phòng: đang tắt',
                        style: TextStyle(color: cs.onSurfaceVariant),
                      ),
                      childrenPadding: const EdgeInsets.fromLTRB(Gap.lg, 0, Gap.lg, Gap.lg),
                      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Dùng model dự phòng'),
                          subtitle: const Text('Model chính lỗi hoặc chậm thì tự chuyển sang model này'),
                          value: s.fallbackEnabled,
                          onChanged: (v) => _set(() => s.fallbackEnabled = v),
                        ),
                        if (s.fallbackEnabled) ...[
                          _modelPicker(
                            title: 'Model dự phòng (nên chọn hãng còn lại)',
                            provider: s.fallbackProvider,
                            onProvider: (v) => s.fallbackProvider = v,
                            model: _fallbackModel,
                          ),
                          const SizedBox(height: Gap.lg),
                          DropdownButtonFormField<int>(
                            initialValue: s.firstTokenTimeoutS,
                            decoration: const InputDecoration(
                              labelText: 'Chuyển sang dự phòng nếu chưa có chữ sau',
                            ),
                            items: [
                              for (final v in [2, 3, 4, 6, 8]) DropdownMenuItem(value: v, child: Text('$v giây')),
                            ],
                            onChanged: (v) => _set(() => s.firstTokenTimeoutS = v ?? 4),
                          ),
                        ],
                        const SizedBox(height: Gap.lg),
                        DropdownButtonFormField<String>(
                          initialValue: _thinkingModes.containsKey(s.thinkingMode) ? s.thinkingMode : 'default',
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Claude suy nghĩ trước khi dịch',
                            helperText: 'Suy nghĩ làm mỗi câu chậm hơn. Bấm "Thử nhanh" ở cuối trang để so hai mức.',
                            helperMaxLines: 2,
                          ),
                          items: [
                            for (final e in _thinkingModes.entries) DropdownMenuItem(value: e.key, child: Text(e.value)),
                          ],
                          onChanged: (v) => _set(() => s.thinkingMode = v ?? 'off'),
                        ),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Dịch cả câu nói hoàn toàn bằng tiếng Anh'),
                          subtitle: const Text('Từ tiếng Anh chêm vào câu tiếng Việt/Hàn luôn được dịch. Bật để '
                              'nhận đúng từ tiếng Anh (nên bật nếu hay chêm tiếng Anh); tắt nếu gần như không nói '
                              'tiếng Anh.'),
                          value: s.recognizeEnglish,
                          onChanged: (v) => _set(() => s.recognizeEnglish = v),
                        ),
                      ],
                    ),
                  ),
                ),
                // ---------------- hội thoại
                const SectionHeader(
                  icon: Icons.record_voice_over_outlined,
                  title: 'Hội thoại & giọng đọc',
                ),
                _group([
                  _label('Chốt câu'),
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
                    initialValue: s.koreanRegister,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Văn phong khi dịch sang tiếng Hàn'),
                    items: [for (final e in _registers.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
                    onChanged: (v) => _set(() => s.koreanRegister = v ?? 'haeyo'),
                  ),
                  const SizedBox(height: Gap.lg),
                  DropdownButtonFormField<String>(
                    initialValue: vietnameseAddressLabels.containsKey(s.vietnameseAddress) ? s.vietnameseAddress : 'auto',
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Xưng hô khi dịch sang tiếng Việt'),
                    items: [
                      for (final e in vietnameseAddressLabels.entries)
                        DropdownMenuItem(value: e.key, child: Text(e.value)),
                    ],
                    onChanged: (v) => _set(() => s.vietnameseAddress = v ?? 'anh_em'),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Dịch theo ngữ cảnh'),
                    subtitle: const Text('Gửi kèm tối đa 4 câu vừa nói (trong 60 giây) để dịch đúng "cái đó", "chỗ đó", '
                        'ai làm gì.'),
                    value: s.useContext,
                    onChanged: (v) => _set(() => s.useContext = v),
                  ),
                  _label('Tốc độ đọc bản dịch'),
                  Wrap(
                    spacing: Gap.sm,
                    runSpacing: Gap.xs,
                    children: [
                      for (final v in const [0.9, 1.0, 1.1, 1.2, 1.3, 1.5])
                        ChoiceChip(
                          label: Text(v == 1.0 ? '1.0× (thường)' : '$v×'),
                          selected: s.ttsRate == v,
                          onSelected: (_) => _set(() => s.ttsRate = v),
                        ),
                    ],
                  ),
                  const SizedBox(height: Gap.lg),
                  DropdownButtonFormField<int>(
                    initialValue: const [0, 2, 5, 10, 20].contains(s.autoSleepMin) ? s.autoSleepMin : 5,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Tự nghỉ khi không ai nói',
                      helperText: 'Ngừng gửi âm thanh lên Soniox (đỡ tốn pin, dữ liệu, tiền). Micro vẫn nghe: '
                          'có người nói là tự chạy lại, câu đầu chậm hơn 1–2 giây.',
                    ),
                    items: [
                      for (final v in const [0, 2, 5, 10, 20])
                        DropdownMenuItem(value: v, child: Text(v == 0 ? 'Không tự nghỉ' : 'Sau $v phút im lặng')),
                    ],
                    onChanged: (v) => _set(() => s.autoSleepMin = v ?? 5),
                  ),
                  const SizedBox(height: Gap.sm),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Giữ màn hình sáng khi dịch'),
                    subtitle: const Text('Tắt đi thì app vẫn dịch khi khóa màn hình (tiết kiệm pin hơn)'),
                    value: s.keepScreenOn,
                    onChanged: (v) => _set(() => s.keepScreenOn = v),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Đọc ra loa điện thoại khi không có tai nghe'),
                    subtitle: const Text('Mặc định tắt: tránh đọc to giữa đường và tránh tiếng vọng'),
                    value: s.speakWithoutHeadset,
                    onChanged: (v) => _set(() => s.speakWithoutHeadset = v),
                  ),
                ]),
                // ---------------- từ khóa
                const SectionHeader(
                  icon: Icons.menu_book_outlined,
                  title: 'Từ khóa (glossary.csv)',
                  subtitle: 'Cùng định dạng với bản Windows: cột ko, vi, ghi_chu. Giúp nhận dạng và dịch đúng '
                      'thuật ngữ.',
                ),
                _group([
                  Row(
                    children: [
                      Icon(_glossaryCount == 0 ? Icons.info_outline : Icons.check_circle_outline,
                          color: _glossaryCount == 0 ? cs.onSurfaceVariant : KoviColors.of(context).success),
                      const SizedBox(width: Gap.sm),
                      Expanded(
                        child: Text(_glossaryCount == 0 ? 'Chưa có từ khóa' : 'Đang dùng $_glossaryCount từ khóa',
                            style: const TextStyle(fontWeight: FontWeight.w600)),
                      ),
                    ],
                  ),
                  for (final w in _glossaryWarnings.take(5))
                    Padding(
                      padding: const EdgeInsets.only(top: Gap.xs),
                      child: Text('• $w', style: TextStyle(color: KoviColors.of(context).warning, fontSize: 13)),
                    ),
                  const SizedBox(height: Gap.md),
                  Wrap(
                    spacing: Gap.sm,
                    children: [
                      OutlinedButton.icon(
                        onPressed: _pickGlossary,
                        icon: const Icon(Icons.upload_file),
                        label: Text(_glossaryCount == 0 ? 'Chọn file' : 'Đổi file'),
                      ),
                      if (_glossaryCount > 0)
                        TextButton(
                          style: TextButton.styleFrom(foregroundColor: cs.error),
                          onPressed: _clearGlossary,
                          child: const Text('Xóa từ khóa'),
                        ),
                    ],
                  ),
                ]),
                // ---------------- thử
                const SectionHeader(
                  icon: Icons.speed,
                  title: 'Thử nhanh',
                  subtitle: 'Dịch 4 câu mẫu bằng model đã chọn để xem tốc độ và chất lượng',
                ),
                _group([
                  FilledButton.tonalIcon(
                    onPressed: _testing ? null : _quickTest,
                    icon: _testing
                        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.play_arrow),
                    label: Text(_testing ? 'Đang thử…' : 'Thử nhanh model đã chọn'),
                  ),
                  for (final r in _testResults)
                    Padding(
                      padding: const EdgeInsets.only(top: Gap.md),
                      child: Text(r, style: const TextStyle(fontSize: 13.5, height: 1.4)),
                    ),
                ]),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
