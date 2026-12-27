/// Bản tiếng Hàn của các thông báo mà phần xử lý (và phần Android) tạo ra bằng tiếng Việt. Xem [loc] ở l10n.dart.
/// {0}, {1}… là phần thay đổi, đánh số theo thứ tự xuất hiện trong câu tiếng Việt.
/// Thêm thông báo mới hiện cho người dùng thì thêm một dòng ở đây (test/l10n_test.dart kiểm tra các câu chính).
library;

const Map<String, String> koreanMessages = {
  // ---------------- cài đặt còn thiếu
  'Chưa nhập tên Điểm phát di động (Cài đặt → Kết nối hai máy).': '모바일 핫스팟 이름을 입력하지 않았어요 (설정 → 두 기기 연결).',
  'Mật khẩu Điểm phát di động phải từ 8 ký tự (Cài đặt → Kết nối hai máy).':
      '모바일 핫스팟 비밀번호는 8자 이상이어야 해요 (설정 → 두 기기 연결).',
  'Chưa nhập API key Soniox (nhận dạng giọng nói).': 'Soniox API 키를 입력하지 않았어요 (음성 인식).',
  'Chưa nhập API key {0} cho model dịch chính.': '기본 번역 모델의 {0} API 키를 입력하지 않았어요.',
  'Chưa chọn model dịch chính.': '기본 번역 모델을 선택하지 않았어요.',
  '{0} Vào Cài đặt ở màn hình đầu.': '{0} 첫 화면의 설정에서 입력하세요.',
  'Máy chủ chưa cài đặt xong phần dịch.': '호스트의 통역 설정이 완료되지 않았어요.',

  // ---------------- micro, tai nghe, cuộc gọi
  'Không mở được micro (app khác đang dùng micro?) – đang thử lại…': '마이크를 열 수 없어요 (다른 앱이 사용 중인가요?). 다시 시도하는 중…',
  'Micro bị lỗi, đang thử mở lại… (tắt app ghi âm / gọi video khác nếu có)':
      '마이크 오류 – 다시 여는 중… (녹음이나 영상통화 앱이 켜져 있으면 꺼 주세요)',
  'Micro bị lỗi, đang thử mở lại…': '마이크 오류 – 다시 여는 중…',
  'Không mở được micro (app khác đang dùng?). Bấm nút nói để thử lại.':
      '마이크를 열 수 없어요 (다른 앱이 사용 중인가요?). 말하기 버튼을 눌러 다시 시도하세요.',
  'Không mở được micro (app khác đang dùng?). Bấm Tạm dừng rồi Tiếp tục để thử lại.':
      '마이크를 열 수 없어요 (다른 앱이 사용 중인가요?). 일시 정지 후 계속을 눌러 다시 시도하세요.',
  'Chưa nghe giọng của bạn: đang chờ tai nghe Bluetooth.': '블루투스 이어폰을 기다리는 중이라 아직 내 말을 듣지 못해요.',
  'Máy kia đang chờ tai nghe – chưa nghe được người kia.': '상대 기기가 이어폰을 기다리는 중이에요. 아직 상대방 말을 듣지 못해요.',
  'Máy khách đang chờ tai nghe – chưa nghe được đối tác.': '게스트 기기가 이어폰을 기다리는 중이에요. 아직 상대방 말을 듣지 못해요.',
  'Đang có cuộc gọi – tạm dừng dịch': '통화 중이라 통역이 잠시 멈췄어요',
  'Đang có cuộc gọi – tạm dừng dịch.': '통화 중이라 통역이 잠시 멈췄어요.',
  'Máy kia đang có cuộc gọi – tạm dừng': '상대방 휴대폰에 전화가 와서 잠시 멈췄어요',
  'Máy khách đang có cuộc gọi – tạm dừng': '게스트 휴대폰이 통화 중이라 잠시 멈췄어요',
  'Micro đang bị app khác dùng – tắt app đó để dịch tiếp': '다른 앱이 마이크를 사용하고 있어요. 그 앱을 끄면 다시 통역해요',
  'Micro đang bị app khác dùng – tắt app đó để dịch tiếp.': '다른 앱이 마이크를 사용하고 있어요. 그 앱을 끄면 다시 통역해요.',
  'Tai nghe Bluetooth không nhận âm thanh (đã thử mở lại 2 lần) – cất tai nghe vào hộp rồi lấy ra, '
          'hoặc tắt/bật Bluetooth, rồi bấm dòng "Chưa dùng được tai nghe" để tìm lại':
      '블루투스 이어폰이 소리를 받지 않아요 (두 번 다시 시도함). 이어폰을 케이스에 넣었다 빼거나 블루투스를 껐다 켠 뒤 '
          '"블루투스 이어폰을 사용할 수 없어요"에서 다시 찾기를 누르세요',

  // ---------------- giọng đọc
  'Máy chưa tải giọng đọc {0}: Cài đặt → Quản lý chung → Chuyển văn bản thành giọng nói '
          '→ chọn Google → tải dữ liệu {1}.':
      '{0} 음성이 설치되어 있지 않아요: 설정 → 일반 → 글자 읽어주기(TTS) → Google 선택 → {1} 데이터를 받으세요.',
  'Bộ đọc của máy không có {0}. Cài "Dịch vụ lời nói của Google" từ Play Store.':
      '이 휴대폰의 TTS 엔진이 {0}를 지원하지 않아요. Play 스토어에서 "Google 음성 서비스"를 설치하세요.',
  'Không mở được bộ đọc văn bản của máy. Cài "Dịch vụ lời nói của Google" từ Play Store.':
      'TTS 엔진을 열 수 없어요. Play 스토어에서 "Google 음성 서비스"를 설치하세요.',
  'giọng nói {0}': '{0} 음성',
  'tiếng Việt': '베트남어',
  'tiếng Hàn': '한국어',
  'tiếng Anh': '영어',

  // ---------------- mạng
  'Mất internet – chưa nhận dạng và dịch được. Có mạng lại sẽ tự chạy tiếp.':
      '인터넷이 끊겨 음성 인식과 번역이 멈췄어요. 연결되면 자동으로 이어져요.',
  'Máy chủ mất internet – chưa nhận dạng và dịch được. Có mạng lại sẽ tự chạy tiếp.':
      '호스트의 인터넷이 끊겨 음성 인식과 번역이 멈췄어요. 연결되면 자동으로 이어져요.',
  'Máy chủ có mạng nhưng không vào được internet (Wi-Fi không có internet / sóng Wi-Fi quá yếu?) '
          '– đang thử lại. Nếu lâu không được: tắt Wi-Fi để dùng 4G.':
      '호스트가 네트워크에 연결됐지만 인터넷이 안 돼요 (Wi-Fi에 인터넷이 없거나 신호가 약한가요?). 다시 시도하는 중이에요. '
          '계속 안 되면 Wi-Fi를 끄고 모바일 데이터를 사용하세요.',
  'Mất internet nên tạm ngừng dịch. Có mạng lại sẽ tự chạy tiếp.': '인터넷 연결이 끊겨 번역이 잠시 멈췄어요. 연결되면 자동으로 다시 시작해요.',
  'Sóng yếu nên bản dịch có thể hơi chậm.': '신호가 약해서 번역이 조금 늦을 수 있어요.',
  'Sóng yếu: đã chuyển sang âm thanh nhẹ (tiết kiệm mạng) – nhận dạng có thể kém hơn một chút. '
          'Sóng tốt lại sẽ tự trở về bình thường.':
      '신호가 약해 저용량 음성으로 바꿨어요. 인식 정확도가 조금 떨어질 수 있어요. 신호가 좋아지면 자동으로 돌아와요.',
  'Sóng yếu: đã chuyển sang âm thanh nhẹ (tiết kiệm mạng) – nhận dạng có thể kém hơn một chút, câu dịch có thể chậm '
          'vài giây. Sóng tốt lại sẽ tự trở về bình thường.':
      '신호가 약해 저용량 음성으로 바꿨어요. 인식 정확도가 조금 떨어지고 번역이 몇 초 늦을 수 있어요. 신호가 좋아지면 자동으로 돌아와요.',
  'Sóng yếu: mạng gửi lên chậm – câu dịch đang chậm khoảng {0} giây.': '신호가 약해요: 전송이 느려서 번역이 약 {0}초 늦어지고 있어요.',
  'Sóng yếu: mạng gửi lên chậm.': '신호가 약해요: 전송이 느려요.',
  'Không ai nói {0} phút – tạm nghỉ nhận dạng cho đỡ tốn pin và dữ liệu. '
          'Cứ nói là tự chạy lại (câu đầu chậm hơn 1–2 giây).':
      '{0}분 동안 말이 없어 음성 인식을 잠시 쉬고 있어요. 말하면 자동으로 다시 시작해요 (첫 문장은 1~2초 늦어요).',
  'Lâu không ai nói nên phần dịch đang nghỉ. Cứ nói là tự chạy lại.':
      '한동안 대화가 없어서 통역이 쉬고 있어요. 말씀하시면 자동으로 다시 시작해요.',
  'Máy chủ đang tạm dừng dịch. Khi máy chủ tiếp tục, phần dịch tự chạy lại.':
      '통역이 잠시 멈췄어요. 상대방이 다시 시작하면 자동으로 이어져요.',

  // ---------------- pin, chạy nền
  'Pin máy này còn {0}% – cắm sạc dự phòng. Hết pin là hai máy mất kết nối.':
      '이 휴대폰 배터리가 {0}% 남았어요. 충전기를 연결하세요. 꺼지면 두 기기의 연결이 끊겨요.',
  'Pin máy này còn {0}% – hãy cắm sạc.': '이 휴대폰 배터리가 {0}% 남았어요. 충전기를 연결해 주세요.',
  'Máy chủ: pin còn {0}%. Hết pin là ngừng dịch.': '상대방 휴대폰(통역 기기) 배터리가 {0}% 남았어요. 꺼지면 통역이 멈춰요.',
  'Máy khách: pin còn {0}% – nhắc người kia cắm sạc.': '게스트 휴대폰 배터리가 {0}% 남았어요. 충전하라고 알려 주세요.',
  'Không bật được chạy nền – khóa màn hình có thể làm dừng dịch. Mở app lên màn hình rồi bắt đầu lại.':
      '백그라운드 실행을 켜지 못했어요. 화면을 잠그면 통역이 멈출 수 있어요. 앱을 화면에 띄우고 다시 시작하세요.',
  'Không bật được chạy nền – đừng tắt màn hình.': '백그라운드 실행을 켜지 못했어요. 화면을 끄지 마세요.',
  'Android không cho chạy nền kiểu "micro" – đừng khóa màn hình, hoặc kết thúc và bắt đầu lại khi app đang mở.':
      'Android가 백그라운드 마이크 사용을 막았어요. 화면을 잠그지 말거나, 앱이 열린 상태에서 끝내고 다시 시작하세요.',
  'Tắt màn hình thì micro có thể ngừng.': '화면을 끄면 마이크가 멈출 수 있어요.',
  'Chưa bật được chạy nền. Mở lại app để thử lại.': '백그라운드 실행을 위해 앱을 다시 열어 주세요.',
  'Máy chủ – đang dịch hội thoại': '호스트 – 통역 중',
  'Máy khách – đang dịch hội thoại': '게스트 – 통역 중',
  'Máy chủ – đang tạm dừng dịch': '호스트 – 통역 일시 정지',

  // ---------------- trạng thái của máy chủ
  'Đang đóng phiên trước…': '이전 통역을 정리하는 중…',
  'Lỗi khi bắt đầu: {0}': '시작 중 오류: {0}',
  'Android vừa tắt điểm phát Wi-Fi; app đã bật lại với tên mạng mới. Trên máy khách bấm "Quét lại mã" rồi quét mã này.':
      'Android가 핫스팟을 꺼서 새 이름으로 다시 켰어요. 게스트에서 "QR 다시 스캔"을 누르고 이 코드를 스캔하세요.',
  '{0} – Bấm "Thử lại". Nếu vẫn lỗi: tắt Điểm phát di động, tắt/bật Wi-Fi rồi thử lại.':
      '{0} – "다시 시도"를 누르세요. 계속 안 되면 모바일 핫스팟을 끄고 Wi-Fi를 껐다 켠 뒤 다시 시도하세요.',
  'Android không bật được điểm phát Wi-Fi (không trả lời). Bấm "Thử lại".':
      'Android가 핫스팟을 켜지 못했어요 (응답 없음). "다시 시도"를 누르세요.',
  'Điểm phát Wi-Fi không trả về tên mạng.': '핫스팟 이름을 받지 못했어요.',
  'Không mở được cổng kết nối: {0}': '연결 포트를 열 수 없어요: {0}',
  'Đang tìm Điểm phát di động…': '모바일 핫스팟을 찾는 중…',
  'Bật Điểm phát di động "{0}" (kéo thanh thông báo xuống → Điểm phát di động).':
      '모바일 핫스팟 "{0}"을 켜세요 (알림창을 내려 → 모바일 핫스팟).',
  'Wi-Fi của máy này đang bật, có thể đã làm tắt Điểm phát di động "{0}". Hãy tắt Wi-Fi rồi bật lại Điểm phát di động.':
      '이 휴대폰의 Wi-Fi가 켜져 있어서 모바일 핫스팟 "{0}"이 꺼졌을 수 있어요. Wi-Fi를 끄고 핫스팟을 다시 켜세요.',
  'Máy này không chạy được Wi-Fi và điểm phát cùng lúc: nếu máy chủ lấy internet qua '
          'Wi-Fi thì bật điểm phát sẽ mất internet. Hãy dùng dữ liệu di động (4G/5G) trên máy chủ.':
      '이 휴대폰은 Wi-Fi와 핫스팟을 동시에 쓸 수 없어요. Wi-Fi로 인터넷을 쓰면 핫스팟을 켤 때 끊겨요. '
          '호스트에서는 모바일 데이터(4G/5G)를 사용하세요.',
  'Điểm phát Wi-Fi bị tắt – đang bật lại…': '핫스팟이 꺼졌어요. 다시 켜는 중…',
  'Wi-Fi của máy này đang bật: điểm phát có thể đổi kênh làm máy khách rớt mạng. '
          'Đang có 4G/5G thì nên tắt Wi-Fi (vẫn giữ Điểm phát di động).':
      '이 휴대폰의 Wi-Fi가 켜져 있어요. 핫스팟 채널이 바뀌어 게스트 연결이 끊길 수 있어요. 4G/5G가 되면 Wi-Fi는 끄세요 (핫스팟은 켜 두세요).',

  // ---------------- trạng thái của máy khách
  'Máy khách cần Android 10 trở lên.': '게스트는 Android 10 이상이 필요해요.',
  'Máy khách cần Android 10 trở lên': '게스트는 Android 10 이상이 필요해요',
  'Bấm "Kết nối" trên hộp thoại của Android để vào Wi-Fi {0}': 'Android 창에서 "연결"을 눌러 Wi-Fi {0}에 연결하세요',
  'Đang chờ vào Wi-Fi "{0}" của máy chủ…': '호스트 Wi-Fi "{0}" 연결을 기다리는 중…',
  'Đã lưu Wi-Fi "{0}" – đang chờ máy tự nối…': 'Wi-Fi "{0}"을 저장했어요. 자동 연결을 기다리는 중…',
  'Mở Cài đặt Wi-Fi, chọn "{0}" và nhập mật khẩu "{1}" (chỉ một lần).':
      'Wi-Fi 설정에서 "{0}"을 선택하고 비밀번호 "{1}"을 입력하세요 (한 번만).',
  'Chưa lưu được Wi-Fi "{0}". Bấm "Lưu Wi-Fi" hoặc nối tay trong Cài đặt Wi-Fi.':
      'Wi-Fi "{0}"을 저장하지 못했어요. "Wi-Fi 저장"을 누르거나 Wi-Fi 설정에서 직접 연결하세요.',
  'Đã vào Wi-Fi, đang nối tới máy chủ…': 'Wi-Fi에 연결됐어요. 호스트에 연결하는 중…',
  'Mất Wi-Fi "{0}" – đang chờ vào lại. Chờ lâu thì bấm "Nối lại", không cần quét mã.':
      'Wi-Fi "{0}"이 끊겼어요. 다시 연결되기를 기다리는 중이에요. 오래 걸리면 "다시 연결"을 누르세요 (스캔할 필요 없어요).',
  'Đang chuyển sang Wi-Fi "{0}". Android hỏi thì chọn mạng này rồi bấm "Kết nối".':
      'Wi-Fi "{0}"로 바꾸는 중이에요. Android가 물어보면 이 네트워크를 선택하고 "연결"을 누르세요.',
  'Đang tự tìm lại Wi-Fi "{0}" của máy chủ. Máy chủ bật Điểm phát di động là tự nối, không cần bấm gì.':
      '호스트 Wi-Fi "{0}"를 자동으로 찾는 중이에요. 호스트가 모바일 핫스팟을 켜면 자동으로 연결돼요. 누를 필요 없어요.',
  'Mở Cài đặt Wi-Fi và chọn "{0}".': 'Wi-Fi 설정에서 "{0}"을 선택하세요.',
  'Chưa vào được Wi-Fi "{0}". Máy chủ phải đang bật Điểm phát di động; bật rồi thì bấm "Nối lại".':
      'Wi-Fi "{0}"에 연결하지 못했어요. 호스트의 모바일 핫스팟을 켠 뒤 "다시 연결"을 누르세요.',
  'Đã vào Wi-Fi của máy chủ nhưng máy chủ chưa trả lời. Xem app trên máy chủ có đang mở không, rồi bấm "Nối lại".':
      '호스트 Wi-Fi에 연결됐지만 호스트가 응답하지 않아요. 호스트에서 앱이 열려 있는지 확인하고 "다시 연결"을 누르세요.',
  'Mất Wi-Fi của máy chủ – đang chờ vào lại…': '호스트 Wi-Fi가 끊겼어요. 다시 연결되기를 기다리는 중…',
  'Đang thử vào lại Wi-Fi của máy chủ (lần {0}/{1})…': '호스트 Wi-Fi에 다시 연결하는 중 ({0}/{1}번째)…',
  'Không vào lại được Wi-Fi của máy chủ. Bấm "Nối lại"; vẫn không được thì "Quét lại mã" đang hiện trên máy chủ.':
      '호스트 Wi-Fi에 다시 연결하지 못했어요. "다시 연결"을 누르고, 그래도 안 되면 "QR 다시 스캔"으로 호스트 화면의 코드를 스캔하세요.',
  'Chưa vào được Wi-Fi của máy chủ.': '호스트 Wi-Fi에 연결하지 못했어요.',
  'Chưa vào được Wi-Fi của máy chủ': '호스트 Wi-Fi에 연결하지 못했어요',
  'Hãy bật Wi-Fi trên máy này': '이 휴대폰의 Wi-Fi를 켜 주세요',
  'Hãy bật Wi-Fi trên máy này.': '이 휴대폰의 Wi-Fi를 켜 주세요.',
  'Không xin vào được Wi-Fi: {0}': 'Wi-Fi 연결을 요청하지 못했어요: {0}',
  'Mất kết nối – đang nối lại…': '연결이 끊겼어요. 다시 연결하는 중…',
  'Đã nối Wi-Fi nhưng không thấy máy chủ – có thể đang nối nhầm mạng. '
          'Bấm "Nối lại" để chuyển sang "{0}". Máy chủ phải đang bật Điểm phát di động.':
      'Wi-Fi는 연결됐지만 호스트가 보이지 않아요. 다른 네트워크일 수 있어요. "다시 연결"을 눌러 "{0}"로 바꾸세요. '
          '호스트의 모바일 핫스팟이 켜져 있어야 해요.',
  'Chưa vào được Wi-Fi "{0}". Kiểm tra máy chủ đã bật Điểm phát di động, rồi bấm "Nối lại".':
      'Wi-Fi "{0}"에 연결하지 못했어요. 호스트의 모바일 핫스팟이 켜져 있는지 확인하고 "다시 연결"을 누르세요.',

  // ---------------- điểm phát (phần Android)
  'Hãy bật Vị trí (GPS) rồi thử lại – Android cần Vị trí để bật điểm phát Wi-Fi.':
      '위치(GPS)를 켜고 다시 시도하세요. Android에서 핫스팟을 켜려면 위치가 필요해요.',
  'Android không bật điểm phát sau 20 giây – thử lại, hoặc tắt/bật Wi-Fi.':
      '20초가 지나도 핫스팟이 켜지지 않았어요. 다시 시도하거나 Wi-Fi를 껐다 켜세요.',
  'Điểm phát đã được bật lại lần khác': '핫스팟이 이미 다시 켜졌어요',
  'Không đọc được tên/mật khẩu điểm phát: {0}': '핫스팟 이름과 비밀번호를 읽지 못했어요: {0}',
  'Điểm phát đã bị tắt trong lúc chờ địa chỉ IP': 'IP 주소를 기다리는 동안 핫스팟이 꺼졌어요',
  'Điểm phát Wi-Fi bị tắt ngay khi vừa bật': '핫스팟이 켜지자마자 꺼졌어요',
  'Không bật được điểm phát Wi-Fi: {0}': '핫스팟을 켜지 못했어요: {0}',
  'Không bật được điểm phát Wi-Fi (mã lỗi {0}).': '핫스팟을 켜지 못했어요 (오류 코드 {0}).',
  'Đang bật Điểm phát di động hoặc chế độ Wi-Fi khác – hãy tắt Điểm phát di động rồi thử lại.':
      '모바일 핫스팟이나 다른 Wi-Fi 모드가 켜져 있어요. 모바일 핫스팟을 끄고 다시 시도하세요.',
  'Máy không cho phép bật điểm phát (bị nhà mạng hoặc quản trị chặn).': '이 휴대폰에서는 핫스팟을 켤 수 없어요 (통신사나 관리자가 차단).',
  'Không tìm được kênh Wi-Fi trống – thử tắt rồi bật lại Wi-Fi.': '사용할 수 있는 Wi-Fi 채널이 없어요. Wi-Fi를 껐다 켜 보세요.',

  // ---------------- nhận dạng (Soniox)
  'Nhận dạng giọng nói dừng: {0}': '음성 인식이 멈췄어요: {0}',
  'Soniox báo lỗi {0}': 'Soniox 오류 {0}',
  'Soniox đóng phiên': 'Soniox가 연결을 닫았어요',
  'Mất kết nối Soniox: {0}': 'Soniox 연결이 끊겼어요: {0}',
  'Không kết nối được Soniox ({0}). Kiểm tra mạng và API key Soniox.': 'Soniox에 연결하지 못했어요 ({0}). 네트워크와 Soniox API 키를 확인하세요.',
  'Không kết nối được Soniox: {0}': 'Soniox에 연결하지 못했어요: {0}',

  // ---------------- model dịch
  'Lỗi model dịch – {0}': '번역 모델 오류 – {0}',
  '{0} trả lời lan man, không có bản dịch trong thẻ': '{0}의 응답에 번역이 없어요',
  '{0} trả về bản dịch rỗng': '{0}이(가) 빈 번역을 보냈어요',
  'Lỗi mạng khi gọi {0}: {1}': '{0} 호출 중 네트워크 오류: {1}',
  'Đã hủy': '취소됨',
  'Claude báo lỗi: {0}': 'Claude 오류: {0}',
  'GPT báo lỗi: {0}': 'GPT 오류: {0}',
  'API key {0} không hợp lệ – kiểm tra trong Cài đặt': '{0} API 키가 올바르지 않아요. 설정에서 확인하세요',
  'API key {0} không có quyền dùng model {1}': '{0} API 키로는 {1} 모델을 사용할 수 없어요',
  'Sai tên model {0} "{1}" – chọn lại trong Cài đặt': '{0} 모델 이름 "{1}"이 잘못됐어요. 설정에서 다시 선택하세요',
  'Tài khoản Anthropic hết tiền (credit)': 'Anthropic 계정의 크레딧이 없어요',
  'Tài khoản OpenAI hết hạn mức (quota)': 'OpenAI 계정의 사용 한도를 다 썼어요',
  '{0} từ chối yêu cầu (400): {1}': '{0}이(가) 요청을 거부했어요 (400): {1}',
  '{0} lỗi tạm thời ({1}): {2}': '{0} 일시적 오류 ({1}): {2}',
  'GPT quá tải (429): {0}': 'GPT 사용량이 많아요 (429): {0}',
  'Gemini báo lỗi: {0}': 'Gemini 오류: {0}',
  'Gemini từ chối dịch câu này ({0})': 'Gemini가 이 문장의 번역을 거부했어요 ({0})',
  'Gemini không dịch câu này ({0})': 'Gemini가 이 문장을 번역하지 않았어요 ({0})',
  'Tài khoản Google chưa dùng được Gemini (thanh toán / khu vực): {0}': 'Google 계정에서 아직 Gemini를 사용할 수 없어요 (결제 / 지역): {0}',
  'Tài khoản Google hết hạn mức dùng Gemini (quota)': 'Google 계정의 Gemini 사용 한도를 다 썼어요',
  'Tài khoản Google hết hạn mức dùng Gemini trong ngày (quota)': 'Google 계정의 오늘 Gemini 사용 한도를 다 썼어요',
  'Gemini quá số câu mỗi phút của gói miễn phí (429) – bật thanh toán để dịch nhanh liên tục':
      'Gemini 무료 요금제의 분당 요청 한도를 넘었어요 (429) – 계속 빠르게 번역하려면 결제를 켜 주세요',
  'Gemini quá tải (429): {0}': 'Gemini 사용량이 많아요 (429): {0}',
  'Soniox không trả bản dịch': 'Soniox가 번역을 보내지 않았어요',
  '{0}. Bật model dự phòng trong Cài đặt để dịch bù những câu này.': '{0}. 설정에서 예비 모델을 켜면 이런 문장도 번역해요.',

  // ---------------- thiết bị âm thanh, chẩn đoán
  'Micro điện thoại': '휴대폰 마이크',
  'Loa ngoài điện thoại': '휴대폰 스피커',
  'Loa thoại điện thoại': '휴대폰 수화기',
  'Tai nghe Bluetooth': '블루투스 이어폰',
  'Tai nghe Bluetooth (nghe nhạc)': '블루투스 이어폰 (음악용)',
  'Tai nghe có dây': '유선 이어폰',
  'Tai nghe có dây (không micro)': '유선 이어폰 (마이크 없음)',
  'Thiết bị loại {0}': '기기 유형 {0}',
  'Micro điện thoại – {0}': '휴대폰 마이크 – {0}',
  'Loa ngoài điện thoại – {0}': '휴대폰 스피커 – {0}',
  'Loa thoại điện thoại – {0}': '휴대폰 수화기 – {0}',
  'Tai nghe Bluetooth – {0}': '블루투스 이어폰 – {0}',
  'Tai nghe Bluetooth (nghe nhạc) – {0}': '블루투스 이어폰 (음악용) – {0}',
  'Tai nghe có dây – {0}': '유선 이어폰 – {0}',
  'Chưa có âm thanh để lưu': '저장할 소리가 없어요',
  'Đã lưu đoạn vừa nói.': '방금 말한 부분을 저장했어요.',
  'Lỗi lưu âm thanh: {0}': '소리 저장 오류: {0}',

  // ---------------- lần trước app bị tắt bất thường
  '{0}CRASH (lỗi Kotlin/Java){1}': '{0}CRASH (Kotlin/Java 오류){1}',
  '{0}CRASH (lỗi C/C++ – Flutter/thư viện){1}': '{0}CRASH (C/C++ 오류 – Flutter/라이브러리){1}',
  '{0}ANR (app treo, Android đóng){1}': '{0}ANR (앱이 멈춰 Android가 종료함){1}',
  '{0}Thiếu RAM – Android dọn{1}': '{0}메모리 부족 – Android가 종료함{1}',
  '{0}Dùng quá nhiều pin/CPU – Android đóng{1}': '{0}배터리/CPU 과다 사용 – Android가 종료함{1}',
  '{0}Bị hệ thống kết thúc (tín hiệu){1}': '{0}시스템이 종료함 (신호){1}',
  '{0}Khởi động thất bại{1}': '{0}시작 실패{1}',

  // ---------------- chọn file, nhật ký
  'File rỗng': '빈 파일이에요',
  'File lớn hơn 5 MB': '파일이 5 MB보다 커요',
  'Không đọc được file: {0}': '파일을 읽지 못했어요: {0}',
  'Không mở được trình chọn file: {0}': '파일 선택 창을 열지 못했어요: {0}',
  'Không đọc được từ khóa nào từ file này.': '이 파일에서 용어를 읽지 못했어요.',
  'không tìm được thư mục nhật ký': '기록 폴더를 찾지 못했어요',
  'không tạo được file': '파일을 만들지 못했어요',
  'File từ khóa thiếu cột {0}. Dòng đầu phải là: ko,vi,ghi_chu': '용어 파일에 {0} 열이 없어요. 첫 줄은 ko,vi,ghi_chu 여야 해요',
  'Dòng {0}: thiếu {1} — bỏ qua dòng này.': '{0}번째 줄: {1} 값이 없어 건너뛰었어요.',
};
