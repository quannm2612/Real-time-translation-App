// Chuyển từ test_prompt_uses_register_only_when_target_is_korean (tests/test_translation_queue.py).
import 'package:test/test.dart';
import 'package:translator_core/translator_core.dart';

void main() {
  test('chỉ thêm quy tắc văn phong khi dịch sang tiếng Hàn', () {
    const entry = GlossaryEntry('납기', 'thời hạn giao hàng');
    final toKo = buildUserMessage('Thời hạn giao hàng là khi nào?', 'vi', 'ko', glossaryEntries: [entry]);
    expect(toKo, contains('해요체'));
    expect(toKo, contains('thời hạn giao hàng → 납기'));
    final toVi = buildUserMessage('납기가 언제예요?', 'ko', 'vi', glossaryEntries: [entry]);
    expect(toVi, isNot(contains('해요체')));
    expect(toVi, contains('납기 → thời hạn giao hàng'));
    expect(toVi, contains('<text>\n납기가 언제예요?\n</text>'));
  });

  test('hướng dịch', () {
    expect(translationDirection('ko'), ('ko', 'vi'));
    expect(translationDirection('vi'), ('vi', 'ko'));
    expect(() => translationDirection('en'), throwsArgumentError);
  });

  test('tiếng Anh làm ngôn ngữ nguồn', () {
    final m = buildUserMessage('See you at 3 pm.', 'en', 'ko');
    expect(m, startsWith('Hướng dịch: tiếng Anh → tiếng Hàn.'));
    expect(m, contains('해요체'));
  });
}
