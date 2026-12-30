# KoVi Talk – Hướng dẫn cài đặt và sử dụng (bản 5.45)

KoVi Talk dịch hội thoại trực tiếp Việt ↔ Hàn. Có hai cách dùng: **một điện thoại** đặt giữa hai người (mục 5.4), hoặc
**hai điện thoại**, mỗi người đeo **một tai nghe Bluetooth**:

- **Máy chủ** – máy của bạn (có SIM, có internet). Máy này nhận dạng giọng nói (Soniox), dịch (Claude / GPT) và
  phát Điểm phát di động cho máy kia nối vào. Bạn nghe bản dịch **tiếng Việt**.
- **Máy khách** – máy đưa cho đối tác người Hàn (không cần SIM, không cần cài đặt gì trong app). Máy này chỉ thu
  tiếng và đọc bản dịch **tiếng Hàn**.

**Ngôn ngữ hiển thị:** đầu màn hình chính có **Tiếng Việt | 한국어 | Cả hai**. Chọn riêng trên từng máy, đổi lúc nào cũng
được, chỉ đổi chữ của app chứ không đổi ai nói tiếng gì. Lần đầu mở app: điện thoại đang dùng tiếng Hàn thì hiện tiếng
Hàn, còn lại hiện tiếng Việt.

Hai máy nối với nhau qua Wi-Fi (Điểm phát di động của máy chủ), không cần mạng ngoài. Chỉ máy chủ cần internet.

---

## Mục lục

