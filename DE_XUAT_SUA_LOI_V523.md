# Đánh giá & Đề xuất sửa lỗi KoVi Talk (v5.23)

Ngày rà soát: 09/12/2026  
Phạm vi: Toàn bộ mã nguồn Kotlin (`android/app/src/main/kotlin/com/kovi/kovi_talk/`), Flutter/Dart (`lib/`), và lõi xử lý (`packages/translator_core/`).

---

## Tổng quan

KoVi Talk v5.23 đã được hoàn thiện khá kỹ qua nhiều vòng thử nghiệm thực tế (v5.1 → v5.23): tách `FlutterEngine` ở cấp `Application` để chạy nền bền bỉ, có `SafeResult` và `CrashGuard`, tự hồi phục tai nghe Bluetooth bị bounce/kẹt, chuyển phiên Soniox không ngắt khi đổi mạng Wi-Fi ↔ 4G, lọc vọng/crosstalk và có bộ test mô phỏng đầy đủ.

Qua rà soát toàn bộ mã nguồn, phát hiện **6 vấn đề mức Cao**, **7 vấn đề mức Trung bình**, và **6 điểm nhỏ về UX / Bảo mật** nên xử lý ở bản cập nhật kế tiếp.

| Mức độ | Số lượng | Trọng tâm |
| --- | :---: | --- |
| **Cao** | 6 | Sai giọng đọc khi TTS reinit, WakeLock hết hạn sau 6 giờ, fallback Soniox v6 trước mốc 15/12/2026, máy khách bỏ qua Settings, OOM/ANR khi chọn file glossary, timeout oan khi model quên thẻ `<dich>` |
| **Trung bình** | 7 | Âm thanh cũ tồn đọng trong `_held` của Soniox, gửi log thiếu hội thoại khi đang chạy/sau crash, `AudioEngine.stop()` chặn UI thread, học sai `msPerChar` khi TTS lỗi, `abort()` không hủy stream HTTP, race trong `CrashGuard`, thiếu check `hotspotGeneration` |
| **Nhỏ & Bảo mật** | 6 | Mật khẩu hotspot lưu text thường trên máy khách, giới hạn kết nối TCP LAN, tô sáng số sai trên UI, đảo thứ tự hiển thị Ping, hủy `_quickTest` khi rời màn hình, edge case logcat qua giao thừa |

---

## 1. Mức CAO — Nên sửa sớm

### 1.1. TTS tự khởi tạo lại (`reinit`) đọc sai ngôn ngữ/giọng & lỗi thread-safety
- **Vị trí:** `android/app/src/main/kotlin/com/kovi/kovi_talk/TtsEngine.kt` (dòng 50–112)
- **Nguyên nhân:**
  1. Trong `reinit()` (dòng 109–110):
     ```kotlin
     then?.let { waiting.add(it) }
     waiting.add { ok -> if (ok) restoreLanguageAndVoice() }
     ```
     Callback `then` (thường là `speakNow` để đọc lại câu vừa lỗi) được thêm vào `waiting` **trước** `restoreLanguageAndVoice()`. Khi `finishInit()` duyệt `waiting` theo thứ tự, câu đó sẽ được đọc bằng **ngôn ngữ/giọng mặc định của hệ thống** (thường là tiếng Anh) trước khi khôi phục `lastLang` / `lastVoice`.
  2. `TextToSpeech.OnInitListener` có thể chạy trên Binder thread trong khi `waiting`, `ready`, `initDone`, `tts` được thao tác từ main thread mà không có đồng bộ hóa hoặc `main.post`.
- **Tác động:** Khi Google TTS bị Android tắt giữa phiên và tự khởi tạo lại, câu đầu tiên bị đọc sai giọng/ngôn ngữ; tiềm ẩn `ConcurrentModificationException` khi nhiều lệnh đến cùng lúc.
- **Đề xuất sửa:**
  - Bọc toàn bộ nội dung trong `TextToSpeech.OnInitListener` bằng `main.post { ... }`.
  - Gọi `restoreLanguageAndVoice()` **trước** khi chạy danh sách `waiting` (hoặc thêm vào `waiting` trước `then`).

---

### 1.2. WakeLock hết hạn sau 6 giờ mà không gia hạn
- **Vị trí:** `android/app/src/main/kotlin/com/kovi/kovi_talk/SessionService.kt` (dòng 202–210)
- **Nguyên nhân:**
  ```kotlin
  wakeLock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "kovi:session").apply {
      setReferenceCounted(false)
      acquire(6 * 60 * 60 * 1000L) // tối đa 6 giờ
  }
  ```
  Sau đúng 6 giờ, WakeLock tự nhả và không bao giờ được gia hạn. Kể cả khi `onStartCommand()` được gọi lại (ví dụ khi tạm dừng/tiếp tục), điều kiện `if (wakeLock == null)` vẫn bỏ qua.
- **Tác động:** Nhật ký dùng thật (`HUONG_DAN_BUOC5.md`) đã ghi nhận phiên chạy liên tục **7,5 giờ**. Sau mốc 6 giờ (khi tắt màn hình), CPU có thể vào Doze sâu gây giật/rớt thu âm hoặc kết nối TCP.
- **Đề xuất sửa:**
  - Dùng `acquire()` không timeout (vì `onDestroy()` đã đảm bảo `release()` an toàn), **hoặc** gia hạn định kỳ mỗi 4 giờ bằng `handler.postDelayed` (và hủy trong `onDestroy()`).
  - Trong `acquireLocks()`, nếu `wakeLock != null && !wakeLock!!.isHeld`, gọi lại `acquire(...)`.

---

