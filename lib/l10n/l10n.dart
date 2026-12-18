/// Ngôn ngữ HIỂN THỊ của app: tiếng Việt, tiếng Hàn, hoặc cả hai (chọn ở màn hình đầu, mỗi máy chọn riêng).
/// Không liên quan tới ngôn ngữ người dùng nói.
///
/// - Chữ cố định trên màn hình: [tr] ('tiếng Việt', '한국어').
/// - Thông báo do phần xử lý tạo ra (mất mạng, lỗi micro…) luôn được tạo bằng tiếng Việt – nhật ký lỗi nhờ vậy cũng
///   luôn là tiếng Việt – và chỉ đổi sang ngôn ngữ đang chọn lúc HIỆN LÊN, bằng [loc] + bảng ở messages_ko.dart.
library;

import 'messages_ko.dart';

enum UiLang { vi, ko, both }

UiLang uiLang = UiLang.vi;

bool get uiHasVi => uiLang != UiLang.ko;
bool get uiHasKo => uiLang != UiLang.vi;

/// [stack]: khi hiện cả hai thứ tiếng thì luôn xuống dòng (nút hẹp), không nối bằng dấu "·".
String tr(String vi, String ko, {bool stack = false}) {
  switch (uiLang) {
    case UiLang.vi:
      return vi;
    case UiLang.ko:
      return ko;
    case UiLang.both:
      if (vi == ko) return vi;
      final short = vi.length + ko.length <= 30 && !vi.contains('\n') && !ko.contains('\n');
      return short && !stack ? '$vi · $ko' : '$vi\n$ko';
  }
}

/// Thông báo tiếng Việt [vi] → ngôn ngữ đang chọn. Không có trong bảng dịch thì giữ nguyên.
String loc(String vi) => uiLang == UiLang.vi ? vi : tr(vi, koreanOf(vi));

final List<(RegExp, String)> _templates = [
  for (final e in koreanMessages.entries) (_compile(e.key), e.value),
];

/// '{0}' trong mẫu khớp với bất kỳ chữ nào.
RegExp _compile(String template) {
  final out = StringBuffer('^');
  var from = 0;
  for (final m in RegExp(r'\{\d\}').allMatches(template)) {
    out
      ..write(RegExp.escape(template.substring(from, m.start)))
      ..write('([\\s\\S]*?)');
    from = m.end;
  }
  out
    ..write(RegExp.escape(template.substring(from)))
    ..write(r'$');
  return RegExp(out.toString());
}

/// Bản tiếng Hàn của một thông báo tiếng Việt; phần thay đổi bên trong (lý do lỗi…) cũng được dịch nếu có trong bảng.
String koreanOf(String vi) {
  final exact = koreanMessages[vi];
  if (exact != null) return exact;
  for (final (pattern, ko) in _templates) {
    final m = pattern.firstMatch(vi);
    if (m == null || m.groupCount == 0) continue;
    return ko.replaceAllMapped(RegExp(r'\{(\d)\}'), (p) {
      final arg = m.group(int.parse(p.group(1)!) + 1) ?? '';
      return arg.isEmpty || arg == vi ? arg : koreanOf(arg);
    });
  }
  return vi;
}
