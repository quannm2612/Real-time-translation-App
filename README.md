# Real-time-translation-App
Phiên dịch Việt – Hàn theo thời gian thực, nghe bản dịch qua tai nghe Bluetooth

**KoVi Talk** (Flutter, Android): hai điện thoại nối với nhau qua Wi-Fi, mỗi người đeo một tai nghe Bluetooth.
Máy chủ nhận dạng giọng nói (Soniox) và dịch (Claude / GPT), máy khách chỉ thu tiếng và đọc bản dịch.

## Bản cài sẵn

`Release/KoVi_Talk_5.45.apk` – đọc `Release/README.md` trước khi cài (chữ ký khác bản tự dựng).

## Dựng app

Cần Flutter 3.50 trở lên và Android SDK.

```
flutter pub get
flutter build apk --release
```

File cài: `build/app/outputs/flutter-apk/app-release.apk`. Hoặc `sh tool/emulator_crash_test/run.sh apk`
để dựng và chép ra `apk/KoVi_Talk_<phiên bản>.apk`.

## Chạy test

```
flutter test
(cd packages/translator_core && dart test)
sh tool/stability_harness/run_tests.sh
```

## Tài liệu

- `HUONG_DAN_CAI_DAT_VA_SU_DUNG.md` – cài đặt và sử dụng
- `KIEM_THU_THIET_BI.md` – kiểm thử trên điện thoại thật
- `LICH_SU_THAY_DOI.md` – lịch sử thay đổi theo từng bản
