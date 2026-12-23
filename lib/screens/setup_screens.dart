/// Các màn hình giữa màn hình đầu và cuộc nói chuyện:
///  • [SoloSetupScreen]: một điện thoại – chọn cách nói, cách đưa ra bản dịch.
///  • [RoleScreen]: hai điện thoại – máy này là máy chủ hay máy khách.
///  • [HostSetupScreen] / [GuestSetupScreen]: việc cần chuẩn bị của từng vai trò.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../link/link_session.dart';
import '../link/protocol.dart';
import '../link/solo_session.dart';
import '../native/native_bridge.dart';
import '../settings/app_settings.dart';
import '../ui/kovi_theme.dart';
import '../ui/widgets.dart';
import 'scan_screen.dart';
import 'session_screen.dart';
import 'settings_screen.dart';
import 'solo_screen.dart';

Future<AppSettings> loadSettings() async {
  try {
    return await AppSettings.load();
  } catch (_) {
    return AppSettings();
  }
}

void showMessage(BuildContext context, String text) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

/// Quyền để nối hai máy; thiếu thì báo rõ thiếu gì.
Future<bool> requestLinkPermissions(BuildContext context) async {
  final ok = await NativeBridge.requestPermissions();
  if (!ok && context.mounted) {
    showMessage(
        context,
        tr('Cần cấp đủ quyền Micro, Thiết bị ở gần và Vị trí để hai máy kết nối được.',
            '두 기기를 연결하려면 마이크, 근처 기기, 위치 권한이 모두 필요해요.'));
  }
  return ok;
}

/// Phần thân chung: cuộn được, không quá rộng trên máy tính bảng; [bottom] là nút chính, luôn nhìn thấy.
class SetupBody extends StatelessWidget {
  final List<Widget> children;
  final Widget? bottom;

  const SetupBody({super.key, required this.children, this.bottom});

  @override
  Widget build(BuildContext context) => SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Column(
              children: [
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(Gap.lg, Gap.sm, Gap.lg, Gap.xl),
                    children: children,
                  ),
                ),
                if (bottom != null)
                  Padding(padding: const EdgeInsets.fromLTRB(Gap.lg, Gap.sm, Gap.lg, Gap.lg), child: bottom),
              ],
            ),
          ),
        ),
      );
}

/// Nút chính ở cuối màn hình.
class _MainButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  const _MainButton({required this.icon, required this.label, required this.onPressed});

  @override
  Widget build(BuildContext context) => SizedBox(
        width: double.infinity,
        child: FilledButton.icon(
          style: FilledButton.styleFrom(
            minimumSize: const Size(0, 56),
            padding: const EdgeInsets.symmetric(horizontal: Gap.lg, vertical: Gap.sm),
            textStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          ),
          onPressed: onPressed,
          icon: Icon(icon),
          label: Text(label, textAlign: TextAlign.center),
        ),
      );
}