### 1.3. Fallback Soniox `stt-rt-v6` → `stt-rt-v5` nuốt mất dòng log và rủi ro ngày 15/12/2026
- **Vị trí:**
  - `lib/stt/soniox.dart` (dòng 179–184, 496–510, 579–586)
  - `lib/pipeline/host_pipeline.dart` (dòng 245–249)
- **Nguyên nhân:**
  1. Khi Soniox trả lỗi 400 (từ chối cấu hình mới `stt-rt-v6` + `context`), `_connectOnce()` trả về `true` nên dòng 501 đặt `_failures = 0`. Sau đó dòng 507 gán `lastError = '... (Soniox không nhận cấu hình mới – dùng cấu hình cũ)'` rồi `continue;` về dòng 498:
     ```dart
     _emitStatus(_failures == 0 ? 'connecting' : 'reconnecting: ${lastError ?? ''}');
     ```
     Vì `_failures == 0`, thông báo fallback **bị nuốt hoàn toàn**, không phát ra `status` và cũng không ghi vào `events` (`HostPipeline` ở dòng 245 không chuyển `stt.status` sang `onEvent`). Lỗi tương tự với fallback `lowBandwidthDisabled` (dòng 585).
  2. Mốc Soniox gỡ `stt-rt-v5` là **15/12/2026**. Nếu `stt-rt-v6` chỉ từ chối trường `context` mới (lỗi 400), app nhảy thẳng sang `stt-rt-v5` (bỏ qua bước `stt-rt-v6` không có `context`) → sau 15/12/2026 cả hai đều trả 400 và nhận dạng dừng hẳn (`fatal:`).
- **Đề xuất sửa:**
  - Thêm callback log sự kiện (ví dụ `onLog` / `onEvent`) hoặc phát trạng thái riêng khi chuyển sang cấu hình dự phòng / tắt chế độ tiết kiệm để chắc chắn ghi vào `su_kien_*.txt`.
  - Chuyển sang chuỗi fallback 3 nấc: `stt-rt-v6` (có `context` + `terms`) → `stt-rt-v6` (chỉ `terms`, bỏ `context`) → `stt-rt-v5`.
  - **Việc cần làm trước 15/12/2026:** Test trực tiếp bằng API key Soniox thật để xác nhận `stt-rt-v6` + `context` hoạt động không báo lỗi 400.

---

### 1.4. Máy khách (Guest) có `settings == null`, bỏ qua toàn bộ cài đặt đọc & màn hình
- **Vị trí:**
  - `lib/link/link_session.dart` (dòng 76, 598, 873, 883, 993, 1190)
  - `lib/screens/home_screen.dart` (dòng 131)
- **Nguyên nhân:** `LinkSession.guest(PairingInfo info)` luôn truyền `settings = null`. Do đó trên máy khách:
  - `ttsRate` luôn bị cố định `1.1` (dòng 883, 993).
  - `speakWithoutHeadset` luôn là `false` (dòng 873).
  - `keepScreenOn` luôn là `true` (dòng 598, và dòng 1190 còn hardcode `NativeBridge.keepScreenOn(true)` khi máy chủ bỏ tạm dừng).
- **Tác động:** Người dùng máy khách đổi tốc độ đọc, bật đọc ra loa khi không có tai nghe, hoặc tắt "Giữ màn hình sáng" trong Cài đặt đều không có bất kỳ tác dụng nào.
- **Đề xuất sửa:**
  - Sửa `LinkSession.guest(PairingInfo info, [AppSettings? settings])` và truyền `_settings` từ `HomeScreen._join()`.
  - Ở `_applyPeerPaused(false)` (dòng 1190), thay `true` bằng `settings?.keepScreenOn ?? true`.

---

### 1.5. Chọn file `glossary.csv` dùng `readBytes()` trên Main Thread trước khi kiểm tra 5 MB → nguy cơ OOM / ANR
- **Vị trí:** `android/app/src/main/kotlin/com/kovi/kovi_talk/KoviApp.kt` (dòng 564–596)
- **Nguyên nhân:** `pickFile()` mở `setType("*/*")`, rồi `onFileResult()` gọi `contentResolver.openInputStream(uri)?.use { it.readBytes() }` trên **Main Thread** trước khi kiểm tra `bytes.size > 5 * 1024 * 1024`.
- **Tác động:** Nếu người dùng bấm nhầm file video/ảnh nặng (hoặc file lưu trên Google Drive cần tải qua mạng), `readBytes()` có thể gây `OutOfMemoryError` (crash app ngay vì `VirtualMachineError` được `throw` lại) hoặc treo ANR.
- **Đề xuất sửa:**
  - Chuyển việc đọc file sang `Thread` nền (tương tự `ownLogcat` / `saveToDownloads`).
  - Đọc từng khối vào `ByteArrayOutputStream` với ngưỡng dừng cứng `MAX_BYTES = 5 * 1024 * 1024`; hễ vượt ngưỡng thì dừng đọc ngay và trả lỗi.

---

### 1.6. `firstTokenTimeout` có thể hủy oan bản dịch nếu model quên thẻ `<dich>`
- **Vị trí:**
  - `lib/translation/model_translators.dart` (dòng 179–185)
  - `lib/translation/translation_request.dart` (dòng 39–44)
- **Nguyên nhân:** Khi đang stream, `extractTranslation(out, partial: true)` trả về chuỗi rỗng `''` nếu chưa thấy thẻ `<dich>`. Vì vậy `first.complete()` ở dòng 182 không được gọi cho tới khi toàn bộ HTTP response kết thúc (dòng 193), mặc dù khi xong (`partial: false`) app vẫn chấp nhận bản dịch không có thẻ `<dich>`.
- **Tác động:** Nếu model trả thẳng bản dịch đúng mà quên thẻ `<dich>` và mất hơn `firstTokenTimeout` (2–4 giây) để hoàn thành cả câu, `TranslationRouter` sẽ hiểu nhầm là model treo, hủy ngang yêu cầu và gọi model dự phòng (tăng độ trễ + tốn gấp đôi chi phí API).
- **Đề xuất sửa:**
  - Hoàn thành `first.complete()` sớm hơn khi đã nhận được ký tự đầu (hoặc sau khi nhận ~16 ký tự đầu mà không có dấu hiệu thẻ `<dich>` và không chứa từ khóa "suy nghĩ" trong `_metaWords`), trong khi vẫn chỉ gọi `onPartial` khi chắc chắn không phải lời giải thích.

