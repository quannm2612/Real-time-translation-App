/// Phần lõi dùng chung của app dịch Hàn–Việt (Android, sau này cả iOS).
/// Không phụ thuộc Flutter để chạy test nhanh và dùng lại được ở mọi nền tảng.
library;

export 'src/checks/number_check.dart';
export 'src/glossary.dart';
export 'src/i18n.dart';
export 'src/pipeline/segment_builder.dart';
export 'src/pipeline/subtitle_item.dart';
export 'src/pipeline/transcript_logger.dart';
export 'src/py_compat.dart';
export 'src/py_csv.dart';
export 'src/stt/stt_token.dart';
export 'src/translation/prompt.dart';
export 'src/translation/translator.dart';
