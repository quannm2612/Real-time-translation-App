# Kiểm thử KoVi Talk trên máy thật (bản 5.45)

Máy chủ = điện thoại Samsung có SIM (của bạn). Máy khách = máy Samsung còn lại (không cần SIM).
Cách nối mặc định từ bản 5.7: **Điểm phát di động** của máy chủ (xem mục 0b).
Gặp lỗi: trên **cả hai máy** bấm **Gửi nhật ký lỗi** (màn hình đầu → ⋮, hoặc Chẩn đoán → "Gửi nhật ký lỗi
(một file)") → ghi lỗi gì, lúc mấy giờ → **Gửi…** (Zalo / Gmail / KakaoTalk / Quick Share sang máy tính) hoặc
**Lưu vào Tải về**. Mỗi máy ra MỘT file `kovi_nhat_ky_<máy>_<giờ>.txt` – gửi file đó là đủ (xem mục 5).

## 0. Cài đặt Samsung cần làm MỘT LẦN trên CẢ HAI máy

Phần lớn lỗi "tự nhiên ngừng dịch" trên Samsung là do các cài đặt này, không phải do app.

| Cài đặt | Làm gì | Vì sao |
|---|---|---|
| Cài đặt → Ứng dụng → KoVi Talk → Pin | **Không hạn chế** | Samsung cho app chạy nền lâu "ngủ" → mất micro / mất kết nối khi khóa màn hình. Màn hình chuẩn bị Máy chủ / Máy khách có mục Chạy nền để bấm nhanh. |
| Cài đặt → Pin → Giới hạn sử dụng nền | Thêm KoVi Talk vào **Ứng dụng không bao giờ ngủ** | Như trên |
| Máy khách: Wi-Fi | Bật Wi-Fi; **quên** các Wi-Fi khác đã lưu ở những nơi hay dùng app (nhà, quán) | Android có thể tự nối vào mạng đó thay vì mạng của máy chủ |
| Máy chủ: internet | Dùng **4G/5G** (máy có SIM làm máy chủ) | |
| Tai nghe Bluetooth | Trong cài đặt Bluetooth của tai nghe, bật **Cuộc gọi** (không chỉ Âm thanh) | Không có "Cuộc gọi" thì app không dùng được micro tai nghe |
| Cài đặt → Quản lý chung → Chuyển văn bản thành giọng nói | Chọn **Google**, tải dữ liệu tiếng Việt (máy chủ) / tiếng Hàn (máy khách) | Giọng "cần mạng" không đọc được trên máy khách (máy khách không có internet) |
| Chế độ tiết kiệm pin | **Tắt** trong lúc dịch | Tiết kiệm pin cắt Wi-Fi / CPU khi khóa màn hình |

## 0b. Cài Điểm phát di động (một lần)

1. **Máy chủ:** Cài đặt → Kết nối → Điểm truy cập di động và Chia sẻ kết nối → Điểm truy cập di động:
   - đặt **Tên** và **Mật khẩu** (≥ 8 ký tự), Bảo mật **WPA2** hoặc **WPA2/WPA3**;
   - Cài đặt khác / Nâng cao → **"Tự tắt khi không có thiết bị kết nối" = Không bao giờ**;
   - (nếu có) bỏ chọn "Chỉ cho phép thiết bị được phép".
2. **Máy chủ – KoVi Talk → Cài đặt → Kết nối hai máy:** chọn "Điểm phát di động", nhập **giống hệt** tên, mật khẩu, bảo mật.
3. **Máy khách:** lần đầu quét mã, Android hỏi **"Lưu mạng Wi-Fi này?" → Lưu**. Từ đó máy tự nối lại.
4. **Máy khách:** tắt cập nhật tự động (Play Store, Galaxy Store, phần mềm hệ thống) cho đỡ tốn data của máy chủ.

## 1. Kiểm thử cơ bản (làm trước, ở nhà)

| # | Làm gì | Kết quả đúng |
|---|---|---|
| 1.1 | Máy chủ bắt đầu, máy khách quét mã, bấm "Kết nối" trên hộp thoại Android | Cả hai báo **Đã kết nối** trong ~10 giây |
| 1.2 | Mỗi người nói 5 câu | Câu hiện và được đọc vào đúng tai nghe, đúng ngôn ngữ |
| 1.3 | Bấm ⏹ Kết thúc, rồi **ngay lập tức** bắt đầu phiên mới (cả hai máy) | Phiên mới chạy bình thường (bản cũ: phiên mới bị mất micro / điểm phát) |
| 1.4 | Bấm "Tạo mã QR" / "Quét mã QR" 2–3 lần liên tiếp | Chỉ mở một phiên |
| 1.5 | Bắt đầu Máy chủ khi Điểm phát di động **đang tắt** | Báo "Điểm phát di động đang tắt", nút **Bật điểm phát** mở đúng trang cài đặt; bật lên là chuyển sang "Đang chờ máy khách" |
| 1.6 | Máy khách: ở hộp thoại "Lưu mạng Wi-Fi" bấm **Hủy** | Hiện nút **Lưu Wi-Fi** / **Cài đặt Wi-Fi**; bấm Lưu Wi-Fi là nối được |
| 1.7 | Nhập sai mật khẩu Điểm phát trong Cài đặt app | Máy khách sau ~20 giây báo chưa vào được Wi-Fi; sửa mật khẩu, bắt đầu lại, bấm Lưu Wi-Fi |
| 1.8 | Phiên thứ hai (ngày khác) | Máy khách **không hỏi lưu Wi-Fi nữa**, tự nối |
| 1.9 | (5.29) Máy chủ: Cài đặt → "Thử nhanh model đã chọn" | Không dòng nào LỖI. "Suy nghĩ: Tắt" có số ms chữ đầu thấp hơn rõ; câu "깨워줄게" ra "em… anh"; câu "거기 말고…" nói tới quán, không phải "đừng đến đó" |
| 1.10 | (5.29) Nói chuyện 5 phút với suy nghĩ Tắt, rồi 5 phút với "Theo mặc định của model" | So hai dòng "Độ trễ CẢ PHIÊN" trong nhật ký; bản dịch không kém đi thì để Tắt |
| 1.11 | (5.29) Nói các câu một từ: "Ừ", "응", "왜", "진짜", "배고파" | Bản dịch hiện trong ~2 giây, không câu nào đứng 4 giây |
| 1.12 | (5.30) Một máy, không tai nghe: hai người lần lượt bấm nút và nói 5 câu mỗi bên | Dịch đúng chiều, đọc ra **loa ngoài** đúng giọng Việt / Hàn, đủ to ở khoảng cách 1 mét |
| 1.13 | (5.30) Như 1.12 nhưng đang nối tai nghe Bluetooth | Tiếng vẫn ra loa ngoài, micro điện thoại vẫn nghe rõ |
| 1.14 | (5.30) Vừa kết thúc phiên hai máy thì mở "Một điện thoại", và ngược lại | Micro chạy bình thường ở cả hai chế độ, tai nghe được dùng lại ở phiên hai máy |
| 1.15 | (5.31) Một điện thoại → Tự động + Đọc ra loa, phòng yên tĩnh: hai người nói qua lại 5 câu mỗi bên | Nhận đúng ngôn ngữ, câu nằm đúng phía, đọc sau khi ngừng nói ~1 giây, **không dịch lại tiếng loa của chính nó** |
| 1.16 | (5.31) Như 1.15, trả lời ngay khi máy vừa đọc xong | Không mất chữ đầu câu. Hay mất thì báo lại để giảm thời gian chờ |
| 1.17 | (5.31) Tự động + Chỉ hiện chữ, nói liền nhau không nghỉ | Chữ hiện liên tục, không có lúc ngừng nghe |
| 1.18 | (5.31) Tự động ở quán có người nói chuyện xung quanh | Xem có dịch nhầm tiếng bàn bên không; có thì dùng Bấm nút để nói |
| 1.19 | (5.31) Chọn 한국어 rồi Cả hai, đi hết các màn hình và Cài đặt; nhờ người Hàn đọc | Không còn chữ tiếng Việt khi chọn 한국어, câu tiếng Hàn tự nhiên |
| 1.20 | (5.32) Cài đặt → nhập key Google, model chính Gemini (`gemini-3.5-flash-lite`) → Thử nhanh | Không dòng LỖI; chữ đầu nhanh như Claude Haiku "suy nghĩ: Tắt" |
| 1.21 | (5.32) Model chính **Soniox – dịch thẳng**, bật dự phòng; hai máy nói chuyện 5 phút | Câu nào cũng có bản dịch; dòng nhỏ dưới câu ghi Soniox, thỉnh thoảng ghi model dự phòng; bản dịch không lệch sang câu khác |
| 1.22 | (5.32) Như 1.21, nói một hơi hai câu liền ("Xin chào. Anh khỏe không?") | Mỗi câu nhận đúng phần dịch của nó, không câu nào ôm cả hai |
| 1.23 | (5.32) Một máy, tự động, model chính Soniox | Câu Việt ra tiếng Hàn, câu Hàn ra tiếng Việt, không câu nào hiện bản dịch cùng ngôn ngữ với câu gốc. Gửi nhật ký để so độ trễ với Claude |
| 1.24 | (5.33) Cài 5.33 lên CẢ HAI máy, quét mã, nói 1 phút, Kết thúc. Mở lại: máy chủ bấm Máy chủ, máy khách bấm "Nối với máy chủ đã ghép đôi" → Nối lại | Nối được mà không quét mã. Nhật ký không có dòng "không chứng minh được khóa" |
| 1.25 | (5.33) Máy chủ → Cài đặt → Đổi mã ghép đôi, rồi máy khách bấm Nối lại | Máy khách KHÔNG nối được (nhật ký: "không chứng minh được khóa ghép đôi"); quét mã mới thì nối được |
| 1.26 | (5.33) Một máy 5.33, máy kia bản cũ | Không nối được; nhật ký máy chủ 5.33 ghi "Máy khách dùng bản app cũ" |
| 1.27 | (5.33) Máy chủ đi 4G yếu (tầng hầm, thang máy) đến khi có dòng "Chuyển sang âm thanh nhẹ" | Nhật ký có "âm thanh nhẹ dùng Opus 16 kHz" và KHÔNG có "không nhận âm thanh Opus"; câu nói trong lúc đó vẫn ra chữ. Gửi nhật ký |
| 1.28 | (5.34) Đã từng làm máy chủ: mở app, màn hình đầu bấm "Mở nhanh máy chủ" → Mở. Kết thúc rồi mở lại ngay | Vào thẳng phiên; máy khách bấm Nối lại là nối được. Nhật ký không có "Cổng 47320 đang bận" |
| 1.29 | (5.34) Nạp tu_khoa_dia_danh.csv, nói vài câu có Icheon, Daecheon, Daejeon | Chữ gốc ra đúng tên (Icheon không thành Incheon), bản dịch ra 이천, 대천, 대전 |
| 1.30 | (5.34) Một máy, tự động, model chính Soniox, ngồi chỗ nhiều gió / ồn 5 phút | Nếu một câu bị lặp dồn dập thì nhật ký có "bị kẹt, lặp câu … → mở phiên mới" và app nghe lại bình thường. Gửi nhật ký |
| 1.31 | (5.35) Cả hai máy 5.35. Máy khách đang nói liền một câu dài, tắt Wi-Fi máy khách 5 giây rồi bật lại, vẫn nói tiếp | Sau khi nối lại, câu nói trong lúc tắt vẫn ra chữ và được dịch (muộn vài giây), không bị lặp. Nhật ký máy khách có "Gửi bù … giây", máy chủ có "Máy khách gửi bù". Gửi nhật ký hai máy |
| 1.32 | (5.35) Máy khách cầm máy đi xa dần / qua góc tường đến khi khựng, đứng nói một câu rồi quay lại | Như trên; nếu rớt lâu hơn 12 giây thì nhật ký ghi thêm "mất hẳn … giây đầu" |
| 1.33 | (5.36) Quan trọng nhất. Máy khách có lưu một Wi-Fi khác có internet. Đang nối thì tắt Điểm phát trên máy chủ, chờ máy khách nhảy sang Wi-Fi kia, bật lại Điểm phát; để app máy khách trên màn hình | Khoảng 8 giây sau app tự xin chuyển mạng; lần đầu bấm "Kết nối", rồi hai máy nối lại, không quét mã. Nhật ký máy khách: "Xin Android chuyển sang Wi-Fi", "Đã chuyển sang Wi-Fi của máy chủ" |
| 1.34 | (5.36) Làm lại 1.33 lần thứ hai | Android không hỏi nữa, tự nối lại |
| 1.35 | (5.36) Như 1.33 nhưng bấm Hủy trên hộp thoại, rồi bấm "Nối lại" | Bấm Hủy thì app không tự hỏi nữa (từ 5.37: nếu đã từng đồng ý thì sau lần Hủy thứ hai); bấm "Nối lại" thì hỏi ngay |
| 1.36 | (5.36) Bắt đầu phiên, không nói gì 30 giây, rồi nói một câu; làm 3 lần | Đủ chữ đầu câu, không báo "Sóng yếu". Nhật ký máy chủ không có "Mạng gửi lên chậm" khi 4G/5G tốt |
| 1.37 | (5.36) Máy chủ: đang nối thì đổi chế độ tối; lần khác thì bật Wi-Fi | Đổi chế độ tối: nếu rớt thì tự nối lại, nhật ký có "vừa đổi chế độ sáng / tối". Bật Wi-Fi làm tắt điểm phát: máy chủ nhắc tắt Wi-Fi rồi bật lại Điểm phát |
| 1.38 | (5.37) Quan trọng nhất. Đang nối thì **tắt màn hình máy khách**, tắt Điểm phát trên máy chủ 30 giây rồi bật lại, không chạm vào máy khách | Trong khoảng 15 giây sau khi bật lại, hai máy tự nối. Nhật ký máy khách: "Xin Android chuyển sang Wi-Fi … app đang chạy nền", không có "Bấm Nối lại" |
| 1.39 | (5.37) Như 1.38 nhưng máy khách đang mở app khác; lần khác thì tắt điểm phát 3 phút | Tự nối lại, không có hộp thoại nào bật lên |
| 1.40 | (5.37) Đang nối thì đổi chế độ tối trên máy chủ, không chạm vào máy khách | Nếu rớt thì tự nối lại trong khoảng 30 giây |
| 1.41 | (5.38) Hai tai nghe để gần nhau, một người nói 5 câu tiếng Hàn rồi 5 câu tiếng Việt | Mỗi câu chỉ hiện và đọc một lần. Nhật ký máy chủ có "Một tiếng nói lọt vào cả hai micro" |
| 1.42 | (5.38) Hai người ngồi đối diện, cố ý nói cùng lúc 5 lần, và đáp "ừ" / "네" thật nhanh | Không câu nào bị mất. Mất câu thì gửi nhật ký máy chủ |
| 1.43 | (5.38) Nói "Mai 7 giờ anh đi từ Daecheon lên Seoul" 3 lần | Đủ tên Daecheon và Seoul |
| 1.44 | (5.39) Máy chủ nói 5 câu hẳn bằng tiếng Anh và 5 câu Việt chêm tiếng Anh, máy khách ngồi đối diện im lặng | Câu nào cũng được dịch và đọc ở máy khách |
| 1.45 | (5.40) Cả hai máy cài 5.41, máy chủ để "Nén", rút sạc, tắt màn hình, dịch 30 phút. Gửi nhật ký | Có dòng "Tự nén âm thanh gửi máy chủ: Opus 64 kbps" (máy khách) và "Điện cả phiên" (máy chủ) |
| 1.46 | (5.40) Như 1.45 nhưng chọn "Không nén", cùng chỗ, cùng độ dài | So mA với 1.45 để biết nén đỡ bao nhiêu pin |
| 1.47 | (5.40) Máy khách nói nhỏ 10 câu tiếng Hàn, một lần Nén, một lần Không nén | Nghe đúng như nhau |
| 1.48 | (5.41) Gửi nhật ký lỗi → Theo ngày → chọn hôm nay ở cả hai ô → Gửi… | File có đủ mọi phiên trong ngày, số phiên khớp dòng "Sẽ gửi … phiên" |
| 1.49 | (5.42) Bắt đầu phiên khi tai nghe còn trong hộp, nói vài câu, rồi đeo tai nghe và nói tiếp | Lúc đầu không ra câu nào, có dải "Đang chờ tai nghe"; đeo vào khoảng 2–5 giây là dịch |
| 1.50 | (5.42) Đang dịch thì cất tai nghe vào hộp, bấm "Dùng micro máy này", nói; rồi đeo lại | Bấm xong dịch bằng micro máy; đeo lại thì tự về tai nghe |
| 1.51 | (5.42) Thấy câu sai: ⋮ → "Nghe sai – lưu đoạn vừa nói" → Gửi… | File .zip có âm thanh hai người và file chữ |
| 1.52 | (5.43) Ghi tên hai người trong Cài đặt → "Tên người, nơi hay nhắc tới", bắt đầu phiên mới, gọi tên nhau vài lần | Bản dịch viết đúng tên; câu không nhắc tên thì không tự chèn tên |
| 1.53 | (5.44) Nói chuyện ngoài đường có gió / xe cộ 5–10 phút, rồi gửi nhật ký | Có lúc im thì khoảng 10–60 giây sau ra chữ lại; nhật ký có dòng "có tiếng mà không ra chữ → mở phiên mới" |
| 1.54 | (5.45) Để mặc định, đối tác nói 10 câu tiếng Hàn, vài câu có chêm từ tiếng Anh | Không câu nào ra tiếng Anh vô nghĩa; từ tiếng Anh chêm vẫn được dịch |

## 2. Từ phía app / người dùng

| # | Làm gì | Kết quả đúng |
|---|---|---|
| 2.1 | Bấm Home, Back, vuốt app khỏi đa nhiệm (từng máy) | Vẫn dịch; bấm thông báo mở lại đúng màn hình |
| 2.2 | Khóa màn hình 10 phút trên cả hai máy, vẫn nói chuyện | Vẫn dịch. Nhật ký không có "Không bật được chạy nền" |
| 2.3 | Mở bảng Chẩn đoán, rồi bấm **Kết thúc** trên thông báo | Phiên kết thúc hẳn, quay về màn hình đầu (bản cũ: chỉ đóng bảng Chẩn đoán, phiên bị hỏng) |
| 2.4 | Đang ở màn hình "Quét lại mã" thì bấm Kết thúc trên thông báo | Như 2.3 |
| 2.5 | Đổi kiểu thu âm "nhận dạng" ↔ "đàm thoại" giữa phiên | Micro chạy lại trong ~1 giây |
| 2.6 | Chọn giọng, đổi tốc độ đọc giữa phiên | Câu sau dùng giọng / tốc độ mới |
| 2.7 | Dùng "Giữ để nói", buông tay giữa câu | Câu được chốt và dịch ngay |
| 2.8 | Chế độ tối / đổi cỡ chữ / xoay máy tính bảng | Không mất phiên |
| 2.9 | Nhập sai API key Soniox / Claude | Có cảnh báo rõ ràng, app không treo |
| 2.10 | Nạp file glossary.csv hỏng (sai định dạng) | Vẫn dịch bình thường, nhật ký ghi "Không đọc được file từ khóa" |
| 2.11 | Máy chủ bấm ⏸ Tạm dừng 10 phút, khóa màn hình cả hai máy, rồi mở ra bấm Tiếp tục | Máy khách hiện "통역이 잠시 멈췄어요"; thông báo máy chủ "đang tạm dừng"; Chẩn đoán: dung lượng Soniox không tăng lúc dừng; Tiếp tục → dịch lại sau 1–2 giây, không phải quét mã |
| 2.12 | Đo pin: 30 phút dịch bình thường so với 30 phút tạm dừng (màn hình tắt) | Tạm dừng tốn pin ít hơn rõ rệt (ghi lại % pin để so) |
| 2.13 | Cài đặt "Tự nghỉ" = 2 phút. Ngồi im 2 phút, rồi nói một câu bình thường | Sau 2 phút hai máy hiện "tạm nghỉ"; nói → chạy lại, câu đó được dịch đủ (không mất chữ đầu) |
| 2.14 | Đang tự nghỉ, ở chỗ ồn (quán) | Ghi lại: có bị tiếng ồn đánh thức liên tục không (Chẩn đoán: "đã nghỉ N lần") |
| 2.15 | Pin máy chủ xuống dưới 20% (hoặc chơi game cho nóng rồi mở phiên) | Máy chủ hiện cảnh báo pin (từ 5.22 không cảnh báo nóng máy – chỉ ghi nhật ký); máy khách thấy dòng tiếng Hàn tương ứng; cắm sạc → hết |
| 2.16 | Đeo tai nghe Bluetooth, mở Chẩn đoán → bấm "Thử tiếng báo lỗi" (từng máy) | Máy rung hai nhịp, nghe hai tiếng bíp **trong tai nghe** (không ra loa ngoài); giọng đọc bản dịch vẫn bình thường |
| 2.17 | Đang dịch, đeo tai nghe, máy khách đi ra xa tới khi mất kết nối (hoặc tắt Wi-Fi máy khách) | Sau ~2–5 giây **cả hai máy** rung + bíp một lần; nối lại rồi không báo thêm. Mất kết nối 1 giây rồi nối lại ngay thì không báo (nhật ký: "Báo lỗi (bíp tai nghe + rung)") |
| 2.18 | Máy chủ bấm ⏸ Tạm dừng; để tự nghỉ khi im lặng | Không rung, không bíp |
| 2.18b | Đang dịch, máy chủ bấm ⏹ Kết thúc. Lần sau: máy khách bấm Kết thúc | Máy kia tự về màn hình đầu, hiện "Máy kia đã kết thúc…" / "상대방이 통역을 끝냈어요"; không rung, không bíp |
| 2.20 | Cả hai đeo tai nghe, máy khách nói tiếng Hàn vài câu ngắn ("걱정하지 마"), máy chủ không nói gì | Máy chủ đọc bản dịch vào tai nghe; KHÔNG tự hiện câu "Hi." / "OK." bên máy chủ, máy khách không bị đọc "안녕" (Chẩn đoán → "Hiện câu bị bỏ qua": câu ma hiện mờ, ghi "tiếng bản dịch vọng lại") |
| 2.21 | Đang đọc bản dịch vào tai nghe, máy chủ nói chen một câu dài tiếng Việt; chờ đọc xong 2 giây rồi nói "OK" | Cả hai câu đều được dịch |
| 2.22 | Đi bộ ra khỏi Wi-Fi nhà (máy chủ đang bắt Wi-Fi) tới khi máy chuyển sang 4G | Có thể hiện "Sóng yếu…" vài giây; chỉ bíp nếu chậm kéo dài ~20 giây; nhật ký có dòng "Mạng gửi lên chậm: … đang gửi … KB/s" |
| 2.23 | Bắt đầu / kết thúc phiên 11 lần, rồi Gửi nhật ký lỗi | Ô chọn phiên có tối đa 10 phiên; file gửi chỉ có phiên đã chọn, logcat không còn dòng ViewRootImpl / SurfaceView |
| 2.24 | Máy chủ nói một lượt 4–5 câu dài (đọc một đoạn văn), máy khách đeo tai nghe, không nói gì | Máy khách nghe **đủ cả 4–5 câu, đúng thứ tự**; các câu sau đọc nhanh hơn một chút nhưng vẫn nghe rõ (nhật ký máy khách: "Đọc nhanh hơn để đuổi kịp…"). Ghi lại: tốc độ đó nghe có ổn không |
| 2.25 | Như 2.24, nhưng khi máy khách mới nghe tới câu 2 thì người dùng máy khách trả lời một câu thật ("그럼 가격은 얼마예요?") | Câu đang đọc được đọc nốt, các câu cũ còn lại không đọc nữa; nhật ký máy khách "Bỏ đọc một câu cũ: người dùng máy này đã trả lời". Thử lại nhưng chỉ nói "네." → KHÔNG bỏ câu nào |
| 2.26 | Máy khách nói vài câu, nhìn màn hình máy chủ trong lúc máy chủ đang đọc bản dịch vào tai nghe (và ngược lại) | Máy khách hiện dòng xanh "상대방이 번역을 듣고 있어요…"; máy chủ đọc xong thì dòng đó tắt. Chiều ngược lại máy chủ hiện "Đối tác đang nghe bản dịch…". Không bíp, không rung |
| 2.19 | Gọi điện vào máy khách giữa phiên | Máy chủ rung + bíp (máy khách đang gọi); máy khách không bíp vào cuộc gọi |
| 2.27 | (5.28) Đang dịch, tắt màn hình máy khách, trên máy chủ tắt Điểm phát di động 1 phút rồi bật lại, không chạm vào máy khách | Máy khách tự vào lại, thường trong khoảng 1 phút. Nhật ký máy khách có "Sóng Wi-Fi trước khi mất" và "Dò Wi-Fi: …" (không phải "không đọc được kết quả") |
| 2.28 | (5.28) Đang dịch bằng 4G, bật Wi-Fi của máy chủ cho vào một mạng khác, chờ 2 phút, rồi tắt | Máy chủ hiện lời nhắc nên tắt Wi-Fi, không bíp; tắt Wi-Fi thì hết nhắc. Ghi lại máy khách có rớt không; gửi nhật ký hai máy |

## 3. Từ môi trường bên ngoài

| # | Làm gì | Kết quả đúng | Xem trong nhật ký |
|---|---|---|---|
| 3.1 | Hai máy cách nhau 5 m, 10 m, 20 m; có người đi qua giữa | Vẫn nối; độ trễ khứ hồi < 200 ms | "Không nhận được dữ liệu 5 giây" ít hoặc không có |
| 3.2 | Đi ra xa tới khi mất kết nối, rồi quay lại | Android tự nối lại Wi-Fi, app nối lại trong ~15 giây, **không cần quét lại mã** | "Mất Wi-Fi", "Đã vào Wi-Fi" |
| 3.2b | (5.28) Máy khách: tắt Wi-Fi rồi bật lại ngay, làm 10 lần – vài lần bấm đúng lúc màn hình đang hiện "đang nối tới máy chủ" | Không lần nào hiện "Đã kết nối" trong lúc Wi-Fi đang tắt; bật lại thì tự nối lại, dịch được cả hai chiều, không phải quét mã | "Wi-Fi máy khách: lost" rồi "Kết nối với máy kia: đã nối" – không có "đã nối" nằm giữa "lost" và "available" |
| 3.3 | Ra khỏi vùng **5 phút** rồi quay lại | Vẫn tự nối lại, không phải quét mã (bản cũ: sau 1 phút 15 giây phải quét lại) | |
| 3.3b | Máy chủ tắt Điểm phát di động 30 giây rồi bật lại | Máy chủ báo "Điểm phát di động đang tắt"; bật lại thì máy khách tự nối, **mã QR không đổi** | "Điểm phát di động đang tắt", "đang bật, IP …" |
| 3.4 | Máy chủ: bật Chế độ máy bay 10 giây rồi tắt | Cả hai máy báo mất internet; có mạng lại thì các câu lỗi trong 30 giây gần nhất được dịch lại; **câu cũ hơn 25 giây không bị đọc** | "Mất internet", "Có internet", "Không đọc câu đã cũ" |
| 3.4b | Máy chủ nối một Wi-Fi KHÔNG có internet (vd. điểm phát của máy thứ ba đã tắt dữ liệu di động) giữa lúc đang dịch | Sau ~10–25 giây máy chủ báo "có mạng nhưng không vào được internet", máy khách thấy dòng tiếng Hàn; Android thường tự chuyển sang 4G ít lâu sau → dịch chạy lại, thông báo tự tắt; nếu không chuyển: tắt Wi-Fi là chạy lại | "Có mạng nhưng không vào được internet", "Đổi mạng internet" |
| 3.5 | Đi vào thang máy / hầm (4G chập chờn) | Soniox nối lại trong ~10 giây; câu đang nói dở được dịch | Chẩn đoán: "Soniox (tôi): reconnecting…" rồi "connected" |
| 3.5b | Máy chủ chỉ dùng 4G, xuống tầng hầm gửi xe / ga tàu điện ngầm sâu, vừa đi vừa nói 5 phút | Chỗ sóng yếu: sau ~5 giây máy chủ hiện "Sóng yếu… âm thanh nhẹ", máy khách thấy dòng tiếng Hàn; câu vẫn được dịch (có thể chậm 1–3 giây, nhận dạng kém hơn một chút); lên mặt đất: hết báo, ~2 phút sau tự trở về âm thanh thường | Chẩn đoán / nhật ký: "Soniox" chuyển phiên; ghi lại câu nào bị nhận sai |
| 3.5c | Chỗ mất sóng hẳn 1–2 phút rồi ra | Hai máy báo mất internet, hai máy VẪN NỐI với nhau; có sóng lại tự chạy trong ~10 giây | "Mất internet", "Có internet" |
| 3.6 | Máy chủ (đã bật "Chia sẻ Wi-Fi") vào Wi-Fi giữa lúc đang nói, đứng đó 1 phút, rồi đi ra khỏi Wi-Fi | Dịch không ngắt (vào Wi-Fi) hoặc ngắt ≤ 2 giây (ra khỏi Wi-Fi); câu đang nói không mất; máy khách nếu rớt thì tự nối lại | "Đổi mạng internet: …"; Chẩn đoán "chuyển Soniox không ngắt N lần" |
| 3.6b | Máy chủ KHÔNG có "Chia sẻ Wi-Fi": nối Wi-Fi giữa phiên | Ghi lại chuyện gì xảy ra (dự đoán: điểm phát tắt, máy khách rớt) | |
| 3.7 | Chỗ rất ồn (đường lớn, quán) | Dùng "Giữ để nói"; thử kiểu thu "đàm thoại" | |
| 3.8 | Gần nhiều Wi-Fi khác (trung tâm thương mại, sân bay) | Kết nối ổn định; nếu hay rớt, xem 3.1 | |
| 3.9 | Ngoài trời nắng nóng 30 phút | Máy không quá nóng; không mất phiên | |
| 3.10 | Ở nơi có Wi-Fi đã lưu trên máy khách (Wi-Fi quán từng dùng) | Nếu máy khách nối nhầm mạng đó: sau ~12 giây báo "có thể đang nối nhầm mạng", nút Cài đặt Wi-Fi | "Có Wi-Fi nhưng không thấy máy chủ" |
| 3.11 | Dùng 1 giờ, xem data đã dùng trên máy chủ (Cài đặt → Kết nối → Sử dụng dữ liệu) | Soniox ~ 2 × 115 MB/giờ + phần máy khách dùng internet (nếu không tắt cập nhật) | Chẩn đoán: "Dữ liệu âm thanh gửi Soniox" |

## 4. Từ thiết bị

| # | Làm gì | Kết quả đúng | Xem trong nhật ký |
|---|---|---|---|
| 4.1 | Tắt tai nghe Bluetooth giữa phiên, rồi bật lại – **không bấm gì** (làm 3 lần, trên cả hai máy) | Dải cam hiện lúc tắt; bật lại thì **tự** chuyển về tai nghe trong ~2–8 giây, dải cam tự tắt, nói vào micro tai nghe vẫn nhận dạng được, bản dịch đọc vào tai nghe | "Âm thanh: device:Tai nghe Bluetooth – …", "Âm thanh: thu … • phát …"; nếu micro không theo: "audio_restarted:micro chưa chuyển sang tai nghe" |
| 4.2 | Cất tai nghe vào hộp sạc rồi lấy ra | Như 4.1 | |
| 4.2b | Đang dịch, tháo tai nghe khỏi tai rồi để trên bàn 1 phút, đeo lại | Âm thanh KHÔNG nhảy qua lại liên tục giữa tai nghe và điện thoại; đeo lại thì về tai nghe (có thể chờ tới ~30 giây) | "headset_bounce:N" (thưa dần 4 → 30 giây), không có cặp "device:Tai nghe…" / "Loa thoại" lặp mỗi 2 giây |
| 4.2c | Hai máy đặt cạnh nhau, đang dịch, tắt màn hình MÁY KHÁCH 10 phút (máy chủ tắt Wi-Fi riêng) | Không rớt; nếu rớt thì không có báo "nối nhầm mạng" ngay sau đó | "Lúc mất kết nối: …" trên cả hai máy – gửi nhật ký cả hai |
| 4.2d | Đang dịch, máy chủ bấm Tạm dừng 20 phút, hai máy tắt màn hình | Không bíp "Mất kết nối" (trừ khi mất quá 30 giây); bấm Tiếp tục là dịch ngay | Đếm "Không nhận được dữ liệu … (đang tạm dừng)" trong nhật ký |
| 4.2e | Tắt điểm phát trên máy chủ 1 phút rồi bật lại, máy khách tắt màn hình | Máy khách tự vào lại trong khoảng 1 phút, không cần mở màn hình | So giờ "Wi-Fi máy khách: lost" → "available" |
| 4.2f | Đang đeo tai nghe, gọi điện thoại cho máy chủ, nghe 30 giây rồi cúp | Trong ~15 giây tiếng về lại tai nghe (có thể thấy "headset_stuck_restart" trong nhật ký) | Gửi nhật ký máy chủ |
| 4.2g | Dịch 15 phút bình thường (cả hai cùng nói), rồi Gửi nhật ký máy chủ | Có dòng "Độ trễ 5 phút qua – Đối tác→Tôi … \| Tôi→Đối tác …"; có dòng "Soniox (micro Tôi): đang dùng stt-rt-v6 – v6 + bối cảnh" (và micro Đối tác); nếu thấy "không nhận cấu hình" thì gửi nhật ký ngay | Gửi nhật ký máy chủ để so độ trễ hai chiều |
| 4.2h | (5.25) Trên **máy khách**: Cài đặt → tốc độ đọc 0.8, tắt "Giữ màn hình sáng", rồi vào phiên | Máy khách đọc chậm hơn rõ; màn hình máy khách tự tắt theo hẹn giờ của máy | |
| 4.2i | (5.27) Đeo tai nghe Bluetooth, máy chủ gọi điện 30 giây rồi cúp, đối tác nói liền 5 câu đánh số | Nghe đủ 5 câu (câu đầu có thể trễ tới 10 giây), không câu nào ra loa, không đọc lặp | Gửi nhật ký máy chủ; tìm "TTS drop" và "headset_stuck" |
| 4.3 | Phiên chạy khi chưa đeo tai nghe | Banner "Chưa dùng được tai nghe"; **không đọc ra loa** (trừ khi bật trong Cài đặt) | |
| 4.4 | Có cuộc gọi đến (nghe máy 30 giây rồi cúp) trên từng máy | Tạm dừng, máy kia thấy thông báo; cúp máy thì **micro tự mở lại** và dịch tiếp | "phone_call", "resumed", "audio_restarted:hết cuộc gọi" |
| 4.5 | Gọi Zalo / KakaoTalk (gọi qua app) giữa phiên | Như 4.4, hoặc báo "Micro đang bị app khác dùng"; tắt cuộc gọi là chạy lại | "mic_silenced", "mic_ok" |
| 4.6 | Mở app ghi âm / camera quay video trên máy khách | Báo micro bị chiếm; đóng app đó là chạy lại | "audio_failed" rồi "audio_restarted" |
| 4.7 | Pin < 15% (Samsung tự bật tiết kiệm pin) | Vẫn chạy; nếu ngừng → kiểm tra mục 0 | |
| 4.8 | Phiên dài 1–2 giờ | Không chậm dần, không mất giọng đọc | "Bộ đọc bị tắt – khởi tạo lại" (nếu có, app tự xử lý) |
| 4.9 | Mở nhiều app nặng (YouTube, game) trên máy khách khi đang dịch | Vẫn chạy (máy ít RAM có thể bị Android tắt giọng đọc – app tự khởi tạo lại) | |
| 4.10 | Đổi sang cách nối cũ (Cài đặt → "Điểm phát riêng của app") | Vẫn chạy như bản 5.6 (dự phòng khi Điểm phát di động có vấn đề) | |
| 4.11 | Màn hình máy chủ tắt 20 phút mà không ai nói | Điểm phát di động vẫn bật (đã chỉnh "Không bao giờ" tự tắt) | |
| 4.12 | Cập nhật app Google (Speech Services) trong lúc dịch | Giọng đọc tự chạy lại | "Bộ đọc bị tắt – khởi tạo lại" |

## 5. Khi gặp lỗi: gửi nhật ký (bản 5.11)

1. Trên **từng máy**: màn hình đầu → ⋮ → Gửi nhật ký lỗi (hoặc Chẩn đoán → **Gửi nhật ký lỗi (một file)** – bấm lúc phiên
   còn chạy thì file có thêm trạng thái phiên lúc đó).
2. Ghi ngắn: lỗi gì, khoảng mấy giờ, đang làm gì. Lỗi dịch sai / nhận dạng sai thì bật "Kèm câu nói và bản dịch".
3. **Gửi…** → chọn Zalo / Gmail / KakaoTalk / Quick Share; hoặc **Lưu vào Tải về** (app "File của bạn" →
   Tải về → KoVi Talk) rồi gửi sau.
4. App bị tắt bất thường (crash, treo, Android tắt giữa phiên): lần mở sau màn hình đầu hiện thẻ đỏ
   **"Lần trước app bị tắt bất thường"** → bấm **Gửi nhật ký**.
5. Nhận dạng sai: bấm ⋮ → "Nghe sai – lưu đoạn vừa nói" ngay sau câu đó, rồi Gửi… (file .zip riêng).

File gộp có: thông tin máy + cài đặt (KHÔNG có API key, mật khẩu – đã che), trạng thái phiên, lý do Android đã tắt
app, crash Kotlin (kèm logcat lúc crash), lỗi Dart, nhật ký sự kiện 8 phiên gần nhất, logcat của app. Tối đa ~4 MB.
Các file gốc vẫn ở `Android/data/com.kovi.kovi_talk/files/logs/` (cả hai máy):
   - `crash_<giờ>.txt` – lỗi Kotlin làm app tắt (có từ bản 5.8),
   - `ly_do_app_tat.txt` – lý do Android đã đóng app các lần trước: crash, ANR (treo), thiếu RAM, hệ thống dọn,
     buộc dừng… (Android 11+, ghi lúc mở app lần sau),
   - `loi_app.txt` – lỗi Dart lọt ra ngoài (không làm tắt app nhưng có thể làm một nút / màn hình đứng).

## 6. Test tự động không cần điện thoại (bản 5.18)

- Trên máy tính, chỉ cần Dart/Flutter: `sh tool/stability_harness/run_tests.sh` – 188 test, trong đó 44 test
  "phá app" (`sim_test/chaos_test.dart`): rác, JSON hỏng, gói khổng lồ, dồn dập, nối/ngắt liên tục, mọi lệnh Android
  lỗi hoặc không trả lời, mưa sự kiện lạ, dịch "phá phách" chạy dài.
- Trên máy Android ảo (hoặc máy thật cắm cáp), cần Flutter + Android SDK:
  - `sh tool/emulator_crash_test/run.sh` – bản "săn crash" gọi thẳng code Kotlin thật theo mọi kiểu
    (15 bước, chạy 2 lượt: chưa cấp quyền / đủ quyền), kết quả `tool/emulator_crash_test/ket_qua_*.txt`.
  - `sh tool/emulator_crash_test/run.sh app` rồi `sh tool/emulator_crash_test/chaos_adb.sh` – cài app thật và phá
    từ bên ngoài (20 bước: xoay, Home/Back, khóa màn hình, thiếu RAM, Doze, tắt Wi-Fi, máy bay, giành micro,
    monkey 5.000 thao tác, Android đóng app…), kết quả `ket_qua_adb.txt`.
  - `sh tool/emulator_crash_test/run.sh net` – đổi mạng THẬT trên máy ảo: máy chủ Soniox giả chạy trên máy tính
    (`fake_soniox_server.dart`), app gửi âm thanh liên tục trong lúc script tắt / bật Wi-Fi của máy ảo (Wi-Fi ↔ 4G giả
    lập). Kết quả `ket_qua_net.txt` (app) và `ket_qua_net_may_chu_gia.txt` (khoảng ngắt âm thanh lâu nhất).
  - `sh tool/emulator_crash_test/chaos_ui.sh` (sau `run.sh app`) – bấm trên giao diện app thật như người dùng
    (13 bước): bắt đầu / kết thúc liên tục, nút Kết thúc trên thanh thông báo, Tạm dừng dồn dập, cảnh báo pin yếu /
    nóng máy / cuộc gọi hiện lên màn hình, Gửi nhật ký (lưu Tải về, bảng chia sẻ, Back giữa chừng), thẻ đỏ sau crash.
    Kết quả `ket_qua_giao_dien.txt`.
  - **HAI MÁY ẢO NỐI NHAU** (quan trọng nhất): chạy 2 máy ảo `-read-only` (cổng 5554 = máy chủ, 5556 = máy khách),
    `sh tool/emulator_crash_test/run.sh pair` rồi `DART=…/dart sh tool/emulator_crash_test/pair_test.sh`. Phiên máy
    chủ + máy khách THẬT (micro, loa, dịch vụ chạy nền, Wi-Fi, TCP giữa hai máy, Soniox giả trên máy tính, dịch giả)
    bị phá theo 69 tình huống thực tế (thêm: nhật ký giữ tối đa 10 phiên trên từng máy): máy khách đi xa mất Wi-Fi rồi quay lại, Wi-Fi chập chờn, máy chủ đổi Wi-Fi ↔ 4G,
    mất hẳn internet, Wi-Fi có sóng mà không có internet, máy chủ xuống hầm chỉ có 4G (sóng yếu: Soniox giả giới hạn
    băng thông `curl "127.0.0.1:8767/slow?up=20000&delay=300"` – lệnh `network speed` của máy ảo không tác động; mất sóng:
    `svc data disable` – `gsm data` của máy ảo không cắt mạng; có sóng không có data; chập chờn) (Soniox giả "nuốt gói": `curl 127.0.0.1:8767/on|off`;
    KHÔNG dùng lệnh chặn mạng `cmd connectivity` của Android – trên máy ảo nó cắt luôn adb), mạng chậm / trễ cao, cuộc gọi đến trên từng máy, pin yếu, nóng máy, khóa màn hình + ngủ sâu,
    xoay, thiếu RAM, Tạm dừng dồn dập, app máy khách bị tắt rồi mở lại, máy chủ bắt đầu lại phiên mới (máy khách quét
    mã mới), chạy liền 3 phút, báo lỗi bằng bíp + rung (đếm cả lần rung Android ghi lại), bấm Kết thúc trên từng
    máy (máy kia kết thúc theo, không bíp). Sau mỗi tình huống kiểm tra hai máy tự nối lại, micro mở, âm thanh + câu dịch chạy
    tiếp. Kết quả `ket_qua_hai_may.txt`. Máy tính cần ~5 GB RAM trống. Hai máy ảo dùng chung Wi-Fi ảo: khởi động
    lại MỘT máy là máy kia mất Wi-Fi luôn → luôn khởi động lại cả hai (bài tự kiểm tra Wi-Fi lúc đầu và báo rõ).
  - **Tắt màn hình cho đỡ pin** (cùng cách chạy, sau `run.sh pair`): `DART=…/dart sh tool/emulator_crash_test/screen_off_test.sh` – tắt
    màn hình CẢ HAI máy + ép ngủ sâu (Doze) 8 phút (`MINUTES=…` để đổi), kiểm tra mỗi phút NGAY TRONG LÚC màn hình tắt:
    dịch vụ nền kiểu micro, giữ CPU, Android không tắt tiếng micro, âm thanh máy khách tới máy chủ, câu dịch tới máy
    khách, hai máy vẫn nối; rồi tạm dừng / tiếp tục khi màn hình tắt (máy khách tự mở lại micro). Kết quả
    `ket_qua_tat_man_hinh.txt` (28/11, bản 5.18: mọi bước đạt).
  - Biến môi trường: `FLUTTER=…/flutter/bin/flutter`, `ADB=…/platform-tools/adb`.
  - Máy ảo nên chạy với `-gpu host`: với đồ họa giả lập phần mềm (`swiftshader_indirect`), chính chương trình máy ảo
    bị sập khi xoay màn hình lúc đang có phiên (app không báo lỗi; với `-gpu host` thì 22/22 bước đạt). Thư mục `_app/` (project dựng tạm)
    tự tạo lại, xóa được.