---

## 2. Mức TRUNG BÌNH — Nên sửa để tăng độ ổn định & chẩn đoán

### 2.1. Hàng đợi `_held` / `_heldMs` của Soniox không được dọn khi mất kết nối
- **Vị trí:** `lib/stt/soniox.dart` (dòng 345–384, 546–551, 592–597)
- **Vấn đề:** Khi `_connectOnce()` thoát do rớt kết nối hẳn (không phải handover), `_held` và `_heldMs` không được xóa. Lần nối lại sau, `_backlog` mới được nối vào *sau* `_held` cũ → âm thanh cũ từ phiên trước (có thể đã cách đó hàng chục giây/phút) và lệnh text `finalize` cũ bị gửi lên phiên Soniox mới.
- **Đề xuất sửa:** Trước khi kết thúc `_connectOnce()` (dòng 592), gọi `_held.clear(); _heldMs = 0;` (nếu muốn giữ lại vài trăm ms âm thanh cuối, chỉ lọc giữ tối đa vài chunk `Uint8List` mới nhất vào `_backlog`, bỏ toàn bộ `String`).

### 2.2. "Gửi nhật ký lỗi (kèm hội thoại)" luôn báo `(không có)` khi phiên đang chạy hoặc sau crash
- **Vị trí:**
  - `lib/diagnostics/log_bundle.dart` (dòng 226–236)
  - `packages/translator_core/lib/src/pipeline/transcript_logger.dart` (dòng 96–116)
- **Vấn đề:** `TranscriptLogger` chỉ xuất file `session_*.md` lúc `close()` (khi kết thúc phiên bình thường), trong khi suốt phiên dữ liệu được ghi vào `session_*.jsonl`. Nhưng `buildLogBundle()` chỉ tìm `session_*.md`. Kết quả là nếu gửi nhật ký *giữa phiên* hoặc *sau khi app bị crash/Android tắt đột ngột*, phần hội thoại sẽ trống dù file `.jsonl` có đầy đủ.
- **Đề xuất sửa:** Trong `buildLogBundle()`, nếu không có file `session_*.md`, đọc fallback từ `session_*.jsonl` (hoặc format ngắn từ `.jsonl`).

### 2.3. `AudioEngine.stop()` gọi `join(500)` trước `record.stop()` trên Main Thread
- **Vị trí:** `android/app/src/main/kotlin/com/kovi/kovi_talk/AudioEngine.kt` (dòng 273–294)
- **Vấn đề:** `AudioRecord.read()` là blocking call. Việc gọi `captureThread?.join(500)` và `playThread?.join(500)` **trước** `record?.stop()` / `track?.stop()` có hai rủi ro:
  1. Chặn Main Thread tối đa ~1 giây mỗi lần dừng/mở lại âm thanh khi HAL đang kẹt.
  2. Nếu sau 500 ms thread vẫn chưa thoát mà `stop()` đã gọi `record?.release()` / `track?.release()`, có thể gây native crash ở `libaudioclient`.
- **Đề xuất sửa:** Gọi `record?.stop()` và `track?.stop()` (cùng `interrupt()` thread) **trước** `join()`, hoặc đưa toàn bộ thao tác `start` / `stop` / `restartAudio` vào một single-thread executor nền.

### 2.4. Lỗi TTS (`st == 'error'`) vẫn gọi `_speech.onFinished(id)` với `completed: true`
- **Vị trí:** `lib/link/link_session.dart` (dòng 949–951)
- **Vấn đề:** Khi TTS phát `start` rồi báo `error`, `_speech.onFinished(id)` mặc định `completed: true` sẽ gọi `_learn()` cập nhật `msPerChar` bằng thời lượng của câu bị lỗi giữa chừng, làm sai ước lượng tốc độ đọc và ngưỡng tăng tốc đuổi kịp.
- **Đề xuất sửa:** Đổi thành `_speech.onFinished(id, completed: st == 'done');`.

### 2.5. `abort()` của `_HttpTranslator` không ngắt `HttpClientResponse` đang stream dở
- **Vị trí:** `lib/translation/model_translators.dart` (dòng 173–217)
- **Vấn đề:** Sau khi `req.close()` đã trả về `resp` và đang chờ trong `await for (final chunk in utf8.decoder.bind(resp))`, lệnh `request?.abort()` không ngắt stream response ngay. Khi timeout xảy ra, kết nối HTTP cũ vẫn mở ngầm tới khi server đóng hoặc hết idle timeout.
- **Đề xuất sửa:** Thay `await for` bằng `StreamSubscription` (`utf8.decoder.bind(resp).listen(...)`) và gọi `sub?.cancel()` trong hàm `abort()`.

### 2.6. Lỗi đồng bộ hóa `StringBuilder` trong `CrashGuard.ownLogcat()`
- **Vị trí:** `android/app/src/main/kotlin/com/kovi/kovi_talk/CrashGuard.kt` (dòng 62–71)
- **Vấn đề:** Thread đọc gọi `out.append(...)` trên `StringBuilder` (không thread-safe) mà không `synchronized(out)`, trong khi dòng 71 gọi `synchronized(out) { out.toString() }`. Nếu `reader.join(2000)` hết giờ lúc thread đọc vẫn đang ghi, hai luồng truy cập đồng thời có thể gây lỗi.
- **Đề xuất sửa:** Dùng `StringBuffer` (hoặc `synchronized(out)` ở cả luồng đọc lẫn luồng gọi) và dùng `p.destroyForcibly()` khi `waitFor` quá hạn.

