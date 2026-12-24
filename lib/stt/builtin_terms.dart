/// Địa danh có sẵn để Soniox nghe đúng, khỏi phải nạp file từ khóa (bản 5.38).
///
/// Đo với Soniox thật: 24 câu tiếng Việt có 38 tên địa danh, không có từ khóa sai 13 tên, có từ khóa sai 1.
/// CHỈ dùng cho nhận dạng, không đưa vào prompt dịch: "이천" vừa là Icheon vừa là số 2.000, "대구" vừa là Daegu vừa là
/// cá tuyết. Model tự dịch đúng tên khi chữ gốc đã đúng (51/51 tên).
library;

const List<String> builtinPlaces = [
  'Seoul', '서울', 'Icheon', '이천', 'Incheon', '인천', 'Daecheon', '대천', 'Daejeon', '대전', 'Boryeong', '보령', //
  'Busan', '부산', 'Haeundae', '해운대', 'Jeju', '제주', 'Gyeongju', '경주', 'Gwangju', '광주', 'Suwon', '수원', //
  'Yongin', '용인', 'Everland', '에버랜드', 'Chungmuro', '충무로', 'Hongdae', '홍대', 'Gangnam', '강남', //
  'Myeongdong', '명동', 'Gyeongbokgung', '경복궁', 'Itaewon', '이태원', 'Nami', '남이섬', 'Chuncheon', '춘천', //
  'Sokcho', '속초', 'Gangneung', '강릉', 'Cheongju', '청주', 'Daegu', '대구', 'Pyeongtaek', '평택', 'Ulsan', '울산', //
  'Pohang', '포항', 'Seongsu', '성수', 'Jamsil', '잠실', 'Yongsan', '용산', 'KTX', //
  'Hà Nội', '하노이', 'Đà Nẵng', '다낭', 'Hội An', '호이안', 'Phú Quốc', '푸꾸옥', 'Nha Trang', '나트랑', 'Sài Gòn', '사이공',
];

/// Từ khóa của người dùng trước, rồi tới địa danh có sẵn (bỏ trùng).
List<String> withBuiltinPlaces(List<String> userTerms) => {...userTerms, ...builtinPlaces}.toList();
