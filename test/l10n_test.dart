// Ngôn ngữ hiển thị: Việt / Hàn / cả hai, và bảng dịch các thông báo của phần xử lý.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kovi_talk/l10n/l10n.dart';
import 'package:kovi_talk/l10n/messages_ko.dart';

const String _lit = r"'(?:[^'\\\n$]|\\.|\$\{(?:[^{}]|\{[^{}]*\})*\}|\$\w+)*'";
final RegExp _vietnamese = RegExp('[ăâđêôơưàáảãạằắẳẵặầấẩẫậèéẻẽẹềếểễệìíỉĩịòóỏõọồốổỗộờớởỡợùúủũụừứửữựỳýỷỹỵĐ]');

/// Các chuỗi tiếng Việt đứng ngay sau [prefix] trong file, phần ${…} thay bằng "7".
List<String> _messages(String path, String prefix) {
  final s = File(path).readAsStringSync().replaceAll('\r\n', '\n');
  final re = RegExp('$prefix\\s*($_lit(?:\\s*\\n\\s*$_lit)*)');
  return [
    for (final m in re.allMatches(s))
      RegExp(_lit)
          .allMatches(m.group(1)!)
          .map((x) => x.group(0)!)
          .map((x) => x.substring(1, x.length - 1))
          .join()
          .replaceAll(RegExp(r'\$\{(?:[^{}]|\{[^{}]*\})*\}|\$\w+'), '7')
          .replaceAll(r"\'", "'")
  ].where(_vietnamese.hasMatch).toList();
}

void main() {
  tearDown(() => uiLang = UiLang.vi);

  test('tr: đúng ngôn ngữ; cả hai thì nối ngắn bằng "·", dài hoặc nút hẹp thì xuống dòng', () {
    expect(tr('Lưu', '저장'), 'Lưu');
    uiLang = UiLang.ko;
    expect(tr('Lưu', '저장'), '저장');
    uiLang = UiLang.both;
    expect(tr('Lưu', '저장'), 'Lưu · 저장');
    expect(tr('Lưu', '저장', stack: true), 'Lưu\n저장');
    expect(tr('Bật Dữ liệu di động và Điểm phát', '모바일 데이터와 핫스팟을 켜세요'), contains('\n'));
    expect(tr('OK', 'OK'), 'OK');
  });

  test('loc: điền phần thay đổi, dịch cả lý do lỗi bên trong; không có trong bảng thì giữ nguyên', () {
    uiLang = UiLang.ko;
    expect(loc('Máy khách: pin còn 15% – nhắc người kia cắm sạc.'), '게스트 휴대폰 배터리가 15% 남았어요. 충전하라고 알려 주세요.');
    expect(loc('Nhận dạng giọng nói dừng: Soniox báo lỗi [401 auth] bad key'), '음성 인식이 멈췄어요: Soniox 오류 [401 auth] bad key');
    expect(loc('Đang thử vào lại Wi-Fi của máy chủ (lần 2/6)…'), contains('(2/6번째)'));
    expect(
        loc('Máy chưa tải giọng đọc tiếng Hàn: Cài đặt → Quản lý chung → Chuyển văn bản thành giọng nói '
            '→ chọn Google → tải dữ liệu giọng nói tiếng Hàn.'),
        startsWith('한국어 음성'));
    expect(loc('gì đó lạ'), 'gì đó lạ');
    uiLang = UiLang.both;
    expect(loc('gì đó lạ'), 'gì đó lạ');
    expect(loc('Lỗi lưu âm thanh: x'), startsWith('Lỗi lưu âm thanh: x'));
    uiLang = UiLang.vi;
    expect(loc('Sóng yếu: mạng gửi lên chậm.'), 'Sóng yếu: mạng gửi lên chậm.');
  });

  test('bảng dịch: tiếng Hàn thật, đủ phần thay đổi', () {
    Set<String> args(String s) => {for (final m in RegExp(r'\{\d\}').allMatches(s)) m.group(0)!};
    koreanMessages.forEach((vi, ko) {
      expect(args(ko), args(vi), reason: vi);
      expect(_vietnamese.hasMatch(ko), isFalse, reason: 'còn tiếng Việt: $ko');
    });
  });

  test('mọi thông báo trạng thái / cảnh báo trong code đều có bản tiếng Hàn', () {
    const dir = 'lib/link';
    final all = <String>[
      ..._messages('$dir/link_session.dart', r"_setState\((?:'\w+'|state),"),
      ..._messages('$dir/link_session.dart', r"localStatus\['\w+'\] ="),
      ..._messages('$dir/link_session.dart', r"_guestNotice\('\w+',"),
      ..._messages('$dir/link_session.dart', 'lastSampleInfo ='),
      ..._messages('$dir/device_health.dart', r'if \(lowBattery\)'),
      ..._messages('lib/pipeline/host_pipeline.dart', r"status\['\w+'\] ="),
      ..._messages('lib/pipeline/host_pipeline.dart', r"_notifyGuest\('\w+',"),
      ..._messages('lib/pipeline/host_pipeline.dart', r'warnings\.add\('),
      ..._messages('lib/settings/app_settings.dart', 'return'),
      ..._messages('lib/translation/model_translators.dart', r'TranslationError\('),
      ..._messages('lib/link/solo_session.dart', '_audioProblem ='),
      ..._messages('lib/link/solo_session.dart', r'if \(\w+\)'),
      ..._messages('lib/link/solo_session.dart', '=>'),
    ];
    expect(all.length, greaterThan(60), reason: 'bộ lọc trong test không còn khớp với code');
    final missing = {for (final m in all) if (koreanOf(m) == m) m};
    expect(missing, isEmpty);
  });
}