### 2.7. Thiếu kiểm tra `hotspotGeneration` trong callback `waitForHotspotIp()`
- **Vị trí:** `android/app/src/main/kotlin/com/kovi/kovi_talk/WifiLink.kt` (dòng 103–107)
- **Vấn đề:** Nếu `stopHotspot()` được gọi trong lúc `waitForHotspotIp(15)` đang chờ IP (tối đa 3 giây), callback vẫn gọi `reply { result.success(info) }` dù điểm phát đã bị đóng.
- **Đề xuất sửa:** Thêm kiểm tra `if (generation != hotspotGeneration)` bên trong callback của `waitForHotspotIp` và trả lỗi hủy nếu lệch thế hệ.

---

## 3. Mức NHỎ, UX & Bảo mật

| Hạng mục | Vị trí | Mô tả & Đề xuất |
| --- | --- | --- |
| **Lưu mật khẩu hotspot ở máy khách** | `lib/link/link_session.dart` (dòng 1283–1308) | `savedTetherWifi` đang lưu nguyên mật khẩu Wi-Fi dạng text thường trong `SharedPreferences` (trong khi máy chủ dùng `FlutterSecureStorage`). Nên lưu chuỗi băm (hash) hoặc chuyển sang `FlutterSecureStorage`. |
| **Giới hạn kết nối TCP chưa xác thực** | `lib/link/tcp_link.dart` (dòng 136–180) | `TcpHostLink` bind `anyIPv4` và không giới hạn số kết nối chưa xác thực mở cùng lúc (rủi ro thấp trên hotspot riêng WPA2/WPA3, nhưng nên giới hạn ví dụ tối đa 5 kết nối pending). |
| **Chưa tô sáng con số bị lệch trên UI** | `lib/screens/session_screen.dart` (dòng 681–695) | `HostPipeline` đã tính sẵn `sourceHighlights` và `targetHighlights`, nhưng UI chỉ hiện dòng cảnh báo mà chưa tô màu đúng vị trí con số sai bằng `Text.rich` / `TextSpan`. |
| **Đảo thứ tự hiển thị Ping** | `lib/screens/session_screen.dart` (dòng 1125) vs `lib/link/link_session.dart` (dòng 1418) | Màn hình Chẩn đoán ghi `gửi/nhận` (`pingsSent/pongsReceived`), còn file nhật ký ghi `nhận/gửi` (`pongsReceived/pingsSent`). Nên thống nhất một kiểu (ví dụ `nhận X / gửi Y`). |
| **`_quickTest()` vẫn chạy ngầm khi thoát Cài đặt** | `lib/screens/settings_screen.dart` (dòng 193–227) | Nếu người dùng bấm "Thử nhanh" rồi thoát màn hình `SettingsScreen`, vòng lặp vẫn tiếp tục gọi API cho các câu còn lại. Nên kiểm tra `if (!mounted) break;` trong vòng lặp và đóng `router` trong `finally`. |
| **Dừng duyệt ứng viên IP khi rớt Wi-Fi** | `lib/link/tcp_link.dart` (dòng 272–282) | Trong `TcpGuestLink._loop()`, thêm `if (_closed || !networkReady) break;` trong vòng `for` để không chờ timeout 2 giây vô ích cho từng IP cũ khi Wi-Fi vừa rớt. |
| **Edge case logcat qua giao thừa** | `lib/diagnostics/session_logs.dart` (dòng 180–188) | Logcat không ghi năm (`MM-DD`); nếu phiên chạy xuyên 31/12 → 01/01, `year = (from ?? to)!.year` sẽ gán nhầm năm cũ cho dòng sau 00:00 ngày 01/01 và lọc bỏ hết. Nên cộng thêm 1 năm khi `month == 1 && from.month == 12`. |

---

## 4. Thứ tự thực hiện khuyến nghị

1. **Ưu tiên khẩn (trước 15/12/2026):** Mục **1.3** — sửa chuỗi fallback Soniox (`v6 + context` → `v6` chỉ `terms` → `v5`), ghi log sự kiện khi fallback, và test trực tiếp với API key Soniox thật.
2. **Độ ổn định phiên dài & chống crash:** Các mục **1.1** (`TtsEngine`), **1.2** (`SessionService` WakeLock), **1.5** (`KoviApp.onFileResult`), **2.3** (`AudioEngine.stop`), **2.6** (`CrashGuard.ownLogcat`), **2.7** (`WifiLink`).
3. **Chất lượng dịch, máy khách & chẩn đoán:** Các mục **1.4** (Settings cho máy khách), **1.6** (`firstTokenTimeout` khi thiếu `<dich>`), **2.1** (`SonioxStream._held`), **2.2** (fallback `.jsonl` khi gửi log), **2.4** (`_onTtsEvent`), **2.5** (`_HttpTranslator.abort`).
4. **Hoàn thiện UX & bảo mật nhỏ:** Nhóm mục **3**.
5. **Kiểm chứng:** Bổ sung unit test / sim test cho từng lỗi mới sửa (đặc biệt: `TtsEngine` reinit ordering, `LinkSession.guest` dùng `AppSettings`, `SonioxStream` 400 fallback + xóa `_held`, `log_bundle` đọc `.jsonl` khi chưa có `.md`, `_HttpTranslator` không có `<dich>`), sau đó chạy lại toàn bộ `flutter test` và `tool/stability_harness/run_tests.sh`.

---

