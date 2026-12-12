#!/bin/sh
# SĂN CRASH TRÊN MÁY ANDROID (máy ảo hoặc máy thật cắm cáp, bật Gỡ lỗi USB).
#
#   FLUTTER=/duong/dan/flutter/bin/flutter ADB=/duong/dan/adb sh tool/emulator_crash_test/run.sh [hunt|app]
#
#   hunt (mặc định): dựng bản "săn crash" (crash_hunt_main.dart thay màn hình chính), chạy 2 lượt:
#                    lượt 1 CHƯA cấp quyền (micro, vị trí...), lượt 2 đã cấp đủ quyền. In kết quả + crash của Android.
#   app            : dựng app thật rồi phá từ bên ngoài bằng adb (xem chaos_adb.sh).
#
#   apk            : dựng bản cài cho điện thoại thật (release) vào thư mục apk/.
#
# Thư mục _app/ là project Flutter đầy đủ dựng tạm (flutter create + code của app), không cần sửa gì.
set -e
H="$(cd "$(dirname "$0")" && pwd)"
P="$(cd "$H/../.." && pwd)"
W="$H/_app"
FL="${FLUTTER:-flutter}"
ADB="${ADB:-adb}"
MODE="${1:-hunt}"
PKG=com.kovi.kovi_talk

if [ "$MODE" = "apk" ]; then
  # BẢN CÀI CHO ĐIỆN THOẠI THẬT (release: chạy mượt, nhẹ hơn bản debug) → <project>/apk/KoVi_Talk_<phiên bản>.apk
  # Dựng thẳng từ project gốc (đã đủ file Flutter/Gradle), không qua _app/.
  cd "$P"
  "$FL" build apk --release
  V=$(sed -n "s/.*appVersion = '\(.*\)'.*/\1/p" "$P/lib/version.dart")
  mkdir -p "$P/apk"
  cp build/app/outputs/flutter-apk/app-release.apk "$P/apk/KoVi_Talk_$V.apk"
  echo "APK: $P/apk/KoVi_Talk_$V.apk"
  exit 0
fi

if [ ! -f "$W/pubspec.yaml" ]; then
  "$FL" create --org com.kovi --project-name kovi_talk --platforms android "$W"
  cp -r "$P/packages" "$W/packages"
  (cd "$W" && "$FL" pub add shared_preferences flutter_secure_storage mobile_scanner qr_flutter \
    'translator_core:{"path":"packages/translator_core"}')
fi
rm -rf "$W/lib" "$W/packages" "$W/android/app/src/main/kotlin"
cp -r "$P/lib" "$W/lib"
cp -r "$P/packages" "$W/packages"
cp -r "$P/android/app/src/main/kotlin" "$W/android/app/src/main/kotlin"
cp "$P/android/app/src/main/AndroidManifest.xml" "$W/android/app/src/main/AndroidManifest.xml"
mkdir -p "$W/lib/crash_hunt"
cp "$H/crash_hunt_main.dart" "$W/lib/crash_hunt/main.dart"
cp "$H/pair_hunt.dart" "$W/lib/crash_hunt/pair_hunt.dart"
cp "$P/tool/stability_harness/sim_test/chaos_kit.dart" "$W/lib/crash_hunt/chaos_kit.dart"
# App dùng API Android 26+ (kênh thông báo); Flutter mặc định thấp hơn
sed -i 's/minSdk = flutter.minSdkVersion/minSdk = 26/' "$W/android/app/build.gradle.kts" 2>/dev/null || true

cd "$W"
if [ "$MODE" = "app" ]; then
  "$FL" build apk --debug
  "$ADB" install -r -g build/app/outputs/flutter-apk/app-debug.apk
  exit 0
fi

if [ "$MODE" = "pair" ]; then
  # Hai máy ảo nối nhau: chỉ dựng bản thử, cài và chạy do pair_test.sh làm
  "$FL" build apk --debug -t lib/crash_hunt/main.dart --dart-define=ONLY=pair --dart-define=NET_URL=ws://10.0.2.2:8765
  exit 0
fi

