# KoVi Talk – Lịch sử thay đổi

Thứ tự: bản 5.1 → 5.17 từ cũ đến mới, sau đó bản 5.35 → 5.18 từ mới nhất về cũ.

## Bước 5 – độ ổn định khi dùng ngoài đường

- Chạy nền (SessionService.kt): thông báo thường trực, giữ CPU + Wi-Fi độ trễ thấp; khóa màn hình vẫn dịch.
- Âm thanh (AudioEngine.kt): kiểm tra mỗi 2 giây – cuộc gọi (tạm dừng / tự chạy lại), mất chế độ đàm thoại
  (đặt lại + chọn lại tai nghe), micro bị app khác chiếm, ghi âm bị dừng.
- Internet máy chủ: báo trên cả hai máy (kể cả Wi-Fi có sóng mà không vào được internet); có mạng lại thì tự dịch
  lại câu lỗi trong 60 giây gần nhất.
- Không có tai nghe: mặc định không đọc ra loa (Cài đặt để bật).
- Cài đặt: file từ khóa glossary.csv (nhận dạng + dịch), giữ màn hình sáng, đọc ra loa khi không có tai nghe.
- Chẩn đoán: dung lượng âm thanh đã gửi Soniox, trạng thái internet.

Không cần thêm thư viện, không cần sửa pubspec.yaml.

## Bản sửa 5.1 – độ chính xác nhận dạng
- Bỏ bộ lọc ồn thứ hai (lọc chồng làm méo tiếng). Chỉ giữ khử vọng.
- Soniox chỉ được gợi ý ngôn ngữ của người nói (+ tiếng Anh nếu bật), không gợi ý ngôn ngữ của người kia.
- Cài đặt: "Nhận diện thêm tiếng Anh" (tắt = mỗi micro một ngôn ngữ, chính xác nhất).
- Chẩn đoán: đo micro băng rộng/hẹp, lưu 30 giây âm thanh (WAV), chọn kiểu thu âm "nhận dạng".

## Bản sửa 5.2 – chạy nền khi thoát app
- KoviApp.kt (mới): bộ máy Flutter + âm thanh + Wi-Fi + giọng đọc chạy ở cấp ứng dụng, không phụ thuộc màn hình.
  Thoát app (Home, Back, vuốt khỏi đa nhiệm) phiên dịch vẫn chạy.
- Thông báo có nút "Kết thúc"; bấm vào thông báo để mở lại đúng màn hình đang dịch.
- Trong app: Back = chạy nền; nút ⏹ đỏ trên thanh tiêu đề = kết thúc (có hỏi lại).
- AndroidManifest: application android:name=".KoviApp".

## Bản sửa 5.3 – chặn bản dịch kèm "lời suy nghĩ" của model
- lib/translation/translation_request.dart (mới): yêu cầu model trả bản dịch trong thẻ <dich>…</dich>,
  app chỉ lấy phần trong thẻ; kiểm tra bản dịch (dài bất thường, lời giải thích tiếng Anh, tiếng Hàn lẫn
  nhiều chữ Latin) → loại và tự dịch lại bằng model dự phòng / thử lại.
- Không đọc bản dịch dài bất thường. Model nhóm "luna" có dấu ⚡; model "pro" không còn dấu ⚡.

## Bản sửa 5.4 – tự khôi phục kết nối + nhật ký sự kiện
- Máy chủ: Android tắt điểm phát Wi-Fi → tự bật lại, hiện mã QR mới (tên mạng mới), báo máy khách quét lại.
- Máy khách: mất Wi-Fi → tự xin vào lại trong 1 phút; nút "Quét lại mã" ngay trên màn hình hội thoại.
- Nhật ký sự kiện (Chẩn đoán + file logs/su_kien_*.txt): điểm phát bật/tắt, Wi-Fi, kết nối, app chạy nền...
- Tùy chọn tiếng Anh đổi tên: "Dịch cả câu nói hoàn toàn bằng tiếng Anh".

## Bản sửa 5.5 – máy khách bị Samsung kéo ra khỏi Wi-Fi của máy chủ
- Lúc quét mã: nếu máy khách đang nối Wi-Fi khác có internet → cảnh báo + nút mở cài đặt Wi-Fi.
- Mất Wi-Fi sau khi đã nối: tự xin vào lại ngay (mỗi 5 giây, trong 1 phút).

## Bản sửa 5.6 – độ ổn định (kiểm tra toàn bộ, có test mô phỏng)
Không thêm thư viện, không sửa pubspec.yaml. AndroidManifest thêm 2 quyền (FOREGROUND_SERVICE_CONNECTED_DEVICE,
REQUEST_IGNORE_BATTERY_OPTIMIZATIONS) và kiểu dịch vụ `microphone|connectedDevice`.

Lỗi đã sửa (bản cũ):
- Kết thúc rồi bắt đầu phiên mới ngay → lệnh tắt muộn của phiên cũ tắt mất micro / điểm phát / dịch vụ nền của phiên mới.
- Một lệnh tắt lỗi → các lệnh sau không chạy (micro, thông báo, wake lock còn bật mãi).
- Bấm "Kết thúc" trên thông báo khi đang mở Chẩn đoán / Quét lại mã → chỉ bảng đó đóng, phiên hỏng mà vẫn hiện.
- Micro "chết" không báo lỗi (tai nghe nối lại, sau cuộc gọi, dịch vụ âm thanh Android khởi động lại) → từ nay
  tự mở lại micro + loa; mở không được (app khác giữ micro) thì thử lại mỗi 3 giây.
- Giọng đọc Google bị Android tắt giữa phiên → không đọc nữa. Từ nay tự khởi tạo lại và đọc tiếp.
- Máy khách mất Wi-Fi: xin vào lại mỗi 5 giây làm hủy lần đang nối dở, và có lúc thôi thử sớm. Từ nay 3 giây
  rồi mỗi 9 giây, tối đa 8 lần (~1 phút 15 giây), mất Wi-Fi thì đóng ngay kết nối TCP cũ.
- Sự kiện "điểm phát tắt" của lần bật CŨ làm app bật lại điểm phát đang chạy tốt (đổi tên mạng → máy khách rớt)
  và làm điểm phát không tắt được khi kết thúc.
- Theo dõi internet báo "có mạng" liên tục (mỗi lần đổi sóng 4G) và không báo khi mạng còn nối mà mất internet.
- Soniox rớt mạng "lặng lẽ" → mất tới 30 giây mới biết; giờ ~10 giây. Câu đang nói dở lúc rớt được dịch ngay.
  Dừng phiên trong lúc đang nối Soniox → phiên Soniox bị bỏ mở. Tin nhắn hỏng làm đứt phiên Soniox.
- Ngưỡng "kẹt" 3 giây quá ngắn (Bluetooth + Wi-Fi dùng chung ăng-ten) → 5 giây.
- Đọc cả bản dịch của câu nói từ 30–60 giây trước (sau khi dịch lại / mạng chậm) → giờ bỏ câu cũ hơn 25 giây.
- Gói phụ đề hỏng làm lỗi xử lý; file từ khóa hỏng làm mất luôn việc theo dõi internet.
- Android 14: không vào được chế độ chạy nền "micro" → app bị đóng. Giờ chạy chế độ "thiết bị kết nối" và cảnh báo.
- Bấm "Máy chủ"/"Máy khách" hai lần → hai phiên chồng nhau.

Mới: thẻ cảnh báo "tối ưu pin" ở màn hình đầu; nút "Thử lại" khi không bật được điểm phát; Chẩn đoán có số lần tự
mở lại micro / bật lại điểm phát, "Wi-Fi + điểm phát cùng lúc"; nhật ký ghi đổi tai nghe, lỗi đọc, micro mở lại.

Test: `test/soniox_resilience_test.dart` (flutter test) và `tool/stability_harness/run_tests.sh` (Dart thuần,
mô phỏng hai máy nối TCP thật, phần Android giả lập). Danh sách kiểm thử trên máy thật: KIEM_THU_THIET_BI.md.

## Bản sửa 5.7 – nối hai máy bằng Điểm phát di động
- Cài đặt → "Kết nối hai máy": **Điểm phát di động của máy này** (mặc định) hoặc điểm phát riêng của app (cách cũ).
  Nhập tên / mật khẩu / bảo mật giống hệt trong Cài đặt Samsung (app không đọc được, Android không cho).
- Máy chủ (máy có SIM): không tự bật điểm phát nữa; dò Điểm phát di động mỗi 2 giây. Tắt → "Điểm phát di động
  đang tắt" + nút "Bật điểm phát". Mã QR có tên mạng cố định nên không đổi khi điểm phát tắt/bật lại.
- Máy khách: lần đầu Android hỏi "Lưu mạng Wi-Fi này?" (Android 11+) → mạng được lưu như Wi-Fi thường, Android
  tự nối lại mãi về sau; app chỉ theo dõi Wi-Fi, không xin vào mạng, không bao giờ bắt quét lại mã vì mất Wi-Fi.
  Nối nhầm mạng khác / chưa lưu được → nút "Lưu Wi-Fi", "Cài đặt Wi-Fi".
- Mã QR thêm trường cách nối ('m'); mã cũ vẫn đọc được (= cách cũ).
- Kotlin: WifiLink.tetherIp / watchWifi / saveNetworkIntent; KoviApp: tetherIp, wifiWatch, wifiSave, openTetherSettings.
- Test: 7 test mô phỏng mới trong tool/stability_harness (điểm phát tắt/bật, mất Wi-Fi không cần quét mã, lưu Wi-Fi
  một lần, nối nhầm mạng), 1 test mã QR.

## Bản sửa 5.8 – săn crash (test tự động trên máy tính và máy Android ảo)
Lỗi tìm được và đã sửa:
- **CRASH thật (đã thấy trên máy ảo Android 17, lặp lại 100%)**: bật dịch vụ chạy nền rồi tắt ngay trước khi nó kịp
  hiện thông báo → Android đóng app (`ForegroundServiceDidNotStartInTimeException`). Gặp khi bấm Bắt đầu rồi Kết thúc
  nhanh, hoặc phiên lỗi ngay lúc khởi động. Giờ lệnh tắt được giữ lại, dịch vụ vào chế độ chạy nền xong mới tự tắt
  (`SessionService.start/stop`). Thêm cách chạy nền "không kiểu" cho Android 10–13 khi hai kiểu kia bị từ chối.
- Tai nghe Bluetooth ngắt đúng lúc app đang chọn nó → lỗi trong tác vụ hẹn giờ, không ai bắt → app tắt.
  `AudioEngine.selectDevice/restoreRouting` không bao giờ ném lỗi nữa.
- Callback Wi-Fi của Android lỗi bất ngờ → app tắt: bọc lại (`WifiLink.safely`). Bật điểm phát riêng mà Android
  không bao giờ trả lời → kẹt mãi "Đang bật điểm phát": giờ báo lỗi sau 20 giây (Kotlin) / 25 giây (Dart).
- Phần Kotlin trả lời Flutter hai lần hoặc từ luồng phụ → Flutter ném lỗi: mọi kết quả đi qua `SafeResult`.
  Lỗi kiểu NoSuchMethodError (Android cũ thiếu hàm) không còn làm tắt app.
- Lệnh Android không trả lời (bật chạy nền, mở micro, thư mục nhật ký…) → phiên kẹt mãi ở "Đang khởi động":
  mọi lệnh có giới hạn 8 giây (kết thúc phiên: 3 giây mỗi lệnh).
- Các nút Tìm lại tai nghe / chọn tai nghe / danh sách giọng / chọn giọng / nghe thử / tắt đọc / mở Cài đặt Wi-Fi /
  mở Điểm phát / xin quyền ném lỗi ra giao diện khi phần Android trục trặc → giờ chỉ ghi nhật ký.
- Ghi lỗi để tìm nguyên nhân trên máy thật: `logs/crash_<giờ>.txt` (Kotlin), `logs/ly_do_app_tat.txt` (lý do Android
  đóng app: crash, ANR, thiếu RAM…), `logs/loi_app.txt` (Dart) – `CrashGuard.kt`, `main.dart`.

Đã thử và KHÔNG làm app chết: rác / sai khóa / gói 4 GB / gói rỗng / sai phiên bản / loại gói lạ / JSON hỏng hoặc sai
kiểu cho mọi loại gói / phụ đề 1 MB / 5.000 phụ đề / 20.000 ping / 3.000 lần bấm "giữ để nói" / nối-ngắt 60 lần / hai
máy khách giành nhau / máy kia im lặng / mọi lệnh Android luôn lỗi / 3.000 sự kiện Android lạ / dịch "phá phách" (chữ lạ,
lỗi, treo, lỗi nặng) chạy dài / bắt đầu-kết thúc dồn dập; trên máy ảo: gọi Kotlin dồn dập, song song, tham số sai kiểu,
xoay, Home/Back, khóa màn hình, giao diện tối, cỡ chữ, đổi kích thước màn hình, thiếu RAM, Doze, App Standby, tắt Wi-Fi,
máy bay, giành micro, monkey 5.000 thao tác, Android đóng app.

Chưa thử được (máy ảo không có): tai nghe Bluetooth thật, cuộc gọi đến thật, Điểm phát di động thật / hai máy thật,
Samsung One UI (tối ưu pin riêng của Samsung). Một lần thấy "RenderFlex overflowed" (giao diện tràn, không phải crash)
lúc đổi kích thước/xoay màn hình, không lặp lại được.

Công cụ: `tool/stability_harness/sim_test/chaos_test.dart` + `chaos_kit.dart`, `tool/emulator_crash_test/`
(xem KIEM_THU_THIET_BI.md mục 6). LinkSession có thêm `debugSttFactory` / `debugRouterFactory` (chỉ dùng trong test).