Widget _heading(String text) => Padding(
      padding: const EdgeInsets.only(top: Gap.lg, bottom: Gap.sm),
      child: Text(text, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
    );

Widget _hint(BuildContext context, String text) => Padding(
      padding: const EdgeInsets.only(top: Gap.md),
      child: Text(text,
          style: TextStyle(fontSize: 14.5, height: 1.45, color: Theme.of(context).colorScheme.onSurfaceVariant)),
    );

String get _keyTitle => tr('Nhập API key', 'API 키 입력');

/// Cảnh báo thiếu API key (một máy và máy chủ đều cần).
Widget _missingKeyNotice(AppSettings s, VoidCallback open) => Notice(
      level: NoticeLevel.warning,
      icon: Icons.key_off_outlined,
      title: _keyTitle,
      body: loc(s.missingSetup ?? ''),
      onTap: open,
    );

// ====================================================================== một điện thoại

class SoloSetupScreen extends StatefulWidget {
  const SoloSetupScreen({super.key});

  @override
  State<SoloSetupScreen> createState() => _SoloSetupScreenState();
}

class _SoloSetupScreenState extends State<SoloSetupScreen> {
  AppSettings? _settings;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_reload());
  }

  Future<void> _reload() async {
    final s = await loadSettings();
    if (mounted) setState(() => _settings = s);
  }

  Future<void> _openKeys() async {
    final s = _settings;
    if (s == null) return;
    await Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => SettingsScreen(settings: s, section: SettingsSection.keys)));
    await _reload();
  }

  void _choose(AppSettings s, VoidCallback f) {
    setState(f);
    unawaited(s.saveSolo());
  }

  Future<void> _start() async {
    final s = _settings;
    if (s == null || _busy) return;
    if (s.missingSetup != null) return _openKeys();
    _busy = true;
    try {
      if (!await NativeBridge.requestMicPermission()) {
        if (mounted) {
          showMessage(
              context,
              tr('Cần quyền Micro để nghe hai người nói (Cài đặt → Ứng dụng → KoVi Talk → Quyền).',
                  '두 사람의 말을 들으려면 마이크 권한이 필요해요 (설정 → 애플리케이션 → KoVi Talk → 권한).'));
        }
        return;
      }
      if (!mounted) return;
      final session = SoloSession(s, auto: s.soloMode == 'auto', speakEnabled: s.soloSpeak);
      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => SoloScreen(session: session)));
      if (s.soloSpeak != session.speakEnabled) {
        s.soloSpeak = session.speakEnabled; // đổi ngay trong lúc nói chuyện thì lần sau cũng dùng kiểu đó
        unawaited(s.saveSolo());
        if (mounted) setState(() {});
      }
      // Chờ tắt hẳn micro rồi mới cho mở phiên khác, nếu không lệnh tắt muộn làm câm phiên mới
      await session.stop();
    } finally {
      _busy = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _settings;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Một điện thoại', '한 대로 대화'))),
      body: s == null
          ? const SizedBox.shrink()
          : SetupBody(
              bottom: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (s.missingSetup != null) ...[_missingKeyNotice(s, _openKeys), const SizedBox(height: Gap.md)],
                  _MainButton(icon: Icons.play_arrow_rounded, label: tr('Bắt đầu', '시작'), onPressed: _start),
                ],
              ),
              children: [
                _heading(tr('Cách nói', '말하는 방식')),
                ChoiceCard(
                  icon: Icons.mic_rounded,
                  title: tr('Tự động', '자동'),
                  subtitle: tr('Cứ nói, không cần bấm gì', '버튼 없이 그냥 말하세요'),
                  selected: s.soloMode == 'auto',
                  onTap: () => _choose(s, () => s.soloMode = 'auto'),
                ),
                const SizedBox(height: Gap.sm),
                ChoiceCard(
                  icon: Icons.touch_app_outlined,
                  title: tr('Bấm nút để nói', '버튼을 눌러 말하기'),
                  subtitle: tr('Hợp với chỗ ồn, đông người', '시끄럽거나 사람이 많은 곳에 좋아요'),
                  selected: s.soloMode != 'auto',
                  onTap: () => _choose(s, () => s.soloMode = 'button'),
                ),
                _heading(tr('Bản dịch', '번역')),
                ChoiceCard(
                  icon: Icons.volume_up_rounded,
                  title: tr('Đọc ra loa', '스피커로 읽기'),
                  subtitle: tr('Hiện cả chữ trên màn hình', '화면에 글자도 함께 표시'),
                  selected: s.soloSpeak,
                  onTap: () => _choose(s, () => s.soloSpeak = true),
                ),
                const SizedBox(height: Gap.sm),
                ChoiceCard(
                  icon: Icons.chat_outlined,
                  title: tr('Chỉ hiện chữ', '글자만 표시'),
                  subtitle: tr('Không phát ra tiếng', '소리를 내지 않아요'),
                  selected: !s.soloSpeak,
                  onTap: () => _choose(s, () => s.soloSpeak = false),
                ),
              ],
            ),
    );
  }
}

// ====================================================================== hai điện thoại: vai trò

class RoleScreen extends StatelessWidget {
  const RoleScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    void open(Widget w) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => w));
    return Scaffold(
      appBar: AppBar(title: Text(tr('Hai điện thoại', '두 대로 대화'))),
      body: SetupBody(
        children: [
          Text(
            tr('Máy này là máy nào?', '이 휴대폰의 역할은?', stack: true),
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, height: 1.35, color: cs.onSurface),
          ),
          const SizedBox(height: Gap.lg),
          ChoiceCard(
            large: true,
            icon: Icons.wifi_tethering_rounded,
            title: tr('Máy chủ', '호스트'),
            subtitle: tr('Phát mạng và chạy phần dịch. Cần SIM có dữ liệu di động và API key.',
                '핫스팟을 켜고 통역을 실행해요. 데이터 SIM과 API 키가 필요해요.'),
            note: tr('Người cầm máy này nói tiếng Việt', '이 휴대폰 사용자는 베트남어로 말해요'),
            onTap: () => open(const HostSetupScreen()),
          ),
          const SizedBox(height: Gap.md),
          ChoiceCard(
            large: true,
            icon: Icons.qr_code_scanner_rounded,
            title: tr('Máy khách', '게스트'),
            subtitle: tr('Quét mã QR trên máy chủ. Không cần SIM hay API key.', '호스트의 QR 코드를 스캔해요. SIM과 API 키는 필요 없어요.'),
            note: tr('Người cầm máy này nói tiếng Hàn', '이 휴대폰 사용자는 한국어로 말해요'),
            onTap: () => open(const GuestSetupScreen()),
          ),
        ],
      ),
    );
  }
}

