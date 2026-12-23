import 'dart:async';

import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../l10n/ui_lang_store.dart';
import '../link/guest_recovery.dart';
import '../link/host_pairing.dart';
import '../link/link_session.dart';
import '../link/protocol.dart';
import '../native/native_bridge.dart';
import '../ui/kovi_theme.dart';
import '../ui/widgets.dart';
import 'send_log.dart';
import 'session_screen.dart';
import 'settings_screen.dart';
import 'setup_screens.dart';

/// Màn hình đầu: chọn ngôn ngữ hiển thị, rồi trả lời đúng MỘT câu – dùng mấy điện thoại. Các bước sau ở
/// setup_screens.dart; việc cần chuẩn bị chỉ hiện ở nơi cần tới nó.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  /// Lần app bị tắt bất thường (crash, treo, Android tắt giữa phiên) chưa báo cho người dùng
  String? _abnormal;

  /// Máy khách còn phiên đang dở để nối lại.
  bool _canResume = false;
  PairingInfo? _resumeInfo;

  /// Máy này đã từng làm máy chủ (Điểm phát di động) và đủ thông tin: tên điểm phát, để mở lại bằng một chạm (5.34).
  String? _quickHost;
  bool _batteryOk = true;

  /// Đang mở một phiên (chặn bấm hai lần liên tiếp tạo hai phiên chồng nhau).
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_readRecovery());
    unawaited(_readQuickHost());
    unawaited(_checkAbnormal());
  }

  Future<void> _readQuickHost() async {
    String? ssid;
    try {
      if (await HostPairing.exists().timeout(const Duration(seconds: 2))) {
        final s = await loadSettings();
        if (s.tetherMode && s.missingLinkSetup == null && s.missingSetup == null) ssid = s.tetherSsid.trim();
      }
    } catch (_) {}
    var battery = true;
    if (ssid != null) {
      try {
        battery = await NativeBridge.batteryExempt().timeout(const Duration(seconds: 2));
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() {
      _quickHost = ssid;
      _batteryOk = battery;
    });
  }

  Future<void> _openQuickHost() async {
    if (_busy) return;
    _busy = true;
    try {
      await openHostQuickly(context);
    } finally {
      _busy = false;
      unawaited(_readRecovery());
      unawaited(_readQuickHost());
    }
  }

  Future<void> _checkAbnormal() async {
    try {
      final a = await NativeBridge.abnormalExit().timeout(const Duration(seconds: 3));
      if (mounted) setState(() => _abnormal = a);
    } catch (_) {}
  }

  Future<void> _ackAbnormal() async {
    setState(() => _abnormal = null);
    try {
      await NativeBridge.ackAbnormalExit();
    } catch (_) {}
  }

  Future<PairingInfo?> _readRecovery() async {
    PairingInfo? info;
    try {
      info = await GuestRecovery.load().timeout(const Duration(seconds: 2));
    } catch (_) {}
    if (mounted) {
      setState(() {
        _canResume = info != null;
        _resumeInfo = info;
      });
    }
    return info;
  }

  Future<void> _forgetRecovery() async {
    try {
      await GuestRecovery.clear().timeout(const Duration(seconds: 2));
      if (mounted) setState(() => _canResume = false);
    } catch (_) {
      if (mounted) showMessage(context, tr('Không xóa được phiên cũ.', '이전 통역을 삭제하지 못했어요.'));
    }
  }

  Future<void> _resume() async {
    if (_busy) return;
    _busy = true;
    try {
      if (!await requestLinkPermissions(context) || !mounted) return;
      final info = await _readRecovery();
      if (!mounted) return;
      if (info == null) {
        showMessage(context, tr('Hãy quét lại mã QR.', 'QR 코드를 다시 스캔해 주세요.'));
        return;
      }
      final settings = await loadSettings();
      if (!mounted) return;
      await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => SessionScreen(session: LinkSession.guest(info, settings)),
      ));
    } finally {
      _busy = false;
      unawaited(_readRecovery());
    }
  }

  Future<void> _open(Widget screen) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));
    // Phiên máy khách kết thúc thì về thẳng màn hình này
    unawaited(_readRecovery());
    unawaited(_readQuickHost());
  }

  Future<void> _openSettings() async {
    final s = await loadSettings();
    if (mounted) await _open(SettingsScreen(settings: s));
  }

  void _setLang(UiLang lang) {
    unawaited(saveUiLang(lang));
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('KoVi Talk'),
        actions: [
          IconButton(tooltip: tr('Cài đặt', '설정'), icon: const Icon(Icons.settings_outlined), onPressed: _openSettings),
          PopupMenuButton<String>(
            tooltip: tr('Thêm', '더보기'),
            icon: const Icon(Icons.more_vert),
            onSelected: (v) {
              if (v == 'log') showSendLogDialog(context);
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'log',
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.bug_report_outlined),
                  title: Text(tr('Gửi nhật ký lỗi', '오류 기록 보내기')),
                ),
              ),
            ],
          ),
        ],
      ),
      body: SetupBody(
        children: [
          // Tên ngôn ngữ luôn viết bằng chính ngôn ngữ đó: người mở app lần đầu tìm được ngay tiếng của mình
          SegmentedButton<UiLang>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: UiLang.vi, label: Text('Tiếng Việt')),
              ButtonSegment(value: UiLang.ko, label: Text('한국어')),
              ButtonSegment(value: UiLang.both, label: Text('Cả hai\n둘 다', textAlign: TextAlign.center)),
            ],
            selected: {uiLang},
            onSelectionChanged: (v) => _setLang(v.first),
          ),
          if (_canResume) ...[
            const SizedBox(height: Gap.lg),
            Notice(
              level: NoticeLevel.info,
              icon: Icons.restore,
              title: _resumeInfo?.isTether == true
                  ? tr('Nối với máy chủ đã ghép đôi', '페어링된 호스트에 연결')
                  : tr('Nối lại phiên máy khách', '이전 통역에 다시 연결'),
              body: _resumeInfo?.isTether == true
                  ? tr('Điểm phát "${_resumeInfo!.ssid}", mã ${_resumeInfo!.code}. Khỏi quét lại mã QR – bật Điểm phát '
                          'trên máy chủ rồi bấm Nối lại. Nối lại thì micro sẽ bật.',
                      '핫스팟 "${_resumeInfo!.ssid}", 코드 ${_resumeInfo!.code}. QR 코드를 다시 스캔할 필요 없어요 – 호스트에서 '
                          '핫스팟을 켜고 다시 연결을 누르세요. 연결되면 마이크가 켜져요.')
                  : tr('Chỉ nối lại khi đang ở gần máy chủ cũ. Nối lại thì micro sẽ bật.',
                      '이전 호스트가 가까이 있을 때만 연결하세요. 연결되면 마이크가 켜져요.'),
              actions: [
                NoticeAction(tr('Xóa', '삭제'), _forgetRecovery),
                NoticeAction(tr('Nối lại', '다시 연결'), _resume, primary: true),
              ],
            ),
          ],
          if (_quickHost != null) ...[
            const SizedBox(height: Gap.lg),
            Notice(
              level: NoticeLevel.info,
              icon: Icons.wifi_tethering_rounded,
              title: tr('Mở nhanh máy chủ', '호스트 바로 시작'),
              body: [
                tr('Bật Dữ liệu di động và Điểm phát "$_quickHost" rồi bấm Mở. Máy khách đã ghép đôi chỉ cần bấm Nối lại.',
                    '모바일 데이터와 핫스팟 "$_quickHost"을 켜고 시작을 누르세요. 이미 페어링된 게스트는 다시 연결만 누르면 돼요.'),
                if (!_batteryOk)
                  tr('Chưa cho phép chạy nền: vào Hai điện thoại → Máy chủ để cho phép.',
                      '백그라운드 실행이 허용되지 않았어요: 두 대 → 호스트에서 허용하세요.'),
              ].join('\n'),
              actions: [NoticeAction(tr('Mở', '시작'), _openQuickHost, primary: true)],
            ),
          ],
          if (_abnormal != null) ...[
            const SizedBox(height: Gap.lg),
            Notice(
              level: NoticeLevel.error,
              icon: Icons.report_gmailerrorred,
              title: tr('Lần trước app bị tắt bất thường', '지난번에 앱이 비정상적으로 종료됐어요'),
              body: '${loc(_abnormal!)}\n${tr('Gửi nhật ký để tìm nguyên nhân (gửi từ cả hai máy nếu đang nối hai máy).', '원인을 찾을 수 있도록 기록을 보내 주세요 (두 대를 연결했다면 양쪽에서).')}',
              actions: [
                NoticeAction(tr('Bỏ qua', '무시'), _ackAbnormal),
                NoticeAction(tr('Gửi nhật ký', '기록 보내기'), () async {
                  final reason = _abnormal;
                  await showSendLogDialog(context, reason: reason);
                  await _ackAbnormal();
                }, primary: true),
              ],
            ),
          ],
          const SizedBox(height: Gap.xxl),
          Text(
            tr('Hai bạn dùng mấy điện thoại?', '휴대폰을 몇 대 사용하나요?', stack: true),
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, height: 1.35, color: cs.onSurface),
          ),
          const SizedBox(height: Gap.lg),
          ChoiceCard(
            large: true,
            icon: Icons.smartphone_rounded,
            title: tr('Một điện thoại', '한 대'),
            subtitle: tr('Đặt ở giữa, hai người dùng chung', '가운데 두고 함께 사용'),
            onTap: () => _open(const SoloSetupScreen()),
          ),
          const SizedBox(height: Gap.md),
          ChoiceCard(
            large: true,
            icon: Icons.devices_rounded,
            title: tr('Hai điện thoại', '두 대'),
            subtitle: tr('Mỗi người một máy và tai nghe Bluetooth', '각자 휴대폰과 블루투스 이어폰 사용'),
            onTap: () => _open(const RoleScreen()),
          ),
        ],
      ),
    );
  }
}
