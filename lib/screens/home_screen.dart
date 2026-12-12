import 'dart:async';

import 'package:flutter/material.dart';

import '../link/link_session.dart';
import '../link/guest_recovery.dart';
import '../link/protocol.dart';
import '../native/native_bridge.dart';
import '../settings/app_settings.dart';
import 'scan_screen.dart';
import 'send_log.dart';
import 'session_screen.dart';
import 'settings_screen.dart';
import '../ui/kovi_theme.dart';
import '../ui/widgets.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  AppSettings? _settings;

  /// App còn bị "tối ưu pin" (Samsung có thể cho app ngủ / tắt khi chạy nền lâu).
  bool _batteryRestricted = false;

  /// Đang mở một phiên (chặn bấm hai lần liên tiếp tạo hai phiên chồng nhau).
  bool _busy = false;

  /// Lần app bị tắt bất thường (crash, treo, Android tắt giữa phiên) chưa báo cho người dùng
  String? _abnormal;

  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _reload();
    // Quay lại từ hộp thoại / cài đặt pin → cập nhật cảnh báo
    _lifecycle = AppLifecycleListener(onResume: _checkBattery);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _checkBattery() async {
    try {
      final exempt = await NativeBridge.batteryExempt();
      if (mounted) setState(() => _batteryRestricted = !exempt);
    } catch (_) {}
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

  bool _canResume = false;

  Future<PairingInfo?> _readRecovery() async {
    PairingInfo? info;
    try {
      info = await GuestRecovery.load().timeout(const Duration(seconds: 2));
    } catch (_) {}
    if (mounted) setState(() => _canResume = info != null);
    return info;
  }

  Future<void> _forgetRecovery() async {
    try {
      await GuestRecovery.clear().timeout(const Duration(seconds: 2));
      if (mounted) setState(() => _canResume = false);
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Không xóa được phiên cũ / 삭제하지 못했어요.')),
      );
    }
  }

  Future<void> _reload() async {
    unawaited(_readRecovery());
    unawaited(_checkBattery());
    unawaited(_checkAbnormal());
    try {
      final s = await AppSettings.load();
      if (mounted) setState(() => _settings = s);
    } catch (_) {
      if (mounted) setState(() => _settings = AppSettings());
    }
  }

  Future<bool> _permissions() async {
    final ok = await NativeBridge.requestPermissions();
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Cần cấp đủ quyền Micro, Thiết bị ở gần và Vị trí để hai máy kết nối được.'),
      ));
    }
    return ok;
  }

  Future<void> _openSettings() async {
    final s = _settings;
    if (s == null) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => SettingsScreen(settings: s)));
    await _reload();
  }

  Future<void> _host() async {
    final s = _settings;
    if (s == null || _busy) return;
    final linkProblem = s.missingLinkSetup;
    if (linkProblem != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(linkProblem)));
      await _openSettings();
      return;
    }
    _busy = true;
    try {
      if (!await _permissions() || !mounted) return;
      await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => SessionScreen(session: LinkSession.host(s)),
      ));
    } finally {
      _busy = false;
      unawaited(_checkBattery());
    }
  }

  Future<void> _join({bool resume = false}) async {
    if (_busy) return;
    _busy = true;
    try {
      if (!await _permissions() || !mounted) return;
      final info = resume
          ? await _readRecovery()
          : await Navigator.of(context).push<PairingInfo>(
              MaterialPageRoute(builder: (_) => const ScanScreen()),
            );
      if (!mounted) return;
      if (info == null) {
        if (resume) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Hãy quét lại mã QR / QR 코드를 다시 스캔해 주세요.'),
          ));
        }
        return;
      }
      await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => SessionScreen(session: LinkSession.guest(info, _settings)),
      ));
      if (mounted) await _readRecovery();
    } finally {
      _busy = false;
      unawaited(_checkBattery());
    }
  }


  Future<void> _fixBattery() async {
    try {
      await NativeBridge.requestBatteryExempt();
    } catch (_) {}
    await Future<void>.delayed(const Duration(seconds: 2));
    await _checkBattery();
  }

  @override
  Widget build(BuildContext context) {
    final s = _settings;
    final tether = s?.tetherMode ?? true;
    final todo = <_Todo>[
      if (s?.missingLinkSetup != null)
        _Todo(Icons.wifi_tethering_off, 'Cài Điểm phát di động', s!.missingLinkSetup!, _openSettings),
      if (s?.missingSetup != null)
        _Todo(Icons.key_off_outlined, 'Nhập API key để dịch', '${s!.missingSetup!} Máy đối tác không cần cài gì.',
            _openSettings),
      if (_batteryRestricted)
        _Todo(
          Icons.battery_alert_outlined,
          'Cho phép chạy nền không giới hạn',
          'Samsung có thể tắt phiên dịch khi khóa màn hình lâu. Làm trên cả hai máy. '
              'Thêm: Cài đặt → Pin → Giới hạn sử dụng nền → "Ứng dụng không bao giờ ngủ".',
          _fixBattery,
        ),
    ];

    return Scaffold(
      appBar: AppBar(
        title: const Text('KoVi Talk'),
        actions: [
          IconButton(tooltip: 'Cài đặt', icon: const Icon(Icons.settings_outlined), onPressed: _openSettings),
          PopupMenuButton<String>(
            tooltip: 'Thêm',
            icon: const Icon(Icons.more_vert),
            onSelected: (v) {
              if (v == 'log') showSendLogDialog(context);
            },
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: 'log',
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.bug_report_outlined),
                  title: Text('Gửi nhật ký lỗi'),
                ),
              ),
            ],
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(Gap.lg, Gap.sm, Gap.lg, Gap.xl),
              children: [
                _intro(),
                if (_canResume && s != null) ...[
                  const SizedBox(height: Gap.lg),
                  Notice(
                    level: NoticeLevel.info,
                    icon: Icons.restore,
                    title: 'Nối lại phiên máy khách / 이전 통역 재연결',
                    body: 'Chỉ nối lại khi đang ở gần máy chủ cũ. Thao tác này sẽ bật micro. '
                        '상대방의 통역이 진행 중이면 재연결 시 마이크가 켜져요.',
                    actions: [
                      NoticeAction('Xóa / 삭제', _forgetRecovery),
                      NoticeAction('Nối lại / 재연결', () => _join(resume: true), primary: true),
                    ],
                  ),
                ],
                if (_abnormal != null) ...[
                  const SizedBox(height: Gap.lg),
                  Notice(
                    level: NoticeLevel.error,
                    icon: Icons.report_gmailerrorred,
                    title: 'Lần trước app bị tắt bất thường',
                    body: '$_abnormal\nGửi nhật ký để tìm nguyên nhân (gửi từ cả hai máy nếu đang nối hai máy).',
                    actions: [
                      NoticeAction('Bỏ qua', _ackAbnormal),
                      NoticeAction('Gửi nhật ký', () async {
                        final reason = _abnormal;
                        await showSendLogDialog(context, reason: reason);
                        await _ackAbnormal();
                      }, primary: true),
                    ],
                  ),
                ],
                const SizedBox(height: Gap.lg),
                if (s != null) _readiness(todo),
                const SizedBox(height: Gap.xl),
                _RoleCard(
                  primary: true,
                  icon: Icons.qr_code_2,
                  title: 'Bắt đầu phiên dịch',
                  subtitle: 'Máy chủ · máy của bạn (có SIM)\nHiện mã QR để đối tác tham gia',
                  onTap: s == null ? null : _host,
                ),
                const SizedBox(height: Gap.md),
                _RoleCard(
                  primary: false,
                  icon: Icons.qr_code_scanner,
                  title: 'Tham gia · 참여하기',
                  subtitle: 'Máy khách · máy của đối tác\nQuét mã QR trên máy chủ · QR 코드 스캔',
                  onTap: _join,
                ),
                const SizedBox(height: Gap.xl),
                _howTo(tether, s?.tetherSsid ?? ''),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _intro() {
    final cs = Theme.of(context).colorScheme;
    return Row(
      children: [
        Container(
          width: 48,
          height: 48,
          decoration: BoxDecoration(color: cs.primaryContainer, borderRadius: BorderRadius.circular(Radii.md)),
          child: ExcludeSemantics(child: Icon(Icons.headset_mic_outlined, color: cs.onPrimaryContainer)),
        ),
        const SizedBox(width: Gap.md),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Phiên dịch Việt – Hàn',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: cs.onSurface)),
              Text('Mỗi người một máy, nghe bản dịch qua tai nghe Bluetooth',
                  style: TextStyle(fontSize: 14, color: cs.onSurfaceVariant)),
            ],
          ),
        ),
      ],
    );
  }

  /// Việc cần làm trước khi bắt đầu, gộp vào một thẻ. Đủ hết thì chỉ hiện một dòng "Sẵn sàng".
  Widget _readiness(List<_Todo> todo) {
    if (todo.isEmpty) {
      return const Notice(
        level: NoticeLevel.success,
        dense: true,
        icon: Icons.check_circle_outline,
        title: 'Sẵn sàng',
        body: 'Đeo tai nghe Bluetooth trên cả hai máy rồi bấm "Bắt đầu phiên dịch".',
      );
    }
    final k = KoviColors.of(context);
    final cs = Theme.of(context).colorScheme;
    return Card(
      color: k.warningContainer,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.lg)),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Gap.lg, Gap.md, Gap.lg, Gap.xs),
            child: Text(
              'Cần làm trước khi bắt đầu (${todo.length})',
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15, color: k.onWarningContainer),
            ),
          ),
          for (final t in todo)
            ListTile(
              onTap: t.onTap,
              leading: Icon(t.icon, color: k.warning),
              title: Text(t.title, style: TextStyle(fontWeight: FontWeight.w600, color: k.onWarningContainer)),
              subtitle: Text(t.detail, style: TextStyle(color: k.onWarningContainer, fontSize: 13)),
              trailing: Icon(Icons.chevron_right, color: k.onWarningContainer),
              iconColor: cs.onSurface,
            ),
          const SizedBox(height: Gap.xs),
        ],
      ),
    );
  }

  Widget _howTo(bool tether, String ssid) {
    final cs = Theme.of(context).colorScheme;
    final steps = tether
        ? [
            'Đeo tai nghe Bluetooth trên cả hai máy.',
            'Máy của bạn: bật Dữ liệu di động và Điểm phát di động "$ssid", rồi bấm "Bắt đầu phiên dịch".',
            'Máy đối tác: bật Wi-Fi, bấm "Tham gia" và quét mã QR. Lần đầu Android hỏi lưu mạng Wi-Fi → Lưu.',
            'Cứ nói tự nhiên – bản dịch hiện trên màn hình và được đọc vào tai nghe của người kia.',
          ]
        : [
            'Đeo tai nghe Bluetooth trên cả hai máy.',
            'Máy của bạn: bật Dữ liệu di động, tắt Điểm phát di động, rồi bấm "Bắt đầu phiên dịch".',
            'Máy đối tác: bật Wi-Fi, bấm "Tham gia" và quét mã QR.',
            'Cứ nói tự nhiên – bản dịch hiện trên màn hình và được đọc vào tai nghe của người kia.',
          ];
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          leading: Icon(Icons.help_outline, color: cs.primary),
          title: const Text('Cách dùng', style: TextStyle(fontWeight: FontWeight.w600)),
          childrenPadding: const EdgeInsets.fromLTRB(Gap.lg, 0, Gap.lg, Gap.lg),
          children: [
            for (var i = 0; i < steps.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: Gap.md),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    CircleAvatar(
                      radius: 12,
                      backgroundColor: cs.primaryContainer,
                      child: Text('${i + 1}',
                          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: cs.onPrimaryContainer)),
                    ),
                    const SizedBox(width: Gap.md),
                    Expanded(child: Text(steps[i], style: const TextStyle(fontSize: 14.5, height: 1.4))),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Todo {
  final IconData icon;
  final String title;
  final String detail;
  final VoidCallback onTap;

  const _Todo(this.icon, this.title, this.detail, this.onTap);
}

/// Nút chọn vai trò cỡ lớn: biểu tượng + tên việc + một dòng giải thích.
class _RoleCard extends StatelessWidget {
  final bool primary;
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;

  const _RoleCard({
    required this.primary,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final enabled = onTap != null;
    final bg = primary ? cs.primary : cs.surfaceContainerLow;
    final fg = primary ? cs.onPrimary : cs.onSurface;
    final sub = primary ? cs.onPrimary.withValues(alpha: 0.88) : cs.onSurfaceVariant;
    return Semantics(
      button: true,
      enabled: enabled,
      label: title,
      excludeSemantics: true,
      onTap: onTap,
      child: Opacity(
        opacity: enabled ? 1 : 0.5,
        child: Material(
          color: bg,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(Radii.xl),
            side: primary ? BorderSide.none : BorderSide(color: cs.outline.withValues(alpha: 0.6)),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(Gap.lg),
              child: Row(
                children: [
                  Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(
                      color: primary ? cs.onPrimary.withValues(alpha: 0.16) : cs.primaryContainer,
                      borderRadius: BorderRadius.circular(Radii.lg),
                    ),
                    child: Icon(icon, size: 30, color: primary ? cs.onPrimary : cs.onPrimaryContainer),
                  ),
                  const SizedBox(width: Gap.lg),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: fg)),
                        const SizedBox(height: 2),
                        Text(subtitle, style: TextStyle(fontSize: 13.5, height: 1.35, color: sub)),
                      ],
                    ),
                  ),
                  Icon(Icons.arrow_forward, color: fg),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