## Bản 5.9 – nút Tạm dừng trên máy chủ
- Máy chủ: nút ⏸ trên thanh tiêu đề (cạnh nút loa). Bấm → dải "Đang tạm dừng" + nút "Tiếp tục" (hoặc bấm ▶).
- Khi tạm dừng: câu đang nói dở vẫn được dịch nốt; sau đó tắt micro CẢ HAI máy, đóng hai phiên Soniox (không gửi
  âm thanh lên mạng → không tốn dữ liệu di động), không dịch, dừng đọc, cho phép màn hình tự tắt (bỏ "giữ màn hình
  sáng"). Thông báo của app đổi thành "Máy chủ – đang tạm dừng dịch". Máy khách hiện "통역이 잠시 멈췄어요…".
- Vẫn chạy: kết nối hai máy (vài gói ping nhỏ mỗi giây) và dịch vụ chạy nền → bấm Tiếp tục là chạy lại sau
  ~1–2 giây (nối lại Soniox), không phải quét mã. Máy khách rớt / nối lại trong lúc tạm dừng vẫn nhận đúng trạng thái.
- Đổi "Giữ để nói" hoặc kiểu thu âm trong lúc tạm dừng: được ghi nhớ, áp dụng khi tiếp tục.
- Máy khách bản cũ (chưa cập nhật) vẫn hiện được dòng thông báo, nhưng micro của nó không tắt (máy chủ chỉ bỏ qua
  âm thanh đó) → nên cập nhật cả hai máy.
- Code: HostPipeline.pause/resume, LinkSession.setPaused (gói điều khiển {paused} máy chủ → máy khách),
  session_screen.dart. Test: tool/stability_harness/sim_test/pause_test.dart (6 test).

## Bản 5.10 – tự nghỉ khi im lặng, cảnh báo pin / nóng máy, đổi Wi-Fi ↔ 4G không ngắt
**1. Tự nghỉ khi không ai nói** (Cài đặt → "Tự nghỉ khi không ai nói": Không / 2 / 5 (mặc định) / 10 / 20 phút)
- Không ai nói đủ số phút đó → đóng hai phiên Soniox (không gửi âm thanh lên mạng: đỡ pin, data, tiền). Micro hai máy
  VẪN MỞ để nghe; ai đó nói (to hơn tiếng ồn nền ~9 dB, liền 0,3 giây) → tự chạy lại, ~1 giây âm thanh vừa nói được
  gửi bù nên không mất chữ đầu câu; câu đầu chậm hơn 1–2 giây.
- Hai máy đều hiện dòng thông báo (máy khách: "한동안 대화가 없어서 통역이 쉬고 있어요…").
- Khác nút Tạm dừng: Tạm dừng tắt cả micro, chỉ chạy lại khi bấm Tiếp tục. Đang tự nghỉ mà bấm Tạm dừng → thành tạm dừng.
- Không tự nghỉ khi đang dùng "Giữ để nói" (bật "Giữ để nói" lúc đang nghỉ → chạy lại ngay) hoặc còn câu đang dịch.
- Tiếng ồn lớn đột ngột (nhạc, loa phát thanh) có thể đánh thức; không ai nói tiếp thì vài phút sau lại nghỉ.

**2. Cảnh báo pin yếu / máy nóng** (mỗi 20 giây đọc pin + nhiệt độ, không cần quyền, gần như không tốn pin)
- Pin ≤ 20% và không sạc → cảnh báo (hết khi cắm sạc hoặc ≥ 25%). Máy nóng: Android báo mức nóng "nặng" hoặc pin ≥ 42°C
  (hết khi < 40°C).
- Hiện trên chính máy đó VÀ báo sang máy kia: máy khách thấy "상대방 휴대폰 배터리가 …% 남았어요", máy chủ thấy
  "Máy khách: pin còn …%". Chẩn đoán có dòng "Pin: …% · nhiệt độ pin …°C · mức nóng Android …".

**3. Máy chủ đổi Wi-Fi ↔ 4G không ngắt dịch**
- Trước: vào Wi-Fi thì ~30 giây sau (khi Android tắt hẳn 4G) kết nối Soniox bị cắt đúng lúc đang nói; ra khỏi Wi-Fi
  thì mất 3–10 giây chờ phát hiện lỗi rồi mới nối lại.
- Giờ: Android báo "mạng mặc định đổi" → app mở phiên Soniox mới trên mạng mới, chuyển âm thanh sang, phiên cũ trả nốt
  chữ của câu đang nói rồi mới đóng (tối đa 3 giây). Nếu mạng cũ đã chết trước → nối lại ngay, không chờ. Kết nối
  tới model dịch cũng mở lại trên mạng mới. Nhật ký: "Đổi mạng internet: dữ liệu di động → Wi-Fi…"; Chẩn đoán:
  "Internet máy chủ: có qua Wi-Fi · đổi mạng N lần, chuyển Soniox không ngắt M lần".
- Để máy chủ vừa nối Wi-Fi vừa phát Điểm phát cho máy khách: Samsung → Điểm truy cập di động → bật
  **"Chia sẻ Wi-Fi"** (không phải máy nào cũng có). Không có thì nối Wi-Fi sẽ tắt điểm phát → máy khách rớt.
  Khi máy chủ vào Wi-Fi mới, điểm phát có thể khởi động lại để đổi kênh → máy khách rớt vài giây rồi tự nối.
- Máy khách không có SIM nên không làm đường internet dự phòng được (có SIM thì làm được – xem ghi chú đã bàn).

**Ghi chú quyền riêng tư (sửa lại thông tin trước đây):** thư mục `logs/` trên máy chủ CÓ lưu biên bản hội thoại
(câu gốc + bản dịch: file biên bản và `metrics_*.jsonl`), không chỉ nhật ký sự kiện. Xóa thư mục đó nếu không cần.

- Code: soniox.dart (networkChanged/_handover), model_translators.dart (translatorsNetworkChanged),
  WifiLink.kt (sự kiện {type: network}), KoviApp.kt (deviceHealth), link/device_health.dart, host_pipeline.dart
  (tự nghỉ / thức), link_session.dart, settings, session_screen.dart.
- Test: test/soniox_handover_test.dart (7), tool/stability_harness/sim_test/v510_test.dart (12);
  trên máy ảo: `run.sh net` (đổi mạng thật – xem KIEM_THU_THIET_BI.md mục 6).
- Kết quả kiểm thử (25/11/2026): máy tính 140/140 test; máy ảo – săn crash 15/15 (đủ quyền), phá app bằng adb 22/22,
  đổi mạng thật 6 lần (Wi-Fi ↔ 4G, có lần chập chờn 3 giây): 5 lần chuyển phiên không ngắt + 1 lần nối lại tức thì,
  khoảng ngắt âm thanh lâu nhất 310 ms; khi TẮT Wi-Fi mất khoảng 0,5–1 giây âm thanh (gửi vào mạng cũ đã chết trước khi
  Android báo đổi mạng). Chưa thử trên Samsung thật: "Chia sẻ Wi-Fi", pin / nhiệt độ thật, tự nghỉ với tiếng ồn thật.

## Bản 5.11 – "Gửi nhật ký lỗi": một file duy nhất để gửi
- Nút 🐞 trên màn hình đầu và nút "Gửi nhật ký lỗi (một file)" trong Chẩn đoán → hộp thoại: ghi chú (lỗi gì, mấy giờ),
  tùy chọn kèm câu nói + bản dịch (mặc định KHÔNG kèm), **Gửi…** (bảng chia sẻ Android: Zalo, Gmail, KakaoTalk,
  Quick Share, Drive…) hoặc **Lưu vào Tải về** (Tải về/KoVi Talk, Android 10+).
- File `kovi_nhat_ky_<đời máy>_<giờ>.txt` gồm: máy (hãng, đời, Android, RAM, tối ưu pin), cài đặt (key chỉ ghi
  "đã nhập N ký tự"), trạng thái phiên lúc bấm, danh sách file logs, ly_do_app_tat.txt, crash_*.txt (5 mới nhất),
  loi_app.txt, su_kien_*.txt (8 phiên gần nhất, mới nhất trước), logcat của app. Che mọi API key, mật khẩu Wi-Fi,
  chuỗi "sk-…" / "Bearer …". Byte rỗng (file bị cắt khi app tắt đột ngột) được bỏ. Giới hạn ~4 MB, giữ phần mới nhất.
- App bị tắt bất thường (crash, ANR, Android tắt khi đang chạy phiên vì thiếu RAM / tiết kiệm pin) → lần mở sau màn
  hình đầu hiện thẻ đỏ "Lần trước app bị tắt bất thường" + nút Gửi nhật ký.
- Crash Kotlin giờ kèm 400 dòng logcat lúc crash. Nhật ký sự kiện ghi thẳng xuống file từng dòng (trước đây có đệm →
  app bị tắt đột ngột có thể mất các dòng cuối – đúng những dòng cần nhất).
- Code: lib/diagnostics/log_bundle.dart, lib/screens/send_log.dart, LogShareProvider.kt (cho app được chọn đọc tạm
  file, không cần file xml), KoviApp.kt (deviceInfo, ownLogcat, shareFile, saveToDownloads, abnormalExit),
  CrashGuard.kt. Test: sim_test/log_bundle_test.dart (6). Máy ảo: lưu Tải về, bảng chia sẻ, crash → thẻ đỏ → gửi.

## Bản 5.12 – rà soát toàn bộ code, sửa lỗi
- Máy khách: máy chủ bấm Tạm dừng rồi Tiếp tục thật nhanh → hai lệnh chạy chồng nhau, lệnh "tắt micro" chạy sau
  lệnh "mở micro" → micro máy khách tắt hẳn mà không báo gì (không tự mở lại). Giờ làm lần lượt, theo lệnh cuối.
- Bấm Kết thúc đúng lúc máy chủ đang khởi động → vẫn mở 2 phiên Soniox chạy ngầm sau khi đã kết thúc (tốn tiền, tới
  khi tắt hẳn app). Giờ kiểm tra "đã kết thúc" sau mỗi bước chờ.
- File nhật ký sự kiện không được đóng nếu bấm Kết thúc trước khi file kịp mở. Đã sửa.
- Nhật ký gửi từ máy khách có thể chứa mật khẩu Điểm phát di động của máy chủ (trong dòng hướng dẫn "nhập mật khẩu …").
  Giờ che luôn mật khẩu nhận từ mã QR.
- Hộp thoại "Gửi nhật ký": không cho đóng khi đang gộp file. Cài đặt: lưu lỗi thì báo (trước đây im lặng như đã lưu);
  rời màn hình Cài đặt khi đang tải danh sách model / chọn file không còn ghi lỗi vào loi_app.txt.
- Máy khách: lệnh kiểm tra "đang nối Wi-Fi khác" có giới hạn thời gian (Android không trả lời thì không kẹt).
- Crash Kotlin không còn hiện hai dòng trùng trên thẻ đỏ "Lần trước app bị tắt bất thường".
- Máy khách "Quét lại mã" sau khi máy chủ bắt đầu PHIÊN MỚI: câu của phiên mới đánh số lại từ 1 nên bị xếp lên đầu
  màn hình, lẫn với câu của phiên trước, và khi đủ 200 câu thì chính câu mới bị xóa. Giờ quét mã của phiên mới thì máy
  khách bắt đầu hội thoại mới (tìm ra nhờ bài thử hai máy ảo nối nhau).
- Test: sim_test/scan_fixes_test.dart (5) – các test tái hiện đúng lỗi trên bản cũ (trượt), đạt sau khi sửa.
- Thử trên máy ảo: săn crash 15/15, đổi mạng thật đạt, phá bằng adb 22/22, giao diện app thật 13 bước,
  HAI MÁY ẢO NỐI NHAU 37/37 tình huống thực tế (pair_test.sh – xem KIEM_THU_THIET_BI.md mục 6).

## Bản 5.13 – Wi-Fi có sóng mà không có internet
Trước đây app chỉ biết "mất internet" khi Android báo. Nhưng hay gặp: máy chủ nối Wi-Fi quán / khách sạn bị đứt đường
truyền, Wi-Fi chưa đăng nhập, hoặc đi xa router (còn 1 vạch) – Android vẫn tưởng có internet (có khi tới cả phút) và
KHÔNG chuyển sang 4G. Lúc đó app im lặng: không báo gì, Soniox nối mãi không được, câu nói bị mất.
- Máy chủ tự nhận ra: Soniox (cả hai phía) không nối được quá 8 giây trong khi Android vẫn báo có mạng → hiện
  "Máy chủ có mạng nhưng không vào được internet (Wi-Fi không có internet / sóng Wi-Fi quá yếu?) – đang thử lại. Nếu
  lâu không được: tắt Wi-Fi để dùng 4G." Máy khách hiện dòng tiếng Hàn "인터넷 연결이 끊겨…".
- Báo Android kiểm tra lại mạng đó ngay (reportNetworkConnectivity, nhắc lại mỗi 20 giây): Android thấy hỏng thì tự
  chuyển sang 4G, app chuyển Soniox theo (không phải chờ Android tự phát hiện).
- Có internet lại: hai thông báo tự tắt, các câu lỗi được dịch lại. Thời gian dịch lại câu lỗi tăng 30 → 60 giây
  (vì phải mất ~20 giây mới nhận ra kiểu mất mạng này).
- Nhật ký sự kiện ghi "Có mạng nhưng không vào được internet…"; logcat KoviWifi ghi "Báo Android: mạng … không vào được
  internet".
- Test: sim_test/no_internet_test.dart (hai máy nối thật, Soniox đi qua proxy "nuốt gói"). Máy ảo hai máy: thêm tình
  huống này vào pair_test.sh – nhận ra sau ~21 giây, máy khách được báo, Android được nhờ kiểm tra lại, có internet
  lại thì tự chạy tiếp và thông báo tự tắt. Cần cập nhật CẢ HAI máy (máy khách mới hiện được thông báo).

## Bản 5.14 – sóng di động yếu / mất sóng (xuống hầm, thang máy, tầng hầm gửi xe)
Mỗi micro gửi Soniox 256 kbps (hai micro = 512 kbps lên mạng). Đo trên máy tính với mạng gửi lên chỉ còn ~1/3: bản cũ
để âm thanh dồn lại → câu dịch trễ 3–8 giây, cứ ~11 giây kết nối Soniox bị coi là chết (gói kiểm tra kẹt sau đống âm
thanh) và đóng → mất vài giây tiếng nói mỗi lần, không báo gì.
- App đo độ trễ thật: âm thanh đã gửi trừ âm thanh Soniox đã xử lý (total_audio_proc_ms Soniox gửi về).
- Trễ quá 3 giây (2 lần đo liền) → tự chuyển sang **âm thanh nhẹ**: 8 kHz nén mu-law, 64 kbps mỗi micro (nhẹ hơn 4 lần),
  không ngắt (mở phiên mới, chuyển âm thanh sang, phiên cũ trả nốt chữ). Nhận dạng có thể kém hơn một chút (chất lượng
  như gọi điện thoại). Kết nối bị đóng lúc đang tắc → lần nối lại dùng luôn âm thanh nhẹ.
- **Giữ nhịp gửi**: chỉ để tối đa ~1,5 giây âm thanh "đang trên đường" (đã gửi mà Soniox chưa xử lý), phần sau giữ
  trong app; giữ quá 3 giây (âm thanh nhẹ: 1 giây) thì bỏ phần cũ nhất – âm thanh trễ hơn thế vô ích cho hội thoại.
  Lý do: dữ liệu đã giao cho Android thì Android gửi cho hết kể cả khi app bỏ kết nối; nhồi nhiều thì chuyển âm thanh
  nhẹ cũng không đỡ (đo: trễ 10,9 giây), gói kiểm tra kết nối kẹt sau đống âm thanh → bị coi là chết → nối lại liên
  tục. Có giữ nhịp: trễ tối đa ~2,5 giây, không nối lại lần nào (đường truyền chỉ dư 10%). Mạng tốt: không ảnh hưởng
  (âm thanh trên đường chỉ ~0,2–0,5 giây). Soniox không báo số liệu thì gửi tự do như bản cũ. Lệnh "chốt câu" luôn đi
  sau phần âm thanh trước nó.
- Bỏ một phiên Soniox (đổi mạng, chuyển âm thanh nhẹ, kết thúc): sau thời gian chờ trả nốt chữ thì cắt hẳn kết nối
  (trước đây chỉ "đóng", phần chưa gửi vẫn chiếm đường truyền). Ở chế độ âm thanh nhẹ, kiểm tra kết nối cho phép
  chậm tới 15 giây (thay vì 5).
- Hai máy được báo: máy chủ "Sóng yếu…", máy khách "신호가 약해서 번역이 조금 늦을 수 있어요". Hết chậm 10 giây thì
  máy khách hết báo; máy chủ vẫn ghi "đang dùng âm thanh nhẹ" cho tới khi trở lại bình thường.
- Sau 2 phút tự thử lại âm thanh thường (vẫn yếu thì chờ gấp đôi, tối đa 16 phút); đổi mạng (vào Wi-Fi…) → thử ngay.
- Soniox không nhận âm thanh nén (báo lỗi, hoặc đóng ngay mà chưa trả lời 2 lần) → quay về âm thanh thường, nhận dạng
  KHÔNG dừng.
- Mất sóng hẳn: như trước (Android báo mất mạng → hai máy báo mất internet; có sóng lại tự chạy, câu lỗi trong 60 giây
  được dịch lại). Có vạch mà không có data: như Wi-Fi không có internet (bản 5.13).
- Test máy tính: test/weak_signal_test.dart (11: mã mu-law, lọc, chuyển / quay lại, bị từ chối, sát ngưỡng hai micro
  chung đường, mạng tốt không chuyển nhầm / không giữ, Soniox không báo số liệu, thứ tự lệnh chốt câu), sim_test/weak_signal_session_test.dart (hai máy: báo sau ~5 giây, vẫn dịch, lên mặt đất hết báo).
- Máy ảo hai máy (pair_test.sh): thêm phần "xuống hầm" với máy chủ chỉ có 4G – sóng yếu (giới hạn băng thông ở proxy
  Soniox giả), mất sóng 60 giây, có sóng không có data, sóng chập chờn. Kết quả 59/59: báo sóng yếu sau 3 giây, chuyển
  âm thanh nhẹ và giữ nguyên phiên suốt lúc sóng yếu (không nối lại lần nào), câu dịch trễ dưới 2,5 giây; mất sóng 60
  giây: hai máy vẫn nối với nhau, có sóng lại chạy tiếp sau ~5 giây; có sóng không có data: nhận ra sau ~18 giây.
- Chưa thử được: sóng yếu THẬT (máy ảo giả lập bằng proxy), và Soniox THẬT có nhận âm thanh mu-law 8 kHz không (tài
  liệu Soniox ghi có hỗ trợ; nếu không nhận thì app tự quay về âm thanh thường). Xem mục 3.5b, 3.5c trong
  KIEM_THU_THIET_BI.md.
- Cần cập nhật CẢ HAI máy (máy khách mới hiện được thông báo sóng yếu).

## Bản 5.15 – có lỗi thì bíp vào tai nghe và rung máy
Người đang nói chuyện thường không nhìn màn hình → trước đây có lỗi (mất kết nối, mất internet…) chỉ hiện chữ, không ai
biết cho tới khi thấy không có bản dịch.
- Có lỗi → máy đó **rung hai nhịp** và phát **hai tiếng bíp (cao → thấp)** vào tai nghe – cùng đường với giọng đọc
  bản dịch, nên ra đúng tai nghe Bluetooth đang dùng; bộ khử vọng trừ tiếng bíp khỏi micro (Soniox không nghe thấy).
- Tính là lỗi: mọi cảnh báo đang hiện trên màn hình (mất internet, có mạng mà không vào được internet, sóng yếu,
  micro không mở được / bị app khác chiếm, không chạy nền được, pin yếu / nóng máy, thiếu giọng đọc, chưa nhập API key,
  lỗi model dịch, nhận dạng dừng, máy kia đang có cuộc gọi…), mất kết nối giữa hai máy, không bật được điểm phát, máy
  khách không vào được Wi-Fi.
- KHÔNG tính: máy chủ bấm Tạm dừng, tự nghỉ khi im lặng, máy chủ đang chờ máy khách quét mã, chính máy này đang gọi
  điện (người dùng tự biết).
- Không làm phiền: lỗi phải kéo dài 2 giây mới báo (mất kết nối 1 giây rồi tự nối lại thì không báo); mỗi lỗi chỉ báo
  một lần dù kéo dài bao lâu; hai lần báo cách nhau ít nhất 20 giây (lỗi mới trong lúc đó gộp vào lần sau, nếu còn);
  lỗi chập chờn (hết rồi quay lại trong 2 phút) không báo lại.
- Đang có cuộc gọi điện thoại: chỉ rung, không bíp vào cuộc gọi. Micro chưa mở được: tiếng bíp phát kiểu âm báo (ra
  tai nghe nếu có, không thì ra loa). Rung kiểu "báo thức" để Samsung không chặn khi máy để im lặng.
- Bật/tắt riêng trên từng máy: bảng chi tiết (Chẩn đoán) → "Có lỗi thì bíp vào tai nghe và rung máy" (mặc định bật);
  nút "Thử tiếng báo lỗi" để nghe thử. Nhật ký ghi "Báo lỗi (bíp tai nghe + rung): …" và Android đã làm gì.
- Test máy tính: sim_test/error_alert_test.dart (11: quy tắc 2 giây / một lần / 20 giây / chập chờn; hai máy: mất kết
  nối thật thì cả hai báo một lần, mất chớp nhoáng không báo, tạm dừng không báo, micro bị chiếm báo, đang gọi điện chỉ
  rung, tắt trên một máy, thiếu API key báo, đang chờ quét mã không báo).
- Cần cập nhật CẢ HAI máy.
- Kết thúc trên một máy → máy kia kết thúc theo: máy bấm Kết thúc gửi gói "đã kết thúc" TRƯỚC khi tắt điểm phát /
  Wi-Fi (chờ gói đi hết + 0,2 giây). Máy kia nhận được thì tự kết thúc, đóng màn hình hội thoại, hiện "Máy kia đã kết
  thúc phiên dịch" – không tưởng là mất kết nối, không bíp, không thử nối lại mãi. Máy kia tắt đột ngột (không kịp gửi)
  thì vẫn báo mất kết nối như cũ. Bản cũ (5.14 trở về trước) không biết gói này: cập nhật cả hai máy.
- Test máy tính thêm 3 (máy chủ Kết thúc, máy khách Kết thúc, máy kia tắt đột ngột) – tổng 178.- Máy ảo hai máy (pair_test.sh, thêm bước báo lỗi và bấm Kết thúc): 67/67. Mất kết nối → máy khách bíp + rung (Android
  ghi nhận rung thật, kiểu báo thức, đủ nhịp); máy chủ / máy khách bấm Kết thúc → máy kia kết thúc theo trong ~1 giây,
  không bíp, không rung; các tình huống mạng / xuống hầm / cuộc gọi / pin của 5.13–5.14 vẫn đạt. Trên máy ảo máy chủ
  không có Điểm phát di động thật nên báo "điểm phát đang tắt" ngay lúc bắt đầu (đúng). Chưa thử được: tiếng bíp có ra
  đúng tai nghe Bluetooth thật không (máy ảo không có Bluetooth) – mục 2.16 trong KIEM_THU_THIET_BI.md.

## Bản 5.16 – sóng yếu báo nhầm, câu "Hi." ma, nhật ký theo phiên
Ba chỗ người dùng gặp khi thử trên hai máy Samsung thật (nhật ký 28/11).
- **Báo "sóng yếu" khi sóng không yếu.** Cách đo cũ: mỗi giây đọc độ trễ "âm thanh đã gửi − âm thanh Soniox đã xử
  lý", số này chỉ cập nhật khi Soniox gửi tin. Soniox im một lúc → hai lần kiểm tra đọc cùng MỘT số đo cũ → một lần
  chậm thoáng qua bị coi là "chậm hai lần liền" → chuyển âm thanh nhẹ + báo sóng yếu + bíp. Vừa nối / nối lại / tiếp tục
  sau tạm dừng cũng gửi dồn vài giây âm thanh nên số đo cao giả. Sửa:
  - Chỉ tính là chậm khi các lần đo MỚI liên tục quá 3 giây trong ít nhất 2 giây; 4 giây đầu mỗi phiên Soniox không
    tính (`SonioxStream.slowNow`, `slowConfirmMs`, `startGraceMs`).
  - Bíp + rung vì sóng yếu chỉ khi kéo dài ~20 giây (`ErrorAlerter.slowConfirmMs`); chậm thoáng qua chỉ hiện chữ. Chỉ
    đang dùng âm thanh nhẹ mà câu không chậm: ghi trên màn hình, không bíp.
  - Nhật ký phiên ghi: "Mạng gửi lên chậm: <micro> trễ N giây · đang gửi X KB/s", "Chuyển sang âm thanh nhẹ…",
    "Mạng gửi lên ổn lại (chậm khoảng N giây)" – lần sau xem được là mạng thật hay không.
  - Nhật ký 28/11: lần báo 09:47:52 xảy ra 26 giây trước khi máy chủ rời Wi-Fi sang 4G (09:48:18) → nhiều khả năng là
    Wi-Fi yếu dần thật (vạch sóng 4G vẫn đầy). Lần 09:51:03 (đang 4G) không đủ dữ liệu để kết luận.
- **Câu "Hi." tự hiện → máy khách bị đọc "안녕".** Sau mỗi câu "걱정하지 마 → Đừng lo lắng" đọc vào tai nghe Bluetooth, micro
  máy chủ nghe tiếng đọc lọt lại, Soniox (gợi ý vi + en) nghe nhầm thành "Hi.". Luật chống vọng cũ chỉ so chữ với bản
  dịch ("Hi." ≠ "Đừng lo lắng") nên không chặn. Sửa: app ghi lại lúc mỗi máy đang đọc (máy khách báo máy chủ bằng gói
  điều khiển `{'tts': 'start'|'done'}`); câu RẤT NGẮN (≤ 3 từ, ≤ 15 chữ cái) nghe được trong lúc máy đó đang đọc hoặc
  vừa đọc xong ~1 giây, mà là tiếng Anh hoặc giống câu đang đọc → bỏ, lý do "tiếng bản dịch vọng lại". Câu dài, hoặc
  câu ngắn bằng tiếng của chính người dùng (không giống câu đang đọc) vẫn dịch. Đổi lại: nói "OK" ngay lúc vừa đọc xong
  có thể bị bỏ.
- **Nhật ký theo phiên, giữ 10 phiên.** Mỗi phiên đã có file sự kiện riêng nhưng không giới hạn số phiên, và "Gửi nhật
  ký" gộp 8 phiên + logcat từ lúc mở app (đầy dòng vẽ giao diện) → rất dài. Giờ:
  - Mở phiên mới → chỉ giữ 10 phiên gần nhất; phiên cũ hơn bị xóa cùng biên bản / độ trễ / âm thanh mẫu của nó.
    crash_*.txt giữ 10 file; loi_app.txt, ly_do_app_tat.txt cắt bớt khi quá 128 KB (`lib/diagnostics/session_logs.dart`).
  - "Gửi nhật ký lỗi" có ô chọn phiên (mặc định gần nhất); file gửi chỉ có phiên đó: sự kiện, lý do Android tắt app /
    crash / lỗi Dart trong khoảng giờ của phiên, logcat trong phiên đã bỏ dòng hệ thống, danh sách 10 phiên còn lưu.
- Cần cập nhật CẢ HAI máy (máy khách mới báo máy chủ lúc đang đọc).
- Test máy tính: sim_test/v516_test.dart (10: "Hi." ma khi máy chủ / máy khách đang đọc bị bỏ, câu thật trong lúc đọc
  và "OK" sau khi đọc vẫn dịch; một số đo cũ không thành sóng yếu; số đo cao giả lúc mới nối không tính, chậm thật vẫn
  chuyển âm thanh nhẹ; sóng yếu bíp sau 20 giây; giữ 10 phiên; gửi nhật ký chỉ một phiên, logcat lọc) – tổng 188/188.
- Máy ảo hai máy: 69/69 (thêm: sau cả bài, thư mục nhật ký thật trên từng máy còn đúng 10 phiên, phiên cũ nhất đã
  xóa). Bản cài release chạy trên máy ảo: hộp "Gửi nhật ký lỗi" có ô chọn phiên, file tạo ra chỉ có phiên đã chọn,
  logcat giữ 5 dòng / bỏ 47 dòng hệ thống. Chưa thử được trên máy thật: câu "Hi." ma với tai nghe Bluetooth (mục 2.20–2.21).

## Bản 5.17 – tai nghe không còn đọc trễ dần khi người kia nói liền nhiều câu
(Cách bỏ câu của bản này không hợp với hội thoại thật – đã thay ở bản 5.18.)
Rà soát rủi ro 28/11: bản cũ đưa mọi bản dịch xuống bộ đọc của Android (xếp hàng nối đuôi, không giới hạn). Người kia
nói liền nhiều câu dài (thuyết trình, giải thích; bản tiếng Việt thường dài hơn câu tiếng Hàn) thì tai nghe đọc không
kịp, trễ dần – có thể chậm 30 giây trở lên, càng nói càng trễ. Câu chỉ được kiểm tra "đã cũ chưa" lúc đưa vào hàng,
không phải lúc đọc.
- Hàng đợi đọc mới (`lib/link/speech_queue.dart`): mỗi lần chỉ đưa MỘT câu xuống Android, đọc xong (hoặc lỗi / bị
  dừng) mới đưa câu sau.
- Tối đa 2 câu chờ (ngoài câu đang đọc); thêm nữa thì bỏ câu chờ cũ nhất. Tới lượt mà câu đã chờ quá 10 giây (hoặc
  quá hạn cũ: nói xong quá 25 giây / dịch xong quá 15 giây) thì bỏ. Câu bị bỏ vẫn hiện chữ trên màn hình; nhật ký ghi
  "Bỏ đọc một câu: …".
- Android không báo bắt đầu đọc sau 8 giây, hoặc đọc mãi không báo xong (8–60 giây tùy độ dài câu) → chuyển câu sau,
  hàng không bị kẹt khi dịch vụ đọc chết giữa chừng.
- Tạm dừng, tắt "Đọc bản dịch", Kết thúc → bỏ luôn các câu đang chờ (trước đây chỉ dừng câu đang đọc).
- Hội thoại bình thường (nói từng câu, có nghỉ) không thay đổi gì.
- Chỉ cần cập nhật máy có tai nghe bị trễ – thường là cả hai (mỗi máy có hàng đợi riêng). Không đổi giao thức.
- Hướng dẫn sử dụng: thêm mục 3.4b "Giữ cho Điểm phát di động không bị tắt giữa chừng" (hết giờ chờ, máy chủ tự vào
  Wi-Fi, nóng máy, tiết kiệm pin, chế độ máy bay, giới hạn dữ liệu / dung lượng chia sẻ của gói cước, Chế độ và Quy
  trình; mẹo thêm nút lên thanh thông báo; dùng xong tự tắt Điểm phát vì app không tắt được).
- Test máy tính: test/speech_queue_test.dart (9), sim_test/v517_test.dart (4: máy chủ nói liền 6 câu → máy khách đọc
  câu 1, 5, 6; câu chờ quá hạn bị bỏ; tạm dừng bỏ câu chờ; bộ đọc không báo gì vẫn không kẹt) – tổng 201/201 (dart analyze không lỗi).
- Chưa thử trên máy thật: mục 2.24 trong KIEM_THU_THIET_BI.md.

## Bản 5.45 – mỗi bên chọn riêng tiếng hay nói
- Trước đây một công tắc "tiếng Anh" chung cho cả hai micro, nên micro máy khách cũng bị gợi ý tiếng Anh. Nhật ký thật 25–26/12: máy chủ
  246/1.548 câu ra tiếng Anh, máy khách chỉ 21/1.017.
- Cài đặt → Hội thoại & giọng đọc: **"Tôi (máy chủ) nói"** (Việt + Anh mặc định / chỉ Việt; `recognizeEnglish`, giữ lựa chọn cũ) và
  **"Đối tác (máy khách) nói"** (chỉ Hàn mặc định / Hàn + Anh; `guestEnglish`). Đi vào `language_hints` và bối cảnh của Soniox.
- Bên không chọn tiếng Anh: câu hoàn toàn bằng tiếng Anh bị bỏ (other_language); từ tiếng Anh chêm trong câu vẫn dịch.
- Một máy tự động: vẫn gợi ý cả Việt và Hàn, tiếng Anh theo lựa chọn của máy chủ.
- **Chưa đo** với Soniox thật xem bỏ gợi ý tiếng Anh ở máy khách đúng hơn bao nhiêu. Soniox còn có `language_hints_strict` (ép ra đúng tiếng
  đã chọn, không chắc tuyệt đối): chưa bật, vì tiếng người kia lọt vào micro có thể bị ép thành chữ sai thay vì bị nhận ra và bỏ.
- Test: sim_test/v545_test.dart (3).

## Bản 5.44 – có tiếng nói mà Soniox không ra chữ thì tự mở phiên mới
- **Lỗi:** sau một đoạn gió to, phiên Soniox im luôn dù người vẫn nói. Phiên mới mở lúc gió bớt thì ra chữ lại; mở lúc gió còn to
  thì cũng im, nên phải thử lại vài lần.
- **`SilentGuard`** (lib/stt/soniox.dart), tính theo âm thanh đã gửi, cho từng micro. Mở phiên mới khi: 10 giây không ra chữ mà trong 15
  giây gần nhất có 4 giây tiếng nói (to hơn nền 6 dB, tối thiểu -45 dBFS); hoặc 20 giây không ra chữ mà ~cả 15 giây đều to (≥ -30 dBFS,
  gió liên tục). Vẫn im thì chờ 20, 40, rồi 60 giây một lần. Có chữ là tính lại từ đầu. Mạng chậm / Soniox không báo tiến độ: không mở.
- Kẹt mãi thì tốn thêm tối đa ~0,15 USD / giờ mỗi micro (0,0025 USD mỗi lần mở); 5 phút không ai nói thì app vẫn tự nghỉ như cũ.
- **Đo 27/12 với Soniox thật, đúng lớp SonioxStream của app** (`tool/benchmark/silence_benchmark.dart`, từ sai so với phụ đề đã sửa):

| File | Không có | Có |
|---|---:|---:|
| Nhiều gió, 170 giây | 72% (im từ giây 35) | 44%, 54% |
| Yên tĩnh, 163 giây | 28%, 29% | 30%, 34% |

  File yên tĩnh gần như không đổi, có lượt kém hơn chút (một câu ra nhầm tiếng Hàn sau khi mở lại). Mới đo trên hai file này.
- **Đã thử và bỏ:** cho phiên mới nghe lại 10 giây vừa mất – 7 lần không cứu được chữ nào, Soniox không đuổi kịp nên app phải bỏ thêm
  8–12 giây âm thanh.
- Nhật ký: "Soniox (micro …): N giây có tiếng mà không ra chữ → mở phiên mới (lần N)". Test: sim_test/v544_test.dart (8).

## Bản 5.43 – ngữ cảnh dài hơn, tên riêng tự ghi
- **Ngữ cảnh cho model dịch: 12 câu trong 3 phút** (trước: 4 câu / 60 giây). Nhật ký thật 25–26/12: 78% số câu đã chạm mức 4 câu,
  mà 4 câu đó thường chỉ dài ~24 giây, ~15 từ.
- **Cài đặt → Hội thoại & giọng đọc → "Tên người, nơi hay nhắc tới"** (`knownNames`, tối đa 300 ký tự), ví dụ "Tuấn (뚜언), Minji
  (민지)". Vào bối cảnh `terms` của Soniox và một dòng trong yêu cầu dịch. Nhật ký chỉ ghi số lượng tên.
- **Đo 27/12** (82 câu tự soạn, Gemini 3.5 flash-lite, 반말, anh – em; Claude / GPT chưa đo vì key trên máy tính báo 401):

| Nhóm câu | Bản 5.42 | 12 câu | 12 câu + tên |
|---|---:|---:|---:|
| Đầu mối ở xa hơn 4 câu | 26/48 | 42/48 | 28/32 |
| Tên bị nghe sai | 6/18 | 5/18 | 12/12 |
| Từ nghe nhầm, đầu mối ở gần | 80/81 | 81/81 | 54/54 |
| Câu đúng, dễ bị sửa oan | 72/75 | 72/75 | 48/50 |

- **Đã thử và bỏ:** luật cho model tự sửa từ nghe nhầm (không đúng thêm, lại sửa oan và bịa ở câu hỏng); câu tả chủ đề trong ngày
  (tên đúng 18/18 nhưng câu khác bị kéo theo chủ đề: "ăn phố" → đường phố, 눈이 아파 → tuyết).
- **Soniox:** thêm tên / chủ đề không làm nhận dạng tốt hơn hay kém đi rõ. **Danh sách địa danh không gây mất chữ:** 90 giây đầu
  file nhiều gió, đo cùng lúc 4 kiểu (77 từ, không có, 64 từ, 13 từ), mỗi kiểu 2 lần, cả 8 lần ra y hệt nhau và im từ giây 34.
- **Phát hiện:** sau giây 34 file đó vẫn có tiếng nói to như trước, nhưng Soniox không trả chữ nào nữa. Cùng âm thanh, cùng cấu
  hình, 23–24/12 vẫn ra chữ tới cuối, nên nhiều khả năng phía Soniox đã đổi. Sửa ở bản 5.44.
- Test: sim_test/v543_test.dart. Chạy lại bộ câu: `benchmark.dart --cases …/ctx_cases.jsonl --labels …/ctx_labels.jsonl --names "…"`.

## Bản 5.42 – chỉ dịch tiếng từ tai nghe đã ổn định, đo micro, lưu đoạn nghe sai
Nhật ký 25–26/12: lúc mới mở, app dịch cả tiếng thu bằng micro của máy khi tai nghe chưa nối xong. Trong 150 câu tiếng Việt lấy
ngẫu nhiên, khoảng 1/5 có dấu hiệu nghe nhầm (đọc bằng mắt, không có ghi âm để so) dù đều thu bằng tai nghe; chưa biết lỗi ở tiếng
tai nghe hay ở Soniox. Bản này bớt phần đầu và thu dữ liệu để trả lời phần sau.
- **Chờ tai nghe** (mic_gate.dart, `micKind()` trong AudioEngine.kt): tai nghe thu ổn định 2 giây (vừa rớt trong 60 giây trước: 5 giây)
  mới dịch. Trong lúc chờ vẫn gửi im lặng để luồng âm thanh liền. Quá 5 giây thì hiện dải kèm nút **Dùng micro máy này**, bíp / rung,
  và máy kia cũng biết. Không áp dụng cho chế độ một máy, khi tự chọn loa điện thoại trong Chẩn đoán, hoặc khi bật "đọc ra loa khi
  không có tai nghe" mà không có tai nghe nào.
- **Đo micro mỗi phút trong nhật ký** (mic_stats.dart): nền ồn, độ to giọng, phần thời gian có tiếng, băng rộng / hẹp, vỡ tiếng, số câu,
  độ chắc của Soniox, số câu bỏ theo lý do. Máy chủ ghi cả hai micro. Phút im lặng gộp lại. metrics_….jsonl có thêm `conf` cho từng câu.
- **⋮ → Nghe sai – lưu đoạn vừa nói**: 30 giây âm thanh đúng như gửi Soniox + 15 câu gần nhất, gửi một file .zip. Không tự kèm nhật ký.
- **Đo 27/12 trên hai file ghi âm bằng tai nghe** (app Ghi âm của Samsung, không qua KoVi Talk; người nói tự sửa đáp án, để trên máy):
  tỉ lệ từ sai, chấm cùng một cách ("3만" và "3 man" tính như nhau). Đáp án gốc lấy từ Soniox rồi người nói sửa, nên có thể hơi lợi cho Soniox:

| Máy nghe | Yên tĩnh /147 từ | Nhiều gió /154 từ |
|---|---:|---:|
| **Trực tiếp:** Soniox (như app) | 20–22% | 29–35% |
| Trực tiếp: gemini-transcribe-live-1 | 35% | 87–90% |
| Trực tiếp: gemini-3.5-transcribe-live | 38% | 88% |
| Trực tiếp: gemini-4-live-translate (dịch thẳng sang tiếng Hàn) | 47% | 84% |
| Trực tiếp: gemini-live-1 | 50–57% | 99% |
| Trực tiếp: gemini-3.8-live | 54–67% | 95–98% |
| Trực tiếp: gemini-4-live | 59–62% | 99% |
| **Nghe trọn file:** Soniox | 18% | 23% |
| gemini-4-neon (3 lần) | 20–24% | 44–47% |
| gemini-helium (3 lần) | 20–29% | 40–55% |
| gemini-4-hydrogen (3 lần) | 22–31% | 45–53% |
| gemini-4-carbon (3 lần) | 25–30% | 42–57% |
| gemini-3.8-flash (4 lần) | 26–31% | 53%, 2 lần không trả kết quả |
| gemini-transcribe-1 / gemini-3.5-transcribe | 37–41% | 77–99% |

  Neon nghe được gần đúng hai câu Soniox bỏ mất ở file yên tĩnh, nhưng hỏng nhiều câu khác. Cắt từng câu: Neon sai 26% và 57%,
  chờ khoảng 6–7 giây mỗi câu. Khi gió to, các bản Gemini hay bịa thêm câu. Vẫn dùng Soniox.
  Ba bản live trò chuyện thử ba cách: mặc định, tăng độ nhạy phát hiện tiếng nói, và tự báo đầu/cuối câu; cách nào khi gió to cũng bỏ gần hết.
  Google không có chỗ chọn tiếng Việt cho ba bản này, nên hay nghe ra tiếng Tây Ban Nha, tiếng Hàn. Bản Live Translate cũng tự đoán tiếng,
  khi gió to nó bịa cả câu tiếng Anh.
- **Bộ đo thêm OpenAI (31/12, chưa chạy vì chưa có key):** `tool/benchmark/openai_stt_benchmark.dart` gửi cùng file ghi âm vào
  máy nghe trực tiếp của OpenAI (mặc định `gpt-live-transcribe`, gợi ý vi + ko, đổi 16 → 24 kHz), cùng nhịp 100 ms như
  stt_benchmark.dart. `tool/benchmark/wer.dart <đáp án> <kết quả…>` chấm tỉ lệ từ sai và ký tự sai cho cả file Soniox lẫn
  OpenAI bằng cùng một cách (số có thể lệch với bảng trên vì cách chuẩn hóa khác: chấm lại Soniox để so). Test:
  test/stt_compare_test.dart (6). Máy cloud không mở được WebSocket, nên có thêm `openai_file_benchmark.dart`: gửi trọn file qua
  HTTPS (mặc định `gpt-transcribe`), để so với dòng "Nghe trọn file" ở bảng trên.
  **Đo 31/12, nghe trọn file** (hai file ghi âm bằng tai nghe, 2 phút 43 giây yên tĩnh / 4 phút 16 giây có gió; đáp án do người
  nói sửa, chỗ không nghe rõ để trống và không chấm; tỉ lệ từ sai trên 151 / 223 từ đã nghe rõ). Chưa chấm lại Soniox cùng cách:

| Máy nghe | Yên tĩnh | Có gió |
|---|---:|---:|
| gpt-transcribe (3 lần, giống hệt nhau) | 42% | 85% |
| gpt-transcribe, `--chunking auto` (3 lần) | 48–49% | 83–85% |
| gpt-transcribe, không gợi ý tiếng / âm thanh 16 kHz | 42% / 46% | 84% / 86% |
| gpt-4o-transcribe | 70% | 98% |
| whisper-1 | 78% | 88% |

  gpt-transcribe nghe đúng phần tiếng Việt rõ, nhưng bỏ hẳn cả đoạn (ghi "…"): mất gần 1 phút 40 giây giữa file yên tĩnh
  (đoạn chêm tiếng Hàn, tiền, giờ) và gần hết file có gió sau khi bắt đầu nói tiếng Hàn. gpt-4o-transcribe ra lẫn tiếng Thái,
  Hindi, Nhật; whisper-1 bịa câu lặp ("đăng kí kênh…"). Vẫn dùng Soniox.
- Nhật ký sự kiện của một phiên gửi tối đa 6000 dòng (trước 3000, phiên 10 tiếng bị cắt đầu).
- Test: test/mic_quality_test.dart (6), sim_test/v542_test.dart (5). Bộ đầy đủ 446/446, `flutter test` 132/132. Máy ảo: dải chờ, nút dùng
  micro máy, lưu và mở bảng chia sẻ. Chưa thử với tai nghe Bluetooth thật (máy ảo không có).

## Bản 5.41 – gửi nhật ký theo ngày
- Hộp thoại "Gửi nhật ký lỗi" có hai kiểu: **Một phiên** (như cũ) và **Theo ngày** (từ ngày … đến ngày …, chỉ liệt kê ngày có phiên).
  Mọi phiên trong khoảng đó vào một file, mới nhất trước, mỗi phiên kèm hội thoại của nó nếu bật; lỗi app / crash / lý do Android tắt
  app lấy cả lúc không có phiên nào chạy. Phiên qua nửa đêm thuộc cả hai ngày. Tối đa 20 MB, quá thì bỏ phiên cũ nhất và ghi rõ.
- **Giữ nhật ký lâu hơn:** trước chỉ giữ 10 phiên nên một ngày thử nhiều là mất phiên đầu ngày. Giờ giữ mọi phiên trong 14 ngày
  (tối đa 100 phiên, ít nhất 10 phiên dù cũ). Hội thoại vì thế cũng nằm trên máy lâu hơn.
- Logcat (nhật ký hệ thống Android) chỉ còn của lần mở app hiện tại, nên gửi ngày cũ thường không có phần này.
- Sửa lỗi của 5.40: mẫu âm thanh .ogg không được xóa cùng phiên.
- test/soniox_handover_test.dart: bài "đổi mạng 2 lần liền" chờ đúng 2 lần chuyển nên thỉnh thoảng trượt lúc máy bận (5.39 cũng vậy).
- Bài "gói phụ đề hỏng" (link_session_sim_test) gửi trước khi máy chủ giả nối xong nên cũng thỉnh thoảng trượt: đã sửa bài thử.
- Test: sim_test/v541_test.dart (7), test/send_log_test.dart (6). Bộ đầy đủ 435/435, `flutter test` 126/126. Máy ảo: gửi ngày 24/12 đúng 2 phiên.

## Bản 5.40 – tiết kiệm pin máy chủ: luôn nén âm thanh, máy khách tự nén
Máy khách (máy tính bảng không SIM) chỉ ra mạng qua máy chủ, nên 4G và điểm phát phải ở máy chủ. Bản này giảm lượng dữ liệu
và việc máy chủ phải làm, kể cả lúc tắt màn hình.
- **Cài đặt "Âm thanh gửi đi": Nén (mặc định) / Không nén.** Nén = Opus 64 kbps suốt phiên (5.33 chỉ nén khi mạng yếu): khoảng
  60 MB mỗi giờ thay vì 230 MB. Mạng yếu thì vẫn hạ xuống 32 kbps. Chọn trên máy chủ, máy khách làm theo.
- **Máy khách tự nén** (gói audioOpus, protocol.dart), máy chủ chỉ đóng vỏ Ogg rồi gửi Soniox, không giải nén; độ to đi kèm
  từng gói để lọc "một tiếng nói lọt hai micro". Máy chủ xin kiểu gửi bằng lệnh {codec, kbps}; bật nghe trực tiếp máy khách,
  Soniox không nhận Opus hoặc bộ mã hóa hỏng thì về âm thanh gốc. Hai máy khác bản vẫn nối được, máy khách gửi âm thanh gốc.
- **Không cắt lúc im lặng:** máy khách hay nói nhỏ, cắt theo độ to dễ mất chữ.
- **Vì sao 64 chứ không phải 32 kbps** – Soniox thật 24/12, mỗi kiểu 2 lượt. Bản nói nhỏ là bản ghi thật giảm 20 dB, có thêm ồn nền:

| Bản thử | Không nén | Opus 32 kbps | Opus 64 kbps |
|---|---:|---:|---:|
| Yên tĩnh – số từ lệch bản đối chiếu /160 | 58–59 | 57–58 | 57–58 |
| Nhiều gió – số từ lệch /349 | 107–113 | 95–101 | 105–112 |
| Nói nhỏ – số từ khác bản nói to không nén /133 | 32–33 | 39–40 | 29–32 |
| Tiếng Hàn nói nhỏ (giọng máy, 25 câu) – lỗi ký tự | 2,3% | 2,3% | 2,3% |

  Bản đối chiếu cũng do máy nghe nên chỉ dùng để so ba cột với nhau.
- **Đo lại 24/12 bằng giọng người thật có người chép chữ**, nén bằng bộ mã hóa thật của Android (tool/emulator_crash_test/encode_main.dart),
  Soniox thật, mỗi kiểu 2 lượt. "Nhỏ" là cùng đoạn đó giảm 20 dB, thêm ồn nền:

| Đoạn thử | Không nén | Opus 64 kbps |
|---|---:|---:|
| Tiếng Việt (8 người miền Nam trả lời phỏng vấn, 122 giây) – sai số từ /427 | 44, 44 | 43, 43 |
| Tiếng Việt, nhỏ | 46, 44 | 44, 42 |
| Tiếng Hàn (video nói về mỹ phẩm, 118 giây) – sai số chữ /629 | 32, 29 | 32, 29 |
| Tiếng Hàn, nhỏ | 34, 32 | 33, 33 |

  Phần lớn chỗ "sai" tiếng Việt là tiếng đệm (á, ờ, nó nó) mà người chép bỏ qua: không tính chúng thì còn 7–8%. Âm thanh gốc: ViMD
  (nguyendv02/ViMD_Dataset, chỉ dùng phi thương mại) và mẫu công khai của Nexdata, để trên máy, không đưa vào repo.
- **Bớt việc chạy ngầm:** hẹn giờ chốt câu (20 lần/giây mỗi micro) chỉ chạy khi có câu dở; màn hình tắt thì không cập nhật giao
  diện dày, đọc đường âm thanh 3 giây một lần; luồng phát không tự dậy 10 lần/giây.
- **Đo điện:** nhật ký có dòng "Điện đang dùng: màn hình tắt, đang dịch, nén, dữ liệu di động ~… mA (… W)" mỗi 5 phút và "Điện cả
  phiên" lúc kết thúc (lib/diagnostics/power_meter.dart). Lúc sạc thì không tính.
- **Bộ mã hóa Android trả gói trễ một nhịp** ở 64 kbps (chỉ chờ 2 ms): chờ tối đa 25 ms cho đủ gói, không còn trễ thêm 100 ms.
- Mẫu 15 giây của máy khách lưu dạng .ogg khi đang nén.
- Test: sim_test/v540_test.dart (19). Bộ đầy đủ 428/428, `flutter test` 120/120. Máy ảo (tool/emulator_crash_test/both_main.dart, cả hai
  vai trên một máy, bộ mã hóa thật): 64,5 kbps, giải mã đúng, 638 gói không mất gói nào, tắt màn hình vẫn chạy.
- **Chưa đo trên hai máy thật:** đỡ được bao nhiêu pin (mục 1.45–1.47 trong KIEM_THU_THIET_BI.md).

## Bản 5.39 – không bỏ oan câu nói hẳn bằng tiếng Anh
- Người dùng hay chêm tiếng Anh, có lúc nói cả câu tiếng Anh. Câu chêm vẫn tính là tiếng Việt nên không bị ảnh hưởng. Câu 100% tiếng
  Anh thì luật "một tiếng nói lọt vào cả hai micro" của 5.38 có thể bỏ nhầm khi micro kia nghe lọt thành tiếng Hàn. Giờ micro nghe
  tiếng Anh to hơn 3 dB thì giữ câu tiếng Anh, bỏ câu ở micro kia.
- Soniox thật, giọng máy đọc kiểu người Việt, gợi ý vi+en: đúng 6/6 câu chêm ("Anh book vé rồi nhé, em check email đi") và 6/6 câu
  thuần tiếng Anh.
- Còn giữ nguyên từ trước: câu tiếng Anh rất ngắn (tối đa 3 từ) nói đúng lúc tai nghe đang đọc bản dịch bị coi là tiếng vọng.
- Test: test/v538_test.dart thêm 2 (13). Bộ đầy đủ 409/409, `flutter test` 120/120.

## Bản 5.38 – một tiếng nói chỉ dịch một lần, địa danh có sẵn, số kiểu Hàn
Từ hội thoại thật sáng 24/12 (134 câu, chấm theo ngữ cảnh vì nhật ký không có âm thanh).
- **Một tiếng nói lọt vào cả hai micro:** 18/20 câu của máy khách bị máy chủ nghe cùng lúc, nhiều câu thành nghĩa khác hẳn
  ("안녕하세요" → "I know I see you") mà vẫn được dịch và đọc. Bản cũ chỉ bỏ câu tiếng Anh khi micro kia to hơn 6 dB. Giờ
  (HostPipeline._dropDuplicate) hai câu bắt đầu và dừng gần như cùng lúc thì chỉ giữ một: bỏ bên nhỏ hơn 6 dB; to ngang nhau thì
  bỏ câu tiếng Anh, giữ câu đúng tiếng của người dùng micro đó; hai câu giống nhau thì giữ bên to hơn. Câu thua đã gửi đi dịch
  thì rút lại. Hai người nói cùng lúc, mỗi người một thứ tiếng và to ngang nhau thì vẫn dịch cả hai.
  Nhật ký: "Một tiếng nói lọt vào cả hai micro → bỏ câu ở micro … (chênh … dB)".
- **Không phải do gợi ý ngôn ngữ:** Soniox thật, giọng máy tiếng Hàn, gợi ý vi+en hay vi+ko+en đều ra đúng 13/13 câu là tiếng Hàn.
- **Địa danh có sẵn** (lib/stt/builtin_terms.dart, 32 nơi ở Hàn, KTX, 6 nơi ở Việt Nam), chỉ dùng cho nhận dạng. Soniox thật: tên trong câu tiếng Việt sai
  1/38 (không có từ khóa: 13/38); tiếng Hàn "이천 가려면" trước ra "2,000 가려면", giờ đúng, "이천 원" vẫn ra 2,000원. File từ
  khóa riêng vẫn dùng được và được ưu tiên.
- **Số:** bản tiếng Hàn viết kiểu Việt "1.322.400" được đổi thành "1,322,400". Bỏ hai kiểu báo nhầm "Con số không khớp"
  ("1 triệu 322.400", "2 máy" → "두 기기").
- **Benchmark Gemini 24/12** (key trả phí; 162 câu, anh – em, 반말). Claude và GPT đo 19/12:

| Model | Đạt /162 | Chữ đầu (giây) | Ghi chú |
|---|---:|---:|---|
| gpt-6-luna | 160 | 0,66 | |
| gemini-4-hydrogen | 160 | 1,9 | |
| claude-haiku-5-5 | 159 | 0,62 | |
| gemini-3.8-flash | 159 | 2,0 | |
| gemini-3.5-flash | 157 | 0,92 | lẫn chữ Việt trong câu Hàn |
| gemini-3.6-flash | 157 | 0,92 | lẫn chữ Việt / Nga trong câu Hàn |
| gemini-helium | 157 | 1,6 | |
| gemini-3.5-flash-lite | 150 | 0,59 | sai xưng hô anh / em |

  gemini-4-neon, gemini-4-carbon, gemini-3.7-flash, gemini-3.1-pro-preview: chữ đầu 3–4 giây, không hợp hội thoại.
- Test: test/v538_test.dart (11). Bộ đầy đủ 407/407, `flutter test` 118/118, translator_core 52/52.
- **Chưa thử trên hai máy thật:** mục 1.41–1.43 trong KIEM_THU_THIET_BI.md.

## Bản 5.37 – máy khách tự nối lại, không phải chạm vào máy khách
Từ nhật ký hai máy sáng 24/12 (bản 5.36): 6 lần điểm phát tắt rồi bật lại, máy khách đều nhảy sang Wi-Fi nhà. App đang hiện trên
màn hình thì tự nối lại sau 10–13 giây. App bị ẩn hoặc màn hình tắt thì chờ 43–96 giây, tới lúc người dùng mở app.
- **Nguyên nhân:** 5.36 chỉ cho tự xin chuyển Wi-Fi khi app đang hiện, vì sợ hộp thoại của Android bật lên lung tung. Mã nguồn
  Android cho thấy: app có dịch vụ chạy nền vẫn được xin; từ Android 13, mạng có mật khẩu đã được đồng ý một lần thì xin lại
  không hiện hộp thoại.
- **Giờ (Android 13+, đã bấm "Kết nối" một lần với điểm phát này):** ở nhầm Wi-Fi 3 giây, hoặc không có Wi-Fi 8 giây, là tự xin,
  kể cả khi app ẩn / tắt màn hình. Chưa thấy điểm phát thì nghỉ 5 giây rồi tìm tiếp; sau 15 lần thì nghỉ 60 giây, tìm tới khi kết
  thúc phiên. Android từ chối nhanh (dưới 15 giây) hai lần liền thì coi như người dùng bấm Hủy, thôi tự hỏi.
- **Android 10–12, hoặc chưa từng đồng ý:** app hiện trên màn hình thì như 5.36; chạy nền thì chỉ xin một lần mỗi lần rớt.
- **Đúng Wi-Fi mà máy chủ im** (09:46, máy chủ đổi chế độ tối): gắn lại Wi-Fi không được thì tự rời mạng rồi vào lại, như khi bấm
  "Nối lại" lần hai. Tối đa 3 lần mỗi lần rớt.
- App nhớ cổng mạng của điểm phát vừa vào, nên điểm phát đổi địa chỉ cũng không bị tưởng là nhầm mạng.
- **Đổi lại:** trong phiên, máy khách luôn bị kéo về điểm phát của máy chủ. Muốn dùng Wi-Fi khác thì kết thúc phiên trước.
- Test: sim_test/v537_test.dart (10). Bộ đầy đủ 396/396, `flutter test` 107/107. Máy ảo Android 17 đang tắt màn hình: tự vào lại
  Wi-Fi và tự nối lại máy chủ, không chạm vào máy.
- **Chưa thử trên hai máy thật:** mục 1.38–1.40 trong KIEM_THU_THIET_BI.md. Máy ảo không tắt được Wi-Fi của nó như tắt điểm phát,
  nên cảnh "điểm phát tắt lâu rồi bật lại" mới chỉ có test mô phỏng.

## Bản 5.36 – nối lại không cần quét mã, hết báo nhầm "mạng chậm"
Từ nhật ký hai máy tối 23/12 (điện thoại làm máy chủ, máy tính bảng làm máy khách, bản 5.35).
- **Máy khách nhảy sang Wi-Fi khác rồi ở lì đó** (3/4 lần rớt, 30–58 giây): điểm phát tắt vài giây, Android chuyển sang
  Wi-Fi khác có internet và không tự quay lại dù mạng của máy chủ đã lưu. Quét lại mã hay "Lưu Wi-Fi" đều không đổi được mạng.
  Giờ app xin Android chuyển thẳng sang điểm phát (WifiLink.joinHost, WifiNetworkSpecifier): tự xin sau 8 giây nếu app đang
  hiện trên màn hình (tối đa 3 lần, bấm Hủy thì thôi), hoặc khi bấm nút **"Nối lại"**. Lần đầu Android hỏi "Kết nối"; máy ảo
  Android 17: lần sau không hỏi nữa, vào mạng sau 2,8 giây.
- Mất Wi-Fi mà không nhảy sang mạng khác thì để Android tự vào lại như cũ (app không tự mở hộp thoại); nút "Nối lại" vẫn dùng
  được.
- **Đổi lại:** vào điểm phát theo cách này thì mạng chỉ dành cho KoVi Talk, app khác trên máy khách có thể không có internet
  cho tới khi kết thúc phiên.
- **Đúng Wi-Fi mà không nối được** (22:12, lúc điện thoại đứng vì đổi chế độ tối): 8 giây thì tự gắn lại Wi-Fi rồi nối lại từ
  đầu. Đo trên máy ảo: đổi chế độ tối chỉ làm app khựng 0,12 giây, tức cả điện thoại đứng chứ không phải app.
- **Báo nhầm "mạng gửi lên chậm"** (8/8 lần, 11–16 giây sau khi nối Soniox): Soniox chỉ báo tiến độ khi nhận thêm âm thanh, lúc
  im gom ~1,1 giây mới báo. App chỉ cho 1,5 giây âm thanh đi trước nên ngừng gửi để chờ, hai bên chờ nhau; app bỏ âm thanh và
  chuyển âm thanh nhẹ oan. Giờ đoạn im được đi trước 3 giây, chờ quá 0,5 giây thì vẫn gửi một gói. Đang nói thì giữ mức cũ.
  Mạng yếu thật mà phải bỏ bớt thì bỏ đoạn im trước. Soniox thật (tool/benchmark/quiet_benchmark.dart), im 31–35 giây có ồn rồi
  nói: bản cũ bỏ 12,8 giây và sai câu đầu ("Em lên xe rồi nhé"), bản mới bỏ 0 và đúng cả câu.
- **Máy chủ:** điểm phát tắt trong lúc Wi-Fi đang bật thì nhắc tắt Wi-Fi rồi bật lại điểm phát; gợi ý Auto Hotspot của Samsung.
- **Nhật ký thêm:** "Chưa nối được tới …: lý do (lần n)", "App bị đứng khoảng … giây", "vừa đổi chế độ sáng / tối".
- Test: sim_test/v536_test.dart (12). Bộ đầy đủ 386/386, `flutter test` 107/107.
- **Chưa thử trên hai máy thật:** mục 1.33–1.37 trong KIEM_THU_THIET_BI.md.

## Bản 5.35 – gửi bù âm thanh máy khách sau khi rớt kết nối
- **Vì sao:** Wi-Fi giữa hai máy khựng thì app chờ 5 giây không nhận được gì mới ngắt rồi nối lại. Lời người Hàn nói trong
  khoảng đó (đã gửi vào đường truyền cũ, hoặc thu lúc chưa nối lại) mất hẳn. Khựng ngắn không ngắt kết nối thì trước giờ
  vẫn không mất, TCP tự gửi lại.
- **Máy khách** (lib/link/audio_resend.dart, link_session.dart): giữ 12 giây âm thanh gần nhất, mỗi gói một số thứ tự, kể cả
  lúc đang mất kết nối. (Nhận xét 23/12 đề nghị 2,5–3 giây: không đủ, riêng thời gian chờ ngắt đã 5 giây.)
- **Nối lại:** máy chủ báo gói cuối đã nhận trong gói hello {stream, last}; máy khách gửi tiếp từ gói sau đó rồi mới tới âm
  thanh trực tiếp. Máy chủ bỏ gói trùng. Mất lâu hơn 12 giây thì chỉ bù phần cuối. Mở lại app máy chủ thì không bù (máy chủ
  không còn biết đã nhận tới đâu).
- **Giữ để nói:** câu nói trong lúc rớt được gửi bù kèm đúng trạng thái nút; phần thu lúc không bấm thì bỏ. Đang giữ nút lúc
  nối lại thì nói tiếp được (bản cũ phải buông ra bấm lại).
- **Phía Soniox** (SonioxStream.expectCatchUp): bản cũ chỉ giữ 3 giây âm thanh chờ nên đoạn gửi bù sẽ bị bỏ gần hết. Giờ đoạn
  gửi bù được đổ thẳng, không bỏ, không bị coi là mạng chậm, tối đa 10 giây rồi về mức thường. Soniox thật
  (tool/benchmark/catch_up_benchmark.dart): bù 9–10 giây, không bỏ gói nào, chữ ra đủ, theo kịp sau ~4 giây.
- **Nhật ký:** máy khách "Gửi bù … giây âm thanh thu lúc mất kết nối" (thêm "mất hẳn … giây đầu" nếu rớt quá lâu), máy chủ
  "Máy khách gửi bù … giây". Âm thanh gửi bù không tính vào độ trễ đường truyền.
- **Hai máy khác bản:** 5.33 / 5.34 vẫn nối được với 5.35, chỉ là không gửi bù. Muốn có thì cài 5.35 cho cả hai máy.
- Test: sim_test/v535_test.dart (10; tắt phần gửi bù thì bài này báo mất tiếng). Bộ đầy đủ 374/374, `flutter test` 107/107.
- **Chưa thử trên hai điện thoại thật:** mục 1.31–1.32 trong KIEM_THU_THIET_BI.md.

## Bản 5.34 – sửa theo nhận xét 23/12, thử với Soniox thật
**Thử với Soniox thật (23/12, tool/benchmark/stt_benchmark.dart, gửi đúng nhịp nói, cùng gói cấu hình với app):**
- **Soniox nhận Ogg/Opus gửi dần theo thời gian thực** (audio_format "auto"): chạy trọn 163 và 256 giây, ~32–36 kbps, không
  lỗi. Có hay không có trang hết luồng (EOS) kết quả như nhau. Trên hai file ghi âm (yên tĩnh / nhiều gió, không có đáp án
  chuẩn nên chỉ so bằng mắt) chữ của Opus, PCM và mu-law gần như nhau (5.40 đo lại bằng số: nói nhỏ thì Opus 32 kbps kém hơn một chút, xem bảng ở bản 5.40): lợi ích đo được của Opus là nhẹ một nửa, chưa thấy
  chính xác hơn mu-law.
- **Soniox dịch thẳng chỉ trả chữ dịch đã chốt**, chưa từng thấy chữ dịch tạm (5 phiên). Vì vậy lỗi "khung chữ gốc xóa chữ
  dịch tạm" trong nhận xét 23/12 không xảy ra với Soniox hiện nay; vẫn sửa để phòng khi Soniox đổi cách trả.
- **Soniox có lúc kẹt lặp câu**: micro chung (vi+ko+en) + dịch hai chiều + tiếng gió → 2 trong 6 phiên trả "안녕하세요." liên
  tục mỗi 0,6–0,8 giây (lần dài hơn 30 giây) và bỏ mất tiếng Việt thật. Các phiên chỉ nhận dạng: không lần nào.
- **Địa danh Hàn trong câu tiếng Việt** (giọng máy Gemini đọc 24 câu, 38 tên): không có từ khóa đúng 25, có từ khóa đúng 37
  (thiếu từ khóa thì "Icheon" bị nghe thành "Incheon"). Đã có chữ đúng thì Gemini dịch đúng 51/51 tên. File mẫu để nạp
  trong Cài đặt: tu_khoa_dia_danh.csv.

**Thay đổi trong app:**
- Kẹt lặp câu: cùng một câu 4 lần liền, cách nhau không quá 1,2 giây (RepeatGuard, soniox.dart) → mở phiên Soniox mới, bỏ
  chữ của phiên kẹt; nhật ký ghi "bị kẹt, lặp câu". Chưa gặp lại lúc kẹt thật để xem nó thoát ra sao (mới thử bằng Soniox giả).
- Chữ dịch tạm giữ 1,5 giây thay vì bị xóa bởi gói chỉ có chữ gốc (soniox_translation.dart).
- Nhật ký không còn ghi "Trở lại âm thanh thường" rồi "Chuyển sang âm thanh nhẹ" mỗi khi Soniox nối lại.
- Bộ mã hóa Opus chỉ được thử một lần cho cả app; Soniox từ chối Opus (lỗi 400) thì cả phiên nhớ, kể cả sau khi tự nghỉ.
- Kết thúc phiên Opus: xả phần còn trong MediaCodec, gửi trang hết luồng, chờ gửi xong rồi mới đóng. Máy ảo: Ogg nhận được
  có trang cuối đúng cờ, giải mã đủ 21,3 giây.
- Cổng 47320 bận: thử lại 5 lần trong 1 giây rồi mới dùng cổng khác. (Không phải do TIME_WAIT: Dart luôn bật SO_REUSEADDR.)
- Màn hình đầu có **"Mở nhanh máy chủ"** khi máy đã từng làm máy chủ và đủ API key + Điểm phát.
- stt-rt-v5: Soniox dời ngày gỡ sang 1/2/2027, sau đó tự chuyển sang v6 → giữ bậc lùi, chỉ sửa ghi chú.
- analysis_options.yaml bỏ qua phần chạy bằng pubspec riêng: `flutter analyze` từ 1.784 mục còn 72 gợi ý, không lỗi.
- Test: sim_test/v534_test.dart (13), widget_test.dart thêm 1. Bộ đầy đủ 364/364, `flutter test` 107/107.
- **Chưa thử trên hai điện thoại thật:** mục 1.24–1.30 trong KIEM_THU_THIET_BI.md.

## Bản 5.33 – âm thanh nhẹ bằng Opus, bắt tay hai chiều, ghép đôi cố định, sửa lỗi Gemini 429
- **Âm thanh nhẹ bằng Opus** (mục 1 đề xuất 19/12). Mạng gửi lên Soniox chậm (máy chủ đi 4G yếu): bản cũ hạ xuống 8 kHz
  mu-law (64 kbps) – nhật ký 29/11 có 26 lần, tiếng Hàn nhận dạng kém hẳn. Giờ: Opus 16 kHz ~32 kbps (nhẹ gấp đôi mu-law mà
  giữ 16 kHz) bằng bộ mã hóa của Android (OpusEncoders.kt, MediaCodec, Android 10+), đóng gói Ogg trong Dart
  (lib/stt/ogg_opus.dart), gửi Soniox với audio_format "auto" (Soniox tự nhận dạng vỏ Ogg).
  - Mã hóa bất đồng bộ nên mỗi phiên Soniox gửi Opus có một hàng đợi (_OpusSink): âm thanh, "chốt câu", lệnh kết thúc đi
    đúng thứ tự.
  - Lùi nấc: máy không có bộ mã hóa Opus → mu-law như cũ; Soniox không nhận Opus (lỗi / đóng phiên không trả lời hai lần)
    hoặc bộ mã hóa hỏng giữa chừng → mu-law; mu-law cũng bị từ chối → âm thanh thường (như cũ).
  - Máy ảo: bộ mã hóa thật c2.android.opus.encoder chạy, Soniox giả lưu Ogg nhận được, FFmpeg (PyAV) giải mã đủ 32,7 giây,
    34,7 kbps. Ogg do app đóng gói cũng giải mã đúng với gói Opus của libopus (3,01 giây / 151 gói).
  - **Chưa thử với Soniox thật**: tài liệu Soniox liệt kê "ogg" trong định dạng tự nhận dạng nhưng không nói rõ Opus gửi
    dần theo thời gian thực. Nếu Soniox không nhận, app tự về 8 kHz (nhật ký ghi "Soniox (…) không nhận âm thanh Opus").
- **Bắt tay hai chiều** (mục 5). Bản cũ: máy khách gửi nguyên khóa phiên cho máy chủ, máy chủ trả "OK" suông → máy lạ đặt
  điểm phát trùng tên đọc được khóa, máy khách không biết mình nối đúng máy chủ. Giờ (tcp_link.dart, LinkAuth): hai bên đổi
  số ngẫu nhiên, mỗi bên chứng minh biết khóa bằng HMAC-SHA256 (tự viết trong wifi_key_hash.dart, khớp chuẩn RFC 4231);
  khóa không đi qua mạng, không dùng lại được bằng chứng cũ. Gói mới authProof(11).
  - Hai máy phải cùng bản 5.33: máy khách bản cũ → máy chủ đóng kết nối, nhật ký máy chủ ghi "Máy khách dùng bản app cũ";
    máy chủ bản cũ / máy lạ → máy khách không nối, nhật ký ghi "không chứng minh được khóa ghép đôi".
- **Ghép đôi cố định** (mục 5, chế độ Điểm phát di động). Máy chủ giữ mã + khóa trong kho bảo mật (host_pairing.dart) và cổng
  cố định 47320 (bận thì cổng khác, ghi nhật ký). Máy khách nhớ máy chủ lâu dài (trước: 15 phút): màn hình đầu hiện "Nối với
  máy chủ đã ghép đôi", khỏi quét mã. Cài đặt → Điểm phát → **Đổi mã ghép đôi** để thu hồi máy khách cũ. Điểm phát riêng của
  app (tên đổi mỗi phiên) vẫn 15 phút.
- **Mục 3 đề xuất (chặng nào chậm khi dịch máy khách → máy chủ):** không cần sửa code – app đã ghi từng chặng mỗi 5 phút và cả
  phiên ("Độ trễ … phút qua", "Độ trễ CẢ PHIÊN"). Cần nhật ký một phiên dùng thật 15–20 phút.
- Sửa sau khi thử key Gemini thật (19/12): gói miễn phí của Google chỉ cho 15 câu / phút, lời báo 429 luôn có chữ
  "billing" nên app tưởng là hết tiền và bỏ Gemini cả phiên. Giờ: quá giới hạn mỗi phút → lỗi tạm thời (câu đó chuyển
  dự phòng, câu sau gọi Gemini lại); chỉ "limit: 0" hoặc hết hạn mức trong ngày mới bỏ Gemini.
- Benchmark dịch: `dart run tool/benchmark/benchmark.dart --provider anthropic|openai|gemini` (key trong
  tool/benchmark/keys.env, không lên git; Gemini gói miễn phí thêm `--rpm 14`). Chấm 162 câu có nhãn từ nhật ký 29/11,
  cùng prompt và code gọi model của app. Kết quả 19/12 (xưng hô anh/em, 반말, có ngữ cảnh): bản dịch trong nhật ký 5.20
  104/162; claude-haiku-5-5 158; gpt-6-luna 157; gemini-3.5-flash-lite 150 (nhanh nhất, chữ đầu ~0,4 giây so với
  ~0,6 giây, nhưng 6 câu dịch "em" thành 나/내).
- Benchmark: nới 5 nhãn quá chặt (bản dịch đúng mà bị tính sai) → claude-haiku-5-5 159, gpt-6-luna 160,
  gemini-3.5-flash-lite 152; bản dịch trong nhật ký 5.20 vẫn 104. `--rescore` chấm lại kết quả đã lưu khi đổi nhãn.
- Test: sim_test/v533_test.dart (14). Bộ đầy đủ 351/351, `flutter test` 106/106, translator_core 52/52.
- **Chưa thử trên hai điện thoại thật:** mục 1.24–1.27 trong KIEM_THU_THIET_BI.md.

## Bản 5.32 – bốn lựa chọn dịch: Soniox dịch thẳng, Claude, ChatGPT, Gemini
- **Gemini** (GeminiTranslator trong model_translators.dart): gọi thẳng REST `v1beta/models/<model>:streamGenerateContent?alt=sse`,
  key ở header `x-goog-api-key`, cùng prompt và thẻ `<dich>` như Claude / GPT. Bỏ phần "suy nghĩ" (parts có thought: true).
  Mức suy nghĩ (Cài đặt → Model suy nghĩ trước khi dịch): "Tắt" = MINIMAL ở bản flash / flash-lite 3.x, LOW ở Gemini 4 / pro /
  3.8-flash, thinkingBudget 0 ở 2.5-flash. Model báo lỗi 400 về thinking thì tự lùi nấc (MINIMAL → LOW → không gửi) rồi gọi lại.
  Mặc định gợi ý `gemini-3.5-flash-lite`. Key lưu mã hóa như các key khác ('geminiKey').
- **Soniox dịch thẳng từ giọng nói** (chọn "Soniox" làm model chính): gói cấu hình Soniox có thêm `translation` – micro của một
  người dịch một chiều sang ngôn ngữ người kia, micro chung (một máy, tự động) dịch hai chiều vi ↔ ko. Không cần key model chữ.
  - Chữ dịch (translation_status "translation") tách riêng khỏi chữ gốc (parseSonioxMessage), không ảnh hưởng việc chốt câu.
  - Soniox không gắn chữ dịch với câu nào → lib/pipeline/soniox_translation.dart gán: câu vừa chốt nhận phần chữ dịch đã tới,
    chờ thêm tới khi có dấu hết câu + 350 ms im, hoặc tối đa 2,5 giây. Mỗi micro × ngôn ngữ đích một bộ riêng. Câu sau đã chốt
    mà câu này chờ 1,2 giây chưa có chữ dịch nào → thôi chờ (máy ảo: không có quy tắc này thì câu Soniox bỏ sót lấy mất bản dịch
    của câu sau).
  - Soniox không dịch kịp một câu → model dự phòng (nếu bật) dịch bù; không có dự phòng → câu đó báo lỗi, phiên vẫn chạy.
  - Không dùng được ngữ cảnh, xưng hô, văn phong, bảng từ khóa. Giá Soniox ghi khoảng 0,18 USD/giờ có dịch so với 0,12 USD/giờ chỉ
    nhận dạng (soniox.com/pricing, 18/12/2026 – trang đó có chỗ ghi "không thêm phí", nên kiểm tra lại hóa đơn).
  - **Chưa thử với Soniox thật**: tài liệu Soniox không nói chữ dịch có cờ is_final / có "<end>" riêng không. App coi chữ dịch
    thiếu is_final là đã chốt.
- Màn hình Cài đặt: model chính chọn 4 hãng, dự phòng 3 hãng (không có Soniox); đổi hãng thì điền sẵn model gợi ý; thêm ô key
  Google (Gemini). "Thử nhanh" khi chọn Soniox: báo không thử bằng chữ được, chỉ thử model dự phòng.
- Soniox giả (fake_soniox_server.dart) trả thêm chữ dịch khi cấu hình có 'translation' (câu thứ 5, 10… cố ý không dịch);
  solo_main.dart có nút "SONIOX DICH".
- Test: sim_test/v532_test.dart (19). Bộ đầy đủ 337/337, `flutter test` 106/106, translator_core 52/52. Máy ảo (Soniox giả):
  một máy tự động dịch bằng Soniox, câu bị bỏ sót được dự phòng dịch bù, không gán nhầm; Cài đặt chọn đủ 4 hãng.
- **Chưa thử với key thật:** mục 1.20–1.23 trong KIEM_THU_THIET_BI.md.

## Bản 5.31 – một máy tự động nghe, màn hình đầu mới, hiển thị Việt / Hàn / cả hai
- **Một máy, tự động** (SoloSession auto: true). Không có nút nói: một luồng Soniox gợi ý cả vi + ko (HostPipeline.autoLanguage), người
  nói suy ra từ ngôn ngữ của câu; đổi ngôn ngữ giữa chừng thì tách thành hai câu; câu toàn tiếng Anh bị bỏ.
- **Đọc ra loa thì không nghe.** Chờ im lặng 1 giây (quietBeforeSpeech) → tắt nghe → đọc → chờ 0,5 giây (listenAfterSpeech) → nghe
  lại. Tiếng ồn kéo dài 3 giây mà không ra chữ thì vẫn đọc. Chỉ hiện chữ: nghe liên tục. Đổi được giữa chừng.
- **Màn hình:** home_screen.dart (một câu hỏi: mấy điện thoại), setup_screens.dart (một máy / vai trò / chuẩn bị máy chủ / máy khách).
  Cài đặt mở được thẳng tới mục cần nhập (SettingsSection).
- **Ngôn ngữ hiển thị** (lib/l10n). Chữ cố định: tr(vi, ko). Thông báo của phần xử lý luôn tạo bằng tiếng Việt (nhật ký giữ tiếng Việt), chỉ
  dịch lúc hiện bằng loc() theo mẫu trong messages_ko.dart. Thêm thông báo mới thì thêm mẫu: test/l10n_test.dart báo nếu thiếu.
  Thông báo gửi sang máy khách có thêm trường 'vi'; trường 'text' vẫn là tiếng Hàn cho máy khách bản cũ.
- **Sửa lỗi bộ đọc** (TtsEngine.prepare): dịch vụ đọc bị Android tắt thì setLanguage trả "không hỗ trợ ngôn ngữ", app báo nhầm là thiếu
  giọng và chế độ một máy câm luôn. Giờ nhận ra (danh sách giọng là null), tạo lại bộ đọc rồi đọc tiếp.
- Test: sim_test/solo_auto_test.dart (12), test/l10n_test.dart, test/widget_test.dart (mọi màn hình × 3 ngôn ngữ trên cỡ 360×640). Bộ đầy
  đủ 318/318, `flutter test` 106/106. Máy ảo Android 17 (Soniox giả): tự động, chạm dừng đọc, tạm dừng, xuống nền, xoay ngang, tắt
  hẳn dịch vụ đọc giữa phiên.
- **Chưa thử với key thật và máy thật:** mục 1.12–1.19 trong KIEM_THU_THIET_BI.md. Chữ tiếng Hàn chưa có người Hàn đọc lại.

## Bản 5.30 – nói chuyện trên một máy (không tai nghe, không máy thứ hai)
Hai người dùng chung một điện thoại, nói lần lượt, bản dịch đọc ra loa ngoài. Màn hình đầu → "Nói chuyện trên một máy".
- lib/link/solo_session.dart + lib/screens/solo_screen.dart (mới). Nhận dạng / dịch dùng lại HostPipeline, cả hai người ở chế độ
  "Giữ để nói": ngôn ngữ biết chắc từ nút được bấm, không phải đoán.
- Nút nói: chạm để bắt đầu, chạm lại để kết thúc; hoặc giữ rồi buông. Quên tắt: 10 giây không nghe thấy chữ nào thì tự kết thúc.
- Chỉ đọc khi không ai đang nói. Câu dịch xong giữa lượt được giữ tới lúc buông nút. Người kia bấm nói → bỏ phần chưa đọc;
  chính người nói bấm tiếp → đọc lại sau khi nói xong.
- HostPipeline.sharedPhone: bỏ quy tắc chống vọng. Nếu giữ thì câu chào đáp lại giống bản dịch vừa đọc ("안녕하세요") bị bỏ mất.
- AudioEngine: audioStart thêm tham số `speaker` – luôn dùng loa ngoài + micro điện thoại, kể cả khi đang nối tai nghe.
- TtsEngine: đổi ngôn ngữ thì quên giọng đã nhớ (nếu không, sau khi bộ đọc khởi tạo lại, câu Hàn bị đọc bằng giọng Việt).
- soniox.dart (cả chế độ hai máy): buông nút khi Soniox chưa nối xong → lệnh chốt câu được gửi sau âm thanh chờ, trước đây bị mất.
- Chỉ xin quyền micro; không chạy dịch vụ nền: xuống nền là tắt micro và Soniox. Để không quá "Tự nghỉ" phút thì đóng Soniox.
- Test: sim_test/solo_test.dart (11), bộ đầy đủ 302/302; test/solo_screen_test.dart. Máy ảo (tool/emulator_crash_test/solo_main.dart,
  Soniox và model giả): nói hai chiều, chen ngang, Home rồi mở lại, cuộc gọi đến, mất mạng, xoay ngang, kết thúc – không crash.
- **Chưa thử với key thật và điện thoại thật:** mục 1.12–1.14 trong KIEM_THU_THIET_BI.md.

## Bản 5.29 – dịch theo ngữ cảnh, xưng hô đúng, nhanh hơn; gộp hai bản 5.28
Số liệu dưới đây lấy từ 1.063 câu của 5 phiên máy chủ trong nhật ký thật 29/11 (bản 5.20, Soniox v5, claude-haiku-5-5).
- **Dịch theo ngữ cảnh.** Trước đây mỗi câu được dịch riêng lẻ. Giờ gửi kèm tối đa 4 câu vừa nói trong 60 giây, ghi rõ ai nói.
  Chỉ dùng câu gốc: không phải chờ câu trước dịch xong, bản dịch sai không lan sang câu sau. Bỏ câu nhiễu / tiếng vọng.
  Model dịch luôn cả các câu đó thì bị chặn (giới hạn độ dài chặt hơn; cả 1.063 câu thật đều nằm trong giới hạn).
- **Prompt hội thoại + xưng hô.** Prompt cũ là "phiên dịch viên trong cuộc họp"; 41/242 câu Hàn → Việt ra "tôi / bạn". Giờ là hội
  thoại hằng ngày, có mục chọn xưng hô (mặc định "Tôi là anh, đối tác là em"). Soniox nhận cùng văn phong và xưng hô.
  Prompt nằm ở lib/translation/conversation_prompt.dart; translator_core giữ nguyên để khớp bản Windows.
- **Tắt suy nghĩ của Claude (mặc định tắt).** Chờ chữ đầu chiếm ~1,6 giây mỗi câu, phần chữ còn lại chỉ ~0,05 giây. Haiku 5.5 mặc
  định suy nghĩ trước khi trả lời – nghi là nguyên nhân chính, CHƯA đo được bằng key thật. Cài đặt → Model dự phòng & nâng cao;
  "Thử nhanh" giờ chạy cả hai mức để so. Model từ chối tham số này thì app tự bỏ nó và dịch tiếp.
  KHÔNG đặt temperature: Haiku 5.5 trả lỗi 400 với mọi giá trị khác 1, và app coi lỗi 400 là hỏng model tới hết phiên.
- **Câu ngắn không chờ 4 giây.** Có "<end>" của Soniox thì câu một từ ("배고파", "Ừ"), danh từ kết thúc bằng 고/면 ("라면", "망고")
  và đuôi -거든 / -다고 được chốt ngay. Liên từ thật ("밥 먹고"), dấu phẩy, một chữ cái → chờ 1,2 giây. Hiếm gặp: 22/1.063 câu.
- **Soniox.** Soniox nhận kết nối rồi đóng liền (429 / 503): giãn dần 1 → 2 → 4 → 8 giây thay vì nối lại mỗi giây. Đổi mạng mà mạng
  cũ đã chết: chờ 0,5 giây (đang nói dở: 1,5 giây) thay vì luôn 3 giây; mạng cũ còn trả chữ thì vẫn chờ tới 3 giây.
  Mạng đổi đúng lúc đang thử nối dở: thử lại ngay (trước đây lỡ tín hiệu, chờ thêm 4–8 giây).
- **Khác.** Giữ kết nối tới model dịch 60 giây (cũ 20; câu sau lúc im lặng chậm hơn ~0,3 giây). Tối đa 3 địa chỉ máy chủ. Số nhỏ viết
  bằng chữ ("2개" → "hai suất") không còn bị báo lệch: cả 4 lần báo trong nhật ký đều là báo nhầm.
- **Nhật ký.** Độ trễ thêm "chờ chữ đầu" và mức 95%; cuối phiên có dòng "Độ trễ CẢ PHIÊN (model, suy nghĩ, ngữ cảnh)" để so hai phiên.
- Chưa làm (để bản sau): gửi bù âm thanh máy khách khi rớt, ghép đôi cố định, máy khách kiểm tra ngược máy chủ.
- Test: sim_test/v529_test.dart (24). Bộ đầy đủ 290/290, `flutter test` 91/91, translator_core 52/52, `dart analyze` không lỗi.
- **Chưa thử với key thật và hai điện thoại thật:** mục 1.9–1.11 trong KIEM_THU_THIET_BI.md.

## Bản 5.28 (phần dò Wi-Fi) – máy khách dò lại điểm phát cả khi tắt màn hình; ghi đủ dữ liệu Wi-Fi để tìm nguyên nhân rớt mạng
- **Vì sao:** nhật ký 29/11 có 9 lần máy khách mất Wi-Fi (không tính 2 lần điểm phát bị tắt rồi bật lại), lâu nhất 7 phút.
  Nhật ký không có số đo nào, vì lúc Android báo mất Wi-Fi thì không còn gì để đo. 4/9 lần là lúc Wi-Fi riêng của máy chủ đang
  bật; lần 18:46 trùng đúng giây máy chủ chuyển internet từ 4G sang Wi-Fi (nghi ngờ, chưa chứng minh được).
- **Sửa lỗi: dò Wi-Fi khi tắt màn hình.** Bản 5.21 nhờ Android dò lại mỗi 35 giây, nhưng Android từ chối mọi lệnh dò khi app chạy
  nền mà dịch vụ không có kiểu "vị trí". Đo trên máy ảo Android 17, màn hình tắt: không có kiểu này thì startScan() trả false,
  danh sách rỗng; có thì dò được và thấy điểm phát. Giờ dịch vụ của **máy khách** (Điểm phát di động) có thêm kiểu "vị trí"
  (quyền FOREGROUND_SERVICE_LOCATION). App không đọc tọa độ. Android không cấp thì chạy như bản cũ.
- **Vào nhầm mạng khác:** trước đây app ngừng dò ngay khi có bất kỳ Wi-Fi nào. Giờ sau 12 giây không thấy máy chủ thì dò tiếp.
- **Nhật ký máy khách:** đo sóng mỗi 5 giây, khi rớt ghi 60 giây trước đó: "Sóng Wi-Fi trước khi mất: -46 -58 -74 dBm ·
  5745 → 5500 MHz · 780 → 120 Mbps · màn hình tắt · đo lần cuối 3 giây trước"; ghi khi điểm phát đổi kênh; trong lúc rớt ghi
  "Dò Wi-Fi: THẤY / KHÔNG thấy điểm phát / không đọc được (lý do)".
- **Máy chủ:** ghi mỗi lần Wi-Fi riêng bật, tắt, đổi kênh; đang bật thì hiện lời nhắc nên tắt (chỉ chữ, không bíp, không rung).
- Đổi tên mạng / cổng mạng / kênh khi hai máy vẫn nói chuyện được thì không ngắt kết nối: đã đúng từ trước, giờ có bài thử giữ.
- Chưa làm: máy khách kiểm tra ngược máy chủ (xác thực hai chiều) – đổi cách bắt tay, để bản sau.
- Test: sim_test/v528_test.dart (8). Bộ đầy đủ 261/261, `flutter test` 86/86, `dart analyze` không lỗi.
- **Chưa thử trên hai điện thoại Samsung thật:** mục 2.27 và 2.28 trong KIEM_THU_THIET_BI.md.

## Bản 5.28 (phần TCP) – máy khách không còn báo "đã kết nối" trên Wi-Fi vừa mất
- **Lỗi:** máy khách đã gửi khóa phiên, đang chờ máy chủ trả lời thì Android báo mất Wi-Fi. Lệnh "nối lại" chỉ đóng kết nối
  đã xác thực, không đóng kết nối đang chờ; trả lời của máy chủ đến sau đó vẫn được công nhận → máy khách báo "Đã kết nối"
  trên socket của mạng đã mất, tới khi hết 5 giây không có gói mới tự nối lại. Nếu Wi-Fi có lại ngay, trả lời muộn của mạng
  cũ cũng được nhận. Tái hiện bằng test với TCP thật trên máy tính.
- **Sửa (chỉ `TcpGuestLink` trong lib/link/tcp_link.dart, LinkSession không đổi):**
  - Mỗi lần mất Wi-Fi tăng một số thứ tự mạng và đóng ngay kết nối đang chờ xác thực.
  - Lần nối chỉ được công nhận nếu vẫn cùng số thứ tự mạng, Wi-Fi còn, phiên chưa kết thúc. Kiểm tra cả lúc TCP vừa mở
    (chưa gửi khóa phiên) và lúc nhận trả lời xác thực.
  - Bấm Kết thúc đóng luôn kết nối đang chờ (trước đây chờ hết hạn xác thực 3 giây).
  - Đổi mạng giữa lúc đang thử danh sách địa chỉ: bỏ các địa chỉ còn lại của mạng cũ, thử lại ngay (không chờ).
- Test: test/tcp_link_test.dart thêm 5 bài – mất Wi-Fi lúc chờ xác thực; mạng A mất, mạng B có ngay, A trả lời trễ;
  Kết thúc lúc đang chờ; 100 lần mất Wi-Fi liên tiếp; mất rồi vào lại đúng máy chủ, gửi nhận hai chiều. 4 bài đầu
  fail trên 5.27, pass trên 5.28.
- Không đổi: ngưỡng kết nối, cách chọn mạng, giao thức (máy chủ 5.27 và máy khách 5.28 vẫn nối được với nhau).
- Chưa thử trên máy thật: mục 3.2b trong KIEM_THU_THIET_BI.md.

## Bản 5.27 – câu không còn mất im lặng khi tai nghe chưa sẵn sàng; gộp nhánh codex/kovi-p0-watchdog
- **Vì sao:** nhật ký máy thật 29/11, phiên 18:36. Sau cuộc gọi lúc 18:53, tiếng kẹt ở loa thoại điện thoại từ 18:54:11 tới
  hết phiên (16 phút). 18/26 câu Hàn → Việt của phiên rơi vào lúc này và bị bỏ mà nhật ký không ghi gì. Bản 5.21 đã thêm
  cách tự mở lại âm thanh khi kẹt; bản này giữ câu trong lúc chờ và ghi lý do mỗi lần bỏ câu.
- **Từ nhánh codex:**
  - Tai nghe chưa sẵn sàng thì câu chờ trong hàng tối đa 2 giây, không bị bỏ ngay. Không có tai nghe thì vẫn không đọc ra loa.
  - Bộ đọc: câu bị dừng báo "stopped" (không còn báo "done"); Android từ chối đọc thì thử lại một lần, trong lúc đó các câu sau
    vẫn chờ; tín hiệu về muộn của lần đọc cũ bị bỏ qua.
  - Máy vừa "ngủ" dậy (bộ hẹn giờ trễ): gửi ping thử thêm một nhịp trước khi ngắt kết nối. Bấm Tiếp tục thì ping ngay.
  - Trở lại app thì thử bật lại dịch vụ chạy nền nếu nó đã tắt. Bấm Kết thúc rồi mở phiên mới ngay thì phiên mới không bị tắt theo.
  - Máy khách: màn hình chính có thẻ "Nối lại phiên máy khách" trong 15 phút nếu app bị đóng giữa phiên (lưu trong kho bảo mật,
    xóa khi kết thúc phiên).
- **Thêm ở 5.27:**
  - Tai nghe Bluetooth vẫn nối mà tiếng chưa sang (app đang chuyển lại / mở lại âm thanh): giữ câu tới **10 giây** thay vì 2.
    Mỗi lần kẹt chỉ một câu được chờ lâu; kẹt hẳn thì các câu sau bỏ sau 2 giây, không nối đuôi nhau chờ.
  - Dart và Kotlin dùng chung một điều kiện "bộ đọc sẽ ra tai nghe" (`tts_headset`). Trước đó hai bên có thể lệch nhau
    → Dart cho đọc, Kotlin từ chối, câu mất ngay.
  - Nhật ký ghi: số bản ở đầu mỗi phiên ("KoVi Talk 5.27"); mỗi câu bị bỏ có lý do, đường phát và số câu đang chờ, ví dụ
    "TTS drop id=… reason=route_timeout route=Loa thoại điện thoại, tai nghe có nối mà tiếng chưa sang waiting=0".
- Test: sim_test/v527_test.dart (6). Bộ đầy đủ 253/253, `dart analyze` không lỗi.
- Máy ảo (bản release): phiên máy chủ, cuộc gọi giả lập 13 giây → tạm dừng rồi tự mở lại âm thanh; nhật ký ghi "KoVi Talk 5.27";
  Kết thúc thì dịch vụ nền tắt, không crash. Bộ đọc Android thật: đọc xong, dừng giữa chừng, không tai nghe thì không ra loa,
  đọc lại được sau khi dừng.
- **Chưa thử với tai nghe Bluetooth thật** (máy ảo không có Bluetooth): mục 4.2f và 4.2i trong KIEM_THU_THIET_BI.md.

## Bản 5.26 – đợt 3 theo đề xuất sửa lỗi ngày 09/12: dọn các lỗi nhỏ còn lại
- **Hủy bản dịch đang trả dở (mục 2.5).** Bài thử viết trước xác nhận lỗi: sau `abort()` kết nối HTTP tới model vẫn mở
  hơn 5 giây (tới khi máy chủ tự đóng). Giờ đọc phản hồi bằng `StreamSubscription` và hủy nó ngay khi `abort()`:
  kết nối đóng trong vòng 1 giây. Áp dụng cho cả lúc hết giờ, lúc model trả lời lan man và lúc kết thúc phiên.
- **Nhập file từ điển (mục 1.5).** Đọc ở luồng nền, dừng ngay khi quá 5 MB: chọn nhầm video / file nặng trên Drive không
  còn làm treo app hay hết bộ nhớ.
- **Trả kết quả về luồng chính.** "Gửi nhật ký" (logcat của app) và "Lưu vào Tải về" trước đây trả kết quả cho Flutter
  từ luồng nền; giờ chuyển về luồng chính như Flutter yêu cầu.
- **`CrashGuard.ownLogcat` (mục 2.6):** dùng `StringBuffer` có khóa; logcat treo quá 4 giây thì `destroyForcibly()`.
- **Điểm phát riêng của app (mục 2.7):** tắt / bật lại trong lúc chờ địa chỉ IP thì không còn báo "đã bật" cho điểm phát
  đã đóng.
- **"Thử nhanh" trong Cài đặt:** rời màn hình Cài đặt giữa chừng thì dừng, không gọi API cho các câu còn lại.
- **Wi-Fi đã lưu ở máy khách:** chỉ lưu bản băm SHA-256 (tên mạng + mật khẩu), không còn mật khẩu dạng chữ thường. Bản
  cũ lưu chữ thường: khớp thì đổi sang bản băm (không hỏi lưu Wi-Fi lại); không khớp thì xóa.
- **Giới hạn kết nối chưa xác thực ở máy chủ:** tối đa 5. Đầy thì đóng kết nối chờ CŨ NHẤT để nhận kết nối mới.
  (Cách "từ chối kết nối mới" bị bài `chaos_test` bắt: vài kết nối "nối rồi im lặng" chặn máy khách thật 3 giây.)
- **Ping:** màn hình Chẩn đoán và nhật ký cùng ghi "ping nhận X / gửi Y".
- Test: sim_test/v526_test.dart (6: hủy giữa chừng đóng kết nối < 1 giây; giới hạn kết nối chờ + máy khách thật vẫn vào;
  SHA-256 đúng chuẩn; chuỗi lưu không chứa mật khẩu; chuyển bản cũ sang bản băm). Bộ đầy đủ 239/240: chỉ trượt bài
  chập chờn `weak_signal_test` "12 KB/s" (độ trễ đúng 2500, cần < 2500). Tắt phần dọn hàng chờ của 5.25 thì bài này
  vẫn trượt 2/3 lần → không phải lỗi mới.
- Máy ảo (bản release): bắt đầu phiên máy chủ, Chẩn đoán, Gửi nhật ký → Lưu vào Tải về (file có logcat và dòng
  "ping nhận 0 / gửi 0"), Kết thúc: dịch vụ nền tắt, khóa giữ máy thức nhả, không crash.

## Bản 5.25 – đợt 2 theo đề xuất sửa lỗi ngày 09/12: ổn định và trải nghiệm
- **Máy khách dùng Cài đặt của chính nó (mục 1.4).** Trước đây phiên khách không nhận Cài đặt, nên tốc độ đọc luôn 1.1,
  không đọc ra loa khi thiếu tai nghe, và luôn giữ màn hình sáng. Giờ `LinkSession.guest(info, settings)` dùng tốc độ đọc,
  "Đọc ra loa khi không có tai nghe" và "Giữ màn hình sáng" của máy khách.
- **Model quên thẻ `<dich>` (mục 1.6).**
  - Trước: mảnh trả về không có thẻ không được tính là "đã có chữ đầu tiên", nên sau 4 giây (`firstTokenTimeout`) bản dịch
    đúng bị hủy oan và chuyển sang model dự phòng.
  - Giờ: có chữ là tính. Chốt chặn mới: đã hơn 300 ký tự mà chưa có thẻ `<dich>` và có lời "suy nghĩ" → coi là trả lời
    lan man, chuyển ngay sang model dự phòng (nhật ký: "… trả lời lan man, không có bản dịch trong thẻ").
    Câu dài dịch thẳng không có lời "suy nghĩ" vẫn được giữ.
- **Khóa giữ máy thức không còn giới hạn 6 giờ (mục 1.2).** Khóa nhả khi dịch vụ dừng; nếu hệ thống thu hồi thì lấy lại.
- **Bộ đọc khởi tạo lại (mục 1.1).** Khôi phục ngôn ngữ và giọng trước, rồi mới đọc lại câu đang chờ (trước đây câu đó có
  thể bị đọc bằng giọng mặc định). Kết quả khởi tạo được xử lý trên luồng chính.
- **Lần đọc lỗi không còn làm sai tốc độ đọc ước tính (mục 2.4).** Chỉ lần đọc xong trọn vẹn mới được tính.
- **Dừng âm thanh (mục 2.3).** Tắt micro và loa trước, rồi mới chờ luồng thu/phát thoát (trước đây có thể chờ đủ 2 × 0,5 giây).
- **Soniox rớt rồi nối lại (mục 2.1).**
  - Rớt ngắn (dưới 5 giây): giữ âm thanh còn đọng, bỏ các lệnh cũ, chỉ giữ MỘT lệnh chốt câu và đặt nó sau cùng.
  - Rớt lâu: bỏ cả âm thanh cũ (cộng vào phần âm thanh bị bỏ) và lệnh chốt câu cũ, vì câu đó đã quá cũ.
- **Máy khách:** Wi-Fi vừa rớt thì thôi thử nối lại các địa chỉ cũ, chờ mạng lên lại (`TcpGuestLink._loop`).
- Test: sim_test/v525_test.dart (6: máy khách tắt giữ màn hình sáng; model quên thẻ vẫn dùng model chính; lan man → dự phòng
  ngay; câu dài không thẻ không bị coi là lan man; Soniox rớt ngắn / rớt lâu). Bộ đầy đủ 235/235, `dart analyze` không lỗi.
- Chưa thử trên máy thật.

## Bản 5.24 – đợt 1 theo đề xuất sửa lỗi ngày 09/12: dự phòng Soniox 3 nấc, hội thoại từ .jsonl, logcat qua giao thừa
- **Dự phòng Soniox 3 nấc + ghi nhật ký (mục 1.3).**
  - Lỗi của bản 5.22: khi Soniox từ chối cấu hình mới (lỗi 400), dòng "Soniox không nhận cấu hình mới" bị nuốt mất.
    Nguyên nhân: `_connectOnce()` trả `true`, nên `_failures = 0` và app phát trạng thái "connecting" thay cho dòng đó.
    `HostPipeline` cũng không ghi trạng thái Soniox vào nhật ký. Vì vậy không biết máy thật đang chạy v6 hay v5.
  - Giờ có 3 nấc: `stt-rt-v6` + bối cảnh + từ riêng → `stt-rt-v6` chỉ từ riêng → `stt-rt-v5` chỉ từ riêng.
    Mỗi nấc chỉ lùi khi gặp lỗi 400. Lỗi 401/402/403 vẫn dừng hẳn. Hết nấc thì dừng như cũ.
  - Hai micro chung nấc (`SonioxTier`): micro này lùi nấc thì micro kia nối thẳng ở nấc đó.
  - Nhật ký sự kiện ghi:
    - mỗi lần lùi nấc: "Soniox (micro Đối tác) không nhận cấu hình "v6 + bối cảnh" → dùng "v6 không bối cảnh" (…)";
    - khi cấu hình đã CHẠY ĐƯỢC (tin nhắn đầu tiên không lỗi của phiên): "Soniox (micro Tôi): đang dùng stt-rt-v6 – v6 + bối cảnh".
      Ghi ở thời điểm này để không ghi nhầm cấu hình vừa gửi đi rồi bị từ chối;
    - khi Soniox không nhận âm thanh nhẹ: "Soniox (…) không nhận âm thanh nhẹ → dùng âm thanh thường".
  - **Cần thử với key Soniox thật trước 15/12/2026:** chạy 5 phút, đọc dòng "Soniox (…): đang dùng …" trong nhật ký máy chủ.
- **Hội thoại khi gửi nhật ký (mục 2.2).**
  - Bản `.md` chỉ được xuất lúc kết thúc phiên bình thường. Phiên bị Android tắt, app crash, hoặc gửi nhật ký giữa phiên
    thì phần hội thoại ghi "(không có)" (đã gặp ở phiên 18:21 ngày 29/11).
  - Giờ đọc từ `session_*.jsonl`: mỗi câu giữ bản ghi cuối, xếp theo thứ tự, lấy 300 câu cuối.
- **Logcat qua giao thừa.** Logcat không ghi năm. Phiên bắt đầu tháng 12 mà dòng log tháng 1 thì tính là năm sau (và ngược
  lại), nên các dòng sau 00:00 ngày 01/01 không còn bị lọc mất.
- **Bộ thử Dart thuần:** `run_tests.sh` bỏ thêm `lib/ui/` (giao diện mới của bản 5.23 cần Flutter), nếu không `dart analyze` báo lỗi.
- Test: sim_test/v524_test.dart (9). Bộ đầy đủ 228/229: bài `weak_signal_test` "mạng gửi lên 12 KB/s" trượt ở ngưỡng
  thời gian (2500 ms, cần < 2500). Chạy lại bằng `soniox.dart` của bản 5.23 cũng trượt 2/3 lần → bài thử chập chờn theo
  tải máy, không phải lỗi mới.
- Máy ảo (bản release): bắt đầu phiên máy chủ → vuốt khỏi đa nhiệm → mở lại: đúng phiên, dịch vụ chạy nền vẫn bật,
  không crash. Phần Soniox thật chưa thử (máy tính không có key).

## Bản 5.22 – bỏ cảnh báo nóng máy; Soniox model v6 + bối cảnh hội thoại; đo độ trễ từng chặng
Người dùng báo (30/11): (1) bỏ cảnh báo máy nóng; (2) bản dịch máy khách → máy chủ chậm hơn nhiều so với chiều ngược
lại; (3) Soniox nhận tiếng Hàn / tiếng Việt chưa tốt với câu nói thường ngày.
- **Nóng máy chỉ ghi nhật ký.** Không hiện chữ, không bíp / rung, không báo máy kia nữa (máy thật hay báo "nóng mức 3"
  ở 36–37°C mà vẫn chạy bình thường). Nhật ký vẫn ghi "Nhiệt độ …°C, mức nóng Android N – NÓNG / đã nguội".
- **Chiều máy khách → máy chủ chậm: đo trước, chưa đoán.** Nhật ký 29/11 chỉ có thời gian DỊCH (từ lúc Soniox chốt
  câu tới lúc dịch xong): câu máy khách lại NHANH hơn (trung vị 1,2 giây, 90% dưới 2,4 giây; câu máy chủ 1,8 / 3,1 giây,
  1.063 câu). Vậy phần chậm nằm ở chặng chưa đo: âm thanh máy khách đi qua Wi-Fi tới máy chủ (máy tính bảng chạy nền,
  tắt màn hình – cùng nguyên nhân với chuyện rớt của bản 5.21), Soniox xử lý chậm (mạng di động gửi lên phải chở
  âm thanh của cả hai micro), hoặc chờ tới lượt đọc. Code phía máy chủ không có chỗ nào giữ câu của máy khách lại.
  Giờ đo cả bốn chặng (lib/link/latency_stats.dart):
  - Âm thanh máy khách tới chậm: mỗi gói mang giờ thu theo đồng hồ máy khách; lấy độ lệch nhỏ nhất trong 5 phút làm
    mốc (lệch đồng hồ + đường đi nhanh nhất) → trễ = độ lệch − mốc. Không cần đồng bộ đồng hồ hai máy.
  - Soniox chậm (từng micro), thời gian dịch, và từ lúc Soniox chốt câu tới lúc bắt đầu đọc vào tai (máy chủ tự đọc;
    máy khách đã báo "tts start" kèm mã câu).
  - Mỗi 5 phút một dòng "Độ trễ 5 phút qua – Đối tác→Tôi (n câu): … | Tôi→Đối tác (n câu): …". Âm thanh máy khách
    tới chậm từ 2 giây: ghi giờ cụ thể (tối đa mỗi phút một dòng) "Âm thanh máy khách tới máy chủ chậm X giây".
- **Soniox: model stt-rt-v6 + bối cảnh.** Trang model của Soniox: stt-rt-v5 (app đang dùng) đã "ngừng hỗ trợ", gỡ hẳn
  15/12/2026; stt-rt-v6 là bản hiện hành ("dùng bối cảnh hiệu quả hơn"). Thêm `context.general` (5 cặp: lĩnh vực hội
  thoại đời thường, bối cảnh đi chơi / ăn uống / mua sắm, hai người Việt – Hàn thân nhau, văn nói thân mật, các ngôn
  ngữ) và `context.text` (mô tả ngắn, có ví dụ banmal / anh–em); giữ `terms` như cũ. Soniox từ chối cấu hình mới (lỗi
  400) thì tự nối lại bằng đúng cấu hình 5.21 (v5, chỉ `terms`) – không dừng nhận dạng. Lỗi 401/402/403 vẫn dừng như cũ.
  Chưa thử với Soniox thật (máy tính không có key) – (bản 5.22 không ghi được dòng này – đã sửa ở 5.24: dòng "Soniox (…): đang dùng …").
- Đọc 66 câu tiếng Hàn / 382 câu tiếng Việt dài trong nhật ký: tiếng Việt phần lớn đúng; tiếng Hàn sai nhiều hơn
  (một số câu ra chữ vô nghĩa). Âm thanh của máy khách đi đường dài hơn (micro tai nghe Bluetooth
  hoặc micro máy tính bảng → Wi-Fi → máy chủ → Soniox) và hay bị chuyển "âm thanh nhẹ" 8 kHz khi mạng gửi lên chậm
  (26 lần trong ngày, cả hai micro) – 8 kHz làm nhận dạng kém đi rõ. Hướng tiếp: nén âm thanh bằng Opus thay cho
  8 kHz (nhẹ hơn mà giữ 16 kHz) – chưa làm.
- Test máy tính: sim_test/v522_test.dart (6) – tổng 221/221.

## Bản 5.21 – sửa 5 lỗi từ nhật ký dùng thật cả ngày 29/11
Nhật ký 29/11 (5 phiên, 08:56–19:34, máy chủ điện thoại Android 13 + tai nghe Bluetooth, máy khách máy tính bảng Android 16 + tai nghe Bluetooth, bản 5.20). Phiên 10:54 chạy 7,5 tiếng gần như không rớt; phiên 19:10 không
rớt lần nào.
- **Hai phiên máy chủ chạy cùng lúc (18:21).** Màn hình app bị đóng (18:21:09) rồi mở lại (18:21:19). Phiên cũ vẫn chạy
  nền, vẫn nối máy khách, nhưng 18:21:50 một phiên máy chủ MỚI được bắt đầu. 18:21:59 phiên cũ kết thúc (máy khách
  bấm Kết thúc) và tắt luôn micro + dịch vụ chạy nền mà hai phiên dùng chung. Từ đó, cứ app xuống nền 5–6 giây là
  Android tắt micro: "mic_silenced", 8 lần. Đây đúng là luật "chỉ dùng micro khi đang mở app" của Android khi không có
  dịch vụ chạy nền. Người dùng máy khách báo không nghe thấy tiếng máy chủ. 18:36:13 app bị dọn vì thiếu RAM ở mức
  ưu tiên 400, tức app nền thường, không có dịch vụ chạy nền. Chưa tái hiện được cách phiên mới được mở: máy ảo vuốt
  tắt rồi mở lại thì vẫn về đúng màn hình phiên cũ. Sửa phòng hờ:
  - Mỗi lúc chỉ cho chạy một phiên: bắt đầu phiên mới thì kết thúc phiên cũ trước.
  - Mỗi 10 giây kiểm tra dịch vụ chạy nền. Bị tắt giữa phiên thì bật lại (tối đa 3 lần), có ghi nhật ký.
- **Tai nghe kẹt ở loa thoại sau cuộc gọi (18:54–19:10, 16 phút).**
  - Sau cuộc gọi điện thoại, app mở lại âm thanh, nhưng tiếng ra loa thoại điện thoại.
  - App chuyển sang tai nghe hơn 40 lần (mỗi 2 giây, rồi mỗi 30 giây). Android lần nào cũng báo thành công nhưng tiếng không
    sang.
  - Phiên mới lúc 19:10, mở âm thanh từ đầu, thì chạy ngay.
  - Sửa: 3 lần chuyển liền nhau mà tiếng không hề sang tai nghe thì mở lại micro + loa từ đầu (tối đa 2 lần, cách nhau
    ≥ 15 giây). App phân biệt trường hợp này với tai nghe "nhả" (bounce): kiểm tra lại 0,7 giây sau mỗi lần chuyển.
  - Vẫn không được thì hiện cảnh báo: cất tai nghe vào hộp rồi lấy ra, hoặc tắt/bật Bluetooth.
  - Nhật ký: "headset_stuck_restart:N", "headset_stuck".
- **Câu rác "�<end>" dịch ra "[?]" (12 lần, phần lớn câu tiếng Hàn).**
  - Soniox đôi khi trả token hỏng: mảnh ký tự lỗi U+FFFD dính vào dấu hết câu.
  - App so khớp chính xác `<end>` nên trượt. Câu đó bị chốt kiểu dự phòng ("Chưa trọn câu"), gửi đi dịch và hiện "[?]".
  - Sửa: bỏ U+FFFD khỏi mọi token và tách `<end>` / `<fin>` ở cuối token.
  - Câu không còn chữ / số nào thì bỏ qua, không dịch (lý do "noise").
- **Đang tạm dừng: ngắt / nối lại liên tục, bíp vô ích.**
  - Phiên 08:56 tạm dừng 40 phút (08:58–09:39) thì ngắt / nối 30 lần. Lần nào cũng nối lại trong 0–11 giây, kèm 6 lần
    bíp + rung "Mất kết nối".
  - Chỉ máy khách ghi "Không nhận được dữ liệu 5 giây"; máy chủ chỉ thấy kết nối đóng. Vậy chiều máy chủ → máy tính bảng
    nghẽn còn chiều ngược lại vẫn thông: đúng kiểu Wi-Fi tiết kiệm pin của máy tắt màn hình khi gần như không có dữ liệu.
  - Wi-Fi riêng của máy chủ lúc đó TẮT, sóng máy khách -31…-56 dBm (tốt) → bỏ được nghi vấn "Wi-Fi máy chủ".
  - Lúc đang dịch thì hiếm rớt (phiên 10:54: 7 tiếng, vài lần).
  - Sửa: khi tạm dừng, 15 giây im lặng (thay vì 5) mới ngắt. Mất kết nối lúc tạm dừng phải kéo dài 30 giây mới bíp.
- **Máy khách rớt hẳn khỏi điểm phát 3–7 phút.**
  - Các lần: 10:14–10:17, 10:33–10:36, 11:05–11:12, 11:18–11:24, 13:24–13:27, 18:23–18:25, 18:46–18:50.
  - Lúc đó màn hình tablet tắt. Nối lại ngay khi có người mở màn hình (18:50:38 mở app là vào được).
  - Lý do: lúc tắt màn hình Android dò Wi-Fi rất thưa.
  - Sửa: rớt Wi-Fi thì app nhờ Android dò lại sau 4 giây rồi mỗi 35 giây, đúng giới hạn 4 lần / 2 phút của Android.
    Kết quả dò mới giúp Android tự nối lại điểm phát sớm hơn.
  - Chưa thử trên máy thật: máy ảo không có điểm phát.
- Không phải lỗi app:
  - Phiên 18:21 / 18:36 máy chủ lại bật Wi-Fi riêng ("-127 dBm" = đang dò). 18:35:52 điểm phát đổi kênh 5745 → 5500 MHz
    theo Wi-Fi của máy, làm máy khách rớt.
  - "Mạng gửi lên chậm" nhiều lần khi dùng dữ liệu di động.
  - Máy nóng 37°C (12:12, 12:20, 18:10).
- Test máy tính: sim_test/v521_test.dart (6: token "�<end>", tách chữ dính dấu hết câu, tạm dừng chờ 10–15 giây mới ngắt và không bíp, không tạm dừng vẫn 5 giây, phiên mới kết thúc phiên cũ cùng vai) – tổng 215/215. Quy tắc một phiên tính theo vai (máy chủ / máy khách), vì bài thử chạy cả hai vai trong một tiến trình.
- Máy ảo (bản 5.21 release): bắt đầu phiên máy chủ → vuốt app khỏi đa nhiệm → mở lại: về đúng phiên cũ, dịch vụ chạy nền vẫn bật, không có phiên thứ hai. Chưa thử được trên máy ảo: tai nghe kẹt sau cuộc gọi (máy ảo không có Bluetooth), dò lại Wi-Fi (máy ảo không có điểm phát), bật lại dịch vụ chạy nền khi bị tắt.

## Bản 5.20 – âm thanh không còn nhảy qua lại giữa tai nghe và điện thoại; giữ Wi-Fi khi tắt màn hình
Từ nhật ký thử thật 28/11 (máy chủ điện thoại Android 13, tai nghe Bluetooth, bản 5.19):
- **Âm thanh nhảy qua lại (lỗi do bản 5.19).** 18:31:57–18:33:22: cứ ~2 giây app chuyển sang tai nghe, ~1 giây sau
  Android / tai nghe lại trả âm thanh về loa thoại điện thoại, rồi app chuyển lại… suốt 1,5 phút (micro cũng nhảy
  theo). Watchdog của 5.19 thử lại mỗi 2 giây và đếm lại từ đầu mỗi lần chuyển được. Giờ: tai nghe "nhả" trong vòng
  15 giây sau khi được chọn thì giãn thời gian thử lại 4 → 8 → 16 → 30 giây; giữ được 20 giây thì về bình thường;
  tai nghe ngắt hẳn rồi nối lại, hoặc bấm "Tìm lại tai nghe", thì thử ngay. Nhật ký: "Âm thanh: headset_bounce:N"
  (N = số giây chờ). Phần tự chuyển về tai nghe khi nối lại của 5.19 chạy đúng trong nhật ký (18:46:31, 19:15:33).
- **Wi-Fi lúc tắt màn hình.** App chỉ giữ khóa Wi-Fi "độ trễ thấp" – Android chỉ bật khóa này khi app ĐANG HIỆN và màn
  hình SÁNG; tắt màn hình là Wi-Fi vào chế độ tiết kiệm pin. Giờ giữ thêm khóa "hiệu năng cao" cho lúc tắt màn hình
  (Android hướng dẫn giữ cả hai). Chỉ có tác dụng trên Android 13 trở xuống: từ Android 14 khóa này bị bỏ, Android tự
  đổi nó thành khóa "độ trễ thấp" (máy ảo Android 17: `dumpsys wifi` ghi "0 full high perf, 2 full low latency",
  tắt màn hình thì "Current operation mode: 0").
- **Máy khách rớt rồi nối lại – đã đối chiếu nhật ký hai máy, nguyên nhân gốc CHƯA chắc.** Máy khách: máy tính bảng
  bản Wi-Fi (Android 16) → khóa Wi-Fi ở trên không giúp được máy này.
  - Mỗi lần rớt, CẢ HAI máy cùng ghi "Không nhận được dữ liệu 5 giây" trong cùng 1–2 giây (18:33:39/40, 18:34:02/03,
    18:35:12/13, 18:39:05/07…) → đường truyền giữa hai máy nghẽn cả hai chiều, không phải app một bên bị treo. Wi-Fi
    máy khách KHÔNG rớt (không có "Wi-Fi máy khách: lost" sau 18:31:26).
  - Có lần nghẽn lâu: nối lại mất 20 giây (18:35:20→18:35:40, 18:39:07→18:39:26), một lần gần 1 phút
    (19:03:46→19:04:45) – lúc đó máy khách thử nối mỗi ~3 giây mà không tới được máy chủ.
  - 18:31:27–18:33:36 (máy khách đang mở app, màn hình sáng) không rớt lần nào; rớt bắt đầu 4 giây sau khi máy khách
    chuyển xuống chạy nền. Nhưng 18:40–18:53 không rớt (không biết màn hình lúc đó). Đang tạm dừng (tai nghe cả hai máy
    đã nhả micro) vẫn rớt → không phải chỉ do Bluetooth.
  - Nghi: Wi-Fi tiết kiệm pin của máy khách lúc tắt màn hình; máy chủ còn bật Wi-Fi riêng (đầu phiên máy chủ đang dùng
    Wi-Fi, 18:31:44 "Wi-Fi → dữ liệu di động") nên chip Wi-Fi bỏ kênh điểm phát đi dò / nối Wi-Fi nhà; máy tính bảng
    nhớ Wi-Fi nhà (đầu phiên vào nhầm 192.168.0.1) nên dò để chuyển mạng.
- **Sửa báo nhầm "nối nhầm mạng".** 12 giây "có Wi-Fi mà không thấy máy chủ" được tính từ lúc VÀO Wi-Fi (đầu phiên) →
  mỗi lần rớt, 1 giây sau máy khách đã báo "Đã nối Wi-Fi nhưng không thấy máy chủ – có thể đang nối nhầm mạng" + bíp +
  rung (nhật ký máy khách: 9 lần). Giờ tính từ lúc mất kết nối. Test: sim_test/v520_test.dart (code cũ trượt đúng ở
  giây thứ 1).
- **Nhật ký ghi thêm lúc mất kết nối** (cả hai máy): màn hình tắt / sáng, máy đang ngủ sâu (Doze), Wi-Fi máy khách
  (dBm · MHz · Mbps), máy chủ có đang bật Wi-Fi riêng không. Dòng "Lúc mất kết nối: …" – lần sau đọc là biết rớt vì đâu.
- Test máy tính 209/209. Máy ảo: tắt màn hình 19/19.

## Bản 5.19 – tai nghe Bluetooth nối lại thì tự chuyển về tai nghe (không phải bấm)
Báo lỗi: tắt tai nghe rồi bật lại, máy đã thấy tai nghe nhưng âm thanh vẫn ở loa điện thoại; phải bấm dải cam
"Chưa dùng được tai nghe" mới chuyển. Nguyên nhân: app chỉ chọn lại thiết bị MỘT lần, 0,4 giây sau khi Android báo có
thiết bị mới. Tai nghe bật lại nối phần "nghe nhạc" trước, phần "cuộc gọi" (có micro) 1–3 giây sau – lúc app chọn thì
phần cuộc gọi chưa sẵn sàng → ở lại loa, rồi không thử lại nữa. Bấm dải cam gọi đúng hàm chọn đó nên chuyển được.
- **Thử lại nhiều lần** sau khi có thiết bị nối / ngắt: 0,4 / 1,5 / 3,5 / 7 giây.
- **Watchdog mỗi 2 giây:** đang dùng loa / micro điện thoại mà đã có tai nghe sẵn sàng → tự chuyển (20 giây đầu thử mỗi
  2 giây, sau đó mỗi 10 giây). Đang dùng một tai nghe thì không đổi; người dùng tự chọn "Loa điện thoại" trong Chẩn
  đoán thì giữ loa.
- **Micro theo tai nghe:** một số máy chuyển loa sang tai nghe mà micro vẫn thu bằng micro điện thoại (không báo lỗi).
  Vừa chuyển sang tai nghe mà ~4 giây sau micro vẫn ở điện thoại → mở lại micro + loa một lần
  ("audio_restarted:micro chưa chuyển sang tai nghe").
- **Android 11 trở xuống:** cờ "đã bật Bluetooth" còn từ lần nối trước làm tai nghe nối lại không được bật lại, còn
  loa ngoài bật lúc tai nghe ngắt thì vẫn bật – kể cả bấm "Tìm lại tai nghe" cũng không ăn. Đã sửa.
- Nhật ký ghi mỗi lần đổi thiết bị: "Âm thanh: device:Tai nghe Bluetooth – <tên>".
- Chỉ sửa phần Android (AudioEngine.kt). Máy ảo không có Bluetooth và không giả lập được cắm / rút tai nghe → chưa thử
  được đúng tình huống; chạy lại bài thử hai máy ảo (pair_test.sh): 69/69 đạt, phần mới không tự đổi thiết bị lần nào.
  Cần thử trên máy thật: mục 4.1–4.2 trong KIEM_THU_THIET_BI.md.

## Bản 5.18 – hàng đợi đọc làm cho hội thoại thật giữa hai người, báo "đối tác đang nghe"
Bản 5.17 chống trễ bằng cách BỎ câu (quá 2 câu chờ, hoặc chờ quá 10 giây). Hợp với một người nói một mạch, nhưng hội
thoại thật thì mỗi lượt nói thường 2–4 câu (app tách câu theo dấu câu / chỗ ngừng), bản dịch đến sát nhau: lượt 4 câu
mất câu 2, câu thứ 3–4 (hay là câu hỏi cần trả lời) dễ bị bỏ vì chờ quá 10 giây. Trong lúc người kia nghe thì người
nói im chờ, nên trễ không dồn qua các lượt – nghe chậm một chút được, mất câu thì không.
- **Không bỏ câu trong một lượt nói.** Bỏ giới hạn 2 câu chờ (chỉ còn chặn an toàn 12 câu) và hạn chờ 10 giây. Chỉ bỏ
  câu người kia đã nói xong quá 30 giây (mạng chậm làm dồn – cuộc nói chuyện đã sang chuyện khác).
- **Đọc nhanh dần để đuổi kịp.** Trước mỗi câu, app ước thời gian còn phải đọc (độ dài chữ × tốc độ đọc thật của máy,
  tự học từ các câu đã đọc) và độ trễ của câu đó: quá 8 giây → đọc nhanh ×1,15; quá 15 giây → ×1,3 (tối đa tốc độ 1,6).
  Hết dồn thì về tốc độ người dùng chọn. Nhật ký: "Đọc nhanh hơn để đuổi kịp (tốc độ …)".
- **Người nghe trả lời thì bỏ câu cũ còn chờ.** Người đeo tai nghe đó nói một câu thật (không tính câu đáp ngắn
  "네", "Vâng", "Dạ", "OK"…) → các câu của người kia nói TRƯỚC lúc đó mà còn chờ thì bỏ, câu đang đọc đọc nốt; câu
  người kia nói sau đó (đáp lại) vẫn đọc. Máy khách biết người dùng của nó vừa nói ngay khi máy chủ chốt câu (chưa cần
  dịch xong). Nhật ký: "Bỏ đọc một câu cũ: người dùng máy này đã trả lời".
- **"Đối tác đang nghe bản dịch".** Mỗi máy báo máy kia lúc hàng đọc của nó có / hết câu (gói điều khiển
  `{'tts': 'listening', 'listening': bool}`). Máy kia hiện dòng xanh phía trên thanh nói: máy chủ "Đối tác đang nghe
  bản dịch – chờ nghe xong rồi nói tiếp", máy khách "상대방이 번역을 듣고 있어요 – 다 들은 뒤에 말씀하세요". Không
  tính là lỗi (không bíp, không rung). Tạm dừng / mất kết nối thì tắt.
- Chẩn đoán thêm dòng "Đọc bản dịch: bỏ N câu · đọc nhanh N câu · ước … ms/ký tự · máy kia đang nghe".
- Cần cập nhật CẢ HAI máy (máy kia bản cũ không hiện được dòng "đang nghe"; các phần khác vẫn chạy).
- Test máy tính: test/speech_queue_test.dart (12), sim_test/v518_test.dart (8: lượt 5 câu dài đọc đủ và nhanh dần;
  máy khách / máy chủ trả lời thì bỏ câu cũ; "네." không bỏ; dòng "đang nghe" hai chiều; tạm dừng; câu quá 30 giây;
  bộ đọc không báo gì) – tổng 208/208. Sửa máy chủ Soniox giả trong test (lỗi ngẫu nhiên khi app đóng kết nối đúng
  lúc bắt tay – không phải lỗi app).
- Chưa thử trên máy thật: mục 2.24–2.26 trong KIEM_THU_THIET_BI.md (nhất là tốc độ đọc nhanh ×1,3 nghe có rõ không).
- Kiểm tra thêm "tắt màn hình cho đỡ pin" (không sửa code): bài thử mới `tool/emulator_crash_test/screen_off_test.sh` –
  hai máy ảo nối nhau, tắt màn hình cả hai + ép ngủ sâu (Doze) 8 phút, máy ảo KHÔNG được miễn tối ưu pin. Mỗi phút
  đều đạt: dịch vụ nền kiểu micro (`types=0x90`), giữ CPU (`kovi:session`), Android ghi micro `silenced:false`, âm
  thanh máy khách vẫn tới máy chủ, câu dịch vẫn tới máy khách, hai máy vẫn nối. Tạm dừng / tiếp tục lúc màn hình tắt:
  máy khách tự mở lại micro. Không crash / ANR; mở màn hình lại chạy tiếp sau 6 giây. Hướng dẫn sử dụng: thêm mục
  "Tiết kiệm pin: tắt màn hình trong lúc dịch" (mục 7).