## 5. Đánh giá đề xuất (Claude, 09/12/2026)

Đã đối chiếu từng mục ở trên với mã nguồn hiện tại (bản 5.23) và với nhật ký dùng thật ngày 29/11.
**Kết quả: 18/19 mục mô tả đúng; mục 2.5 chưa chắc.** Một số mục được chấm mức nặng nhẹ chưa sát thực tế. Mục 2.1
nên sửa theo cách khác. Mục 1.3 là gấp nhất, và một phần lỗi trong đó do chính bản 5.22 gây ra.

### 5.1. Mức Cao – đánh giá từng mục

| Mục | Đúng không | Mức đề xuất lại | Nhận xét |
| --- | --- | :---: | --- |
| **1.3** Dự phòng Soniox | **Đúng** | **Rất cao – gấp** | Đã kiểm `SonioxStream._loop()`: `_connectOnce()` trả `true` → `_failures = 0` → `continue` → phát `'connecting'`, nên dòng "Soniox không nhận cấu hình mới" bị nuốt. `HostPipeline` (`onStatus`) cũng không ghi trạng thái Soniox vào `su_kien_*.txt`. Hậu quả: hướng dẫn bản 5.22 dặn người dùng tìm dòng này trong nhật ký, nhưng nó **không bao giờ hiện**. Hiện không biết máy thật đang chạy v6 + bối cảnh hay đã lùi về v5. Chuỗi 3 nấc (v6 + bối cảnh → v6 chỉ `terms` → v5) là đúng hướng: nếu Soniox chỉ từ chối phần bối cảnh mà app nhảy thẳng về v5, thì sau **15/12/2026** (còn 6 ngày) nhận dạng sẽ dừng hẳn. |
| **1.4** Máy khách bỏ qua Cài đặt | **Đúng** | Cao | `LinkSession.guest()` truyền `settings = null`. `home_screen.dart` gọi `LinkSession.guest(info)` mà không truyền cài đặt. Dòng 1190 còn ghi cứng `keepScreenOn(true)`. Người dùng máy tính bảng đổi tốc độ đọc / đọc ra loa / giữ màn hình sáng thì không có tác dụng gì. Sửa nhỏ. |
| **1.6** `firstTokenTimeout` khi thiếu thẻ `<dich>` | **Đúng** | Trung bình | `first.complete()` chỉ được gọi khi đã thấy thẻ `<dich>`. Nhật ký 29/11: 8/1.063 câu phải dùng model dự phòng; một phần có thể do lỗi này. Cách sửa gọn: nhận được bất kỳ mẩu chữ nào từ model là coi như model còn sống (`first.complete()`), vẫn chỉ hiện phần trong thẻ. |
| **1.1** TTS `reinit` đọc sai ngôn ngữ | **Đúng** | Trung bình | Thứ tự trong `reinit()`: `then` được thêm trước `restoreLanguageAndVoice()` – đúng như mô tả. Chỉ xảy ra khi Android tắt dịch vụ đọc giữa phiên (hiếm; nhật ký 29/11 không có lần nào). Phần "OnInitListener chạy trên luồng Binder": tùy phiên bản Android. Bọc `main.post` vẫn nên làm vì rẻ và an toàn. |
| **1.2** WakeLock 6 giờ | **Đúng** | Trung bình | `acquire(6 giờ)` và không gia hạn. Lúc đang thu âm, Android vẫn giữ máy thức (dịch vụ âm thanh giữ khóa riêng), nên ảnh hưởng chủ yếu lúc **tạm dừng** sau mốc 6 giờ. Phiên 10:54 ngày 29/11 dài 7,5 giờ, đã vượt mốc. Sửa 2–3 dòng. |
| **1.5** Đọc file từ điển trên luồng chính | **Đúng** | **Thấp** | `readBytes()` trên luồng chính trước khi kiểm 5 MB – đúng. Chỉ xảy ra khi người dùng tự nhập file từ điển và chọn nhầm file nặng. Không đáng xếp mức Cao. |

### 5.2. Mức Trung bình – đánh giá từng mục

| Mục | Đúng không | Mức đề xuất lại | Nhận xét |
| --- | --- | :---: | --- |
| **2.2** Nhật ký gửi đi thiếu hội thoại | **Đúng – đã thấy thật** | Trung bình | Nhật ký phiên 18:21 ngày 29/11 (app bị Android tắt vì thiếu RAM) ghi "Hội thoại của phiên (không có)" dù file `.jsonl` có đủ. Nên đọc dự phòng từ `.jsonl`. |
| **2.4** Lỗi TTS vẫn học `msPerChar` | **Đúng** | Thấp (sửa 1 dòng) | `_onTtsEvent` gọi `onFinished(id)` cho cả `done` lẫn `error`. Đổi thành `completed: st == 'done'`. |
| **2.3** `AudioEngine.stop()` chờ luồng trước khi dừng micro | **Đúng** | Thấp–Trung bình | Chỉ chặn lâu khi phần âm thanh của máy bị kẹt, hiếm. Nhưng nhả (`release`) lúc luồng thu còn đang đọc thì có thể làm sập app ở phần mã gốc. Cách sửa an toàn: `record.stop()` / `track.stop()` trước rồi mới `join()`. |
| **2.1** Hàng chờ `_held` của Soniox | **Đúng một nửa** | Thấp–Trung bình | Việc giữ âm thanh qua lần rớt NGẮN là **cố ý**: có bài thử "âm thanh lúc mất kết nối được giữ và gửi bù", và `_pump` đã cắt hàng chờ còn tối đa 3 giây. Xóa sạch như đề xuất sẽ mất lời nói khi Soniox rớt vài giây. **Cách sửa nên dùng:** chỉ bỏ `_held` khi mất kết nối lâu (trên ~5 giây), và luôn bỏ lệnh văn bản cũ (`finalize`) còn sót. |
| **2.5** `abort()` không ngắt luồng trả về | **Chưa chắc** | Thấp | Theo tài liệu Dart, `HttpClientRequest.abort()` có thể đã làm luồng trả về báo lỗi khi đã nhận phản hồi. Vòng lặp còn kiểm `aborted` ở mỗi mẩu chữ. Cần một bài thử nhỏ để xác nhận trước khi đổi sang `StreamSubscription`. |
| **2.6** `CrashGuard.ownLogcat()` | Đúng | Thấp | Chỉ xảy ra khi `join(2000)` hết giờ. Mọi lỗi đã được `catch (Throwable)` bắt lại nên không làm sập app. Đổi sang `StringBuffer` là đủ. |
| **2.7** `hotspotGeneration` trong `waitForHotspotIp` | Đúng | Thấp | Chỉ ảnh hưởng cách nối "Điểm phát riêng của app" (cách cũ). Người dùng hiện dùng "Điểm phát di động của máy này". |

