import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../audio/audio_tools.dart';
import '../l10n/l10n.dart';
import '../link/link_session.dart';
import '../link/protocol.dart' show PairingInfo;
import '../native/native_bridge.dart';
import '../pipeline/caption.dart';
import '../ui/kovi_theme.dart';
import '../ui/widgets.dart';
import 'scan_screen.dart';
import 'send_clip.dart';
import 'send_log.dart';

/// Màn hình hội thoại. Chữ của app theo ngôn ngữ hiển thị đã chọn; nội dung hội thoại theo người cầm máy (máy chủ: tiếng
/// Việt là chính, máy khách: tiếng Hàn là chính).
///
/// Bố cục (từ trên xuống):
///  • Thanh trên: trạng thái kết nối (một viên màu) · menu "Thêm" · nút "Kết thúc" có chữ.
///  • Thẻ kết nối (chỉ khi chưa nối) + tối đa 2 thông báo, còn lại gom vào "Xem thêm".
///  • Hội thoại (hoặc màn hình mời quét mã khi máy chủ đang chờ, hoặc hướng dẫn khi chưa có câu nào).
///  • Bảng điều khiển dưới cùng (trong tầm ngón cái): micro / nút giữ để nói + Tạm dừng · Đọc bản dịch · Giữ để nói.
class SessionScreen extends StatefulWidget {
  final LinkSession session;

  const SessionScreen({super.key, required this.session});

  @override
  State<SessionScreen> createState() => _SessionScreenState();
}

class _SessionScreenState extends State<SessionScreen> {
  LinkSession get s => widget.session;
  final ScrollController _scroll = ScrollController();
  int _lastCount = 0;
  bool _atBottom = true;
  bool _hasNew = false;
  StreamSubscription<String>? _serviceSub;
  bool _closing = false;

  /// Số thông báo hiện thẳng trên màn hình; còn lại gom vào "Xem thêm".
  static const int _maxNotices = 2;

  @override
  void initState() {
    super.initState();
    s.start();
    s.addListener(_onSessionChanged);
    _scroll.addListener(_onScroll);
    // Bấm "Kết thúc" trên thông báo (kể cả khi app đang ở ngoài màn hình)
    _serviceSub = NativeBridge.serviceEvents.listen((e) {
      if (e == 'stop') _close();
    });
  }

  @override
  void dispose() {
    s.removeListener(_onSessionChanged);
    _serviceSub?.cancel();
    s.stop();
    _scroll.dispose();
    super.dispose();
  }