/// Theo dõi quyền chạy nền (tối ưu pin) – cả hai vai trò đều cần.
mixin _BatteryCheck<T extends StatefulWidget> on State<T> {
  bool batteryOk = true;
  late final AppLifecycleListener _lifecycle;

  void startBatteryCheck() {
    unawaited(_checkBattery());
    // Quay lại từ hộp thoại / cài đặt pin → cập nhật
    _lifecycle = AppLifecycleListener(onResume: _checkBattery);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _checkBattery() async {
    try {
      final ok = await NativeBridge.batteryExempt();
      if (mounted) setState(() => batteryOk = ok);
    } catch (_) {}
  }

  Future<void> _fixBattery() async {
    try {
      await NativeBridge.requestBatteryExempt();
    } catch (_) {}
    await Future<void>.delayed(const Duration(seconds: 2));
    await _checkBattery();
  }

  Widget batteryRow() => CheckRow(
        done: batteryOk,
        title: tr('Chạy nền', '백그라운드 실행'),
        detail: batteryOk
            ? tr('Đã cho phép', '허용됨')
            : tr(
                'Chưa cho phép: Samsung có thể tắt phiên dịch khi khóa màn hình lâu. Bấm để cho phép. '
                    'Nên thêm KoVi Talk vào Cài đặt → Pin → Giới hạn sử dụng nền → "Ứng dụng không bao giờ ngủ".',
                '허용되지 않음: 화면을 오래 잠그면 삼성 휴대폰이 통역을 끌 수 있어요. 눌러서 허용하세요. '
                    '설정 → 배터리 → 백그라운드 사용 제한 → "절대 절전 상태로 전환되지 않는 앱"에 KoVi Talk를 추가하면 더 좋아요.'),
        onTap: batteryOk ? null : _fixBattery,
      );
}

// ====================================================================== máy chủ

/// Mở thẳng phiên máy chủ (nút "Mở nhanh máy chủ" ở màn hình đầu). Thiếu API key / Điểm phát → màn hình chuẩn bị.
Future<void> openHostQuickly(BuildContext context) async {
  final s = await loadSettings();
  if (!context.mounted) return;
  if (s.missingSetup != null || s.missingLinkSetup != null) {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const HostSetupScreen()));
    return;
  }
  if (!await requestLinkPermissions(context) || !context.mounted) return;
  await Navigator.of(context).push(MaterialPageRoute<void>(
    builder: (_) => SessionScreen(session: LinkSession.host(s)),
  ));
}

class HostSetupScreen extends StatefulWidget {
  const HostSetupScreen({super.key});

  @override
  State<HostSetupScreen> createState() => _HostSetupScreenState();
}

