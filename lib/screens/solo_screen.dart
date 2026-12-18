import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/l10n.dart';
import '../link/solo_session.dart';
import '../pipeline/caption.dart';
import '../ui/kovi_theme.dart';
import '../ui/widgets.dart';

/// Màn hình một máy: hai người ngồi đối diện, điện thoại đặt giữa.
///
/// Nửa dưới của chủ máy (tiếng Việt), nửa trên của đối tác (tiếng Hàn) – quay ngược để người ngồi đối diện đọc xuôi;
/// ngồi cạnh nhau thì bấm nút giữa để quay lại cùng chiều. Mỗi nửa LUÔN chỉ hiện ngôn ngữ của người đó, bất kể ngôn ngữ
/// hiển thị của app; thanh giữa thì theo ngôn ngữ hiển thị.
/// Bấm nút để nói: mỗi nửa có một nút nói. Tự động: thay bằng dòng trạng thái (đang nghe / đang đọc).
class SoloScreen extends StatefulWidget {
  final SoloSession session;

  const SoloScreen({super.key, required this.session});

  @override
  State<SoloScreen> createState() => _SoloScreenState();
}

class _SoloScreenState extends State<SoloScreen> {
  SoloSession get s => widget.session;
  bool _faceToFace = true;

  @override
  void initState() {
    super.initState();
    unawaited(s.start());
  }

  @override
  void dispose() {
    unawaited(s.stop());
    super.dispose();
  }