if [ "$MODE" = "net" ]; then
  # ĐỔI MẠNG THẬT: máy chủ Soniox giả chạy trên máy tính (máy ảo gọi qua 10.0.2.2), app gửi âm thanh liên tục
  # trong lúc script tắt / bật Wi-Fi của máy ảo → Android chuyển qua lại Wi-Fi ↔ 4G giả lập.
  DART="${DART:-$(dirname "$(command -v "$FL")")/dart}"
  "$FL" build apk --debug -t lib/crash_hunt/main.dart --dart-define=ONLY=net \
    --dart-define=NET_URL=ws://10.0.2.2:8765 --dart-define=NET_SECONDS=100
  "$ADB" wait-for-device
  until [ "$("$ADB" shell getprop sys.boot_completed | tr -d '\r')" = "1" ]; do sleep 2; done
  "$ADB" install -r -g build/app/outputs/flutter-apk/app-debug.apk
  "$ADB" shell svc wifi enable; "$ADB" shell svc data enable
  "$DART" run "$H/fake_soniox_server.dart" 8765 > "$H/ket_qua_net_may_chu_gia.txt" 2>&1 &
  SERVER=$!
  sleep 4
  "$ADB" shell am force-stop $PKG || true
  "$ADB" logcat -c
  "$ADB" shell am start -n $PKG/.MainActivity >/dev/null
  OUT="$H/ket_qua_net.txt"
  i=0
  until "$ADB" logcat -d -s flutter:I | grep -q "NETREADY"; do
    sleep 1; i=$((i + 1)); [ $i -gt 60 ] && break
  done
  t() { echo "$(date +%T) $*" >> "$OUT.lich"; }
  : > "$OUT.lich"
  t "app đã nối"; sleep 8
  t "TẮT Wi-Fi → 4G";        "$ADB" shell svc wifi disable; sleep 20
  t "BẬT Wi-Fi → Wi-Fi";     "$ADB" shell svc wifi enable;  sleep 20
  t "TẮT Wi-Fi (chập chờn)"; "$ADB" shell svc wifi disable; sleep 3
  t "BẬT Wi-Fi (chập chờn)"; "$ADB" shell svc wifi enable;  sleep 20
  t "TẮT Wi-Fi → 4G";        "$ADB" shell svc wifi disable; sleep 15
  t "BẬT Wi-Fi";             "$ADB" shell svc wifi enable
  i=0
  until "$ADB" logcat -d -s flutter:I | grep -q "CHAOS|DONE"; do
    sleep 2; i=$((i + 2)); [ $i -gt 120 ] && break
  done
  "$ADB" logcat -d -s flutter:I AndroidRuntime:E | grep -E "CHAOS|FATAL|AndroidRuntime" > "$OUT" || true
  kill $SERVER 2>/dev/null || true
  echo "===== lịch bật/tắt =====" && cat "$OUT.lich"
  echo "===== app =====" && grep -E "NET|OK\||FAIL|DONE|FATAL" "$OUT"
  echo "===== máy chủ giả =====" && grep -vE "^\s*$" "$H/ket_qua_net_may_chu_gia.txt" | grep -v "STAT" ; grep STAT "$H/ket_qua_net_may_chu_gia.txt" | tail -1
  exit 0
fi

"$FL" build apk --debug -t lib/crash_hunt/main.dart
APK=build/app/outputs/flutter-apk/app-debug.apk

run_pass() {
  NAME="$1"
  "$ADB" shell am force-stop $PKG || true
  "$ADB" logcat -c
  "$ADB" shell am start -n $PKG/.MainActivity >/dev/null
  OUT="$H/ket_qua_$NAME.txt"
  : > "$OUT"
  # Chờ tới khi in DONE, hoặc app chết, tối đa 20 phút
  i=0
  while [ $i -lt 1200 ]; do
    sleep 3; i=$((i + 3))
    "$ADB" logcat -d -s flutter:I AndroidRuntime:E ActivityManager:E ActivityManager:W DEBUG:F libc:F \
      > "$OUT.raw" 2>/dev/null || true
    grep -q "CHAOS|DONE" "$OUT.raw" && break
    if ! "$ADB" shell pidof $PKG >/dev/null 2>&1; then
      sleep 3
      "$ADB" logcat -d -s flutter:I AndroidRuntime:E ActivityManager:E ActivityManager:W DEBUG:F libc:F > "$OUT.raw" || true
      echo "!!! APP ĐÃ CHẾT (process không còn)" >> "$OUT"
      break
    fi
  done
  grep -E "CHAOS\||FATAL EXCEPTION|AndroidRuntime|ANR in|has died|Process .* \(pid|crash|Caused by|^\s+at " "$OUT.raw" >> "$OUT" || true
  echo "===== $NAME =====" && grep -E "CHAOS\|(OK|FAIL|UNCAUGHT|DONE)|APP ĐÃ CHẾT|FATAL EXCEPTION|ANR in" "$OUT"
}

"$ADB" uninstall $PKG >/dev/null 2>&1 || true
"$ADB" install -r "$APK"
run_pass "1_chua_cap_quyen"
for p in RECORD_AUDIO ACCESS_FINE_LOCATION ACCESS_COARSE_LOCATION NEARBY_WIFI_DEVICES BLUETOOTH_CONNECT POST_NOTIFICATIONS CAMERA; do
  "$ADB" shell pm grant $PKG android.permission.$p 2>/dev/null || true
done
run_pass "2_du_quyen"