  void _close() {
    if (_closing || !mounted) return;
    _closing = true;
    // Tắt phần Android ngay (thông báo "Kết thúc" chỉ chờ 3 giây rồi tự tắt hẳn)
    s.stop();
    // Đóng cả các màn hình/bảng đang mở bên trên (Chẩn đoán, Chọn giọng, Quét lại mã…) và màn hình hội thoại.
    // Bản cũ chỉ pop() một lần: nếu đang mở bảng Chẩn đoán thì chỉ bảng đó đóng, phiên vẫn "chạy" nhưng
    // micro / Wi-Fi đã bị tắt → app treo ở trạng thái hỏng.
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  /// Máy kia bấm Kết thúc → đóng màn hình hội thoại, báo một dòng ở màn hình đầu.
  void _onSessionChanged() {
    if (!s.endedByPeer || _closing || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    _close();
    messenger.showSnackBar(SnackBar(
      content: Text(tr('Máy kia đã kết thúc phiên dịch.', '상대방이 통역을 끝냈어요.')),
      duration: const Duration(seconds: 6),
    ));
  }

  Future<void> _confirmClose() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.stop_circle_outlined),
        title: Text(tr('Kết thúc phiên dịch?', '통역을 끝낼까요?', stack: true)),
        content: Text(tr('Hai máy sẽ ngắt kết nối.\nMuốn để app chạy nền thì bấm Home hoặc Back thay vì kết thúc.', '두 기기의 연결이 끊어져요.\n앱을 계속 실행해 두려면 끝내지 말고 홈이나 뒤로 버튼을 누르세요.')),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: Text(tr('Hủy', '취소'))),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
              foregroundColor: Theme.of(ctx).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(tr('Kết thúc', '끝내기')),
          ),
        ],
      ),
    );
    if (ok == true) _close();
  }

  static Map<String, String> get _stateText => {
    'starting': tr('Đang khởi động…', '시작하는 중…'),
    'starting_hotspot': tr('Đang bật điểm phát Wi-Fi…', '핫스팟을 켜는 중…'),
    'tether_off': tr('Điểm phát di động đang tắt', '모바일 핫스팟이 꺼져 있어요'),
    'tether_setup': tr('Chưa cài Điểm phát di động', '모바일 핫스팟을 설정하지 않았어요'),
    'hotspot_failed': tr('Không bật được điểm phát Wi-Fi', '핫스팟을 켜지 못했어요'),
    'hotspot_stopped': tr('Điểm phát Wi-Fi đã tắt', '핫스팟이 꺼졌어요'),
    'waiting': tr('Đang chờ máy khách quét mã…', '게스트의 스캔을 기다리는 중…'),
    'joining_wifi': tr('Đang vào Wi-Fi của máy chủ…', '호스트 Wi-Fi에 연결하는 중…'),
    'wifi_unavailable': tr('Chưa vào được Wi-Fi của máy chủ', '호스트 Wi-Fi에 연결하지 못했어요'),
    'wifi_lost': tr('Mất Wi-Fi – đang vào lại…', 'Wi-Fi가 끊겼어요 – 다시 연결하는 중…'),
    'connecting': tr('Đang nối tới máy chủ…', '호스트에 연결하는 중…'),
    'connected': tr('Đã kết nối', '연결됨'),
    'error': tr('Lỗi', '오류'),
  };

  static const Set<String> _errorStates = {
    'hotspot_failed',
    'hotspot_stopped',
    'wifi_unavailable',
    'error',
    'tether_off',
    'tether_setup',
  };

  String get _stateLabel => _stateText[s.state] ?? s.state;

  Future<void> _rescan() async {
    final info = await Navigator.of(context).push<PairingInfo>(
      MaterialPageRoute(builder: (_) => const ScanScreen()),
    );
    if (info != null && mounted) await s.rejoin(info);
  }

  void _openDiagnostics() => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (_) => DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.8,
          minChildSize: 0.4,
          maxChildSize: 0.95,
          builder: (_, controller) => ListenableBuilder(listenable: s, builder: (_, _) => _diagnostics(controller)),
        ),
      );

  void _openVoicePicker() => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (_) => VoicePicker(session: s),
      );

  void _openQrSheet() => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (_) => ListenableBuilder(
          listenable: s,
          builder: (_, _) => SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.xl),
            child: s.pairing == null ? const SizedBox.shrink() : _qrBlock(),
          ),
        ),
      );

  void _onScroll() {
    if (!_scroll.hasClients) return;
    // Danh sách đảo chiều (neo đáy): vị trí 0 = câu mới nhất
    final atBottom = _scroll.position.pixels < 120;
    if (atBottom != _atBottom) {
      setState(() {
        _atBottom = atBottom;
        if (atBottom) _hasNew = false;
      });
    }
  }

  /// Danh sách neo đáy nên câu mới tự hiện khi đang ở cuối. Đang kéo lên đọc câu cũ thì có câu mới → hiện nút
  /// "Câu mới nhất" để người dùng tự bấm (không giật màn hình).
  void _autoScroll(int count) {
    final newCaption = count != _lastCount;
    _lastCount = count;
    if (newCaption && !_atBottom) _hasNew = true;
  }

  void _jumpToLatest() {
    if (!_scroll.hasClients) return;
    _scroll.animateTo(0, duration: const Duration(milliseconds: 220), curve: Curves.easeOutCubic);
    if (_hasNew) setState(() => _hasNew = false);
  }

  @override
  Widget build(BuildContext context) {
    // Back = đưa app xuống chạy nền (không kết thúc phiên). Kết thúc bằng nút đỏ hoặc trên thông báo.
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) NativeBridge.moveToBack();
      },
      child: ListenableBuilder(listenable: s, builder: (context, _) => _scaffold(context)),
    );
  }

  Widget _scaffold(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final captions = s.captions;
    final pairingView = s.isHost && !s.connected && s.pairing != null && captions.isEmpty;
    final notices = _notices();
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        titleSpacing: Gap.lg,
        title: Align(alignment: Alignment.centerLeft, child: _statusPill()),
        actions: [
          PopupMenuButton<String>(
            tooltip: tr('Thêm', '더보기'),
            icon: const Icon(Icons.more_vert),
            onSelected: (v) {
              switch (v) {
                case 'clip':
                  saveClipAndAsk(context, s);
                case 'voice':
                  _openVoicePicker();
                case 'diag':
                  _openDiagnostics();
                case 'log':
                  showSendLogDialog(context, session: s);
              }
            },
            itemBuilder: (_) => [
              _menuItem('clip', Icons.hearing_disabled_outlined, tr('Nghe sai – lưu đoạn vừa nói', '잘못 들었어요 – 방금 말 저장', stack: true)),
              _menuItem('voice', Icons.record_voice_over_outlined, tr('Chọn giọng đọc', '목소리 선택')),
              _menuItem('diag', Icons.tune, tr('Chẩn đoán', '진단')),
              _menuItem('log', Icons.bug_report_outlined, tr('Gửi nhật ký lỗi', '오류 기록 보내기')),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(right: Gap.md),
            child: FilledButton.tonalIcon(
              style: FilledButton.styleFrom(
                backgroundColor: cs.errorContainer,
                foregroundColor: cs.onErrorContainer,
                shape: const StadiumBorder(),
                minimumSize: const Size(0, 44),
                padding: const EdgeInsets.symmetric(horizontal: Gap.lg),
              ),
              onPressed: _confirmClose,
              icon: const Icon(Icons.stop_rounded),
              label: Text(tr('Kết thúc', '끝내기', stack: true)),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          if (!s.connected && !pairingView) _connectionNotice(captions.isNotEmpty),
          // Máy nhỏ + hai thứ tiếng: thông báo cao thì cuộn trong phần của nó, không đẩy tràn màn hình
          if (notices.isNotEmpty)
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.35),
              child: SingleChildScrollView(child: _noticeArea(notices)),
            ),
          Expanded(
            child: pairingView
                ? _pairingView()
                : captions.isEmpty && s.liveOf('host').isEmpty && s.liveOf('guest').isEmpty
                    ? _emptyState()
                    : _conversation(captions),
          ),
          _dock(),
        ],
      ),
    );
  }

  PopupMenuItem<String> _menuItem(String value, IconData icon, String text) => PopupMenuItem(
        value: value,
        child: Row(children: [Icon(icon, size: 22), const SizedBox(width: Gap.md), Flexible(child: Text(text))]),
      );

  // ------------------------------------------------------------------ trạng thái kết nối

  Widget _statusPill() {
    if (s.connected) {
      final rtt = s.rttMs == null ? '' : ' · ${s.rttMs} ms';
      return StatusPill(level: NoticeLevel.success, text: '${tr('Đã kết nối', '연결됨')}$rtt');
    }
    final isError = _errorStates.contains(s.state);
    return StatusPill(
      level: isError ? NoticeLevel.error : NoticeLevel.warning,
      busy: !isError,
      text: _stateLabel,
    );
  }

  /// Chưa nối được: nói rõ đang ở bước nào + đúng MỘT việc cần làm (nếu có).
  Widget _connectionNotice(bool hasConversation) {
    final isError = _errorStates.contains(s.state);
    final actions = <NoticeAction>[
      if (!s.isHost) NoticeAction(tr('Quét lại mã', 'QR 다시 스캔'), _rescan),
      if (!s.isHost) NoticeAction(tr('Nối lại', '다시 연결'), s.reconnect, primary: true),
      if (s.isHost && s.state == 'hotspot_failed') NoticeAction(tr('Thử lại', '다시 시도'), s.retryHotspot, primary: true),
      if (s.isHost && s.state == 'tether_off') NoticeAction(tr('Bật điểm phát', '핫스팟 켜기'), s.openTetherSettings, primary: true),
      if (s.isHost && s.pairing != null && hasConversation) NoticeAction(tr('Hiện mã QR', 'QR 코드 보기'), _openQrSheet),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(Gap.md, Gap.sm, Gap.md, 0),
      child: Notice(
        level: isError ? NoticeLevel.error : NoticeLevel.warning,
        icon: isError ? Icons.wifi_off_rounded : Icons.sync_rounded,
        title: _stateLabel,
        body: [
          if (s.message != null) loc(s.message!),
          if (s.isHost && s.state == 'tether_off')
            tr('Hai máy cùng tài khoản Samsung: có thể bấm tên điện thoại này ở mục Auto Hotspot trong Wi-Fi của máy kia.',
                '두 기기가 같은 삼성 계정이면 상대 기기의 Wi-Fi 목록 "자동 핫스팟"에서 이 휴대폰을 눌러도 돼요.'),
        ].join('\n'),
        actions: actions,
      ),
    );
  }

  // ------------------------------------------------------------------ thông báo

  /// [full] = trong bảng "Xem thêm": hiện đủ chữ. Trên màn hình hội thoại: lỗi dài rút gọn 2 dòng, bấm để xem đủ.
  /// Lỗi trùng nhau (ví dụ cùng lỗi Soniox cho cả hai micro) chỉ hiện một lần.
  List<Widget> _notices({bool full = false}) => [
        if (s.waitingForHeadset)
          Notice(
            level: NoticeLevel.warning,
            icon: Icons.headset_off,
            title: tr('Đang chờ tai nghe – chưa dịch giọng của bạn', '이어폰을 기다리는 중 – 내 말은 아직 통역하지 않아요'),
            body: tr('Đeo hoặc nối lại tai nghe là tự chạy tiếp.', '이어폰을 끼거나 다시 연결하면 자동으로 이어져요.'),
            actions: [
              NoticeAction(tr('Dùng micro máy này', '이 기기 마이크 사용'), s.useDeviceMic),
              NoticeAction(tr('Tìm lại', '다시 찾기'), s.reselectAudio, primary: true),
            ],
          ),
        for (final w in s.warnings.toSet())
          Notice(
            level: NoticeLevel.error,
            dense: true,
            title: loc(w),
            maxLines: full ? null : 2,
            onTap: full ? null : _openAllNotices,
          ),
        if (!s.isHost && s.otherWifiWarning)
          Notice(
            level: NoticeLevel.warning,
            icon: Icons.wifi_find,
            title: tr('Máy này đang nối một Wi-Fi khác có internet', '다른 Wi-Fi에 연결되어 있어요'),
            body: tr('Samsung có thể tự kéo về mạng đó làm mất kết nối. Hãy ngắt mạng đó (giữ Wi-Fi bật) và tắt '
                    '"Wi-Fi thông minh → Chuyển sang dữ liệu di động".', '삼성 휴대폰이 그쪽으로 자동 전환해 연결이 끊길 수 있어요. 그 Wi-Fi 연결을 해제하고 (Wi-Fi는 켜 두세요) "지능형 Wi-Fi → 모바일 데이터로 전환"을 끄세요.'),
            actions: [
              NoticeAction(tr('Mở cài đặt Wi-Fi', 'Wi-Fi 설정'), () {
                NativeBridge.openWifiSettings();
                setState(() => s.otherWifiWarning = false);
              }),
            ],
          ),
        if (!s.isHost && s.tetherMode && s.wifiSettingsHint && !s.connected)
          Notice(
            level: NoticeLevel.warning,
            icon: Icons.wifi_find,
            title: tr('Wi-Fi của máy chủ: ${s.pairing?.ssid ?? ''}', '호스트 Wi-Fi: ${s.pairing?.ssid ?? ''}'),
            body: s.hostWifiSaved
                ? tr('Mạng này đã lưu. Bấm "Nối lại" ở trên, hoặc chọn tay trong cài đặt Wi-Fi.',
                    '이미 저장된 네트워크예요. 위의 "다시 연결"을 누르거나 Wi-Fi 설정에서 직접 선택하세요.')
                : tr('Chưa tự vào được: lưu mạng này hoặc chọn tay trong cài đặt Wi-Fi.', '자동으로 연결되지 않으면 Wi-Fi를 저장하거나 직접 선택하세요.'),
            actions: [
              if (!s.hostWifiSaved) NoticeAction(tr('Lưu Wi-Fi', 'Wi-Fi 저장'), s.saveHostWifi, primary: true),
              NoticeAction(tr('Cài đặt Wi-Fi', 'Wi-Fi 설정'), () => NativeBridge.openWifiSettings()),
            ],
          ),
        if (s.route.running && !s.route.bluetooth && !s.waitingForHeadset)
          Notice(
            level: NoticeLevel.warning,
            icon: Icons.headset_off,
            dense: true,
            title: tr('Chưa dùng được tai nghe Bluetooth', '블루투스 이어폰을 찾지 못했어요'),
            body: tr('Đang dùng micro / loa điện thoại.', '휴대폰 마이크와 스피커를 쓰는 중이에요.'),
            actions: [
              NoticeAction(tr('Tìm lại', '다시 찾기'), () {
                s.reselectAudio();
                _openDiagnostics();
              }),
            ],
          ),
      ];

  Widget _noticeArea(List<Widget> notices) {
    final shown = notices.take(_maxNotices).toList();
    final more = notices.length - shown.length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Gap.md, Gap.sm, Gap.md, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final n in shown) Padding(padding: const EdgeInsets.only(bottom: Gap.sm), child: n),
          if (more > 0)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: _openAllNotices,
                icon: const Icon(Icons.expand_more),
                label: Text(tr('Xem thêm $more thông báo', '알림 $more개 더 보기')),
              ),
            ),
        ],
      ),
    );
  }

  void _openAllNotices() => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (_) => ListenableBuilder(
          listenable: s,
          builder: (_, _) {
            final all = _notices(full: true);
            return ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(Gap.lg, 0, Gap.lg, Gap.xl),
              children: [
                Text(tr('Thông báo', '알림'), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
                const SizedBox(height: Gap.md),
                if (all.isEmpty) Text(tr('Không còn thông báo nào.', '알림이 없어요.')),
                for (final n in all) Padding(padding: const EdgeInsets.only(bottom: Gap.sm), child: n),
              ],
            );
          },
        ),
      );

  // ------------------------------------------------------------------ chờ quét mã / chưa có câu nào

  Widget _qrBlock() {
    final p = s.pairing!;
    final cs = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Cả hai người cùng nhìn mã này: người cầm máy kia có thể chỉ đọc được tiếng Hàn → luôn kèm hướng dẫn tiếng Hàn
        Text(tr('Mời máy khách quét mã', '게스트 휴대폰으로 스캔하세요'),
            textAlign: TextAlign.center, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: cs.onSurface)),
        const SizedBox(height: Gap.sm),
        Text(
            'Trên máy khách: mở KoVi Talk → Hai điện thoại → Máy khách → Quét mã QR\n'
            '게스트 휴대폰: KoVi Talk → 두 대 → 게스트 → QR 코드 스캔',
            textAlign: TextAlign.center, style: TextStyle(fontSize: 15, height: 1.4, color: cs.onSurfaceVariant)),
        const SizedBox(height: Gap.lg),
        Container(
          padding: const EdgeInsets.all(Gap.md),
          decoration: BoxDecoration(
            color: Colors.white, // mã QR luôn trên nền trắng (cả chế độ tối) để máy kia quét được
            borderRadius: BorderRadius.circular(Radii.lg),
            border: Border.all(color: cs.outlineVariant),
          ),
          child: Semantics(
            label: tr('Mã QR để máy đối tác quét', '게스트가 스캔할 QR 코드'),
            image: true,
            child: QrImageView(data: p.toQr(), size: 232, backgroundColor: Colors.white),
          ),
        ),
        const SizedBox(height: Gap.md),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(p.isTether ? Icons.wifi_tethering : Icons.wifi, size: 18, color: cs.onSurfaceVariant),
            const SizedBox(width: Gap.sm),
            Flexible(
              child: Text(
                p.isTether
                    ? '${tr('Điểm phát di động', '모바일 핫스팟')}: ${p.ssid} • ${s.tetherIp == null ? tr('đang tắt', '꺼짐') : '${s.tetherIp}:${p.port}'}'
                    : 'Wi-Fi: ${p.ssid} • ${p.hostIp ?? tr('chưa rõ IP', 'IP 알 수 없음')}:${p.port}',
                style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _pairingView() {
    final isError = _errorStates.contains(s.state);
    final actions = <NoticeAction>[
      if (s.state == 'hotspot_failed') NoticeAction(tr('Thử lại', '다시 시도'), s.retryHotspot, primary: true),
      if (s.state == 'tether_off') NoticeAction(tr('Bật điểm phát', '핫스팟 켜기'), s.openTetherSettings, primary: true),
    ];
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(Gap.xl),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            children: [
              if (isError) ...[
                Notice(
                  level: NoticeLevel.error,
                  icon: Icons.wifi_off_rounded,
                  title: _stateLabel,
                  body: s.message == null ? null : loc(s.message!),
                  actions: actions,
                ),
                const SizedBox(height: Gap.xl),
              ],
              _qrBlock(),
              if (!isError) ...[
                const SizedBox(height: Gap.xl),
                s.message != null
                    ? Notice(
                        level: NoticeLevel.info,
                        icon: Icons.hourglass_top_rounded,
                        title: _stateLabel,
                        body: s.message == null ? null : loc(s.message!),
                      )
                    : StatusPill(level: NoticeLevel.info, busy: true, text: _stateLabel),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _emptyState() {
    final cs = Theme.of(context).colorScheme;
    final title = s.connected
        ? tr('Bắt đầu nói chuyện', '대화를 시작하세요')
        : tr('Đang chờ kết nối…', '연결을 기다리는 중…');
    final body = s.connected
        ? !s.isHost
            ? tr('Cứ nói tự nhiên bằng tiếng Hàn.\nBản dịch hiện ở đây và được đọc vào tai nghe của đối tác.',
                '한국어로 자연스럽게 말씀하세요.\n번역은 여기에 표시되고 상대방 이어폰으로 전달돼요.')
            : tr('Cứ nói tự nhiên bằng tiếng Việt.\nBản dịch hiện ở đây và được đọc vào tai nghe của đối tác.',
                '베트남어로 자연스럽게 말씀하세요.\n번역은 여기에 표시되고 상대방 이어폰으로 전달돼요.')
        : tr('Hội thoại sẽ hiện ở đây khi hai máy đã nối.', '연결되면 대화가 여기에 표시돼요.');
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(Gap.xxl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(color: cs.primaryContainer, shape: BoxShape.circle),
              child: ExcludeSemantics(
                child: Icon(s.connected ? Icons.forum_outlined : Icons.link_rounded,
                    size: 36, color: cs.onPrimaryContainer),
              ),
            ),
            const SizedBox(height: Gap.lg),
            Text(title, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: cs.onSurface)),
            const SizedBox(height: Gap.sm),
            Text(body,
                textAlign: TextAlign.center, style: TextStyle(fontSize: 15, height: 1.45, color: cs.onSurfaceVariant)),
          ],
        ),
      ),
    );
  }

  // ------------------------------------------------------------------ hội thoại

  Widget _conversation(List<Caption> captions) {
    final other = s.me == 'host' ? 'guest' : 'host';
    final liveMine = s.liveOf(s.me);
    final liveOther = s.liveOf(other);
    _autoScroll(captions.length);
    return Stack(
      children: [
        ListView(
          controller: _scroll,
          reverse: true, // neo đáy: câu mới nhất luôn ở dưới cùng, sát bảng điều khiển
          padding: const EdgeInsets.fromLTRB(Gap.md, Gap.lg, Gap.md, Gap.md),
          children: [
            if (liveMine.isNotEmpty) _liveBubble(liveMine, mine: true),
            if (liveOther.isNotEmpty) _liveBubble(liveOther, mine: false),
            for (final c in captions.reversed) _bubble(c),
          ],
        ),
        if (!_atBottom && _hasNew)
          Positioned(
            bottom: Gap.md,
            left: 0,
            right: 0,
            child: Center(
              child: FilledButton.tonalIcon(
                onPressed: _jumpToLatest,
                icon: const Icon(Icons.arrow_downward_rounded),
                label: Text(tr('Câu mới nhất', '최신 대화')),
              ),
            ),
          ),
      ],
    );
  }

  String _who(bool mine) => mine ? tr('Bạn', '나') : tr('Đối tác', '상대방');

  BoxDecoration _bubbleDecoration(bool mine, {bool live = false}) {
    final cs = Theme.of(context).colorScheme;
    const r = Radius.circular(Radii.xl);
    const tail = Radius.circular(Radii.sm / 2);
    return BoxDecoration(
      color: live ? Colors.transparent : (mine ? cs.primaryContainer : cs.surfaceContainerLow),
      border: mine && !live ? null : Border.all(color: live ? cs.outline.withValues(alpha: 0.5) : cs.outlineVariant),
      borderRadius: BorderRadius.only(
        topLeft: r,
        topRight: r,
        bottomLeft: mine ? r : tail,
        bottomRight: mine ? tail : r,
      ),
    );
  }

  /// Một câu trong hội thoại. Câu của người cầm máy: bên phải; câu của người kia: bên trái, chữ to hơn
  /// (đó là bản dịch người cầm máy cần đọc).
  Widget _bubble(Caption c) {
    final mine = c.speaker == s.me;
    final cs = Theme.of(context).colorScheme;
    final k = KoviColors.of(context);
    final maxW = math.min(560.0, MediaQuery.sizeOf(context).width * 0.86);
    if (c.ignored) {
      // Câu bị bỏ qua – mặc định ẩn; bật "Hiện câu bị bỏ qua" trong Chẩn đoán để kiểm tra
      if (!s.isHost || !s.showIgnored) return const SizedBox.shrink();
      final reason = switch (c.ignoreReason) {
        'echo' => tr('bỏ qua – tiếng bản dịch vọng lại', '건너뜀 – 번역 소리가 다시 들어옴'),
        'crosstalk' => tr('bỏ qua – tiếng người kia lọt vào micro', '건너뜀 – 상대방 목소리가 마이크에 들어옴'),
        'noise' => tr('bỏ qua – không có chữ', '건너뜀 – 글자 없음'),
        _ => tr('không dịch – ${_langName(c.sourceLang)}', '번역 안 함 – ${_langName(c.sourceLang)}'),
      };
      return Align(
        alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxW),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: Gap.xs, horizontal: Gap.sm),
            child: Text('($reason) ${c.sourceText}',
                style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12.5, fontStyle: FontStyle.italic)),
          ),
        ),
      );
    }
    // Chữ chính: ngôn ngữ của người cầm máy. Câu mình nói → câu gốc; câu người kia → bản dịch.
    final mainText = mine ? c.sourceText : (c.translatedText.isEmpty ? '…' : c.translatedText);
    final subText = mine ? c.translatedText : c.sourceText;
    final hasError = c.flags.contains('translation_error');
    final numberWarn = c.flags.contains('number_mismatch');
    final latency = c.totalLatencyMs;
    final speaking = s.speakingId == c.id;
    final fg = mine ? cs.onPrimaryContainer : cs.onSurface;
    final muted = mine ? cs.onPrimaryContainer.withValues(alpha: 0.78) : cs.onSurfaceVariant;
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxW),
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: Gap.xs + 2),
          padding: const EdgeInsets.fromLTRB(Gap.lg, Gap.md, Gap.lg, Gap.md),
          decoration: _bubbleDecoration(mine),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(_who(mine), style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: muted)),
                  if (c.sourceLang == 'en') ...[const SizedBox(width: Gap.sm), _tag('EN', muted)],
                  if (speaking) ...[
                    const SizedBox(width: Gap.sm),
                    Icon(Icons.volume_up_rounded, size: 16, color: cs.primary),
                    const SizedBox(width: 2),
                    Text(tr('đang đọc', '읽는 중'),
                        style: TextStyle(fontSize: 12.5, color: cs.primary, fontWeight: FontWeight.w600)),
                  ],
                ],
              ),
              const SizedBox(height: Gap.xs),
              Text(
                mainText,
                style: TextStyle(
                  fontSize: mine ? 16.5 : 20,
                  height: 1.35,
                  fontWeight: mine ? FontWeight.w500 : FontWeight.w600,
                  color: fg,
                ),
              ),
              if (subText.isNotEmpty) ...[
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: Gap.sm),
                  child: Divider(height: 1, thickness: 1, color: muted.withValues(alpha: 0.25)),
                ),
                Text(subText, style: TextStyle(fontSize: 14.5, height: 1.35, color: muted)),
              ],
              if (hasError)
                _flag(Icons.error_outline, '${tr('Chưa dịch được', '번역 실패')}: ${loc(c.error ?? '')}', cs.error),
              if (numberWarn)
                _flag(Icons.pin_outlined, tr('Con số có thể không khớp – kiểm tra lại', '숫자를 확인하세요'), k.warning),
              if (c.flags.contains('incomplete'))
                _flag(Icons.more_horiz, tr('Chưa trọn câu', '문장 미완성'), muted),
              if (s.isHost && c.isFinal && latency != null)
                Padding(
                  padding: const EdgeInsets.only(top: Gap.xs),
                  child: Text(
                    '${(latency / 1000).toStringAsFixed(1)} s · ${c.modelName ?? ''}${c.usedFallback ? ' (${tr('dự phòng', '예비')})' : ''}',
                    style: TextStyle(fontSize: 12, color: muted),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _tag(String text, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        decoration: BoxDecoration(
          border: Border.all(color: color.withValues(alpha: 0.6)),
          borderRadius: BorderRadius.circular(Radii.sm / 2),
        ),
        child: Text(text, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: color)),
      );

  Widget _flag(IconData icon, String text, Color color) => Padding(
        padding: const EdgeInsets.only(top: Gap.sm),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 16, color: color),
            const SizedBox(width: Gap.xs + 2),
            Flexible(
              child: Text(text, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: color)),
            ),
          ],
        ),
      );

  /// Chữ đang nói (chưa chốt câu) – hiện đúng chỗ câu sẽ xuất hiện, viền mờ, chữ nghiêng.
  Widget _liveBubble(String text, {required bool mine}) {
    final cs = Theme.of(context).colorScheme;
    final maxW = math.min(560.0, MediaQuery.sizeOf(context).width * 0.86);
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxW),
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: Gap.xs + 2),
          padding: const EdgeInsets.fromLTRB(Gap.lg, Gap.sm + 2, Gap.lg, Gap.sm + 2),
          decoration: _bubbleDecoration(mine, live: true),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.mic_rounded, size: 16, color: cs.primary),
                  const SizedBox(width: Gap.xs),
                  Text('${_who(mine)} · ${tr('đang nói…', '말하는 중…')}',
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: cs.primary)),
                ],
              ),
              const SizedBox(height: Gap.xs),
              Text(text,
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 15, fontStyle: FontStyle.italic, color: cs.onSurfaceVariant)),
            ],
          ),
        ),
      ),
    );
  }

  // ------------------------------------------------------------------ bảng điều khiển dưới cùng

  Widget _dock() {
    final cs = Theme.of(context).colorScheme;
    final k = KoviColors.of(context);
    final showPeerListening = s.peerListening && s.connected && !s.paused;
    return Material(
      color: cs.surfaceContainerLow,
      child: DecoratedBox(
        decoration: BoxDecoration(border: Border(top: BorderSide(color: cs.outlineVariant))),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(Gap.md, Gap.sm, Gap.md, Gap.sm),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (showPeerListening)
                  Padding(
                    padding: const EdgeInsets.only(bottom: Gap.sm),
                    child: Semantics(
                      liveRegion: true,
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(horizontal: Gap.md, vertical: Gap.sm),
                        decoration: BoxDecoration(
                            color: k.infoContainer, borderRadius: BorderRadius.circular(Radii.md)),
                        child: Row(
                          children: [
                            Icon(Icons.hearing, color: k.info, size: 20),
                            const SizedBox(width: Gap.sm),
                            Expanded(
                              child: Text(
                                tr('Đối tác đang nghe bản dịch – chờ nghe xong rồi nói tiếp', '상대방이 번역을 듣고 있어요 – 다 들은 뒤에 말씀하세요'),
                                style: TextStyle(color: k.onInfoContainer, fontWeight: FontWeight.w600, fontSize: 14),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                _micArea(),
                const SizedBox(height: Gap.sm),
                Row(
                  children: [
                    if (s.isHost)
                      Expanded(
                        child: _DockToggle(
                          icon: s.paused ? Icons.play_arrow_rounded : Icons.pause_rounded,
                          label: s.paused ? tr('Tiếp tục', '계속', stack: true) : tr('Tạm dừng', '일시 정지', stack: true),
                          selected: s.paused,
                          onTap: () => s.setPaused(!s.paused),
                        ),
                      ),
                    Expanded(
                      child: _DockToggle(
                        icon: s.speakEnabled ? Icons.volume_up_rounded : Icons.volume_off_rounded,
                        label: tr('Đọc bản dịch', '번역 읽기', stack: true),
                        selected: s.speakEnabled,
                        onTap: () => s.setSpeakEnabled(!s.speakEnabled),
                      ),
                    ),
                    Expanded(
                      child: _DockToggle(
                        icon: Icons.touch_app_outlined,
                        label: tr('Giữ để nói', '눌러서 말하기', stack: true),
                        selected: s.pushToTalk,
                        onTap: () => s.setPushToTalk(!s.pushToTalk),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Vùng micro: tạm dừng → nói rõ và có nút Tiếp tục; giữ để nói → nút lớn; tự động → mức âm micro.
  Widget _micArea() {
    final cs = Theme.of(context).colorScheme;
    final k = KoviColors.of(context);
    if (s.paused) {
      return Container(
        constraints: const BoxConstraints(minHeight: 64),
        padding: const EdgeInsets.fromLTRB(Gap.lg, Gap.sm, Gap.sm, Gap.sm),
        decoration: BoxDecoration(color: k.infoContainer, borderRadius: BorderRadius.circular(Radii.lg)),
        child: Row(
          children: [
            Icon(Icons.pause_circle_filled_rounded, color: k.info, size: 28),
            const SizedBox(width: Gap.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(tr('Đang tạm dừng', '일시 정지'),
                      style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15, color: k.onInfoContainer)),
                  Text(
                    s.isHost
                        ? tr('Micro hai máy đã tắt, không dịch. Hai máy vẫn nối với nhau.', '두 기기의 마이크가 꺼졌고 통역하지 않아요. 연결은 유지돼요.')
                        : tr('Máy chủ tiếp tục thì phần dịch tự chạy lại.', '상대방이 다시 시작하면 자동으로 이어져요.'),
                    style: TextStyle(fontSize: 13, color: k.onInfoContainer),
                  ),
                ],
              ),
            ),
            if (s.isHost)
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: k.info, foregroundColor: k.infoContainer),
                onPressed: () => s.setPaused(false),
                child: Text(tr('Tiếp tục', '계속')),
              ),
          ],
        ),
      );
    }
    if (s.pushToTalk) {
      final pressed = s.pressed;
      return Semantics(
        button: true,
        label: tr('Giữ nút này để nói', '길게 눌러 말하기'),
        child: Listener(
          onPointerDown: (_) => s.pressToTalk(),
          onPointerUp: (_) => s.releaseToTalk(),
          onPointerCancel: (_) => s.releaseToTalk(),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            constraints: const BoxConstraints(minHeight: 64),
            padding: const EdgeInsets.symmetric(horizontal: Gap.lg, vertical: Gap.xs),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: pressed ? cs.error : cs.primary,
              borderRadius: BorderRadius.circular(Radii.pill),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(pressed ? Icons.graphic_eq_rounded : Icons.mic_rounded,
                    color: pressed ? cs.onError : cs.onPrimary, size: 26),
                const SizedBox(width: Gap.sm),
                Flexible(
                  child: Text(
                    pressed
                        ? tr('Đang nói… buông tay để dịch', '말하는 중… 놓으면 번역')
                        : tr('Giữ nút này để nói', '길게 눌러 말하기'),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: pressed ? cs.onError : cs.onPrimary,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }
    final level = s.micLevel.clamp(0.0, 1.0);
    final active = level > 0.08;
    return Container(
      constraints: const BoxConstraints(minHeight: 64),
      padding: const EdgeInsets.symmetric(horizontal: Gap.lg, vertical: Gap.sm),
      decoration: BoxDecoration(color: cs.surfaceContainerHigh, borderRadius: BorderRadius.circular(Radii.lg)),
      child: Row(
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            width: 40,
            height: 40,
            decoration: BoxDecoration(color: active ? cs.primary : cs.primaryContainer, shape: BoxShape.circle),
            child: Icon(Icons.mic_rounded, color: active ? cs.onPrimary : cs.onPrimaryContainer),
          ),
          const SizedBox(width: Gap.md),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  s.waitingForHeadset
                      ? tr('Đang chờ tai nghe', '이어폰을 기다리는 중')
                      : tr('Đang nghe – cứ nói tự nhiên', '듣는 중 – 자연스럽게 말씀하세요'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14.5, color: cs.onSurface),
                ),
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(Radii.pill),
                  child: LinearProgressIndicator(
                    value: level,
                    minHeight: 6,
                    backgroundColor: cs.surfaceContainerHighest,
                    semanticsLabel: tr('Mức âm micro', '마이크 음량'),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ------------------------------------------------------------------ chẩn đoán

  static String _bandText(BandwidthMeter m) {
    final narrow = m.narrowband;
    if (narrow == null) return tr('đang đo… (nói liên tục khoảng 3 giây)', '측정 중… (3초 정도 계속 말하세요)');
    final pct = ((m.ratio ?? 0) * 100).toStringAsFixed(2);
    return narrow
        ? tr('BĂNG HẸP 8 kHz ($pct%) – tai nghe thu kiểu cuộc gọi đời cũ, dễ nhận dạng sai', '협대역 8 kHz ($pct%) – 이어폰이 구형 통화 방식이라 인식이 틀리기 쉬워요')
        : tr('băng rộng 16 kHz ($pct%) – tốt', '광대역 16 kHz ($pct%) – 좋음');
  }

  static String _langName(String code) => switch (code) {
        'vi' => tr('tiếng Việt', '베트남어'),
        'ko' => tr('tiếng Hàn', '한국어'),
        'en' => tr('tiếng Anh', '영어'),
        _ => code,
      };

  Widget _card(List<Widget> children) => Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Gap.lg, Gap.md, Gap.lg, Gap.md),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
        ),
      );

  Widget _kv(String label, String value) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 120,
            child: Text(label, style: TextStyle(fontSize: 13.5, color: cs.onSurfaceVariant)),
          ),
          Expanded(child: Text(value, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500))),
        ],
      ),
    );
  }

  Widget _diagnostics(ScrollController controller) {
    final cs = Theme.of(context).colorScheme;
    final r = s.route;
    final rec = s.receivedAudio;
    final p = s.pipeline;
    return ListView(
      controller: controller,
      padding: const EdgeInsets.fromLTRB(Gap.lg, 0, Gap.lg, Gap.xxl),
      children: [
        Text(tr('Chẩn đoán', '진단'), style: TextStyle(fontWeight: FontWeight.w700, fontSize: 22)),
        const SizedBox(height: Gap.md),
        // Việc hay cần nhất khi có sự cố: gửi nhật ký cho người hỗ trợ → để ngay trên cùng
        FilledButton.tonalIcon(
          onPressed: () => showSendLogDialog(context, session: s),
          icon: const Icon(Icons.bug_report_outlined),
          label: Text(tr('Gửi nhật ký lỗi (một file)', '오류 기록 보내기 (파일 하나)')),
        ),
        // ---------------- tai nghe
        SectionHeader(icon: Icons.headset_mic_outlined, title: tr('Tai nghe & micro', '이어폰과 마이크')),
        _card([
          _kv(tr('Thu từ', '입력'), r.input == null ? tr('chưa rõ', '알 수 없음') : loc(r.input!)),
          _kv(tr('Phát ra', '출력'), r.output == null ? tr('chưa rõ', '알 수 없음') : loc(r.output!)),
          if (r.running && !r.bluetooth)
            Padding(
              padding: const EdgeInsets.only(top: Gap.sm),
              child: Notice(level: NoticeLevel.warning, dense: true, title: tr('Không thấy tai nghe Bluetooth', '블루투스 이어폰이 보이지 않아요')),
            ),
          const SizedBox(height: Gap.sm),
          Text(tr('Thiết bị có thể dùng (Android ${r.sdk}):', '사용할 수 있는 기기 (Android ${r.sdk}):'), style: const TextStyle(fontWeight: FontWeight.w600)),
          if (r.devices.isEmpty)
            Text(tr('Không có thiết bị nào – kiểm tra tai nghe đã bật "Cuộc gọi" trong cài đặt Bluetooth', '기기가 없어요. 블루투스 설정에서 이어폰의 "통화"가 켜져 있는지 확인하세요'),
                style: TextStyle(color: cs.onSurfaceVariant)),
          for (final d in r.devices)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              selected: d['selected'] == true,
              leading: Icon(d['selected'] == true ? Icons.radio_button_checked : Icons.radio_button_unchecked),
              title: Text(loc('${d['name']}'), style: const TextStyle(fontSize: 14.5)),
              trailing: d['bluetooth'] == true ? const Icon(Icons.bluetooth) : null,
              onTap: () => s.selectAudioDevice((d['id'] as num?)?.toInt()),
            ),
          Wrap(
            spacing: Gap.sm,
            children: [
              OutlinedButton.icon(
                onPressed: s.reselectAudio,
                icon: const Icon(Icons.refresh),
                label: Text(tr('Tìm lại tai nghe', '이어폰 다시 찾기')),
              ),
              TextButton(onPressed: () => s.selectAudioDevice(null), child: Text(tr('Tự động', '자동'))),
            ],
          ),
        ]),
        // ---------------- chất lượng micro
        SectionHeader(icon: Icons.graphic_eq, title: tr('Chất lượng micro', '마이크 품질')),
        _card([
          _kv(tr('Micro máy này', '이 휴대폰 마이크'), _bandText(s.myBandwidth)),
          if (s.isHost) _kv(tr('Micro máy khách', '게스트 마이크'), _bandText(s.guestBandwidth)),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(tr('Thu âm kiểu "nhận dạng" (âm thanh gốc)', '"인식용" 녹음 (원본 소리)')),
            subtitle: Text(tr('Thường nhận dạng chính xác hơn khi không quá ồn. Tắt = kiểu đàm thoại '
                '(lọc ồn, khử vọng). Lưu riêng trên máy này.', '너무 시끄럽지 않으면 보통 더 정확해요. 끄면 통화 방식 (소음·울림 제거). 이 휴대폰에만 저장돼요.')),
            value: s.audioSource == 'recognition',
            onChanged: (v) => s.setAudioSource(v ? 'recognition' : 'communication'),
          ),
          OutlinedButton.icon(
            onPressed: () => saveClipAndAsk(context, s),
            icon: const Icon(Icons.save_alt),
            label: Text(tr('Lưu ${LinkSession.clipSeconds} giây vừa nói', '최근 ${LinkSession.clipSeconds}초 저장')),
          ),
          if (s.lastSampleInfo != null)
            Padding(
              padding: const EdgeInsets.only(top: Gap.xs),
              child: Text(loc(s.lastSampleInfo!), style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant)),
            ),
        ]),
        // ---------------- báo lỗi
        SectionHeader(icon: Icons.notifications_active_outlined, title: tr('Báo lỗi vào tai nghe', '이어폰으로 오류 알림')),
        _card([
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(tr('Có lỗi thì bíp vào tai nghe và rung máy', '오류가 나면 이어폰으로 삐 소리와 진동')),
            subtitle: Text(tr('Mất kết nối, mất internet, sóng yếu, micro bị chiếm… Mỗi lỗi báo một lần. '
                'Lưu riêng trên máy này.${s.errorAlerter.alerts > 0 ? ' Đã báo ${s.errorAlerter.alerts} lần.' : ''}', '연결 끊김, 인터넷 끊김, 약한 신호, 마이크 사용 중… 오류마다 한 번씩 알려요. 이 휴대폰에만 저장돼요.${s.errorAlerter.alerts > 0 ? ' ${s.errorAlerter.alerts}번 알림.' : ''}')),
            value: s.errorAlertEnabled,
            onChanged: s.setErrorAlertEnabled,
          ),
          TextButton.icon(
            onPressed: s.testErrorAlert,
            icon: const Icon(Icons.vibration),
            label: Text(tr('Thử tiếng báo lỗi', '오류 알림음 테스트')),
          ),
        ]),
        // ---------------- kết nối
        SectionHeader(icon: Icons.wifi, title: tr('Kết nối hai máy', '두 기기 연결')),
        _card([
          _kv(tr('Trạng thái', '상태'), '${_stateText[s.state] ?? s.state}${s.peerAddress == null ? '' : ' (${s.peerAddress})'}'),
          _kv(tr('Cách nối', '연결 방식'), s.tetherMode ? tr('Điểm phát di động "${s.pairing?.ssid ?? ''}"', '모바일 핫스팟 "${s.pairing?.ssid ?? ''}"') : tr('điểm phát riêng của app', '앱 자체 핫스팟')),
          _kv(tr('Độ trễ khứ hồi', '왕복 지연'), '${s.rttMs ?? '…'} ms • Ping ${s.pongsReceived} / ${s.pingsSent}'),
          _kv(tr('Âm thanh', '음성'),
              tr('gửi ${s.sentAudio} • nhận ${rec.received} • mất ${rec.lost}',
                  '보냄 ${s.sentAudio} • 받음 ${rec.received} • 손실 ${rec.lost}')),
          _kv(
              tr('Nối lại', '재연결'),
              '${s.reconnects} • ${tr('do kẹt', '멈춤')}: ${s.stallResets}'
                  '${s.isHost ? ' • ${tr('bật lại điểm phát', '핫스팟 재시작')}: ${s.hotspotRestarts}' : ''}'),
          _kv(tr('Micro tự mở lại', '마이크 자동 재시작'), tr('${r.restarts} lần', '${r.restarts}회')),
          if (s.isHost && s.staApConcurrency != null)
            _kv(tr('Wi-Fi + điểm phát', 'Wi-Fi + 핫스팟'),
                s.staApConcurrency! ? tr('có', '가능') : tr('KHÔNG (cần 4G/5G cho internet)', '불가 (인터넷에 4G/5G 필요)')),
          _kv(
              tr('Pin', '배터리'),
              '${s.health.level == null ? tr('chưa rõ', '알 수 없음') : '${s.health.level}%'}'
                  '${s.health.charging ? ' (${tr('đang sạc', '충전 중')})' : ''}'
                  ' · ${s.health.tempC?.toStringAsFixed(1) ?? '?'}°C · ${tr('mức nóng', '발열 단계')} ${s.health.thermal}'),
        ]),
        // ---------------- dịch (máy chủ)
        if (p != null) ...[
          SectionHeader(icon: Icons.translate, title: tr('Nhận dạng & dịch', '음성 인식과 번역')),
          _card([
            _kv(tr('Gửi Soniox', 'Soniox 전송'), '${(p.sonioxBytes / 1e6).toStringAsFixed(1)} MB'),
            _kv(
                'Internet',
                '${p.internetOk ? tr('có', '연결됨') : tr('MẤT', '끊김')}'
                    '${s.networkType == null ? '' : ' · ${s.networkType == 'wifi' ? 'Wi-Fi' : s.networkType == 'cellular' ? tr('dữ liệu di động', '모바일 데이터') : s.networkType}'}'
                    '${s.networkChanges > 0 ? ' · ${tr('đổi mạng ${s.networkChanges} lần, chuyển Soniox không ngắt ${p.sonioxHandovers} lần', '네트워크 변경 ${s.networkChanges}회, Soniox 무중단 전환 ${p.sonioxHandovers}회')}' : ''}'),
            _kv(
                tr('Tự nghỉ', '자동 쉬기'),
                '${p.autoSleepAfter == null ? tr('tắt', '꺼짐') : tr('sau ${p.autoSleepAfter!.inMinutes} phút', '${p.autoSleepAfter!.inMinutes}분 후')}'
                    '${p.sleeping ? ' · ${tr('ĐANG NGHỈ', '쉬는 중')}' : ''}'
                    '${p.sleeps > 0 ? ' · ${tr('đã nghỉ ${p.sleeps} lần', '${p.sleeps}회 쉼')}' : ''}'),
            _kv(tr('Soniox (tôi)', 'Soniox (나)'), '${p.sttStatus['host']}'),
            _kv(tr('Soniox (đối tác)', 'Soniox (상대방)'), '${p.sttStatus['guest']}'),
            _kv(tr('Model chính', '기본 모델'), '${s.settings?.primaryProvider} · ${s.settings?.primaryLabel}'),
            _kv(
                tr('Model dự phòng', '예비 모델'),
                s.settings?.fallbackUsable == true
                    ? '${s.settings?.fallbackProvider} · ${s.settings?.fallbackModel}'
                    : tr('không dùng', '사용 안 함')),
          ]),
        ],
        // ---------------- nhật ký
        SectionHeader(icon: Icons.receipt_long_outlined, title: tr('Nhật ký sự kiện', '이벤트 기록'), subtitle: tr('Mới nhất ở trên', '최신이 위 (내용은 베트남어)')),
        if (s.eventFileName != null)
          Padding(
            padding: const EdgeInsets.only(top: Gap.xs),
            child: Text(tr('Đang ghi vào Android/data/com.kovi.kovi_talk/files/logs/${s.eventFileName}', '기록 위치: Android/data/com.kovi.kovi_talk/files/logs/${s.eventFileName}'),
                style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
          ),
        const SizedBox(height: Gap.sm),
        _card([
          if (s.events.isEmpty) Text(tr('Chưa có sự kiện', '이벤트 없음'), style: TextStyle(color: cs.onSurfaceVariant)),
          for (final e in s.events.reversed.take(20))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Text(e, style: const TextStyle(fontSize: 12.5, height: 1.35)),
            ),
        ]),
        // ---------------- công cụ thử
        SectionHeader(
            icon: Icons.science_outlined, title: tr('Công cụ kiểm tra', '점검 도구'), subtitle: tr('Chỉ dùng khi thử đường truyền', '전송을 시험할 때만 사용하세요')),
        _card([
          if (s.isHost)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(tr('Hiện câu bị bỏ qua (tiếng người kia lọt micro, tiếng vọng)', '건너뛴 문장 보기 (상대방 목소리, 울림)')),
              subtitle: Text(tr('Chỉ để kiểm tra – các câu này không được dịch', '점검용 – 이 문장들은 번역되지 않아요')),
              value: s.showIgnored,
              onChanged: s.setShowIgnored,
            ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(tr('Gửi tiếng micro thô sang máy kia', '원본 마이크 소리를 상대 기기로 보내기')),
            value: s.sendMic,
            onChanged: s.isHost ? s.setSendMic : null,
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(tr('Phát tiếng thô nhận được', '받은 원본 소리 재생')),
            value: s.playIncoming,
            onChanged: s.setPlayIncoming,
          ),
        ]),
      ],
    );
  }
}

