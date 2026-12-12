#!/bin/sh
# PHÁ APP THẬT TỪ BÊN NGOÀI bằng adb (máy ảo hoặc máy thật), trong lúc app đang chạy một phiên máy chủ:
# xoay màn hình, ra Home / mở lại, khóa / mở màn hình, đổi giao diện tối, đổi cỡ chữ, thiếu RAM, chế độ ngủ sâu,
# tắt / bật Wi-Fi, chế độ máy bay, app khác giành micro, rút quyền, bấm lung tung (monkey)...
# Sau mỗi bước kiểm tra app còn sống và logcat có "FATAL EXCEPTION" / "ANR" không.
#
#   ADB=/duong/dan/adb sh tool/emulator_crash_test/chaos_adb.sh
# (App phải được cài sẵn: sh tool/emulator_crash_test/run.sh app)
ADB="${ADB:-adb}"
# Git Bash trên Windows tự đổi /sdcard/... thành C:/Program Files/Git/sdcard/... → tắt
export MSYS_NO_PATHCONV=1
PKG=com.kovi.kovi_talk
H="$(cd "$(dirname "$0")" && pwd)"
OUT="$H/ket_qua_adb.txt"
: > "$OUT"
FAILS=0

say() { echo "$*" | tee -a "$OUT"; }
sh_() { "$ADB" shell "$@" >/dev/null 2>&1; }
alive() { "$ADB" shell pidof $PKG >/dev/null 2>&1; }

check() {
  NAME="$1"
  sleep "${2:-2}"
  LOG=$("$ADB" logcat -d -s AndroidRuntime:E ActivityManager:E ActivityManager:W 2>/dev/null |
    grep -E "FATAL EXCEPTION|ANR in $PKG|$PKG.*(crash|has died)|Process: $PKG" || true)
  if [ -n "$LOG" ]; then
    FAILS=$((FAILS + 1))
    say "[TRƯỢT] $NAME – Android báo lỗi:"
    "$ADB" logcat -d -s AndroidRuntime:E | tail -40 >> "$OUT"
    echo "$LOG" >> "$OUT"
  elif ! alive; then
    FAILS=$((FAILS + 1))
    say "[TRƯỢT] $NAME – app không còn chạy"
  else
    say "[ĐẠT]  $NAME"
  fi
  "$ADB" logcat -c
}

tap_text() {
  # Bấm vào nút có chữ $1 (tìm bằng uiautomator)
  "$ADB" shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
  XY=$("$ADB" shell cat /sdcard/ui.xml | tr '>' '\n' | grep -F -e "text=\"$1\"" -e "content-desc=\"$1\"" | head -1 |
    sed -n 's/.*bounds="\[\([0-9]*\),\([0-9]*\)\]\[\([0-9]*\),\([0-9]*\)\]".*/\1 \2 \3 \4/p')
  [ -z "$XY" ] && return 1
  set -- $XY
  "$ADB" shell input tap $(( ($1 + $3) / 2 )) $(( ($2 + $4) / 2 ))
}

start_host() {
  sh_ input keyevent KEYCODE_WAKEUP
  sh_ wm dismiss-keyguard
  sh_ am start -n $PKG/.MainActivity
  sleep 4
  OKTAP=0
  for try in 1 2 3; do
    if tap_text "Bắt đầu phiên dịch"; then OKTAP=1; break; fi
    sh_ input keyevent KEYCODE_BACK; sleep 1; sh_ am start -n $PKG/.MainActivity; sleep 3
  done
  [ $OKTAP = 1 ] || say "(không tìm thấy nút Máy chủ)"
  sleep 6
  if "$ADB" shell dumpsys activity services $PKG | grep -q SessionService; then
    say "(phiên máy chủ đang chạy – dịch vụ chạy nền đã bật)"
  else
    say "(CHÚ Ý: phiên chưa chạy – dịch vụ chạy nền chưa bật)"
  fi
}

# ---------------------------------------------------------------- chuẩn bị
sh_ am force-stop $PKG
"$ADB" logcat -c
# Chế độ "Điểm phát di động", mạng mở (không cần mật khẩu) – ghi thẳng vào cài đặt của app. Máy ảo không có
# điểm phát nên phiên ở trạng thái "chờ bật điểm phát" – nhưng dịch vụ chạy nền, micro, cổng kết nối, dò điểm phát
# đều đang chạy thật.
PREFS='<?xml version="1.0" encoding="utf-8" standalone="yes" ?><map><string name="flutter.linkMode">tether</string><string name="flutter.tetherSsid">KoviTest</string><string name="flutter.tetherSecurity">open</string></map>'
printf '%s' "$PREFS" | "$ADB" shell "run-as $PKG sh -c 'mkdir -p shared_prefs && cat > shared_prefs/FlutterSharedPreferences.xml'"
for p in RECORD_AUDIO ACCESS_FINE_LOCATION ACCESS_COARSE_LOCATION NEARBY_WIFI_DEVICES BLUETOOTH_CONNECT POST_NOTIFICATIONS CAMERA; do
  sh_ pm grant $PKG android.permission.$p
done
start_host
check "mở app, bắt đầu phiên máy chủ" 3

# ---------------------------------------------------------------- nút Tạm dừng
PAUSE_OK=1
for i in 1 2 3; do
  tap_text "Tạm dừng dịch (đỡ tốn pin)" || PAUSE_OK=0
  sleep 2
  "$ADB" shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
  "$ADB" shell cat /sdcard/ui.xml | grep -q "Đang tạm dừng" || PAUSE_OK=0
  tap_text "Tiếp tục" || PAUSE_OK=0
  sleep 2