### 5.3. Mục nhỏ & bảo mật – đánh giá

| Hạng mục | Đánh giá |
| --- | --- |
| Logcat qua giao thừa | **Đúng, nên sửa ngay** – sửa rẻ và 31/12 sắp tới. |
| Dừng thử từng IP cũ khi rớt Wi-Fi (`TcpGuestLink._loop`) | **Đúng, nên làm** – thoát vòng `for` khi `!networkReady` giúp máy khách nối lại nhanh hơn vài giây sau khi Wi-Fi có lại (liên quan trực tiếp tới chuyện máy khách rớt). |
| `_quickTest()` chạy tiếp khi thoát Cài đặt | Đúng – tốn ít tiền API; thêm `if (!mounted) break;`. |
| Mật khẩu điểm phát lưu chữ thường ở máy khách | Đúng nhưng **giá trị thấp**: `savedTetherWifi` chỉ dùng để so "đã lưu mạng này chưa", và mật khẩu đã nằm sẵn trong mã QR và trong mục Wi-Fi đã lưu của Android. Lưu dạng băm (hash) là đủ, không cần `FlutterSecureStorage`. |
| Giới hạn kết nối TCP chưa xác thực | Đúng – rủi ro thấp (mạng riêng có mật khẩu). Làm khi rảnh. |
| Đảo thứ tự hiển thị Ping | Đúng – chỉ là hiển thị. |
| Tô sáng con số bị lệch | Là **tính năng mới**, không phải lỗi. Để vào danh sách cải tiến. |

---

## 6. Đề xuất của Claude – kế hoạch sửa

### 6.1. Đợt 1 – GẤP, làm ngay (trước 15/12/2026)
1. **Mục 1.3 – dự phòng Soniox:**
   - Chuỗi 3 nấc: `stt-rt-v6` + bối cảnh + `terms` → `stt-rt-v6` chỉ `terms` → `stt-rt-v5` chỉ `terms`. Mỗi nấc chỉ dùng khi Soniox trả lỗi 400; lỗi 401/402/403 vẫn dừng hẳn như cũ.
   - Mỗi lần lùi nấc, và khi tắt chế độ âm thanh nhẹ: ghi một dòng vào nhật ký sự kiện của phiên (thêm `onEvent` từ `SonioxStream` → `HostPipeline` → `LinkSession._logEvent`). Ví dụ: "Soniox (micro Đối tác) không nhận cấu hình v6 + bối cảnh → dùng v6 không bối cảnh".
   - Đầu mỗi phiên ghi luôn dòng "Soniox: model … · bối cảnh: có/không" cho mỗi micro, để nhìn nhật ký là biết đang chạy cấu hình nào.
   - Bài thử: máy chủ Soniox giả từ chối lần lượt từng nấc → app lùi đúng thứ tự, mỗi lần có dòng nhật ký.
   - **Việc của người dùng:** cài bản mới, chạy một phiên 5 phút bằng key Soniox thật, gửi nhật ký máy chủ để xem dòng "Soniox: model …".
2. **Mục 2.2** – đọc hội thoại dự phòng từ `.jsonl` khi chưa có `.md` (rẻ, giúp chẩn đoán ngay đợt thử sau).
3. **Logcat qua giao thừa** (rẻ, sắp tới 31/12).

### 6.2. Đợt 2 – ổn định & trải nghiệm
4. **1.4** – máy khách dùng Cài đặt của chính nó (`LinkSession.guest(info, settings)`), bỏ `keepScreenOn(true)` ghi cứng.
5. **1.6** – coi model còn sống khi nhận được mẩu chữ đầu tiên.
6. **1.2** – giữ CPU không giới hạn thời gian (đã có `release()` trong `onDestroy()`), hoặc gia hạn mỗi 4 giờ.
7. **1.1** – khôi phục ngôn ngữ/giọng TRƯỚC khi đọc lại câu chờ; bọc `OnInitListener` bằng `main.post`.
8. **2.4** – `onFinished(id, completed: st == 'done')`.
9. **2.3** – dừng micro/loa trước rồi mới chờ luồng.
10. **2.1** – bỏ `_held` khi mất kết nối Soniox trên ~5 giây; luôn bỏ lệnh `finalize` cũ.
11. **Máy khách thoát vòng thử IP khi vừa mất Wi-Fi** (`TcpGuestLink._loop`).

### 6.3. Đợt 3 – để sau
- 1.5 (đọc file từ điển ở luồng nền, có ngưỡng 5 MB khi đọc), 2.5 (viết bài thử trước rồi mới sửa), 2.6, 2.7, `_quickTest`, mật khẩu dạng băm, giới hạn kết nối chờ, thứ tự ping.
- Tô sáng con số lệch: đưa vào danh sách tính năng.