/// Nút bật/tắt trong bảng điều khiển: biểu tượng + chữ, đang bật thì tô nền.
class _DockToggle extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _DockToggle({required this.icon, required this.label, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final fg = selected ? cs.onSecondaryContainer : cs.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Semantics(
        button: true,
        toggled: selected,
        label: label,
        excludeSemantics: true,
        onTap: onTap,
        child: Material(
          color: selected ? cs.secondaryContainer : Colors.transparent,
          borderRadius: BorderRadius.circular(Radii.md),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 56),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: Gap.xs + 2, horizontal: Gap.xs),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(icon, color: fg, size: 24),
                    const SizedBox(height: 2),
                    Text(label,
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: fg)),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Chọn giọng đọc bản dịch: nghe thử rồi chọn (Android không cho biết giọng nam hay nữ).
class VoicePicker extends StatefulWidget {
  final LinkSession session;

  const VoicePicker({super.key, required this.session});

  @override
  State<VoicePicker> createState() => _VoicePickerState();
}

class _VoicePickerState extends State<VoicePicker> {
  List<Map<Object?, Object?>>? _voices;
  String? _selected;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final list = await widget.session.voices();
      if (!mounted) return;
      setState(() {
        _voices = list;
        for (final v in list) {
          if (v['selected'] == true) _selected = '${v['name']}';
        }
      });
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final voices = _voices;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.session.listenLanguage == 'vi'
                ? tr('Giọng đọc bản dịch (tiếng Việt)', '번역을 읽는 목소리 (베트남어)')
                : tr('Giọng đọc bản dịch (tiếng Hàn)', '번역을 읽는 목소리 (한국어)'),
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 20)),
            const SizedBox(height: 4),
            Text(tr('Bấm từng giọng để nghe thử, giọng được chọn sẽ được lưu lại. '
                'Giọng "cần mạng" chỉ đọc được khi máy có internet – nên chọn giọng chạy trên máy.', '눌러서 들어 보고 고르세요. 고른 목소리는 저장돼요. "인터넷 필요" 목소리는 인터넷이 될 때만 읽을 수 있어요.')),
            const SizedBox(height: 8),
            if (_error != null) Text(loc(_error!), style: TextStyle(color: Theme.of(context).colorScheme.error)),
            if (voices == null && _error == null) const LinearProgressIndicator(),
            if (voices != null && voices.isEmpty)
              Text(tr('Chưa có giọng nào – tải giọng trong Cài đặt → Chuyển văn bản thành giọng nói.', '설치된 목소리가 없어요. 설정 → 글자 읽어주기(TTS)에서 받으세요.')),
            if (voices != null)
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (var i = 0; i < voices.length; i++)
                      ListTile(
                        selected: _selected == '${voices[i]['name']}',
                        leading: Icon(_selected == '${voices[i]['name']}' ? Icons.radio_button_checked : Icons.radio_button_unchecked),
                        title: Text('${tr('Giọng', '목소리')} ${i + 1}${voices[i]['network'] == true ? tr(' (cần mạng)', ' (인터넷 필요)') : ''}'),
                        subtitle: Text('${voices[i]['name']}', style: const TextStyle(fontSize: 12)),
                        trailing: const Icon(Icons.play_circle_outline),
                        onTap: () async {
                          final name = '${voices[i]['name']}';
                          setState(() => _selected = name);
                          await widget.session.chooseVoice(name);
                        },
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
