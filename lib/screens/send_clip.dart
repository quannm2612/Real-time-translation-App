import 'package:flutter/material.dart';

import '../diagnostics/session_logs.dart';
import '../l10n/l10n.dart';
import '../link/link_session.dart';
import '../native/native_bridge.dart';

/// Gộp các file [paths] thành .zip rồi mở bảng "Chia sẻ" của Android.
Future<bool> shareClips(List<String> paths) async {
  final stamp = DateTime.now().toIso8601String().replaceAll(':', '-').split('.').first;
  final zip = await NativeBridge.zipFiles(paths, 'kovi_doan_noi_$stamp.zip');
  if (zip == null) return false;
  return NativeBridge.shareFile(zip, tr('Gửi đoạn vừa nói', '방금 말한 부분 보내기'));
}

/// Bấm khi thấy câu sai: lưu NGAY 30 giây vừa nói (chờ hỏi xong mới lưu thì đoạn sai đã trôi mất), rồi hỏi có gửi luôn.
Future<void> saveClipAndAsk(BuildContext context, LinkSession session) async {
  final saved = await session.saveRecentAudio();
  if (!context.mounted) return;
  final messenger = ScaffoldMessenger.of(context);
  if (saved.isEmpty) {
    messenger.showSnackBar(SnackBar(content: Text(loc(session.lastSampleInfo ?? 'Chưa có âm thanh để lưu'))));
    return;
  }
  final send = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(tr('Đã lưu đoạn vừa nói', '방금 말한 부분을 저장했어요')),
      content: Text(tr(
          'Gồm ${LinkSession.clipSeconds} giây âm thanh vừa rồi và 15 câu gần nhất app nghe được'
              '${session.isHost ? ' (có giọng của cả hai người)' : ''}. File chỉ nằm trên máy này cho tới khi bạn gửi.',
          '방금 ${LinkSession.clipSeconds}초의 소리와 앱이 알아들은 최근 15문장이에요'
              '${session.isHost ? ' (두 사람의 목소리 포함)' : ''}. 보내기 전까지는 이 기기에만 있어요.')),
      actions: [
        TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: Text(tr('Để sau', '나중에'))),
        FilledButton.icon(
          onPressed: () => Navigator.of(ctx).pop(true),
          icon: const Icon(Icons.send),
          label: Text(tr('Gửi…', '보내기…')),
        ),
      ],
    ),
  );
  if (send != true) return;
  var ok = false;
  try {
    ok = await shareClips(saved);
  } catch (_) {}
  if (!ok) {
    messenger.showSnackBar(SnackBar(content: Text(tr('Không mở được bảng chia sẻ', '공유 창을 열지 못했어요'))));
  }
}

/// Trong hộp "Gửi nhật ký lỗi": các đoạn đã lưu mà chưa xóa – gửi tất cả, hoặc xóa.
class SavedClipsRow extends StatefulWidget {
  final String logDir;
  const SavedClipsRow({super.key, required this.logDir});

  @override
  State<SavedClipsRow> createState() => _SavedClipsRowState();
}

class _SavedClipsRowState extends State<SavedClipsRow> {
  late List<String> _paths = [for (final f in savedClips(widget.logDir)) f.path];
  String? _status;

  Future<void> _send() async {
    var ok = false;
    try {
      ok = await shareClips(_paths);
    } catch (_) {}
    if (mounted) setState(() => _status = ok ? null : tr('Không mở được bảng chia sẻ', '공유 창을 열지 못했어요'));
  }

  void _delete() {
    for (final f in savedClips(widget.logDir)) {
      try {
        f.deleteSync();
      } catch (_) {}
    }
    setState(() => _paths = [for (final f in savedClips(widget.logDir)) f.path]);
  }

  @override
  Widget build(BuildContext context) {
    if (_paths.isEmpty) return const SizedBox.shrink();
    final n = clipCount(_paths);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Divider(),
        Text(tr('Máy đang giữ $n đoạn ghi âm bạn đã lưu lúc dịch sai (gửi riêng, không nằm trong nhật ký).',
            '통역이 틀렸을 때 저장한 녹음이 $n개 있어요 (기록과 따로 보내요).')),
        Wrap(spacing: 8, children: [
          OutlinedButton.icon(
            onPressed: _send,
            icon: const Icon(Icons.graphic_eq),
            label: Text(tr('Gửi đoạn ghi âm', '녹음 보내기')),
          ),
          TextButton(onPressed: _delete, child: Text(tr('Xóa', '삭제'))),
        ]),
        if (_status != null) Text(_status!),
      ],
    );
  }
}