1. [Cần chuẩn bị gì](#1-cần-chuẩn-bị-gì)
2. [Cài app lên điện thoại](#2-cài-app-lên-điện-thoại)
3. [Cài đặt điện thoại (làm một lần)](#3-cài-đặt-điện-thoại-làm-một-lần)
4. [Cài đặt trong app (máy chủ, làm một lần)](#4-cài-đặt-trong-app-máy-chủ-làm-một-lần)
5. [Dùng hằng ngày](#5-dùng-hằng-ngày)
6. [Các nút trong lúc dịch](#6-các-nút-trong-lúc-dịch)
7. [Để app chạy ổn định nhất](#7-để-app-chạy-ổn-định-nhất)
8. [Báo lỗi bằng tiếng bíp và rung](#8-báo-lỗi-bằng-tiếng-bíp-và-rung)
9. [Gặp sự cố thì làm gì](#9-gặp-sự-cố-thì-làm-gì)
10. [Chi phí, dữ liệu di động, quyền riêng tư](#10-chi-phí-dữ-liệu-di-động-quyền-riêng-tư)
11. [Danh sách kiểm tra nhanh trước khi đi](#11-danh-sách-kiểm-tra-nhanh-trước-khi-đi)

---

## 1. Cần chuẩn bị gì

| Thứ | Ghi chú |
|---|---|
| 2 điện thoại Android | Đã thử trên Samsung. Máy khách cần **Android 10 trở lên**. |
| SIM có dữ liệu di động (4G/5G) trên **máy chủ** | Khoảng **60 MB mỗi giờ** (chọn "Không nén": 230 MB) – xem mục 10. |
| 2 tai nghe Bluetooth có micro | Mỗi máy một tai nghe. Tai nghe phải hỗ trợ **gọi điện** (có micro). |
| API key **Soniox** | Nhận dạng giọng nói. Tạo tại console.soniox.com. |
| API key **Anthropic** (Claude), **OpenAI** (ChatGPT) và/hoặc **Google** (Gemini) | Dịch. Nên có hai hãng: một làm model chính, một làm dự phòng. Tạo tại console.anthropic.com / platform.openai.com / aistudio.google.com. Chọn "Soniox dịch thẳng" thì chỉ cần key Soniox (vẫn nên có một key khác làm dự phòng). |
| File `KoVi_Talk_5.45.apk` | Có sẵn trong thư mục `Release/` của repo (đọc `Release/README.md` trước khi cài), hoặc tự dựng từ mã nguồn (mục 2.0). |

---

## 2. Cài app lên điện thoại

Cài trên **cả hai máy**, cùng một bản.

### 2.0. Dựng file APK (trên máy tính, làm một lần mỗi bản)

Cần: Flutter 3.50 trở lên và Android SDK (cài Android Studio là có). Mở terminal ở thư mục project rồi chạy:

```
flutter build apk --release
```

File cài nằm ở `build/app/outputs/flutter-apk/app-release.apk`. Hoặc chạy
`sh tool/emulator_crash_test/run.sh apk` (macOS / Linux / Git Bash): lệnh này dựng và chép sẵn ra
`apk/KoVi_Talk_<phiên bản>.apk`.

### Cách A – không cần cáp (dễ nhất)

1. Gửi file `KoVi_Talk_5.45.apk` sang điện thoại: qua Zalo ("Cloud của tôi"), Google Drive, Quick Share, hoặc cắm
   cáp USB rồi chép vào thư mục **Download**.
2. Trên điện thoại mở **My Files / File của bạn** → **Tải về (Download)** → bấm vào file APK.
3. Android hỏi "Cài đặt ứng dụng không rõ nguồn gốc" → **Cài đặt** → bật **Cho phép từ nguồn này** → quay lại →
   **Cài đặt**.
4. Google Play Protect cảnh báo "Ứng dụng không xác định" → **Chi tiết khác → Vẫn cài đặt**. (App tự dựng nên
   Google không biết, không phải virus.)

### Cách B – cắm cáp, cài từ máy tính

Bật trên điện thoại: Cài đặt → Thông tin điện thoại → Thông tin phần mềm → bấm **Số hiệu bản tạo** 7 lần →
quay lại Cài đặt → **Tùy chọn nhà phát triển** → bật **Gỡ lỗi USB**. Cắm cáp, bấm **Cho phép** trên điện thoại, rồi
chạy trên máy tính:

```powershell
# Chạy trong thư mục project
& "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe" install -r "apk\KoVi_Talk_5.45.apk"
```

### Nếu báo "Ứng dụng chưa được cài đặt" / "xung đột với gói hiện có"

Bản cũ trên máy được dựng ở máy tính khác (khóa ký khác). Làm như sau:

1. Máy chủ: mở KoVi Talk cũ → Cài đặt → **chép lại API key** và tên / mật khẩu Điểm phát ra chỗ khác.
2. Gỡ KoVi Talk cũ (giữ biểu tượng app → Gỡ cài đặt).
3. Cài lại file APK, nhập lại cài đặt (mục 4).

Từ đó các bản dựng trên cùng máy tính cài đè lên nhau được, không phải gỡ, không mất cài đặt.

### Lần đầu mở app

App xin các quyền sau – bấm **Cho phép** hết (trên cả hai máy):

| Quyền | Để làm gì |
|---|---|
| Micro | Thu tiếng nói |
| Thiết bị ở gần | Nối Wi-Fi / tai nghe Bluetooth |
| Vị trí | Android bắt buộc khi app nối Wi-Fi hoặc bật điểm phát (app không đọc vị trí của bạn). Máy khách cần **bật Vị trí** trong lúc dịch để tự dò lại điểm phát khi tắt màn hình; Android có thể hiện biểu tượng vị trí trên thanh trạng thái |
| Thông báo | Thông báo "đang dịch" khi khóa màn hình (không có thì Android có thể tắt app chạy nền) |
| Camera (máy khách) | Quét mã QR |

Kiểm tra đúng bản: màn hình đầu → ⋮ → **Gửi nhật ký lỗi** → trong file có ghi `5.31`.

---

## 3. Cài đặt điện thoại (làm một lần)

**Phần lớn lỗi "tự nhiên ngừng dịch" trên Samsung là do các cài đặt dưới đây, không phải do app.** Làm đủ trên
**cả hai máy**.

### 3.1. Pin – để Samsung không "cho app ngủ" (CẢ HAI máy, quan trọng nhất)

1. Cài đặt → **Ứng dụng** → **KoVi Talk** → **Pin** → chọn **Không hạn chế**.
   (Màn hình chuẩn bị Máy chủ / Máy khách có mục **Chạy nền** màu vàng nếu chưa làm – bấm vào là tới đúng chỗ.)
2. Cài đặt → **Pin** (hoặc Chăm sóc thiết bị → Pin) → **Giới hạn sử dụng nền** →
   **Ứng dụng không bao giờ ngủ** → **+** → thêm **KoVi Talk**.
3. Kiểm tra KoVi Talk **không** nằm trong "Ứng dụng ngủ" / "Ứng dụng ngủ sâu".
4. **Tắt Chế độ tiết kiệm pin** trong lúc dịch (nó cắt Wi-Fi và CPU khi khóa màn hình). Pin dưới 15% Samsung có thể
   tự bật lại – nên sạc đầy trước khi đi.

### 3.2. Tai nghe Bluetooth (CẢ HAI máy)

1. Ghép tai nghe với điện thoại như bình thường.
2. Cài đặt → **Kết nối** → **Bluetooth** → bấm ⚙ cạnh tên tai nghe → bật **Cuộc gọi** (và Âm thanh).
   **Không bật "Cuộc gọi" thì app không dùng được micro của tai nghe** – sẽ thu bằng micro điện thoại.
3. Mỗi tai nghe chỉ ghép với **một** máy trong lúc dùng (tai nghe nối hai máy cùng lúc dễ bị "giành").

### 3.3. Giọng đọc (CẢ HAI máy)

1. Cài **"Dịch vụ lời nói của Google" (Speech Services by Google)** từ Play Store nếu chưa có.
2. Cài đặt → **Quản lý chung** → **Chuyển văn bản thành giọng nói** → Công cụ ưu tiên: **Google**.
3. Bấm ⚙ cạnh Google → **Cài đặt dữ liệu giọng nói** →
   - máy chủ: tải **Tiếng Việt**,
   - máy khách: tải **Tiếng Hàn (한국어)**.

   Phải tải về máy (giọng "cần mạng" không đọc được trên máy khách vì máy khách không có internet riêng).

### 3.4. Điểm phát di động trên MÁY CHỦ

Cài đặt → **Kết nối** → **Điểm truy cập di động và Chia sẻ kết nối** → **Điểm truy cập di động**:

| Mục | Đặt |
|---|---|
| Tên mạng | Tên cố định, ví dụ `KoVi-Talk` (không dấu cho chắc) |
| Mật khẩu | Ít nhất 8 ký tự |
| Bảo mật | **WPA2** hoặc **WPA2/WPA3** |
| Cài đặt khác / Nâng cao → **Tự tắt khi không có thiết bị kết nối** | **Không bao giờ** (nếu không, im lặng một lúc là điểm phát tự tắt) |
| "Chỉ cho phép thiết bị được phép" | **Tắt** (nếu có) |
| Băng tần | Để mặc định (2.4 GHz đi xa và xuyên tường tốt hơn; 5 GHz nhanh hơn nhưng tầm ngắn) |
| **Chia sẻ Wi-Fi** (nếu máy có) | **Bật** nếu muốn máy chủ vừa vào Wi-Fi (khách sạn, văn phòng) vừa giữ điểm phát. Không có mục này thì khi máy chủ nối Wi-Fi, điểm phát sẽ tắt → máy khách rớt. |

Bật **Dữ liệu di động** trên máy chủ.

### 3.4b. Giữ cho Điểm phát di động không bị tắt giữa chừng

Điểm phát là "sợi dây" nối hai máy. Nó tắt thì máy khách rớt ngay, không còn bản dịch. App **không tự bật lại được**
(Android không cho app thường bật Điểm phát di động), chỉ báo cho bạn biết. Vì vậy nên chặn trước các nguyên nhân
dưới đây. Tên mục có thể hơi khác tùy đời máy / bản One UI.

| Nguyên nhân hay gặp | Cách tránh |
|---|---|
| **Hết giờ chờ khi không có máy nào nối** – máy khách ra xa / rớt Wi-Fi một lúc là Samsung đếm ngược rồi tắt điểm phát | Điểm truy cập di động → ⋮ hoặc Cài đặt khác / Nâng cao → **Tự tắt khi không có thiết bị kết nối** (hoặc "Thời gian chờ") = **Không bao giờ**. Đây là mục quan trọng nhất. |
| **Máy chủ tự vào một Wi-Fi** (nhà, văn phòng, khách sạn đã lưu) – máy không có "Chia sẻ Wi-Fi" thì vào Wi-Fi là điểm phát tắt | Bật **Chia sẻ Wi-Fi** nếu có (mục 3.4). Không có thì trên máy chủ **tắt Wi-Fi** trong lúc dịch, hoặc quên các Wi-Fi đã lưu ở nơi hay dùng app. |
| **Máy quá nóng** (dưới nắng, trong túi kín, vừa sạc vừa dịch lâu) – Samsung có thể tắt bớt tính năng, trong đó có điểm phát | Để máy chủ chỗ thoáng, không úp vào túi kín. Từ bản 5.22 app không báo "nóng máy" nữa (chỉ ghi vào nhật ký) – sờ thấy máy nóng thì cho máy nghỉ, bấm ⏸ Tạm dừng, hoặc tháo ốp. Không bắt buộc màn hình sáng thì tắt **Giữ màn hình sáng** trong Cài đặt app cho đỡ nóng. |
| **Pin yếu / Chế độ tiết kiệm pin** – có máy giới hạn kết nối và chạy nền khi tiết kiệm pin | Tắt Chế độ tiết kiệm pin trong lúc dịch (mục 3.1). Sạc đầy, mang sạc dự phòng cho phiên dài. |
| **Bật Chế độ máy bay** (lên máy bay, hoặc bấm nhầm) | Chế độ máy bay tắt luôn điểm phát. Tắt chế độ máy bay → bật lại Điểm phát. |
| **Hết dung lượng / chạm giới hạn dữ liệu** – điểm phát còn bật nhưng mất internet (app báo "Máy chủ mất internet") | Cài đặt → Kết nối → Sử dụng dữ liệu: kiểm tra **giới hạn dữ liệu di động** đặt đủ cao. Một số gói cước giới hạn riêng phần dữ liệu chia sẻ qua điểm phát (테더링 / 쉐어링) – hết phần đó thì nhà mạng có thể chặn hoặc giảm tốc; hỏi nhà mạng nếu không chắc. |
| **Chế độ và Quy trình** (Modes and Routines) / Bixby Routines tự tắt Wi-Fi, điểm phát theo giờ hoặc địa điểm | Nếu có dùng, kiểm tra không có quy trình nào tắt Điểm phát / Wi-Fi / dữ liệu di động. |

**Mẹo:** kéo thanh thông báo xuống → ✎ (sửa nút) → thêm nút **Điểm truy cập di động** lên hàng đầu, để khi cần bật
lại chỉ một chạm.

**Nếu điểm phát vẫn bị tắt giữa phiên:**

- Máy chủ hiện **"Điểm phát di động đang tắt"**, rung + bíp vào tai nghe (mục 8). Bấm **Bật điểm phát** (app mở đúng
  trang cài đặt) → bật lên → app tự chạy tiếp.
- Máy khách hiện mất Wi-Fi và **tự nối lại** khi điểm phát bật trở lại (khoảng 10–20 giây), **không cần quét lại mã**,
  không cần bấm gì.
- Gửi nhật ký lỗi trên máy chủ (mục 9) kèm giờ bị tắt nếu chuyện này lặp lại – nhật ký ghi lúc điểm phát tắt / bật.

**Dùng xong:** bấm Kết thúc trong app **không** tắt Điểm phát di động (app không được phép tắt). Nhớ tự tắt Điểm
phát trên máy chủ cho đỡ hao pin và để máy khách không dùng data của bạn.

### 3.5. Máy khách

1. Bật **Wi-Fi**.
2. **Quên** các mạng Wi-Fi đã lưu ở những nơi hay dùng app (nhà, văn phòng, quán quen): Wi-Fi → ⚙ cạnh mạng →
   Quên. Nếu không, Android có thể tự nhảy sang mạng đó thay vì mạng của máy chủ.
3. Wi-Fi → ⋮ → **Nâng cao** (Samsung): tắt **"Tự động chuyển sang dữ liệu di động"** / **"Chuyển mạng thông minh"**
   nếu có, và tắt **"Bật Wi-Fi tự động"** cho các mạng khác.
4. **Tắt cập nhật tự động** (Play Store → Cài đặt → Tự động cập nhật ứng dụng → Không tự động; Galaxy Store; Cập
   nhật phần mềm → tắt tải tự động qua Wi-Fi) – máy khách dùng internet của máy chủ, cập nhật sẽ ngốn data và làm
   chậm đường truyền.

### 3.6. Âm lượng

Âm lượng giọng đọc bản dịch và tiếng bíp báo lỗi đi theo **âm lượng cuộc gọi**. Chỉnh bằng phím âm lượng **trong
lúc đang dịch** (khi app đã mở tai nghe).

---

## 4. Cài đặt trong app (máy chủ, làm một lần)

Máy khách **không cần** cài gì trong app.

Máy chủ: màn hình đầu → ⚙ **Cài đặt**:

### 4.1. Kết nối hai máy

- Chọn **"Điểm phát di động của máy này (khuyên dùng)"**.
- Nhập **giống hệt** Tên mạng, Mật khẩu, Bảo mật đã đặt ở mục 3.4 (có nút mở thẳng trang cài đặt Điểm phát để xem).
  Sai một ký tự là máy khách không vào được.
- "Điểm phát riêng của app (cách cũ)" chỉ để dự phòng: không cần nhập gì nhưng tên mạng đổi mỗi lần (máy khách
  phải quét lại mã khi rớt lâu) và dễ rớt hơn. Khi dùng cách này phải **tắt** Điểm phát di động của Samsung.

### 4.2. API key

Dán API key **Soniox**, **Anthropic**, **OpenAI** và/hoặc **Google (Gemini)**. Key chỉ lưu trên máy này, đã mã hóa, không ghi vào nhật
ký.

### 4.3. Model dịch

| Mục | Khuyên dùng |
|---|---|
| Model dịch chính | Chọn một trong 4: **Soniox – dịch thẳng từ giọng nói** (nhanh, rẻ, chỉ cần key Soniox, nhưng không theo xưng hô / ngữ cảnh / từ khóa), **Claude** (mặc định `claude-haiku-5-5`), **ChatGPT**, **Gemini** (gợi ý `gemini-3.5-flash-lite`). Với Claude / ChatGPT / Gemini chọn model có dấu ⚡; bấm **Tải danh sách model** để xem. |
| Dùng model dự phòng | **Bật**, chọn hãng khác hãng chính (model ⚡). Model chính lỗi / chậm thì tự chuyển. Chọn Soniox làm chính thì dự phòng dịch bù những câu Soniox bỏ sót. |
| Chuyển sang dự phòng nếu chưa có chữ sau | **4 giây** (mặc định) |
| Nút **Thử nhanh model đã chọn** | Bấm để kiểm tra key và model dùng được trước khi đi |

### 4.4. Cách dịch

| Mục | Khuyên dùng |
|---|---|
| Chốt câu | **Cân bằng** (mặc định). "Nhanh" chốt câu sớm hơn nhưng có thể cắt giữa câu khi người nói ngập ngừng; "Chính xác" chờ lâu hơn (hợp với người nói chậm, hay ngập ngừng) nhưng bản dịch đến muộn hơn. |
| Văn phong khi dịch sang tiếng Hàn | **Lịch sự thông thường (해요체)** cho hầu hết trường hợp; **Trang trọng (합니다체)** khi gặp đối tác lần đầu, họp công việc, người lớn tuổi; **Thân mật (반말)** chỉ với người rất thân. |
| Xưng hô khi dịch sang tiếng Việt | Chọn đúng quan hệ hai người: **Tôi là anh, đối tác là em** (mặc định), ngược lại, mình – bạn, tớ – cậu, tao – mày, hoặc tự động |
| Dịch theo ngữ cảnh | **Bật**: gửi kèm tối đa 12 câu vừa nói (trong 3 phút) để dịch đúng "cái đó", "chỗ đó". Tắt nếu thấy bản dịch lẫn ý câu trước |
| Tên người, nơi hay nhắc tới | Ghi tên hai người và nơi hay nói tới, cách nhau bằng dấu phẩy, nên ghi cả hai cách viết: `Tuấn (뚜언), Minji (민지)`. Chỉ ghi tên, đừng ghi cả câu. Có tác dụng từ phiên sau |
| Model suy nghĩ trước khi dịch (Claude, Gemini – mục Model dự phòng & nâng cao) | **Tắt** cho nhanh. Thấy dịch kém thì thử "Ít" |
| Tốc độ đọc bản dịch | 1.1 (mặc định). Giảm nếu đối tác nghe không kịp. |
| Tôi (máy chủ) nói / Đối tác (máy khách) nói | Chọn đúng tiếng mỗi người hay nói để nghe chính xác hơn. Mặc định: máy chủ **Việt + Anh**, máy khách **chỉ Hàn**. Bên nào không chọn tiếng Anh thì câu hoàn toàn bằng tiếng Anh của bên đó không được dịch. Có tác dụng từ phiên sau |
| Giữ màn hình sáng khi dịch | Bật (mặc định) khi đặt máy trên bàn để nhìn chữ. Tắt nếu để máy trong túi – app vẫn dịch khi khóa màn hình và đỡ tốn pin hơn. |
| Tự nghỉ khi không ai nói | **Sau 5 phút** (mặc định). Đỡ tốn pin, dữ liệu và tiền Soniox; có người nói là tự chạy lại (câu đầu chậm 1–2 giây). |
| Âm thanh gửi đi | **Nén** (mặc định): khoảng 60 MB mỗi giờ, đỡ pin và dữ liệu máy chủ. **Không nén**: âm thanh gốc, khoảng 230 MB mỗi giờ. Chọn trên máy chủ, máy khách tự làm theo. |
| Đọc ra loa điện thoại khi không có tai nghe | Tắt (mặc định) – tránh đọc to giữa đường và tiếng vọng. |
| File từ khóa (glossary.csv) | Tùy chọn: thuật ngữ chuyên ngành, tên riêng (cột `ko`, `vi`, `ghi_chu`). Giúp nhận dạng và dịch đúng. Địa danh phổ biến ở Hàn và Việt Nam đã có sẵn từ bản 5.38, chỉ cần thêm từ riêng của mình. |

Bấm **Lưu cài đặt**. Màn hình **Hai điện thoại → Máy chủ** có dấu ✓ xanh ở API key và Điểm phát di động là đủ.

---

## 5. Dùng hằng ngày

### 5.1. Bắt đầu

1. **Cả hai máy:** đeo tai nghe Bluetooth (đã nối với điện thoại).
2. **Máy chủ:** bật **Dữ liệu di động** và **Điểm phát di động** → mở KoVi Talk → **Hai điện thoại** → **Máy chủ** →
   kiểm tra các mục chuẩn bị → **Tạo mã QR**.
   Màn hình hiện mã QR và "Đang chờ máy khách quét mã…".
3. **Máy khách:** bật **Wi-Fi** → mở KoVi Talk → **Hai điện thoại** → **Máy khách** → **Quét mã QR** →
   quét mã trên máy chủ.
   - Lần đầu Android hỏi **"Lưu mạng Wi-Fi này?"** → **Lưu** (hoặc "Kết nối"). Từ lần sau máy tự nối, không hỏi nữa.
   - **Từ bản 5.33 chỉ cần quét mã một lần.** Lần sau, màn hình đầu của máy khách hiện **"Nối với máy chủ đã ghép đôi"** →
     bấm **Nối lại** (máy chủ vẫn bấm Máy chủ như thường). Muốn thu hồi máy khách cũ: máy chủ → Cài đặt → Điểm phát di
     động → **Đổi mã ghép đôi**, rồi máy khách quét mã mới.
   - Máy chủ cũng mở lại bằng một chạm: màn hình đầu → **"Mở nhanh máy chủ"** → **Mở** (hiện sau lần đầu làm máy chủ).
   - Máy nào còn bản cũ hơn 5.33 thì không nối được với bản mới; nên cài cùng một bản cho cả hai máy.
   - Từ bản 5.35, Wi-Fi giữa hai máy khựng vài giây rồi nối lại thì lời máy khách nói trong lúc đó (tối đa 12 giây cuối) được
     gửi bù và dịch muộn vài giây. Cần 5.35 trên cả hai máy.
   - Từ bản 5.37 (máy khách Android 13 trở lên): đã bấm "Kết nối" một lần với điểm phát này thì các lần sau máy khách **tự nối lại**
     khi điểm phát có lại, kể cả khi tắt màn hình. Trong phiên, máy khách luôn được kéo về điểm phát của máy chủ.
   - Từ bản 5.36, máy khách mất kết nối thì bấm **"Nối lại"**, không cần quét mã. Nếu máy khách đã nhảy sang Wi-Fi khác, app xin
     Android chuyển về điểm phát của máy chủ: lần đầu bấm "Kết nối" trên hộp thoại, những lần sau thường không hỏi nữa. Trong
     lúc đó app khác trên máy khách có thể không có internet; kết thúc phiên thì máy về Wi-Fi bình thường.
   - Trên máy chủ, đừng bật Wi-Fi trong lúc dùng: nhiều máy bật Wi-Fi là tắt luôn Điểm phát. Muốn đổi chế độ tối thì đổi trước
     khi bắt đầu phiên.
   - Hai máy cùng tài khoản Samsung: có thể bật "Điểm truy cập tự động" (Auto Hotspot) trên máy chủ, rồi trên máy khách bấm tên
     điện thoại trong danh sách Wi-Fi để vào điểm phát.
4. Trong khoảng 10 giây cả hai máy hiện **Đã kết nối**. Bắt đầu nói chuyện.

### 5.2. Trong lúc nói

- Mỗi người cứ nói bình thường bằng tiếng của mình, **từng câu một**, nghỉ một chút giữa các câu. Bản dịch đọc vào tai
  nghe của người kia khoảng 1–3 giây sau khi nói xong câu.
- Hai người **không nói chồng** lên nhau.
- Có thể khóa màn hình, cho máy vào túi – app vẫn dịch (nếu đã làm mục 3.1). Xem "Tiết kiệm pin" ở mục 7.
- Nơi quá ồn: chuyển sang **Giữ để nói** (mục 6).
- **Chờ người kia nghe xong rồi hãy nói tiếp.** Trong lúc tai nghe máy kia còn đang đọc bản dịch, màn hình máy
  bạn hiện dòng xanh 🎧 **"Đối tác đang nghe bản dịch – chờ nghe xong rồi nói tiếp"** (máy khách: "상대방이 번역을
  듣고 있어요"). Dòng đó tắt là người kia đã nghe hết.
- Nói một lượt nhiều câu: tai nghe người kia đọc **đủ từng câu, đúng thứ tự**. Nếu dồn nhiều (khoảng trên 8 giây chưa
  đọc), giọng đọc **nhanh hơn một chút** để đuổi kịp, hết dồn thì về tốc độ cũ.
- Đang nghe mà bạn **trả lời / chen vào** bằng một câu thật: câu đang đọc được đọc nốt, các câu cũ còn chờ của người kia
  được **bỏ** (bạn đã trả lời rồi, nghe lại chỉ gây rối – chữ vẫn hiện trên màn hình). Câu đáp ngắn kiểu "Vâng",
  "Dạ", "OK", "네" không tính là trả lời. Câu đã nói xong quá 30 giây (mạng chậm làm dồn) cũng bỏ.

### 5.3. Kết thúc

Bấm **⏹ Kết thúc** trên **một** máy (hoặc nút Kết thúc trên thông báo của app) → máy kia **tự kết thúc theo**, quay
về màn hình đầu và hiện "Máy kia đã kết thúc phiên dịch" (máy khách: "상대방이 통역을 끝냈어요"), không rung, không bíp.
Nút Back chỉ đưa app xuống chạy nền, không kết thúc phiên.

**Máy chủ:** Kết thúc xong nhớ **tự tắt Điểm phát di động** (app không tắt được nó) – xem mục 3.4b.

Nếu máy kia đang ngoài tầm (mất kết nối) đúng lúc bấm Kết thúc thì nó không nhận được tin: nó báo mất kết nối như
bình thường – bấm Kết thúc trên máy đó luôn.

---

### 5.4. Nói chuyện trên một máy (không cần máy thứ hai, không cần tai nghe)

Hai người dùng chung máy của bạn. Cần API key như máy chủ, không cần Điểm phát di động.

Màn hình đầu → **Một điện thoại** → chọn hai mục dưới đây → **Bắt đầu** (app nhớ lựa chọn cho lần sau):

| Mục | Lựa chọn |
|---|---|
| Cách nói | **Tự động**: cứ nói, không bấm gì, máy tự nhận ra tiếng Việt hay tiếng Hàn. **Bấm nút để nói**: mỗi người một nút, hợp với chỗ ồn, đông người. |
| Bản dịch | **Đọc ra loa** (có cả chữ) hoặc **Chỉ hiện chữ**. Đổi được giữa cuộc nói chuyện bằng nút loa ở thanh giữa. |

Đặt máy giữa hai người: nửa dưới của bạn (tiếng Việt), nửa trên của đối tác (tiếng Hàn, quay ngược để người ngồi đối
diện đọc xuôi). Ngồi cạnh nhau thì bấm nút **Xoay** ở thanh giữa.

**Tự động:**

- Ô xanh "Đang nghe – cứ nói tự nhiên": nói bình thường, từng người một.
- Đọc ra loa: máy chờ mọi người ngừng nói khoảng 1 giây rồi mới đọc. Lúc đọc (ô vàng) máy **không nghe**, để khỏi dịch
  lại tiếng loa của chính nó. Đọc xong nửa giây là nghe tiếp. Không muốn chờ thì **chạm ô vàng** để dừng đọc.
- Chỉ hiện chữ: máy nghe liên tục, không có lúc nào phải chờ.
- Câu nói hoàn toàn bằng tiếng Anh thì bỏ qua (từ tiếng Anh chêm giữa câu vẫn dịch).
- **Tạm dừng** ở thanh giữa: tắt micro và ngừng gửi Soniox.
- Máy dịch mọi giọng nói nó nghe thấy, kể cả người bàn bên. Chỗ đông người nên dùng Bấm nút để nói.

**Bấm nút để nói:**

- Bấm nút của mình → nói → **bấm lần nữa** khi nói xong. Hoặc **giữ nút** trong lúc nói rồi buông.
- Đang đọc mà bấm nói thì máy dừng đọc ngay. Bấm nhầm nút của người kia: câu không được dịch, màn hình nhắc bấm đúng nút.
- Quên bấm kết thúc: 10 giây không nghe thấy gì thì lượt nói tự kết thúc.

**Cả hai cách:**

- Đang nối tai nghe Bluetooth thì tiếng vẫn ra loa ngoài, để cả hai cùng nghe.
- Chỉ chạy khi app đang mở: thoát ra ngoài hoặc khóa màn hình là micro tắt, mở lại thì nói tiếp được.
- Tiếng nhỏ: bấm phím tăng âm lượng trong lúc đang ở màn hình này (đây là âm lượng **cuộc gọi**).
- Đọc ra loa cần máy có **cả hai giọng đọc** tiếng Việt và tiếng Hàn (mục 3.3).

---

## 6. Các nút trong lúc dịch

| Nút | Làm gì |
|---|---|
| ⏸ **Tạm dừng** (máy chủ) | Tắt micro cả hai máy, ngừng gửi Soniox – đỡ tốn pin, dữ liệu, tiền. Máy khách hiện "통역이 잠시 멈췄어요". Bấm ▶ Tiếp tục là chạy lại sau 1–2 giây, không phải quét mã. |
| 🔊 **Đọc bản dịch** | Bật/tắt đọc bản dịch vào tai nghe trên máy này (chữ vẫn hiện). |
| **Chọn giọng đọc** | Nghe thử và chọn giọng (Android không cho biết giọng nam hay nữ). |
| **Tự động / Giữ để nói** | Tự động: app tự nhận ra câu. Giữ để nói: giữ nút khi nói, buông ra là dịch ngay – dùng khi ồn hoặc khi tiếng người kia hay lọt vào micro. |
| **Nghe sai – lưu đoạn vừa nói** (nút ⋮) | Bấm ngay khi thấy câu sai: lưu 30 giây âm thanh vừa rồi (máy chủ: cả hai người) và 15 câu gần nhất, rồi gửi được luôn. Bấm **Để sau** thì gửi hoặc xóa trong **Gửi nhật ký lỗi**. |
| **Chẩn đoán** | Tai nghe đang dùng, chất lượng micro, kết nối, pin, Soniox, nhật ký. Có: **Tìm lại tai nghe**, **Thu âm kiểu "nhận dạng"**, **Lưu 30 giây vừa nói**, **Thử tiếng báo lỗi**, **Gửi nhật ký lỗi**. |
| ⏹ **Kết thúc** | Đóng phiên. |

Dải cảnh báo màu (⚠) trên màn hình cho biết đang có vấn đề gì (mất internet, sóng yếu, micro bị chiếm, pin yếu…).
App tự xử lý phần lớn và tự hết cảnh báo khi ổn lại.

---

## 7. Để app chạy ổn định nhất

### Tiết kiệm pin: tắt màn hình trong lúc dịch

Màn hình là thứ tốn pin nhất. App **vẫn dịch đầy đủ khi màn hình tắt** trên cả hai máy: micro vẫn thu, bản dịch vẫn
đọc vào tai nghe, hai máy vẫn nối với nhau, bíp + rung báo lỗi vẫn chạy.

- Bấm **nút nguồn** để tắt màn hình bất cứ lúc nào (kể cả khi app đang mở), hoặc vào Cài đặt app → tắt **Giữ màn hình
  sáng khi dịch** để màn hình tự tắt theo thời gian chờ của máy. Bật lại màn hình là thấy chữ như cũ.
- Cần làm mục 3.1 trên cả hai máy (Pin: **Không hạn chế**, **Không bao giờ ngủ**), và **tắt Chế độ tiết kiệm pin** của
  Samsung – chế độ này mới là thứ hay làm ngừng dịch khi khóa màn hình, không phải việc tắt màn hình.
- Lúc bắt đầu phiên, **mở app trên màn hình** rồi mới khóa máy (Android chỉ cho dùng micro khi chạy nền nếu phiên được
  bắt đầu lúc app đang hiện). Màn hình đầu báo "Không bật được chạy nền" thì kết thúc, mở app lên, bắt đầu lại.
- Ngồi lâu không nói: ⏸ **Tạm dừng** trên máy chủ (tắt micro cả hai máy, ngừng gửi Soniox) – bấm ▶ Tiếp tục khi nói
  tiếp, máy khách tự mở lại micro dù đang tắt màn hình. Không bấm thì app cũng **tự nghỉ** sau 5 phút im lặng.
- Muốn nhìn chữ thì giảm độ sáng màn hình thay vì để sáng tối đa.

### Máy chủ

- **Dùng 4G/5G** làm internet. Wi-Fi công cộng (quán, khách sạn) hay có kiểu "có sóng mà không có internet" hoặc
  phải đăng nhập trang web – app nhận ra sau 10–25 giây và báo, nhưng 4G ổn định hơn.
- Nếu máy chủ muốn vào Wi-Fi: phải có **Chia sẻ Wi-Fi** (mục 3.4), không thì máy khách rớt.
- **Sạc đầy** trước khi đi; phiên dài trên 1 giờ nên mang sạc dự phòng (máy chủ vừa phát điểm phát vừa gửi âm
  thanh lên mạng nên tốn pin hơn máy khách).
- Tránh để máy chủ **quá nóng** (dưới nắng, trong túi kín, vừa sạc vừa dùng lâu) – Android sẽ giảm tốc (từ bản 5.22 app
  không báo "nóng máy" nữa, chỉ ghi vào nhật ký).
- Không mở app khác dùng micro (ghi âm, gọi video, trợ lý giọng nói) trong lúc dịch.
- Có cuộc gọi đến: app tự tạm dừng, cúp máy là tự chạy lại.

### Máy khách

- Để hai máy **cách nhau dưới 10 m**, ít vật cản (tường bê tông, người đứng chắn). Đi xa quá thì mất kết nối; quay
  lại gần thì **tự nối lại** trong khoảng 15 giây, không cần quét lại mã.
- Đừng tắt Wi-Fi hoặc nối máy khách vào Wi-Fi khác.
- Không cần internet riêng, không cần SIM.

### Tai nghe

- Tai nghe **sạc đầy**. Tai nghe sắp hết pin hay tự ngắt.
- Đeo đúng tai nghe của máy mình (đừng đổi tai nghe giữa hai người mà không nối lại).
- Tai nghe ngắt rồi nối lại (tắt / bật, cất vào hộp sạc rồi lấy ra): app **tự chuyển về tai nghe** sau vài giây,
  không cần bấm gì. Trong lúc chưa có tai nghe, dải cam "Chưa dùng được tai nghe Bluetooth" hiện lên và app không
  đọc bản dịch ra loa (chữ vẫn hiện). Quá ~10 giây mà dải cam vẫn còn thì bấm vào nó (= **Tìm lại tai nghe**) và
  gửi nhật ký lỗi cho người phát triển.
- Một số tai nghe Bluetooth có micro kém ở chỗ gió / ồn. Nếu nhận dạng sai nhiều: thử Chẩn đoán →
  **Thu âm kiểu "nhận dạng"**, hoặc thử tai nghe khác.

### Chỗ sóng yếu / mất sóng (thang máy, tầng hầm, tàu điện ngầm)

- Sóng yếu: app tự chuyển sang **âm thanh nhẹ** (nhẹ hơn 4 lần), cả hai máy hiện "Sóng yếu…"; câu vẫn được dịch,
  có thể chậm 1–3 giây, nhận dạng kém hơn một chút. Lên chỗ sóng tốt thì tự trở lại bình thường.
- "Sóng yếu" ở đây là **mạng gửi lên** chậm (máy chủ gửi âm thanh của cả hai micro lên Soniox, cần ~64 KB/s). Vạch
  sóng trên điện thoại chỉ cho biết sóng **nhận về**, nên có lúc vạch đầy mà vẫn báo sóng yếu – nhất là khi máy chủ
  đang bắt một Wi-Fi yếu dần (ra khỏi nhà / quán) mà Android chưa chịu chuyển sang 4G. Nhật ký phiên ghi rõ lúc đó
  micro nào trễ bao nhiêu giây, đang gửi được bao nhiêu KB/s.
- Mất sóng hẳn: hai máy **vẫn nối với nhau**, báo mất internet; có sóng lại thì tự chạy tiếp, câu vừa nói (trong
  60 giây) được dịch lại.

### Thói quen nói

- Nói rõ, câu ngắn vừa phải, nghỉ một nhịp sau mỗi câu để app chốt câu.
- Tên riêng / thuật ngữ hay bị sai: thêm vào **glossary.csv** (mục 4.4).
- Ngồi im lâu: app tự nghỉ sau 5 phút (cả hai máy hiện "tạm nghỉ"); cứ nói là chạy lại.

---

## 8. Báo lỗi bằng tiếng bíp và rung

Khi có lỗi, máy đó **rung hai nhịp** và phát **hai tiếng bíp (cao → thấp)** vào tai nghe – để bạn biết mà nhìn màn
hình, kể cả khi máy đang trong túi.

- **Báo khi:** mất kết nối giữa hai máy, mất internet, có mạng mà không vào được internet, sóng yếu, micro không mở
  được / bị app khác chiếm, không chạy nền được, pin yếu, thiếu giọng đọc, sai / thiếu API key, lỗi
  model dịch, máy kia có cuộc gọi.
- **Không báo khi:** bấm Tạm dừng, tự nghỉ khi im lặng, đang chờ máy khách quét mã, chính máy mình đang gọi điện,
  máy kia bấm Kết thúc.
- Mỗi lỗi chỉ báo **một lần**; lỗi chớp nhoáng (dưới 2 giây, ví dụ mất kết nối rồi nối lại ngay) không báo; hai lần
  báo cách nhau ít nhất 20 giây.
- **Sóng yếu** (câu dịch chậm vài giây nhưng vẫn chạy) chỉ bíp khi kéo dài khoảng **20 giây**; chậm thoáng qua chỉ
  hiện chữ trên màn hình. Chỉ chuyển sang âm thanh nhẹ mà câu không chậm thì không bíp.
- Đang có cuộc gọi điện thoại: chỉ rung, không bíp vào cuộc gọi.
- Bật / tắt riêng từng máy: **Chẩn đoán → "Có lỗi thì bíp vào tai nghe và rung máy"**. Nút **Thử tiếng báo lỗi** để
  nghe thử (nên thử một lần cho quen tiếng).

---

## 9. Gặp sự cố thì làm gì

| Hiện tượng | Làm gì |
|---|---|
| Máy khách quét mã xong mãi không nối | Kiểm tra Điểm phát của máy chủ đang bật; tên / mật khẩu trong Cài đặt app **giống hệt** cài đặt Điểm phát. Máy khách bấm **Lưu Wi-Fi** hoặc **Cài đặt Wi-Fi** (app hiện nút) và chọn đúng mạng. |
| "Điểm phát di động đang tắt" | Bấm **Bật điểm phát** → bật lên → app tự chạy tiếp, máy khách tự nối lại (không cần quét mã). Hay bị tắt giữa chừng: làm theo mục **3.4b** ("Tự tắt khi không có thiết bị" = Không bao giờ, Chia sẻ Wi-Fi / tắt Wi-Fi máy chủ, tránh nóng máy). |
| Máy khách cứ rớt rồi nối lại (mỗi lần vài giây, có khi lâu hơn), nhất là khi tắt màn hình | Thử lần lượt, mỗi lần một thứ, rồi gửi nhật ký **cả hai máy**: (1) trên máy chủ **tắt Wi-Fi** (chỉ để Điểm phát + dữ liệu di động); (2) trên máy khách vào Cài đặt Wi-Fi, mở các Wi-Fi đã lưu ở chỗ đang ngồi (Wi-Fi nhà, quán…) → tắt **Tự động kết nối lại**; (3) để màn hình máy khách sáng cả phiên xem còn rớt không (để biết có phải do tắt màn hình). Nhật ký từ bản 5.20 ghi "Lúc mất kết nối: …" (màn hình, sóng Wi-Fi) để tìm nguyên nhân. Từ bản 5.21: lúc **đang tạm dừng** app chờ lâu hơn rồi mới ngắt và không bíp nếu nối lại được trong 30 giây. |
| Máy khách mất hẳn Wi-Fi vài phút ("Chưa vào được Wi-Fi…"), mở màn hình lên là vào lại ngay | Lúc tắt màn hình Android dò Wi-Fi rất thưa. Từ bản 5.21 app tự nhờ máy dò lại mỗi 35 giây. Trên máy chủ: Cài đặt → Kết nối → Điểm truy cập di động → (⋮ hoặc Cấu hình) → Nâng cao: nếu có mục **Tiết kiệm pin / Chế độ tiết kiệm năng lượng** cho điểm phát thì **tắt** đi. Không bật Wi-Fi riêng của máy chủ: Wi-Fi riêng nối mạng khác làm điểm phát đổi kênh và máy khách rớt. |
| Sau cuộc gọi điện thoại, tiếng ra loa điện thoại dù vẫn đeo tai nghe | Bản 5.21 tự mở lại âm thanh (tối đa 2 lần). Vẫn hiện "Tai nghe Bluetooth không nhận âm thanh" thì cất tai nghe vào hộp rồi lấy ra (hoặc tắt/bật Bluetooth), rồi bấm dòng "Chưa dùng được tai nghe" để tìm lại. |
| Không nghe tiếng trong tai nghe / app dùng micro điện thoại | Bluetooth của tai nghe đã bật **Cuộc gọi** chưa (mục 3.2). Chẩn đoán → **Tìm lại tai nghe** hoặc chọn tai nghe trong danh sách. |
| Không đọc bản dịch, có cảnh báo về giọng đọc | Làm mục 3.3 (tải giọng Việt / Hàn). |
| Khóa màn hình một lúc thì ngừng dịch | Làm lại mục 3.1 (Pin: Không hạn chế, Không bao giờ ngủ), tắt Tiết kiệm pin. |
| "Micro đang bị app khác dùng" | Đóng app ghi âm / gọi video / trợ lý giọng nói. App tự mở lại micro. |
| "Máy chủ mất internet" | Kiểm tra dữ liệu di động của máy chủ. Có mạng lại app tự chạy tiếp. |
| "Có mạng nhưng không vào được internet" | Máy chủ đang ở Wi-Fi hỏng: tắt Wi-Fi để dùng 4G. |
| "Đang chờ tai nghe – chưa dịch giọng của bạn" | Từ bản 5.42 app chỉ dịch tiếng thu bằng tai nghe đã nối ổn định, để không dịch tiếng linh tinh khi máy nằm trong túi. Đeo / nối lại tai nghe là tự chạy tiếp. Muốn nói vào máy thì bấm **Dùng micro máy này**. |
| Nhận dạng sai nhiều | Nói gần micro hơn, bớt ồn, dùng Giữ để nói; thử "Thu âm kiểu nhận dạng"; thêm từ vào glossary. Bấm ⋮ → **Nghe sai – lưu đoạn vừa nói** ngay sau câu sai để gửi kiểm tra. |
| Tự hiện câu ngắn ("Hi.", "OK.") ngay sau khi tai nghe đọc bản dịch, dù không ai nói | Là tiếng đọc lọt lại vào micro bị nghe nhầm. Từ bản 5.16 app tự bỏ: câu rất ngắn bằng tiếng Anh (hoặc giống câu đang đọc) nghe được trong lúc máy đó đang đọc / vừa đọc xong ~1 giây thì không dịch. Muốn xem các câu bị bỏ: Chẩn đoán → "Hiện câu bị bỏ qua". Nói "OK" ngay khi vừa đọc xong có thể bị bỏ theo – chờ một nhịp rồi nói. |
| App bị tắt bất thường | Lần mở sau có thẻ đỏ "Lần trước app bị tắt bất thường" → **Gửi nhật ký**. |

### Gửi nhật ký lỗi

Trên **từng máy** (cả hai máy nếu lỗi liên quan kết nối):

1. Nút 🐞 **Gửi nhật ký lỗi** ở màn hình đầu, hoặc Chẩn đoán → **Gửi nhật ký lỗi (một file)** (bấm lúc phiên còn
   chạy thì có thêm trạng thái lúc đó).
2. Chọn cách gửi:
   - **Một phiên**: chọn phiên có lỗi (mặc định phiên gần nhất; danh sách ghi ngày giờ bắt đầu, máy chủ / máy khách, dài bao lâu).
   - **Theo ngày**: chọn "Từ ngày" và "Đến ngày", app gộp mọi phiên trong khoảng đó thành một file. Chỉ một ngày thì chọn hai ô
     giống nhau (ví dụ 24/12 và 24/12).
3. Ghi ngắn: lỗi gì, khoảng mấy giờ, đang làm gì.
4. **Gửi…** (Zalo / Gmail / KakaoTalk / Quick Share) hoặc **Lưu vào Tải về** rồi gửi sau.

- Mỗi phiên dịch có **một nhật ký riêng**. Máy giữ mọi phiên trong **14 ngày** gần nhất (tối đa 100 phiên, ít nhất
  10 phiên); phiên cũ hơn tự xóa (cả câu nói và độ trễ của phiên đó).
- File gửi đi chỉ có **phiên / những ngày đã chọn**: nhật ký sự kiện của phiên, lỗi / lần Android tắt app trong phiên, logcat
  của phiên (đã bỏ các dòng hệ thống như vẽ giao diện, card đồ họa).
- File nhật ký **không** chứa API key và mật khẩu (đã che).

---

## 10. Chi phí, dữ liệu di động, quyền riêng tư

- **Dữ liệu di động (máy chủ):** âm thanh của cả hai micro đi qua máy chủ lên Soniox – khoảng **60 MB mỗi giờ nói
  liên tục** (chọn "Không nén": khoảng 230 MB/giờ). **Tạm dừng** và **Tự nghỉ** không tốn dữ liệu. Nên dùng gói
  data đủ lớn.
- **Tiền dịch vụ:** Soniox tính theo thời gian âm thanh gửi lên; Claude / GPT tính theo lượng chữ dịch. Tạm dừng
  và Tự nghỉ giúp đỡ tốn. Xem mức dùng trên trang console của từng dịch vụ.
- **Quyền riêng tư:** máy chủ lưu **biên bản hội thoại** (câu nói và bản dịch) trong
  `Android/data/com.kovi.kovi_talk/files/logs/` để tìm lỗi. Xóa thư mục đó (hoặc gỡ app) nếu không muốn giữ. Tiếng nói
  được gửi lên Soniox và chữ được gửi lên Anthropic / OpenAI để xử lý.

---

## 11. Danh sách kiểm tra nhanh trước khi đi

**Một lần (sau khi cài):**

- [ ] Cả hai máy: Pin → **Không hạn chế**, thêm vào **Không bao giờ ngủ**
- [ ] Cả hai máy: tai nghe bật **Cuộc gọi** trong Bluetooth
- [ ] Máy chủ tải giọng **Tiếng Việt**, máy khách tải giọng **Tiếng Hàn**
- [ ] Máy chủ: Điểm phát có tên / mật khẩu cố định, **Tự tắt = Không bao giờ**
- [ ] Máy chủ: có **Chia sẻ Wi-Fi** thì bật; không có thì quên các Wi-Fi hay tự nối (mục 3.4b)
- [ ] Máy chủ: thêm nút **Điểm truy cập di động** lên thanh thông báo
- [ ] Máy chủ: Cài đặt app – Điểm phát di động, API key, **Thử nhanh model** đã OK
- [ ] Máy khách: quên các Wi-Fi khác, tắt cập nhật tự động
- [ ] Thử một phiên ở nhà: hai máy nối, mỗi người nói vài câu, **Thử tiếng báo lỗi** trên từng máy

**Mỗi lần dùng:**

- [ ] Hai máy và hai tai nghe đã sạc
- [ ] Tắt Chế độ tiết kiệm pin
- [ ] Máy chủ: bật Dữ liệu di động + Điểm phát di động; tắt Chế độ máy bay; Wi-Fi tắt (nếu máy không có Chia sẻ Wi-Fi)
- [ ] Máy khách: bật Wi-Fi
- [ ] Đeo tai nghe trước khi bấm Máy chủ / Máy khách
- [ ] Dùng xong: máy chủ **tắt Điểm phát di động**