### 6.4. Việc đang chờ từ bản 5.22 (không nằm trong đề xuất trên)
- **Bản dịch máy khách → máy chủ chậm:** bản 5.22 đã thêm dòng "Độ trễ 5 phút qua – Đối tác→Tôi … | Tôi→Đối tác …" vào nhật ký máy chủ. Cần một phiên dùng thật 15–20 phút để biết chặng nào chậm (Wi-Fi giữa hai máy, Soniox, dịch hay chờ đọc) rồi mới sửa.
- **Nhận dạng tiếng Hàn kém hơn tiếng Việt:** chờ kết quả Soniox v6 + bối cảnh (cần đợt 1 để biết chắc v6 có đang chạy). Hướng tiếp: nén âm thanh Opus thay cho chế độ "âm thanh nhẹ" 8 kHz; nếu vẫn kém thì ghi âm một phiên để so sánh Soniox / OpenAI / CLOVA trên chính giọng của hai người.

### 6.5. Kiểm chứng sau mỗi đợt
- Thêm bài thử cho từng lỗi sửa (đặc biệt: chuỗi dự phòng Soniox 3 nấc + dòng nhật ký; máy khách dùng Cài đặt; `.jsonl` dự phòng; model không có thẻ `<dich>`; thứ tự khôi phục ngôn ngữ khi bộ đọc khởi tạo lại).
- Chạy toàn bộ `tool/stability_harness/run_tests.sh` (hiện 221 bài) và thử trên máy ảo trước khi dựng APK.

---

## 7. Phản hồi đánh giá & chốt kế hoạch (Antigravity, 09/12/2026)

Đã rà lại toàn bộ nhận xét ở mục 5 và kế hoạch ở mục 6 đối chiếu với mã nguồn hiện tại. **Đồng thuận hoàn toàn với kết quả thẩm định lại mức độ ưu tiên và kế hoạch 3 đợt của Claude.**

### 7.1. Các điểm đã hiệu chỉnh đúng hơn bản đề xuất ban đầu
- **Mục 2.1 (`SonioxStream._held`):** Cách sửa của Claude đúng hơn. Xóa sạch `_held` mỗi lần rớt sẽ làm mất lời nói đang chờ gửi trong các cú rớt ngắn 1–2 giây (vốn có bài thử kiểm chứng). Chỉ bỏ `_held` khi mất kết nối lâu (> ~5 giây), luôn loại bỏ các lệnh văn bản cũ (`finalize`), và cập nhật lại `_heldMs` khớp với phần giữ lại.
- **Mục 2.5 (`HttpClientRequest.abort()`):** Đồng ý chuyển sang "Chưa chắc / cần test xác minh". Trong `dart:io`, `HttpClientRequest.abort()` thực tế có thể ngắt cả luồng `HttpClientResponse` sau khi `req.close()` đã trả về; không nên đổi sang `StreamSubscription` khi chưa có test chứng minh nó không ngắt.
- **Mục 1.6 (`firstTokenTimeout` khi thiếu `<dich>`):** Giải pháp hoàn thành `first.complete()` ở mẩu chữ đầu tiên không rỗng (nhưng vẫn chỉ đẩy lên UI phần trong thẻ `<dich>`) gọn và sạch hơn cách đoán 16 ký tự đầu. *(Đánh đổi nhỏ: nếu model tuôn lời "suy nghĩ" dài ngoài thẻ `<dich>` thì chờ tới `totalTimeout` 15 giây thay vì 4 giây — chấp nhận được vì Haiku và GPT đã ép `reasoning_effort` thấp.)*
- **Phân loại ưu tiên:** Hợp lý khi đẩy **1.3** (Soniox trước mốc 15/12/2026), **2.2** (`.jsonl` dự phòng — đã gặp thật ở phiên 18:21 ngày 29/11) và **logcat qua giao thừa** lên Đợt 1; hạ **1.5** (`pickFile`) xuống Thấp; tách **tô sáng con số bị lệch** sang danh sách cải tiến tính năng; và ưu tiên **thoát vòng thử IP khi `!networkReady`** ở Đợt 2.

### 7.2. Lưu ý kỹ thuật bổ sung khi triển khai
1. **Mục 1.3 (Log cấu hình Soniox):** Ghi dòng `"Soniox: model … · bối cảnh: có/không"` **sau khi phiên đã xác nhận dùng được** (hoặc ghi rõ lại mỗi lần lùi nấc), tránh trường hợp ghi `"v6 + bối cảnh"` lúc gửi đi rồi ngay sau đó bị 400 lùi nấc gây hiểu nhầm khi đọc nhật ký.
2. **Mục 1.3 (Đồng bộ nấc dự phòng giữa hai micro):** Có thể cân nhắc chia sẻ nấc đang dùng giữa micro `host` và `guest` trong cùng phiên để khi một micro gặp lỗi 400 và lùi nấc, micro còn lại dùng luôn nấc đó thay vì chịu thêm một lượt lỗi 400.
3. **Mục 1.2 (WakeLock):** Khi dùng `acquire()` không timeout (nhờ `onDestroy()` đã `release()`), trong `acquireLocks()` nên kiểm tra `if (!wakeLock.isHeld) wakeLock.acquire()` phòng trường hợp hệ thống thu hồi giữa chừng.
4. **Mục 2.1 (`_held` + `_backlog`):** Khi nối lại sau cú rớt ngắn (< 5 giây), đảm bảo loại bỏ mọi lệnh `String` khỏi `_held` trước khi ghép với `_backlog`, rồi để `_pump()` cắt về ngưỡng `maxHeldMs` như cũ.