class _HostSetupScreenState extends State<HostSetupScreen> with _BatteryCheck {
  AppSettings? _settings;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    startBatteryCheck();
    unawaited(_reload());
  }

  Future<void> _reload() async {
    final s = await loadSettings();
    if (mounted) setState(() => _settings = s);
  }

  Future<void> _openSettings(SettingsSection section) async {
    final s = _settings;
    if (s == null) return;
    await Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => SettingsScreen(settings: s, section: section)));
    await _reload();
  }

  /// Thiếu API key: hai máy vẫn nối được nhưng không dịch → hỏi lại.
  Future<bool> _confirmWithoutKey() async {
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Chưa có API key', 'API 키가 없어요')),
        content: Text(tr('Hai máy vẫn nối được với nhau nhưng sẽ không dịch.', '두 기기는 연결되지만 통역은 되지 않아요.')),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: Text(tr('Vẫn tiếp tục', '그래도 계속'))),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(false), child: Text(_keyTitle)),
        ],
      ),
    );
    if (go == false && mounted) unawaited(_openSettings(SettingsSection.keys));
    return go ?? false;
  }

  Future<void> _start() async {
    final s = _settings;
    if (s == null || _busy) return;
    if (s.missingLinkSetup != null) return _openSettings(SettingsSection.link);
    _busy = true;
    try {
      if (s.missingSetup != null && !await _confirmWithoutKey()) return;
      if (!mounted || !await requestLinkPermissions(context) || !mounted) return;
      await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => SessionScreen(session: LinkSession.host(s)),
      ));
    } finally {
      _busy = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _settings;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Chuẩn bị máy chủ', '호스트 준비'))),
      body: s == null
          ? const SizedBox.shrink()
          : SetupBody(
              bottom: _MainButton(
                icon: Icons.qr_code_2_rounded,
                label: tr('Tạo mã QR', 'QR 코드 만들기'),
                onPressed: _start,
              ),
              children: [
                CheckRow(
                  done: s.missingSetup == null,
                  title: 'API key',
                  detail: s.missingSetup == null ? tr('Đã nhập', '입력됨') : loc(s.missingSetup!),
                  onTap: () => _openSettings(SettingsSection.keys),
                ),
                const SizedBox(height: Gap.sm),
                CheckRow(
                  done: s.missingLinkSetup == null,
                  title: tr('Điểm phát di động', '모바일 핫스팟'),
                  detail: s.missingLinkSetup != null
                      ? loc(s.missingLinkSetup!)
                      : s.tetherMode
                          ? tr('Đã nhập tên mạng "${s.tetherSsid}"', '네트워크 이름 "${s.tetherSsid}" 입력됨')
                          : tr('Dùng điểm phát riêng của app (cách cũ)', '앱 자체 핫스팟 사용 (이전 방식)'),
                  onTap: () => _openSettings(SettingsSection.link),
                ),
                const SizedBox(height: Gap.sm),
                batteryRow(),
                _heading(tr('Trước khi tạo mã', '코드를 만들기 전에')),
                ReminderRow(
                    icon: Icons.signal_cellular_alt_rounded, text: tr('Bật Dữ liệu di động', '모바일 데이터를 켜세요')),
                s.tetherMode
                    ? ReminderRow(
                        icon: Icons.wifi_tethering_rounded,
                        text: tr('Bật Điểm phát di động', '모바일 핫스팟을 켜세요'),
                        action: tr('Mở', '열기'),
                        onAction: () => unawaited(NativeBridge.openTetherSettings()),
                      )
                    : ReminderRow(
                        icon: Icons.wifi_tethering_off_rounded,
                        text: tr('Tắt Điểm phát di động (app tự phát mạng riêng)', '모바일 핫스팟을 끄세요 (앱이 직접 켜요)')),
                ReminderRow(icon: Icons.headset_mic_outlined, text: tr('Đeo tai nghe Bluetooth', '블루투스 이어폰을 착용하세요')),
              ],
            ),
    );
  }
}

// ====================================================================== máy khách

class GuestSetupScreen extends StatefulWidget {
  const GuestSetupScreen({super.key});

  @override
  State<GuestSetupScreen> createState() => _GuestSetupScreenState();
}

class _GuestSetupScreenState extends State<GuestSetupScreen> with _BatteryCheck {
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    startBatteryCheck();
  }

  Future<void> _scan() async {
    if (_busy) return;
    _busy = true;
    try {
      if (!await requestLinkPermissions(context) || !mounted) return;
      final info =
          await Navigator.of(context).push<PairingInfo>(MaterialPageRoute(builder: (_) => const ScanScreen()));
      if (info == null) return;
      final settings = await loadSettings();
      if (!mounted) return;
      await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => SessionScreen(session: LinkSession.guest(info, settings)),
      ));
    } finally {
      _busy = false;
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(tr('Chuẩn bị máy khách', '게스트 준비'))),
        body: SetupBody(
          bottom: _MainButton(
            icon: Icons.qr_code_scanner_rounded,
            label: tr('Quét mã QR', 'QR 코드 스캔'),
            onPressed: _scan,
          ),
          children: [
            batteryRow(),
            _heading(tr('Trước khi quét mã', '스캔하기 전에')),
            ReminderRow(
              icon: Icons.wifi_rounded,
              text: tr('Bật Wi-Fi', 'Wi-Fi를 켜세요'),
              action: tr('Mở', '열기'),
              onAction: () => unawaited(NativeBridge.openWifiSettings()),
            ),
            ReminderRow(icon: Icons.headset_mic_outlined, text: tr('Đeo tai nghe Bluetooth', '블루투스 이어폰을 착용하세요')),
            _hint(
                context,
                tr('Mã QR nằm trên màn hình máy chủ, sau khi máy chủ bấm "Tạo mã QR". '
                    'Lần đầu Android hỏi lưu mạng Wi-Fi thì bấm Lưu.',
                    'QR 코드는 호스트에서 "QR 코드 만들기"를 누르면 나타나요. 처음에 Android가 Wi-Fi 저장을 물으면 저장을 누르세요.')),
          ],
        ),
      );
}
