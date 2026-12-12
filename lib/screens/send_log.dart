import 'dart:async';

import 'package:flutter/material.dart';

import '../diagnostics/log_bundle.dart';
import '../diagnostics/session_logs.dart';
import '../link/link_session.dart';
import '../native/native_bridge.dart';
import '../settings/app_settings.dart';

/// Hộp thoại "Gửi nhật ký lỗi": gộp mọi nhật ký thành một file rồi gửi (Zalo, Gmail, KakaoTalk…) hoặc lưu vào Tải về.
Future<void> showSendLogDialog(BuildContext context, {LinkSession? session, String? reason}) async {
  final note = TextEditingController();
  var withConversation = false;
  var busy = false;
  String? status;
  // Mỗi phiên một nhật ký riêng: chọn phiên cần gửi (mặc định phiên gần nhất)
  var sessions = const <SessionLog>[];
  try {
    final d = await NativeBridge.logDir().timeout(const Duration(seconds: 5));
    if (d != null) sessions = listSessionLogs(d);
  } catch (_) {}
  String? chosen = sessions.isEmpty ? null : sessions.first.name;
  if (!context.mounted) {
    note.dispose();
    return;
  }

  Future<String?> build() async {
    final logDir = await NativeBridge.logDir().timeout(const Duration(seconds: 5));
    final outDir = await NativeBridge.shareDir().timeout(const Duration(seconds: 5));
    if (logDir == null || outDir == null) throw Exception('không tìm được thư mục nhật ký');
    Map<Object?, Object?> device = const {};
    try {
      device = await NativeBridge.deviceInfo().timeout(const Duration(seconds: 5)) ?? const {};
    } catch (_) {}
    String? logcat;
    try {
      logcat = await NativeBridge.ownLogcat(2500).timeout(const Duration(seconds: 8));
    } catch (e) {
      logcat = 'Không đọc được logcat: $e';
    }
    AppSettings? settings;
    try {
      settings = session?.settings ?? await AppSettings.load();
    } catch (_) {}
    final text = [if (reason != null) 'App bị tắt bất thường:\n$reason', note.text].where((t) => t.trim().isNotEmpty);
    final file = await buildLogBundle(LogBundleOptions(
      logDir: logDir,
      outDir: outDir,
      device: device,
      logcat: logcat,
      settings: settings,
      sessionSnapshot: session?.diagnosticsText(),
      note: text.join('\n'),
      includeConversation: withConversation,
      sessionFile: chosen,
      // Máy khách: mật khẩu Wi-Fi của máy chủ (từ mã QR) có thể nằm trong dòng hướng dẫn trên màn hình
      extraSecrets: [session?.pairing?.passphrase ?? ''],
    ));
    return file.path;
  }

  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) {
        // Người dùng đóng hộp thoại trong lúc đang gộp: không cập nhật hộp thoại đã đóng
        void update(VoidCallback f) {
          if (ctx.mounted) setState(f);
        }

        Future<void> run(bool share) async {
          update(() {
            busy = true;
            status = 'Đang gộp nhật ký…';
          });
          try {
            final path = await build();
            if (path == null) throw Exception('không tạo được file');
            if (share) {
              final ok = await NativeBridge.shareFile(path, 'Nhật ký KoVi Talk');
              update(() => status = ok ? 'Đã mở bảng chia sẻ – chọn Zalo / Gmail / KakaoTalk…' : 'Không mở được bảng chia sẻ');
            } else {
              final where = await NativeBridge.saveToDownloads(path).timeout(const Duration(seconds: 15));
              update(() => status = where == null
                  ? 'Máy này không lưu vào Tải về được (Android 9 trở xuống) – dùng "Gửi…"'
                  : 'Đã lưu: $where\n(Mở app "File của bạn" → Tải về → KoVi Talk)');
            }
          } catch (e) {
            update(() => status = 'Lỗi: $e');
          } finally {
            update(() => busy = false);
          }
        }

        // Đang gộp: không cho đóng bằng nút Back / chạm ra ngoài (file đang tạo dở)
        return PopScope(
          canPop: !busy,
          child: AlertDialog(
          title: const Text('Gửi nhật ký lỗi'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Gộp nhật ký của MỘT phiên trên máy NÀY thành một file để gửi cho người hỗ trợ. '
                    'Không có API key, mật khẩu. Nếu lỗi liên quan hai máy, gửi từ cả hai máy.'),
                const SizedBox(height: 8),
                if (sessions.isNotEmpty) ...[
                  Text('Phiên cần gửi (máy giữ ${sessions.length}/$maxSessions phiên gần nhất):'),
                  DropdownButton<String>(
                    value: chosen,
                    isExpanded: true,
                    items: [
                      for (final x in sessions)
                        DropdownMenuItem(value: x.name, child: Text(x.label, overflow: TextOverflow.ellipsis)),
                    ],
                    onChanged: busy ? null : (v) => setState(() => chosen = v),
                  ),
                  const SizedBox(height: 8),
                ],
                TextField(
                  controller: note,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    border: OutlineInputBorder(),
                    labelText: 'Lỗi gì, lúc mấy giờ? (không bắt buộc)',
                  ),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: withConversation,
                  onChanged: busy ? null : (v) => setState(() => withConversation = v),
                  title: const Text('Kèm câu nói và bản dịch của phiên này'),
                  subtitle: const Text('Chỉ bật khi lỗi là dịch sai / nhận dạng sai (có nội dung riêng tư).'),
                ),
                if (status != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(status!)),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: busy ? null : () => Navigator.of(ctx).pop(), child: const Text('Đóng')),
            OutlinedButton(onPressed: busy ? null : () => run(false), child: const Text('Lưu vào Tải về')),
            FilledButton.icon(
              onPressed: busy ? null : () => run(true),
              icon: const Icon(Icons.send),
              label: const Text('Gửi…'),
            ),
          ],
          ),
        );
      },
    ),
  );
  note.dispose();
}