### 7.3. Chốt lộ trình
Dùng trực tiếp **kế hoạch 3 đợt ở mục 6.1 → 6.5** làm checklist triển khai:
- **Ngay bây giờ (trước 15/12/2026):** Triển khai **Đợt 1** (mục 1.3 + 2.2 + logcat qua giao thừa) → test trên máy thật với key Soniox thật.
- **Kế tiếp:** Triển khai **Đợt 2** (1.4, 1.6, 1.2, 1.1, 2.4, 2.3, 2.1, `TcpGuestLink._loop`) → chạy đủ `flutter test` + `tool/stability_harness/run_tests.sh`.
- **Sau đó:** Xử lý **Đợt 3** khi thuận tiện và đọc log thực tế từ bản 5.22/5.24 để xử lý 2 bài toán dài hơi ở mục 6.4 (độ trễ chiều máy khách → máy chủ và chất lượng nhận dạng tiếng Hàn / Opus).

---

## 8. Tiến độ

### Đợt 1 – XONG (bản 5.24, Claude, 09/12/2026)
- [x] **1.3** Dự phòng Soniox 3 nấc (`buildSonioxRequestLadder`, `SonioxTier` chung hai micro). Nhật ký ghi mỗi lần lùi
  nấc, và ghi "Soniox (micro …): đang dùng <model> – <nấc>" khi phiên đã chạy được (theo lưu ý 7.2.1 và 7.2.2).
  Âm thanh nhẹ bị từ chối cũng được ghi.
- [x] **2.2** Gửi nhật ký: chưa có `session_*.md` thì đọc hội thoại từ `session_*.jsonl` (`transcriptFromJsonl`).
- [x] **Logcat qua giao thừa** (`filterLogcat`).
- [x] Bài thử `tool/stability_harness/sim_test/v524_test.dart` (9 bài). `run_tests.sh` bỏ `lib/ui/` (giao diện 5.23).
- [ ] **Việc của người dùng (trước 15/12/2026):** cài 5.24 lên máy chủ, chạy một phiên 5 phút bằng key Soniox thật, Gửi
  nhật ký. Cần thấy 2 dòng "Soniox (micro Tôi / micro Đối tác): đang dùng stt-rt-v6 – v6 + bối cảnh".
  - Nếu là "v6 không bối cảnh": Soniox không nhận phần bối cảnh. Vẫn chạy tốt; sẽ sửa cách ghi bối cảnh.
  - Nếu là "v5 (cấu hình cũ)": **báo ngay**, vì sau 15/12 nấc này sẽ không còn.

### Đợt 2 – XONG (bản 5.25, Claude, 09/12/2026)
- [x] **1.4** Máy khách dùng Cài đặt của chính nó (tốc độ đọc, đọc ra loa khi không có tai nghe, giữ màn hình sáng).
- [x] **1.6** Mảnh không có thẻ vẫn tính là đã có chữ; chốt chặn: hơn 300 ký tự, không có `<dich>`, có lời "suy nghĩ"
  → chuyển model dự phòng ngay (`looksLikeRambling`).
- [x] **1.2** WakeLock không timeout, `if (!isHeld) acquire()` (theo lưu ý 7.2.3).
- [x] **1.1** `TtsEngine`: xử lý khởi tạo trên luồng chính; khôi phục ngôn ngữ và giọng TRƯỚC khi đọc lại câu chờ.
- [x] **2.4** Chỉ lần đọc `done` mới được dùng để ước tốc độ đọc.
- [x] **2.3** `AudioEngine.stop()`: dừng `record`/`track` trước khi `join`.
- [x] **2.1** Rớt ngắn (< 5 giây): bỏ mọi lệnh `String` trong `_held`, giữ một `finalize` cuối, đặt sau `_backlog`
  (theo lưu ý 7.2.4). Rớt lâu: bỏ cả âm thanh cũ và lệnh chốt câu.
- [x] **`TcpGuestLink._loop`**: `!networkReady` thì thoát vòng thử IP.
- [x] Bài thử `tool/stability_harness/sim_test/v525_test.dart` (6 bài). Bộ đầy đủ 235/235.
- [ ] **Việc của người dùng:** cài 5.25 lên cả hai máy, dùng thật; trên máy khách thử đổi tốc độ đọc và tắt "Giữ màn
  hình sáng" để xác nhận mục 1.4.

### Đợt 3 – XONG (bản 5.26, Claude, 09/12/2026)
- [x] **1.5** Đọc file từ điển ở luồng nền, dừng khi quá 5 MB (`readAtMost`), trả kết quả trên luồng chính.
- [x] **2.5** Viết bài thử trước: lỗi có thật (kết nối còn mở > 5 giây sau `abort()`). Đổi sang `StreamSubscription`,
  `abort()` hủy ngay → đóng < 1 giây.
- [x] **2.6** `StringBuffer` + `destroyForcibly()`.
- [x] **2.7** Kiểm `hotspotGeneration` trong callback `waitForHotspotIp`.
- [x] **`_quickTest`** `if (!mounted) break;` + `router.close()` trong `finally`.
- [x] **Mật khẩu Wi-Fi dạng băm** (SHA-256 tự viết, `lib/link/wifi_key_hash.dart`); chuyển dữ liệu cũ.
- [x] **Giới hạn 5 kết nối chưa xác thực** – đóng kết nối chờ cũ nhất (không từ chối kết nối mới, xem HUONG_DAN_BUOC5 bản 5.26).
- [x] **Thứ tự ping** thống nhất "nhận X / gửi Y".
- [x] Thêm: `ownLogcat` / `saveToDownloads` trả kết quả trên luồng chính.
- [x] Bài thử `tool/stability_harness/sim_test/v526_test.dart` (6 bài). Bộ đầy đủ 239/240 (bài chập chờn có từ trước).
- Còn lại (không phải lỗi): tô sáng con số bị lệch – danh sách tính năng.