done
[ $PAUSE_OK = 1 ] || say "(CHÚ Ý: nút Tạm dừng / dải Đang tạm dừng / nút Tiếp tục không hoạt động như mong đợi)"
check "bấm Tạm dừng rồi Tiếp tục 3 lần (nút thật trên màn hình)"
sh_ input keyevent KEYCODE_HOME; sleep 1
tap_text "Tạm dừng dịch (đỡ tốn pin)" >/dev/null 2>&1
sh_ am start -n $PKG/.MainActivity; sleep 2
tap_text "Tạm dừng dịch (đỡ tốn pin)"; sleep 2
for i in 1 2; do sh_ input keyevent KEYCODE_POWER; sleep 2; sh_ input keyevent KEYCODE_WAKEUP; sleep 1; done
sh_ wm dismiss-keyguard; sleep 1
tap_text "Tiếp tục"; sleep 2
check "tạm dừng rồi khóa / mở màn hình, tiếp tục"

# ---------------------------------------------------------------- vòng đời
for i in 1 2 3; do sh_ input keyevent KEYCODE_HOME; sleep 1; sh_ am start -n $PKG/.MainActivity; sleep 1; done
check "ra màn hình chính rồi mở lại 3 lần"
for i in 1 2 3 4 5; do sh_ input keyevent KEYCODE_BACK; sleep 1; sh_ am start -n $PKG/.MainActivity; sleep 1; done
check "bấm Back (đưa xuống chạy nền) rồi mở lại 5 lần"
sh_ settings put system accelerometer_rotation 0
for r in 1 0 3 0 1 0; do sh_ settings put system user_rotation $r; sleep 1; done
check "xoay màn hình 6 lần"
for i in 1 2 3; do sh_ input keyevent KEYCODE_POWER; sleep 2; sh_ input keyevent KEYCODE_WAKEUP; sleep 1; done
sh_ wm dismiss-keyguard
check "khóa / mở màn hình 3 lần"
sh_ cmd uimode night yes; sleep 2; sh_ cmd uimode night no
check "đổi giao diện tối / sáng"
sh_ settings put system font_scale 1.6; sleep 2; sh_ settings put system font_scale 1.0
check "đổi cỡ chữ"
sh_ wm size 720x1280; sleep 2; sh_ wm size reset
check "đổi kích thước màn hình (giống mở / gập máy)"

# ---------------------------------------------------------------- tài nguyên hệ thống
for lv in RUNNING_MODERATE RUNNING_LOW RUNNING_CRITICAL; do sh_ am send-trim-memory $PKG $lv; sleep 1; done
sh_ input keyevent KEYCODE_HOME; sleep 1
for lv in UI_HIDDEN BACKGROUND MODERATE COMPLETE; do sh_ am send-trim-memory $PKG $lv; sleep 1; done
sh_ am start -n $PKG/.MainActivity
check "báo thiếu RAM các mức (kể cả lúc chạy nền)"
sh_ dumpsys deviceidle force-idle; sleep 5; sh_ dumpsys deviceidle unforce
check "chế độ ngủ sâu (Doze)"
sh_ am set-inactive $PKG true; sleep 3; sh_ am set-inactive $PKG false
check "app bị đánh dấu không hoạt động (App Standby)"

# ---------------------------------------------------------------- mạng
sh_ svc wifi disable; sleep 4; sh_ svc wifi enable; sleep 5
check "tắt / bật Wi-Fi"
sh_ cmd connectivity airplane-mode enable; sleep 4; sh_ cmd connectivity airplane-mode disable; sleep 6
check "bật / tắt chế độ máy bay"
for i in 1 2 3 4 5; do sh_ svc wifi disable; sleep 1; sh_ svc wifi enable; sleep 1; done
check "Wi-Fi chập chờn 5 lần liền" 6

# ---------------------------------------------------------------- micro / quyền
sh_ cmd appops set $PKG RECORD_AUDIO ignore; sleep 4; sh_ cmd appops set $PKG RECORD_AUDIO allow; sleep 3
check "micro bị chặn rồi cho lại (giống app khác giành micro)"
sh_ am start -a android.media.action.VIDEO_CAPTURE; sleep 4; sh_ input keyevent KEYCODE_BACK; sleep 1
sh_ am start -n $PKG/.MainActivity
check "mở máy quay video (giành micro) rồi quay lại"

# ---------------------------------------------------------------- bấm lung tung
"$ADB" shell monkey -p $PKG --throttle 80 --pct-syskeys 0 --pct-appswitch 5 --ignore-security-exceptions -s 42 -v 5000 \
  > "$H/monkey.txt" 2>&1
grep -E "CRASH|ANR|Monkey aborted|Events injected" "$H/monkey.txt" | tee -a "$OUT"
check "monkey: 5.000 thao tác ngẫu nhiên" 3

# ---------------------------------------------------------------- bị Android đóng giữa chừng
sh_ pm revoke $PKG android.permission.RECORD_AUDIO; sleep 3
say "(rút quyền micro: Android tự đóng app – bình thường, không phải crash)"
sh_ pm grant $PKG android.permission.RECORD_AUDIO
"$ADB" logcat -c
start_host
check "mở lại sau khi bị Android đóng"
sh_ am kill $PKG; sleep 2
sh_ am start -n $PKG/.MainActivity
check "am kill (Android dọn app nền) rồi mở lại" 4

say ""
say "Tổng: $FAILS bước trượt. Chi tiết: $OUT"
