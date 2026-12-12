# translator_core

Phần lõi dùng chung của app dịch Hàn–Việt, chuyển từ bản Windows (Python) sang Dart.
Không phụ thuộc Flutter, nên test chạy nhanh và bản iOS sau này dùng lại được nguyên package.

| File Dart | Chuyển từ (Python) |
|---|---|
| `lib/src/pipeline/segment_builder.dart` | `src/pipeline/segment_builder.py` |
| `lib/src/checks/number_check.dart` | `src/checks/number_check.py` |
| `lib/src/glossary.dart` (+ `py_csv.dart`) | `src/glossary.py` |
| `lib/src/translation/prompt.dart` | `src/translation/prompt.py` |
| `lib/src/translation/translator.dart` | `src/translation/base.py` |
| `lib/src/pipeline/subtitle_item.dart` | `src/pipeline/subtitle_item.py` |
| `lib/src/pipeline/transcript_logger.dart` | `src/pipeline/transcript_logger.py` |
| `lib/src/i18n.dart` | `src/i18n.py` (chỉ các chuỗi phần lõi dùng) |
| `lib/src/py_compat.dart` | Hàm mô phỏng đúng hành vi Python (khoảng trắng, chữ/số Unicode, `json.dumps`, `repr(float)`) |

## Chạy test

```
dart pub get
dart test
```

## Đối chiếu với bản Python

`test/parity_test.dart` chạy lại hàng nghìn đầu vào đã chạy qua code Python
(`test/fixtures/parity.json`) và báo mọi chỗ kết quả khác nhau.
Khi sửa phần lõi bên Python, sinh lại dữ liệu rồi chạy lại test:

```
python tool/gen_parity_fixtures.py ..
dart test
```

## Khác biệt có chủ đích với bản Python

- Vị trí con số (`start`, `end`) đếm theo đơn vị UTF-16 của Dart, đúng với cách Flutter tô màu chữ.
  Với chữ Hàn, chữ Việt và chữ số, kết quả giống hệt Python.
- File từ khóa có byte lỗi UTF-8 nằm ngay cuối file: Python có thể đọc được một phần trước khi báo lỗi
  (tùy cách chia khối 8 KB), bản Dart báo lỗi ngay. Kết quả cuối giống nhau: không nạp từ khóa nào.
