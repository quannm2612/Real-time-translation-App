import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../audio/audio_tools.dart';
import '../link/link_session.dart';
import '../link/protocol.dart' show PairingInfo;
import '../native/native_bridge.dart';
import '../pipeline/caption.dart';
import '../ui/kovi_theme.dart';
import '../ui/widgets.dart';
import 'scan_screen.dart';
import 'send_log.dart';

/// Màn hình hội thoại. Máy chủ hiển thị tiếng Việt là chính, máy khách hiển thị tiếng Hàn là chính.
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

  bool get _ko => !s.isHost; // máy khách: chữ giao diện tiếng Hàn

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
      content: Text(_ko ? '상대방이 통역을 끝냈어요.' : 'Máy kia đã kết thúc phiên dịch.'),
      duration: const Duration(seconds: 6),
    ));
  }

  Future<void> _confirmClose() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.stop_circle_outlined),
        title: Text(_ko ? '통역을 끝낼까요?' : 'Kết thúc phiên dịch?'),
        content: Text(_ko
            ? '두 기기의 연결이 끊어져요.'
            : 'Hai máy sẽ ngắt kết nối.\nMuốn để app chạy nền thì bấm Home hoặc Back thay vì kết thúc.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: Text(_ko ? '취소' : 'Hủy')),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
              foregroundColor: Theme.of(ctx).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(_ko ? '끝내기' : 'Kết thúc'),
          ),
        ],
      ),
    );
    if (ok == true) _close();
  }

  static const Map<String, String> _stateText = {
    'starting': 'Đang khởi động…',
    'starting_hotspot': 'Đang bật điểm phát Wi-Fi…',
    'tether_off': 'Điểm phát di động đang tắt',
    'tether_setup': 'Chưa cài Điểm phát di động',
    'hotspot_failed': 'Không bật được điểm phát Wi-Fi',
    'hotspot_stopped': 'Điểm phát Wi-Fi đã tắt',
    'waiting': 'Đang chờ máy khách quét mã…',
    'joining_wifi': 'Đang vào Wi-Fi của máy chủ…',
    'wifi_unavailable': 'Chưa vào được Wi-Fi của máy chủ',
    'wifi_lost': 'Mất Wi-Fi – đang vào lại…',
    'connecting': 'Đang nối tới máy chủ…',
    'connected': 'Đã kết nối',
    'error': 'Lỗi',
  };

  /// Máy khách (người Hàn cầm): trạng thái bằng tiếng Hàn.
  static const Map<String, String> _stateTextKo = {
    'starting': '시작하는 중…',
    'joining_wifi': '호스트 Wi-Fi에 연결하는 중…',
    'wifi_unavailable': '호스트 Wi-Fi에 연결하지 못했어요',
    'wifi_lost': 'Wi-Fi가 끊겼어요 – 다시 연결하는 중…',
    'connecting': '호스트에 연결하는 중…',
    'connected': '연결됨',
    'error': '오류',
  };

  static const Set<String> _errorStates = {
    'hotspot_failed',
    'hotspot_stopped',
    'wifi_unavailable',
    'error',
    'tether_off',
    'tether_setup',
  };

  String get _stateLabel => (_ko ? _stateTextKo[s.state] : null) ?? _stateText[s.state] ?? s.state;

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
            tooltip: _ko ? '더보기' : 'Thêm',
            icon: const Icon(Icons.more_vert),
            onSelected: (v) {
              switch (v) {
                case 'voice':
                  _openVoicePicker();
                case 'diag':
                  _openDiagnostics();
                case 'log':
                  showSendLogDialog(context, session: s);
              }
            },
            itemBuilder: (_) => [
              _menuItem('voice', Icons.record_voice_over_outlined, _ko ? '목소리 선택' : 'Chọn giọng đọc'),
              _menuItem('diag', Icons.tune, _ko ? '진단' : 'Chẩn đoán'),
              _menuItem('log', Icons.bug_report_outlined, _ko ? '오류 기록 보내기' : 'Gửi nhật ký lỗi'),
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
              label: Text(_ko ? '끝내기' : 'Kết thúc'),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          if (!s.connected && !pairingView) _connectionNotice(captions.isNotEmpty),
          if (notices.isNotEmpty) _noticeArea(notices),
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
        child: Row(children: [Icon(icon, size: 22), const SizedBox(width: Gap.md), Text(text)]),
      );

  // ------------------------------------------------------------------ trạng thái kết nối

  Widget _statusPill() {
    if (s.connected) {
      final rtt = s.rttMs == null ? '' : ' · ${s.rttMs} ms';
      return StatusPill(level: NoticeLevel.success, text: '${_ko ? '연결됨' : 'Đã kết nối'}$rtt');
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
      if (!s.isHost) NoticeAction(_ko ? 'QR 다시 스캔' : 'Quét lại mã', _rescan, primary: true),
      if (s.isHost && s.state == 'hotspot_failed') NoticeAction('Thử lại', s.retryHotspot, primary: true),
      if (s.isHost && s.state == 'tether_off') NoticeAction('Bật điểm phát', s.openTetherSettings, primary: true),
      if (s.isHost && s.pairing != null && hasConversation) NoticeAction('Hiện mã QR', _openQrSheet),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(Gap.md, Gap.sm, Gap.md, 0),
      child: Notice(
        level: isError ? NoticeLevel.error : NoticeLevel.warning,
        icon: isError ? Icons.wifi_off_rounded : Icons.sync_rounded,
        title: _stateLabel,
        body: s.message,
        actions: actions,
      ),
    );
  }

  // ------------------------------------------------------------------ thông báo

  /// [full] = trong bảng "Xem thêm": hiện đủ chữ. Trên màn hình hội thoại: lỗi dài rút gọn 2 dòng, bấm để xem đủ.
  /// Lỗi trùng nhau (ví dụ cùng lỗi Soniox cho cả hai micro) chỉ hiện một lần.
  List<Widget> _notices({bool full = false}) => [
        for (final w in s.warnings.toSet())
          Notice(
            level: NoticeLevel.error,
            dense: true,
            title: w,
            maxLines: full ? null : 2,
            onTap: full ? null : _openAllNotices,
          ),
        if (!s.isHost && s.otherWifiWarning)
          Notice(
            level: NoticeLevel.warning,
            icon: Icons.wifi_find,
            title: _ko ? '다른 Wi-Fi에 연결되어 있어요' : 'Máy này đang nối một Wi-Fi khác có internet',
            body: _ko
                ? '연결이 끊길 수 있어요. 그 Wi-Fi 연결을 해제해 주세요.'
                : 'Samsung có thể tự kéo về mạng đó làm mất kết nối. Hãy ngắt mạng đó (giữ Wi-Fi bật) và tắt '
                    '"Wi-Fi thông minh → Chuyển sang dữ liệu di động".',
            actions: [
              NoticeAction(_ko ? 'Wi-Fi 설정' : 'Mở cài đặt Wi-Fi', () {
                NativeBridge.openWifiSettings();
                setState(() => s.otherWifiWarning = false);
              }),
            ],
          ),
        if (!s.isHost && s.tetherMode && s.wifiSettingsHint && !s.connected)
          Notice(
            level: NoticeLevel.warning,
            icon: Icons.wifi_find,
            title: _ko ? '호스트 Wi-Fi: ${s.pairing?.ssid ?? ''}' : 'Wi-Fi của máy chủ: ${s.pairing?.ssid ?? ''}',
            body: _ko
                ? '자동으로 연결되지 않으면 Wi-Fi를 저장하거나 직접 선택하세요.'
                : 'Chưa tự vào được: lưu mạng này hoặc chọn tay trong cài đặt Wi-Fi.',
            actions: [
              NoticeAction(_ko ? 'Wi-Fi 저장' : 'Lưu Wi-Fi', s.saveHostWifi, primary: true),
              NoticeAction(_ko ? 'Wi-Fi 설정' : 'Cài đặt Wi-Fi', () => NativeBridge.openWifiSettings()),
            ],
          ),
        if (s.route.running && !s.route.bluetooth)
          Notice(
            level: NoticeLevel.warning,
            icon: Icons.headset_off,
            dense: true,
            title: _ko ? '블루투스 이어폰을 찾지 못했어요' : 'Chưa dùng được tai nghe Bluetooth',
            body: _ko ? '휴대폰 마이크와 스피커를 쓰는 중이에요.' : 'Đang dùng micro / loa điện thoại.',
            actions: [
              NoticeAction(_ko ? '다시 찾기' : 'Tìm lại', () {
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
                label: Text(_ko ? '알림 $more개 더 보기' : 'Xem thêm $more thông báo'),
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
                Text(_ko ? '알림' : 'Thông báo', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
                const SizedBox(height: Gap.md),
                if (all.isEmpty) Text(_ko ? '알림이 없어요.' : 'Không còn thông báo nào.'),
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
        Text('Mời đối tác tham gia',
            textAlign: TextAlign.center, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: cs.onSurface)),
        const SizedBox(height: Gap.sm),
        Text('Trên máy đối tác: mở KoVi Talk → bấm "Tham gia" → quét mã này',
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
            label: 'Mã QR để máy đối tác quét',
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
                    ? 'Điểm phát di động: ${p.ssid} • ${s.tetherIp ?? 'đang tắt'}:${p.port}'
                    : 'Wi-Fi: ${p.ssid} • ${p.hostIp ?? 'chưa rõ IP'}:${p.port}',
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
      if (s.state == 'hotspot_failed') NoticeAction('Thử lại', s.retryHotspot, primary: true),
      if (s.state == 'tether_off') NoticeAction('Bật điểm phát', s.openTetherSettings, primary: true),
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
                  body: s.message,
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
                        body: s.message,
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
        ? (_ko ? '대화를 시작하세요' : 'Bắt đầu nói chuyện')
        : (_ko ? '연결을 기다리는 중…' : 'Đang chờ kết nối…');
    final body = s.connected
        ? (_ko
            ? '한국어로 자연스럽게 말씀하세요.\n번역은 여기에 표시되고 상대방 이어폰으로 전달돼요.'
            : 'Cứ nói tự nhiên bằng tiếng Việt.\nBản dịch hiện ở đây và được đọc vào tai nghe của đối tác.')
        : (_ko ? '연결되면 대화가 여기에 표시돼요.' : 'Hội thoại sẽ hiện ở đây khi hai máy đã nối.');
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
                label: Text(_ko ? '최신 대화' : 'Câu mới nhất'),
              ),
            ),
          ),
      ],
    );
  }

  String _who(bool mine) => _ko ? (mine ? '나' : '상대방') : (mine ? 'Bạn' : 'Đối tác');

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
        'echo' => 'bỏ qua – tiếng bản dịch vọng lại',
        'crosstalk' => 'bỏ qua – tiếng người kia lọt vào micro',
        'noise' => 'bỏ qua – không có chữ',
        _ => 'không dịch – ${_langName(c.sourceLang)}',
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
                    Text(_ko ? '읽는 중' : 'đang đọc',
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
                _flag(Icons.error_outline, _ko ? '번역 실패' : 'Chưa dịch được: ${c.error ?? ''}', cs.error),
              if (numberWarn)
                _flag(Icons.pin_outlined, _ko ? '숫자를 확인하세요' : 'Con số có thể không khớp – kiểm tra lại', k.warning),
              if (c.flags.contains('incomplete'))
                _flag(Icons.more_horiz, _ko ? '문장 미완성' : 'Chưa trọn câu', muted),
              if (s.isHost && c.isFinal && latency != null)
                Padding(
                  padding: const EdgeInsets.only(top: Gap.xs),
                  child: Text(
                    '${(latency / 1000).toStringAsFixed(1)} s · ${c.modelName ?? ''}${c.usedFallback ? ' (dự phòng)' : ''}',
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
                  Text('${_who(mine)} · ${_ko ? '말하는 중…' : 'đang nói…'}',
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
                                _ko
                                    ? '상대방이 번역을 듣고 있어요 – 다 들은 뒤에 말씀하세요'
                                    : 'Đối tác đang nghe bản dịch – chờ nghe xong rồi nói tiếp',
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
                          label: s.paused ? 'Tiếp tục' : 'Tạm dừng',
                          selected: s.paused,
                          onTap: () => s.setPaused(!s.paused),
                        ),
                      ),
                    Expanded(
                      child: _DockToggle(
                        icon: s.speakEnabled ? Icons.volume_up_rounded : Icons.volume_off_rounded,
                        label: _ko ? '번역 읽기' : 'Đọc bản dịch',
                        selected: s.speakEnabled,
                        onTap: () => s.setSpeakEnabled(!s.speakEnabled),
                      ),
                    ),
                    Expanded(
                      child: _DockToggle(
                        icon: Icons.touch_app_outlined,
                        label: _ko ? '눌러서 말하기' : 'Giữ để nói',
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
                  Text(_ko ? '일시 정지' : 'Đang tạm dừng',
                      style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15, color: k.onInfoContainer)),
                  Text(
                    s.isHost
                        ? 'Micro hai máy đã tắt, không dịch. Hai máy vẫn nối với nhau.'
                        : '상대방이 다시 시작하면 자동으로 이어져요.',
                    style: TextStyle(fontSize: 13, color: k.onInfoContainer),
                  ),
                ],
              ),
            ),
            if (s.isHost)
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: k.info, foregroundColor: k.infoContainer),
                onPressed: () => s.setPaused(false),
                child: const Text('Tiếp tục'),
              ),
          ],
        ),
      );
    }
    if (s.pushToTalk) {
      final pressed = s.pressed;
      return Semantics(
        button: true,
        label: _ko ? '길게 눌러 말하기' : 'Giữ nút này để nói',
        child: Listener(
          onPointerDown: (_) => s.pressToTalk(),
          onPointerUp: (_) => s.releaseToTalk(),
          onPointerCancel: (_) => s.releaseToTalk(),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            height: 64,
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
                Text(
                  pressed
                      ? (_ko ? '말하는 중… 놓으면 번역' : 'Đang nói… buông tay để dịch')
                      : (_ko ? '길게 눌러 말하기' : 'Giữ nút này để nói'),
                  style: TextStyle(
                    color: pressed ? cs.onError : cs.onPrimary,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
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
      height: 64,
      padding: const EdgeInsets.symmetric(horizontal: Gap.lg),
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
                  _ko ? '듣는 중 – 자연스럽게 말씀하세요' : 'Đang nghe – cứ nói tự nhiên',
                  maxLines: 1,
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
                    semanticsLabel: _ko ? '마이크 음량' : 'Mức âm micro',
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
    if (narrow == null) return 'đang đo… (nói liên tục khoảng 3 giây)';
    final pct = ((m.ratio ?? 0) * 100).toStringAsFixed(2);
    return narrow
        ? 'BĂNG HẸP 8 kHz ($pct%) – tai nghe thu kiểu cuộc gọi đời cũ, dễ nhận dạng sai'
        : 'băng rộng 16 kHz ($pct%) – tốt';
  }

  static String _langName(String code) => switch (code) {
        'vi' => 'tiếng Việt',
        'ko' => 'tiếng Hàn',
        'en' => 'tiếng Anh',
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
        const Text('Chẩn đoán', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 22)),
        const SizedBox(height: Gap.md),
        // Việc hay cần nhất khi có sự cố: gửi nhật ký cho người hỗ trợ → để ngay trên cùng
        FilledButton.tonalIcon(
          onPressed: () => showSendLogDialog(context, session: s),
          icon: const Icon(Icons.bug_report_outlined),
          label: const Text('Gửi nhật ký lỗi (một file)'),
        ),
        // ---------------- tai nghe
        const SectionHeader(icon: Icons.headset_mic_outlined, title: 'Tai nghe & micro'),
        _card([
          _kv('Thu từ', r.input ?? 'chưa rõ'),
          _kv('Phát ra', r.output ?? 'chưa rõ'),
          if (r.running && !r.bluetooth)
            const Padding(
              padding: EdgeInsets.only(top: Gap.sm),
              child: Notice(level: NoticeLevel.warning, dense: true, title: 'Không thấy tai nghe Bluetooth'),
            ),
          const SizedBox(height: Gap.sm),
          Text('Thiết bị có thể dùng (Android ${r.sdk}):', style: const TextStyle(fontWeight: FontWeight.w600)),
          if (r.devices.isEmpty)
            Text('Không có thiết bị nào – kiểm tra tai nghe đã bật "Cuộc gọi" trong cài đặt Bluetooth',
                style: TextStyle(color: cs.onSurfaceVariant)),
          for (final d in r.devices)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              selected: d['selected'] == true,
              leading: Icon(d['selected'] == true ? Icons.radio_button_checked : Icons.radio_button_unchecked),
              title: Text('${d['name']}', style: const TextStyle(fontSize: 14.5)),
              trailing: d['bluetooth'] == true ? const Icon(Icons.bluetooth) : null,
              onTap: () => s.selectAudioDevice((d['id'] as num?)?.toInt()),
            ),
          Wrap(
            spacing: Gap.sm,
            children: [
              OutlinedButton.icon(
                onPressed: s.reselectAudio,
                icon: const Icon(Icons.refresh),
                label: const Text('Tìm lại tai nghe'),
              ),
              TextButton(onPressed: () => s.selectAudioDevice(null), child: const Text('Tự động')),
            ],
          ),
        ]),
        // ---------------- chất lượng micro
        const SectionHeader(icon: Icons.graphic_eq, title: 'Chất lượng micro'),
        _card([
          _kv('Micro máy này', _bandText(s.myBandwidth)),
          if (s.isHost) _kv('Micro máy khách', _bandText(s.guestBandwidth)),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Thu âm kiểu "nhận dạng" (âm thanh gốc)'),
            subtitle: const Text('Thường nhận dạng chính xác hơn khi không quá ồn. Tắt = kiểu đàm thoại '
                '(lọc ồn, khử vọng). Lưu riêng trên máy này.'),
            value: s.audioSource == 'recognition',
            onChanged: (v) => s.setAudioSource(v ? 'recognition' : 'communication'),
          ),
          OutlinedButton.icon(
            onPressed: s.saveRecentAudio,
            icon: const Icon(Icons.save_alt),
            label: const Text('Lưu 15 giây âm thanh gần nhất (WAV)'),
          ),
          if (s.lastSampleInfo != null)
            Padding(
              padding: const EdgeInsets.only(top: Gap.xs),
              child: Text(s.lastSampleInfo!, style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant)),
            ),
        ]),
        // ---------------- báo lỗi
        const SectionHeader(icon: Icons.notifications_active_outlined, title: 'Báo lỗi vào tai nghe'),
        _card([
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Có lỗi thì bíp vào tai nghe và rung máy'),
            subtitle: Text('Mất kết nối, mất internet, sóng yếu, micro bị chiếm… Mỗi lỗi báo một lần. '
                'Lưu riêng trên máy này.${s.errorAlerter.alerts > 0 ? ' Đã báo ${s.errorAlerter.alerts} lần.' : ''}'),
            value: s.errorAlertEnabled,
            onChanged: s.setErrorAlertEnabled,
          ),
          TextButton.icon(
            onPressed: s.testErrorAlert,
            icon: const Icon(Icons.vibration),
            label: const Text('Thử tiếng báo lỗi'),
          ),
        ]),
        // ---------------- kết nối
        const SectionHeader(icon: Icons.wifi, title: 'Kết nối hai máy'),
        _card([
          _kv('Trạng thái', '${_stateText[s.state] ?? s.state}${s.peerAddress == null ? '' : ' (${s.peerAddress})'}'),
          _kv('Cách nối', s.tetherMode ? 'Điểm phát di động "${s.pairing?.ssid ?? ''}"' : 'điểm phát riêng của app'),
          _kv('Độ trễ khứ hồi', '${s.rttMs ?? '…'} ms • Ping nhận ${s.pongsReceived} / gửi ${s.pingsSent}'),
          _kv('Âm thanh', 'gửi ${s.sentAudio} • nhận ${rec.received} • mất ${rec.lost}'),
          _kv('Nối lại',
              '${s.reconnects} • do kẹt: ${s.stallResets}${s.isHost ? ' • bật lại điểm phát: ${s.hotspotRestarts}' : ''}'),
          _kv('Micro tự mở lại', '${r.restarts} lần'),
          if (s.isHost && s.staApConcurrency != null)
            _kv('Wi-Fi + điểm phát', s.staApConcurrency! ? 'có' : 'KHÔNG (cần 4G/5G cho internet)'),
          _kv('Pin',
              '${s.health.level == null ? 'chưa rõ' : '${s.health.level}%'}${s.health.charging ? ' (đang sạc)' : ''}'
                  ' · ${s.health.tempC?.toStringAsFixed(1) ?? '?'}°C · mức nóng ${s.health.thermal}'),
        ]),
        // ---------------- dịch (máy chủ)
        if (p != null) ...[
          const SectionHeader(icon: Icons.translate, title: 'Nhận dạng & dịch'),
          _card([
            _kv('Gửi Soniox', '${(p.sonioxBytes / 1e6).toStringAsFixed(1)} MB'),
            _kv(
                'Internet',
                '${p.internetOk ? 'có' : 'MẤT'}'
                    '${s.networkType == null ? '' : ' qua ${s.networkType == 'wifi' ? 'Wi-Fi' : s.networkType == 'cellular' ? 'dữ liệu di động' : s.networkType}'}'
                    '${s.networkChanges > 0 ? ' · đổi mạng ${s.networkChanges} lần, chuyển Soniox không ngắt ${p.sonioxHandovers} lần' : ''}'),
            _kv(
                'Tự nghỉ',
                '${p.autoSleepAfter == null ? 'tắt' : 'sau ${p.autoSleepAfter!.inMinutes} phút'}'
                    '${p.sleeping ? ' · ĐANG NGHỈ' : ''}${p.sleeps > 0 ? ' · đã nghỉ ${p.sleeps} lần' : ''}'),
            _kv('Soniox (tôi)', '${p.sttStatus['host']}'),
            _kv('Soniox (đối tác)', '${p.sttStatus['guest']}'),
            _kv('Model chính', '${s.settings?.primaryProvider} · ${s.settings?.primaryModel}'),
            _kv(
                'Model dự phòng',
                s.settings?.fallbackUsable == true
                    ? '${s.settings?.fallbackProvider} · ${s.settings?.fallbackModel}'
                    : 'không dùng'),
          ]),
        ],
        // ---------------- nhật ký
        const SectionHeader(icon: Icons.receipt_long_outlined, title: 'Nhật ký sự kiện', subtitle: 'Mới nhất ở trên'),
        if (s.eventFileName != null)
          Padding(
            padding: const EdgeInsets.only(top: Gap.xs),
            child: Text('Đang ghi vào Android/data/com.kovi.kovi_talk/files/logs/${s.eventFileName}',
                style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
          ),
        const SizedBox(height: Gap.sm),
        _card([
          if (s.events.isEmpty) Text('Chưa có sự kiện', style: TextStyle(color: cs.onSurfaceVariant)),
          for (final e in s.events.reversed.take(20))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Text(e, style: const TextStyle(fontSize: 12.5, height: 1.35)),
            ),
        ]),
        // ---------------- công cụ thử
        const SectionHeader(
            icon: Icons.science_outlined, title: 'Công cụ kiểm tra', subtitle: 'Chỉ dùng khi thử đường truyền'),
        _card([
          if (s.isHost)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Hiện câu bị bỏ qua (tiếng người kia lọt micro, tiếng vọng)'),
              subtitle: const Text('Chỉ để kiểm tra – các câu này không được dịch'),
              value: s.showIgnored,
              onChanged: s.setShowIgnored,
            ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Gửi tiếng micro thô sang máy kia'),
            value: s.sendMic,
            onChanged: s.isHost ? s.setSendMic : null,
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Phát tiếng thô nhận được'),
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
                        maxLines: 1,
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

  bool get _ko => !widget.session.isHost;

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
            Text(_ko ? '번역을 읽는 목소리' : 'Giọng đọc bản dịch (${widget.session.listenLanguage == 'vi' ? 'tiếng Việt' : 'tiếng Hàn'})',
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 20)),
            const SizedBox(height: 4),
            Text(_ko ? '눌러서 들어 보고 고르세요.' : 'Bấm từng giọng để nghe thử, giọng được chọn sẽ được lưu lại. '
                'Giọng "cần mạng" chỉ đọc được khi máy có internet – nên chọn giọng chạy trên máy.'),
            const SizedBox(height: 8),
            if (_error != null) Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            if (voices == null && _error == null) const LinearProgressIndicator(),
            if (voices != null && voices.isEmpty)
              Text(_ko ? '설치된 목소리가 없어요.' : 'Chưa có giọng nào – tải giọng trong Cài đặt → Chuyển văn bản thành giọng nói.'),
            if (voices != null)
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (var i = 0; i < voices.length; i++)
                      ListTile(
                        selected: _selected == '${voices[i]['name']}',
                        leading: Icon(_selected == '${voices[i]['name']}' ? Icons.radio_button_checked : Icons.radio_button_unchecked),
                        title: Text('${_ko ? '목소리' : 'Giọng'} ${i + 1}${voices[i]['network'] == true ? (_ko ? ' (인터넷 필요)' : ' (cần mạng)') : ''}'),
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