  Future<void> _confirmClose() async {
    if (s.captions.isNotEmpty) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(tr('Kết thúc cuộc nói chuyện?', '대화를 끝낼까요?')),
          content: Text(tr('Các câu trên màn hình sẽ không còn.', '화면의 대화 내용이 사라져요.')),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: Text(tr('Hủy', '취소'))),
            FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: Text(tr('Kết thúc', '끝내기'))),
          ],
        ),
      );
      if (ok != true) return;
    }
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_confirmClose());
      },
      child: Scaffold(
        body: SafeArea(
          child: ListenableBuilder(
            listenable: s,
            builder: (context, _) {
              final mine = _SoloSide(session: s, speaker: 'host');
              final theirs = _SoloSide(session: s, speaker: 'guest');
              if (MediaQuery.orientationOf(context) == Orientation.landscape) {
                // Máy nằm ngang: hai cột, cùng chiều
                return Column(children: [
                  _bar(showFlip: false),
                  Expanded(
                    child: Row(children: [
                      Expanded(child: mine),
                      const VerticalDivider(width: 1),
                      Expanded(child: theirs),
                    ]),
                  ),
                ]);
              }
              return Column(children: [
                Expanded(child: RotatedBox(quarterTurns: _faceToFace ? 2 : 0, child: theirs)),
                _bar(showFlip: true),
                Expanded(child: mine),
              ]);
            },
          ),
        ),
      ),
    );
  }

  Widget _bar({required bool showFlip}) {
    final cs = Theme.of(context).colorScheme;
    final problems = s.problems;
    return Material(
      color: cs.surfaceContainerHigh,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (problems.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(Gap.sm, Gap.sm, Gap.sm, 0),
              child: Notice(level: NoticeLevel.warning, dense: true, maxLines: 3, title: loc(problems.first)),
            ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _BarButton(
                icon: Icons.close_rounded,
                color: cs.error,
                label: tr('Kết thúc', '끝내기', stack: true),
                onTap: _confirmClose,
              ),
              if (showFlip)
                _BarButton(
                  icon: Icons.screen_rotation_alt_rounded,
                  label: _faceToFace
                      ? tr('Xoay cùng chiều', '같은 방향', stack: true)
                      : tr('Xoay đối diện', '마주 보기', stack: true),
                  onTap: () => setState(() => _faceToFace = !_faceToFace),
                ),
              if (s.auto)
                _BarButton(
                  icon: s.paused ? Icons.play_arrow_rounded : Icons.pause_rounded,
                  label: s.paused ? tr('Tiếp tục', '계속', stack: true) : tr('Tạm dừng', '일시 정지', stack: true),
                  onTap: () => s.setPaused(!s.paused),
                ),
              _BarButton(
                icon: s.speakEnabled ? Icons.volume_up_rounded : Icons.volume_off_rounded,
                label: s.speakEnabled
                    ? tr('Đọc ra loa', '스피커로 읽기', stack: true)
                    : tr('Chỉ hiện chữ', '글자만 표시', stack: true),
                onTap: () => s.setSpeakEnabled(!s.speakEnabled),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Nút trên thanh giữa: biểu tượng + chữ.
class _BarButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color? color;
  final VoidCallback onTap;

  const _BarButton({required this.icon, required this.label, required this.onTap, this.color});

  @override
  Widget build(BuildContext context) {
    final fg = color ?? Theme.of(context).colorScheme.onSurfaceVariant;
    return Expanded(
      child: Semantics(
        button: true,
        label: label,
        excludeSemantics: true,
        onTap: onTap,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: Gap.xs + 2, horizontal: 2),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, color: fg, size: 24),
                  const SizedBox(height: 2),
                  Text(label,
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 12.5, height: 1.25, fontWeight: FontWeight.w600, color: fg)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Nửa màn hình của một người.
class _SoloSide extends StatelessWidget {
  final SoloSession session;

  /// 'host' (tiếng Việt) | 'guest' (tiếng Hàn)
  final String speaker;

  const _SoloSide({required this.session, required this.speaker});

  bool get _ko => speaker == 'guest';

  @override
  Widget build(BuildContext context) {
    final captions = session.captions;
    final live = session.liveOf(speaker);
    return Column(
      children: [
        Expanded(
          child: captions.isEmpty && live.isEmpty
              ? _hint(context)
              : ListView(
                  reverse: true, // câu mới nhất luôn sát nút nói
                  padding: const EdgeInsets.all(Gap.md),
                  children: [
                    if (live.isNotEmpty) _live(context, live),
                    for (final c in captions.reversed) _caption(context, c),
                  ],
                ),
        ),
        if (session.wrongButton == speaker)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Gap.md),
            child: Notice(
              level: NoticeLevel.info,
              dense: true,
              title: _ko
                  ? '한국어가 들리지 않았어요. 이 버튼은 한국어로 말할 때 눌러 주세요.'
                  : 'Không nghe thấy tiếng Việt. Nút này dành cho người nói tiếng Việt.',
            ),
          ),
        Padding(
          padding: const EdgeInsets.all(Gap.md),
          child: session.auto ? _status(context) : _TalkButton(session: session, speaker: speaker),
        ),
      ],
    );
  }

  /// Tự động: máy đang làm gì. Xanh = cứ nói; vàng = đang đọc, chờ một chút (chạm để dừng đọc).
  Widget _status(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final s = session;
    final connected = s.pipeline?.sttStatus['host'] == 'connected';
    final (NoticeLevel? level, IconData icon, String text, VoidCallback? onTap) = s.paused
        ? (
            null,
            Icons.play_circle_outline_rounded,
            _ko ? '일시 정지 중 – 눌러서 계속' : 'Đang tạm dừng – chạm để tiếp tục',
            () => s.setPaused(false)
          )
        : s.reading
            ? (
                NoticeLevel.warning,
                Icons.volume_up_rounded,
                _ko ? '번역을 읽는 중 – 누르면 멈춰요' : 'Đang đọc bản dịch – chạm để dừng',
                s.stopReading
              )
            : s.sleeping
                ? (null, Icons.bedtime_outlined, _ko ? '쉬는 중 – 말하면 다시 시작해요' : 'Đang nghỉ – cứ nói là chạy lại', null)
                : connected
                    ? (
                        NoticeLevel.success,
                        Icons.mic_rounded,
                        _ko ? '듣고 있어요 – 편하게 말하세요' : 'Đang nghe – cứ nói tự nhiên',
                        null
                      )
                    : (null, Icons.sync_rounded, _ko ? '연결하는 중…' : 'Đang kết nối…', null);
    final (Color bg, Color fg, Color accent) = level == null
        ? (cs.surfaceContainerHigh, cs.onSurface, cs.onSurfaceVariant)
        : () {
            final (b, f, a, _) = Notice.palette(context, level);
            return (b, f, a);
          }();
    return Semantics(
      liveRegion: true,
      button: onTap != null,
      child: Material(
        color: bg,
        borderRadius: BorderRadius.circular(Radii.lg),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: Gap.lg, vertical: Gap.sm),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  ExcludeSemantics(child: Icon(icon, color: accent, size: 24)),
                  const SizedBox(width: Gap.sm),
                  Flexible(
                    child: Text(text, style: TextStyle(color: fg, fontSize: 16, fontWeight: FontWeight.w700)),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _hint(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(Gap.xl),
        child: Text(
          session.auto
              ? (_ko
                  ? '한국어로 편하게 말씀하세요.\n베트남어는 여기에 한국어로 나와요.'
                  : 'Cứ nói tiếng Việt tự nhiên, không cần bấm gì.\nCâu tiếng Hàn sẽ hiện ở đây bằng tiếng Việt.')
              : _ko
              ? '아래 버튼을 누르고 한국어로 말씀하세요.\n다 말한 뒤 다시 누르면 베트남어로 읽어 드려요.'
              : 'Bấm nút bên dưới rồi nói tiếng Việt.\nNói xong bấm lần nữa, máy sẽ đọc bản dịch tiếng Hàn.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 16, height: 1.5, color: cs.onSurfaceVariant),
        ),
      ),
    );
  }

  Widget _live(BuildContext context, String text) => Align(
        alignment: Alignment.centerRight,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: Gap.xs, horizontal: Gap.sm),
          child: Text(text,
              style: TextStyle(
                  fontSize: 16, fontStyle: FontStyle.italic, color: Theme.of(context).colorScheme.onSurfaceVariant)),
        ),
      );

  /// Câu mình nói: bên phải, chữ nhỏ (để kiểm tra máy nghe đúng). Câu người kia: bản dịch, bên trái, chữ to.
  Widget _caption(BuildContext context, Caption c) {
    final cs = Theme.of(context).colorScheme;
    final mine = c.speaker == speaker;
    final failed = c.flags.contains('translation_error');
    final numberWarn = c.flags.contains('number_mismatch');
    final fg = mine ? cs.onPrimaryContainer : cs.onSurface;
    final text = mine ? c.sourceText : (failed ? c.sourceText : (c.translatedText.isEmpty ? '…' : c.translatedText));
    Widget flag(String t, Color color) => Padding(
          padding: const EdgeInsets.only(top: Gap.xs),
          child: Text(t, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: color)),
        );
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: FractionallySizedBox(
        widthFactor: 0.88,
        child: Align(
          alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
          child: Container(
            margin: const EdgeInsets.symmetric(vertical: Gap.xs),
            padding: const EdgeInsets.symmetric(horizontal: Gap.lg, vertical: Gap.sm + 2),
            decoration: BoxDecoration(
              color: mine ? cs.primaryContainer : cs.surfaceContainerLow,
              border: mine ? null : Border.all(color: cs.outlineVariant),
              borderRadius: BorderRadius.circular(Radii.lg),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (session.speakingId == c.id) Icon(Icons.volume_up_rounded, size: 18, color: cs.primary),
                Text(text,
                    style: TextStyle(
                        fontSize: mine ? 16 : 21,
                        height: 1.35,
                        fontWeight: mine ? FontWeight.w500 : FontWeight.w600,
                        color: fg)),
                if (failed) flag(_ko ? '번역 실패 – 다시 말씀해 주세요' : 'Chưa dịch được – hãy nói lại', cs.error),
                if (numberWarn)
                  flag(_ko ? '숫자를 확인하세요' : 'Con số có thể không khớp – kiểm tra lại', KoviColors.of(context).warning),
                if (c.flags.contains('truncated'))
                  flag(_ko ? '번역이 잘렸을 수 있어요 – 원문을 확인하세요' : 'Bản dịch có thể bị thiếu – xem câu gốc',
                      KoviColors.of(context).warning),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Nút nói: chạm để bắt đầu, chạm lần nữa để kết thúc; hoặc giữ trong lúc nói rồi buông.
class _TalkButton extends StatefulWidget {
  final SoloSession session;
  final String speaker;

  const _TalkButton({required this.session, required this.speaker});

  @override
  State<_TalkButton> createState() => _TalkButtonState();
}

class _TalkButtonState extends State<_TalkButton> {
  /// Giữ lâu hơn chừng này thì buông tay là hết lượt; ngắn hơn là "chạm" – lượt nói vẫn mở.
  static const Duration holdThreshold = Duration(milliseconds: 450);

  /// Thời gian từ lúc đặt ngón tay mở lượt (null = ngón tay này không mở lượt nào).
  Stopwatch? _press;

  void _toggle() {
    HapticFeedback.mediumImpact();
    final s = widget.session;
    s.active == widget.speaker ? s.endTurn() : s.startTurn(widget.speaker);
  }

  void _down(PointerDownEvent _) {
    final starting = widget.session.active != widget.speaker;
    _press = starting ? (Stopwatch()..start()) : null;
    _toggle();
  }

  void _up(PointerEvent _) {
    final held = _press;
    _press = null;
    if (held == null || held.elapsed < holdThreshold) return;
    if (widget.session.active == widget.speaker) _toggle();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ko = widget.speaker == 'guest';
    final active = widget.session.active;
    final mine = active == widget.speaker;
    final other = active != null && !mine;
    final (bg, fg) = mine
        ? (cs.error, cs.onError)
        : (other ? (cs.surfaceContainerHighest, cs.onSurfaceVariant) : (cs.primary, cs.onPrimary));
    final label = mine
        ? (ko ? '듣는 중… 다 말하면 누르세요' : 'Đang nghe… nói xong thì bấm')
        : other
            ? (ko ? '상대방이 말하는 중…' : 'Đối tác đang nói…')
            : (ko ? '눌러서 한국어로 말하기' : 'Bấm để nói tiếng Việt');
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      onTap: _toggle,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: _down,
        onPointerUp: _up,
        onPointerCancel: _up,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          constraints: const BoxConstraints(minHeight: 72),
          padding: const EdgeInsets.symmetric(horizontal: Gap.lg, vertical: Gap.sm),
          decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(Radii.xl)),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(mine ? Icons.graphic_eq_rounded : Icons.mic_rounded, color: fg, size: 28),
              const SizedBox(width: Gap.sm),
              Flexible(
                child: Text(label, style: TextStyle(color: fg, fontSize: 17, fontWeight: FontWeight.w700)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
