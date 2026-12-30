import 'dart:async';

import 'package:flutter/material.dart';

import '../diagnostics/log_bundle.dart';
import '../diagnostics/session_logs.dart';
import '../l10n/l10n.dart';
import '../link/link_session.dart';
import '../native/native_bridge.dart';
import '../settings/app_settings.dart';
import 'send_clip.dart';

/// "24/11 13:58 · máy chủ · 42 phút" theo ngôn ngữ đang hiển thị.
String _sessionLabel(SessionLog x) {
  if (!uiHasKo) return x.label;
  final ko = x.label
      .replaceFirst('một máy', '한 대')
      .replaceFirst('máy chủ', '호스트')
      .replaceFirst('máy khách', '게스트')
      .replaceFirst('dưới 1 phút', '1분 미만')
      .replaceFirst(' phút', '분');
  return tr(x.label, ko);
}

String _day(DateTime d) => '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}';

/// Hộp thoại "Gửi nhật ký lỗi": gộp mọi nhật ký thành một file rồi gửi (Zalo, Gmail, KakaoTalk…) hoặc lưu vào Tải về.
Future<void> showSendLogDialog(BuildContext context, {LinkSession? session, String? reason}) async {
  final note = TextEditingController();
  var withConversation = false;
  var busy = false;
  String? status;
  // Mỗi phiên một nhật ký riêng: chọn phiên cần gửi (mặc định phiên gần nhất)
  var sessions = const <SessionLog>[];
  String? clipDir;
  try {
    final d = await NativeBridge.logDir().timeout(const Duration(seconds: 5));
    clipDir = d;
    if (d != null) sessions = listSessionLogs(d);
  } catch (_) {}
  String? chosen = sessions.isEmpty ? null : sessions.first.name;
  // Hoặc gửi mọi phiên trong một ngày / một khoảng ngày (chỉ liệt kê ngày có phiên)
  final days = sessionDays(sessions);
  var byDay = false;
  var fromDay = days.isEmpty ? DateTime.now() : days.first;
  var toDay = fromDay;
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
      fromDay: byDay ? fromDay : null,
      toDay: byDay ? toDay : null,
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
            status = tr('Đang gộp nhật ký…', '기록을 모으는 중…');
          });
          try {
            final path = await build();
            if (path == null) throw Exception('không tạo được file');
            if (share) {
              final ok = await NativeBridge.shareFile(path, tr('Gửi nhật ký KoVi Talk', 'KoVi Talk 기록 보내기'));
              update(() => status = ok
                  ? tr('Đã mở bảng chia sẻ – chọn Zalo / Gmail / KakaoTalk…', '공유 창을 열었어요. KakaoTalk / Gmail 등을 선택하세요.')
                  : tr('Không mở được bảng chia sẻ', '공유 창을 열지 못했어요'));
            } else {
              final where = await NativeBridge.saveToDownloads(path).timeout(const Duration(seconds: 15));
              update(() => status = where == null
                  ? tr('Máy này không lưu vào Tải về được (Android 9 trở xuống) – dùng "Gửi…"',
                      '이 휴대폰은 다운로드에 저장할 수 없어요 (Android 9 이하). "보내기…"를 사용하세요.')
                  : tr('Đã lưu: $where\n(Mở app "File của bạn" → Tải về → KoVi Talk)',
                      '저장했어요: $where\n("내 파일" 앱 → 다운로드 → KoVi Talk)'));
            }
          } catch (e) {
            update(() => status = '${tr('Lỗi', '오류')}: ${loc('$e'.replaceFirst('Exception: ', ''))}');
          } finally {
            update(() => busy = false);
          }
        }

        // Đang gộp: không cho đóng bằng nút Back / chạm ra ngoài (file đang tạo dở)
        return PopScope(
          canPop: !busy,
          child: AlertDialog(
          title: Text(tr('Gửi nhật ký lỗi', '오류 기록 보내기')),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tr(
                    'Gộp nhật ký trên máy NÀY thành một file để gửi cho người hỗ trợ. '
                        'Không có API key, mật khẩu. Nếu lỗi liên quan hai máy, gửi từ cả hai máy.',
                    '이 휴대폰에 저장된 기록을 파일 하나로 모아 보내요. API 키와 비밀번호는 들어가지 않아요. '
                        '두 대와 관련된 오류라면 양쪽에서 보내 주세요. (기록 내용은 베트남어예요.)')),
                const SizedBox(height: 8),
                if (sessions.isNotEmpty) ...[
                  SegmentedButton<bool>(
                    segments: [
                      ButtonSegment(value: false, label: Text(tr('Một phiên', '통역 한 건'))),
                      ButtonSegment(value: true, label: Text(tr('Theo ngày', '날짜별'))),
                    ],
                    selected: {byDay},
                    showSelectedIcon: false,
                    onSelectionChanged: busy ? null : (v) => setState(() => byDay = v.first),
                  ),
                  const SizedBox(height: 8),
                ],
                if (sessions.isNotEmpty && byDay) ...[
                  for (final isFrom in [true, false])
                    Row(children: [
                      SizedBox(width: 88, child: Text(isFrom ? tr('Từ ngày', '시작일') : tr('Đến ngày', '종료일'))),
                      Expanded(
                        child: DropdownButton<DateTime>(
                          value: isFrom ? fromDay : toDay,
                          isExpanded: true,
                          items: [
                            for (final d in days)
                              DropdownMenuItem(
                                value: d,
                                child: Text(tr('${_day(d)} · ${sessionsInDays(sessions, d, d).length} phiên',
                                    '${_day(d)} · ${sessionsInDays(sessions, d, d).length}건')),
                              ),
                          ],
                          onChanged: busy
                              ? null
                              : (v) => setState(() {
                                    if (v == null) return;
                                    if (isFrom) {
                                      fromDay = v;
                                      if (toDay.isBefore(v)) toDay = v;
                                    } else {
                                      toDay = v;
                                      if (fromDay.isAfter(v)) fromDay = v;
                                    }
                                  }),
                        ),
                      ),
                    ]),
                  Text(tr('Sẽ gửi ${sessionsInDays(sessions, fromDay, toDay).length} phiên trong một file. Chỉ một ngày thì chọn hai ô giống nhau.',
                      '통역 ${sessionsInDays(sessions, fromDay, toDay).length}건을 파일 하나로 보내요. 하루만 보내려면 같은 날짜를 고르세요.')),
                  const SizedBox(height: 8),
                ],
                if (sessions.isNotEmpty && !byDay) ...[
                  Text(tr('Phiên cần gửi (máy còn giữ ${sessions.length} phiên):', '보낼 통역 (${sessions.length}건 보관 중):')),
                  DropdownButton<String>(
                    value: chosen,
                    isExpanded: true,
                    items: [
                      for (final x in sessions)
                        DropdownMenuItem(value: x.name, child: Text(_sessionLabel(x), overflow: TextOverflow.ellipsis)),
                    ],
                    onChanged: busy ? null : (v) => setState(() => chosen = v),
                  ),
                  const SizedBox(height: 8),
                ],
                TextField(
                  controller: note,
                  maxLines: 3,
                  decoration: InputDecoration(
                    border: const OutlineInputBorder(),
                    labelText: tr('Lỗi gì, lúc mấy giờ? (không bắt buộc)', '어떤 오류가 몇 시에 있었나요? (선택)'),
                  ),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: withConversation,
                  onChanged: busy ? null : (v) => setState(() => withConversation = v),
                  title: Text(byDay
                      ? tr('Kèm câu nói và bản dịch của các phiên này', '이 통역들의 대화와 번역도 포함')
                      : tr('Kèm câu nói và bản dịch của phiên này', '이 통역의 대화와 번역도 포함')),
                  subtitle: Text(tr('Chỉ bật khi lỗi là dịch sai / nhận dạng sai (có nội dung riêng tư).',
                      '번역이나 인식이 틀렸을 때만 켜세요 (사적인 내용이 포함돼요).')),
                ),
                if (clipDir != null) SavedClipsRow(logDir: clipDir),
                if (status != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(status!)),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: busy ? null : () => Navigator.of(ctx).pop(), child: Text(tr('Đóng', '닫기'))),
            OutlinedButton(onPressed: busy ? null : () => run(false), child: Text(tr('Lưu vào Tải về', '다운로드에 저장'))),
            FilledButton.icon(
              onPressed: busy ? null : () => run(true),
              icon: const Icon(Icons.send),
              label: Text(tr('Gửi…', '보내기…')),
            ),
          ],
          ),
        );
      },
    ),
  );
  note.dispose();
}
