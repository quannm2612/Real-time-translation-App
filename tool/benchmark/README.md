# Benchmark dịch bằng câu thật

Đo chất lượng dịch, độ trễ và cách xưng hô bằng câu nói thật lấy từ nhật ký. Có công cụ này thì sửa prompt, đổi model,
bật ngữ cảnh… đều chạy lại được trên cùng bộ câu và so với lần trước.

Mỗi câu đi qua **đúng code dịch của app**:

- tạo yêu cầu bằng `buildTranslationMessage`, gồm prompt, xưng hô, văn phong, ngữ cảnh và từ khóa;
- gọi model bằng `createTranslator`, như trong app;
- kiểm bằng `suspiciousTranslation` và `checkNumbersSpoken`.

Muốn đo một thay đổi thì sửa code app rồi chạy lại.

> **Riêng tư:** câu thật là hội thoại riêng. Vì vậy mọi thứ trong `tool/benchmark/data/` (câu thử, nhãn, kết quả) đều
> không đưa lên git (`.gitignore`). Repo này đang để công khai.

## 1. Dựng bộ câu thử từ nhật ký

```bash
dart run tool/benchmark/build_cases.dart <thư mục hoặc các file kovi_nhat_ky_*.txt>
```

- Nhận file "Gửi nhật ký hỗ trợ" (`kovi_nhat_ky_*.txt`) hoặc `metrics_*.jsonl`. Câu trùng giữa các file chỉ lấy một lần.
- Kết quả ghi vào `tool/benchmark/data/cases.jsonl`. Mỗi dòng là một câu, gồm:
  - câu gốc, đã làm sạch như app hiện tại (bỏ "�", "<end>");
  - bản dịch trong nhật ký, dùng làm mốc so;
  - độ trễ lúc đó;
  - ngữ cảnh: tối đa 4 câu trước trong 60 giây, như app gửi;
  - nhãn tự gắn: `ngan`, `so`, `em_anh`, `tieng_anh`, `rac`.

## 2. Nhãn chấm

`tool/benchmark/data/labels.jsonl` là file viết tay, mỗi dòng một câu. Chỉ những câu có nhãn mới được chạy, trừ khi dùng `--all`.

```json
{"id":"host_…","cat":"xung_ho","must_not":["@toi_ko"],"note":"\"em\" là người nghe"}
{"id":"guest_…","cat":"so_lieu","must_any":["8 giờ rưỡi","8 giờ 30"]}
```

- `cat` là nhóm câu: `xung_ho`, `stt_loi` (nhận dạng giọng nói sai, không được bịa nghĩa), `so_lieu`, `ngan`, `thuong`.
- `must_any`: bản dịch phải có ít nhất một cụm trong danh sách.
- `must_not`: bản dịch không được có cụm nào trong danh sách.
- Cách viết một cụm:
  - chuỗi thường: tìm chuỗi con, không phân biệt hoa thường;
  - `re:…`: biểu thức chính quy;
  - `@toi_ko`: tiếng Hàn xưng "tôi" (나/내/난/날 + tiểu từ);
  - `@ban_ko`: tiếng Hàn gọi "bạn" (너/네/넌/널/니).

Mọi câu còn bị kiểm tự động thêm các lỗi sau:

- bản dịch hỏng hoặc kèm lời giải thích;
- con số lệch;
- bị cắt;
- dịch sang tiếng Việt mà xưng "tôi / bạn / cậu / tớ" trong khi đang chọn anh – em.

Bộ nhãn hiện có là 162 câu từ nhật ký 29/11:

| Nhóm | Số câu |
|---|---:|
| Xưng hô | 80 |
| Câu thường | 29 |
| Con số | 22 |
| Câu ngắn | 22 |
| Nhận dạng sai | 9 |

## 3. Chạy

Lần đầu chạy `--dry-run` để chấm chính bản dịch trong nhật ký. Lệnh này không gọi model, không tốn tiền, và cho kết quả
mốc để so:

```bash
dart run tool/benchmark/run.dart --dry-run --name nhat-ky
```

Sau đó chạy với code hiện tại.

PowerShell trên Windows:

```powershell
$env:ANTHROPIC_API_KEY = "sk-ant-..."
dart run tool/benchmark/run.dart --name ban-5.33 --compare tool/benchmark/data/runs/nhat-ky/results.jsonl
```

Tùy chọn hay dùng:

- `--model`, `--provider openai|gemini`, `--thinking off|low|default`;
- `--address`, `--register`, `--no-context`, `--glossary file.csv`;
- `--all` (cả 1.051 câu), `--tag so`, `--limit 20`.

Gõ `--help` để xem đủ.

Các câu được chạy lần lượt, không song song, để độ trễ đo được gần với lúc dùng thật. 162 câu mất khoảng 5 phút. Với
Haiku, chi phí chỉ vài cent.

Kết quả nằm trong `tool/benchmark/data/runs/<tên>/`:

- `results.jsonl`: từng câu;
- `report.md`: tỉ lệ đạt theo nhóm, độ trễ chữ đầu tiên và cả câu (p50/p90), danh sách câu sai kèm bản dịch trong
  nhật ký. Khi có `--compare`, báo cáo còn liệt kê câu vừa sửa được và câu vừa hỏng.

## Test

```bash
flutter test tool/benchmark/bench_lib_test.dart
```
