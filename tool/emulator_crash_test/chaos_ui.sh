#!/bin/sh
# BẤM TRÊN GIAO DIỆN APP THẬT như người dùng thật (máy ảo hoặc máy thật), kiểm tra app phản ứng đúng:
# nút Kết thúc trên thanh thông báo, bắt đầu / kết thúc liên tục, Tạm dừng dồn dập, gửi nhật ký (lưu / gửi / bấm
# Back giữa chừng), thẻ đỏ sau crash, cảnh báo pin yếu / nóng máy / cuộc gọi hiện trên màn hình.
#
#   ADB=/duong/dan/adb sh tool/emulator_crash_test/chaos_ui.sh
# (App thật phải được cài sẵn: sh tool/emulator_crash_test/run.sh app)
ADB="${ADB:-adb}"
export MSYS_NO_PATHCONV=1
PKG=com.kovi.kovi_talk
H="$(cd "$(dirname "$0")" && pwd)"
OUT="$H/ket_qua_giao_dien.txt"
: > "$OUT"
FAILS=0
PASSES=0

say() { echo "$(date +%T) $*" | tee -a "$OUT"; }
sh_() { "$ADB" shell "$@" >/dev/null 2>&1; }
alive() { "$ADB" shell pidof $PKG >/dev/null 2>&1; }
ui() { "$ADB" shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; "$ADB" shell cat /sdcard/ui.xml 2>/dev/null; }
seen() { ui | grep -qF "$1"; }
service_on() { "$ADB" shell dumpsys activity services $PKG | grep -q SessionService; }

tap_text() {
  XY=$(ui | tr '>' '\n' | grep -F -e "text=\"$1\"" -e "content-desc=\"$1\"" | ${PICK:-head} -1 |
    sed -n 's/.*bounds="\[\([0-9]*\),\([0-9]*\)\]\[\([0-9]*\),\([0-9]*\)\]".*/\1 \2 \3 \4/p')
  [ -z "$XY" ] && return 1
  set -- $XY
  "$ADB" shell input tap $(( ($1 + $3) / 2 )) $(( ($2 + $4) / 2 ))
}

# Chờ tới khi đúng (tối đa <giây>)
wait_until() {
  T=$1; shift
  i=0
  while [ $i -lt "$T" ]; do
    if "$@"; then return 0; fi
    sleep 1; i=$((i + 1))
  done
  return 1
}
not() { ! "$@"; }

crashed() {
  "$ADB" logcat -d -s AndroidRuntime:E ActivityManager:E ActivityManager:W 2>/dev/null |
    grep -E "FATAL EXCEPTION|ANR in $PKG|Process: $PKG" | head -3
}

result() { # result <tên> <đạt?: 0/1> [chi tiết]
  C=$(crashed)
  if [ -n "$C" ]; then
    FAILS=$((FAILS + 1)); say "[TRƯỢT] $1 – Android báo lỗi: $C"
    "$ADB" logcat -d -s AndroidRuntime:E | tail -30 >> "$OUT"
  elif ! alive; then
    FAILS=$((FAILS + 1)); say "[TRƯỢT] $1 – app không còn chạy"
  elif [ "$2" != 0 ]; then
    FAILS=$((FAILS + 1)); say "[TRƯỢT] $1 – $3"
  else
    PASSES=$((PASSES + 1)); say "[ĐẠT]  $1"
  fi
  "$ADB" logcat -c
}

# Thông báo của app nằm trong mục "Im lặng" và có thể bị thu gọn (nút Kết thúc ẩn) → bấm mũi tên mở rộng của nó
expand_kovi() {
  XY=$(ui | tr '>' '\n' | awk '/text="KoVi Talk"/{f=1} f && /content-desc="Expand"/{print; exit}' |
    sed -n 's/.*bounds="\[\([0-9]*\),\([0-9]*\)\]\[\([0-9]*\),\([0-9]*\)\]".*/\1 \2 \3 \4/p')
  [ -z "$XY" ] && return 0
  set -- $XY
  "$ADB" shell input tap $(( ($1 + $3) / 2 )) $(( ($2 + $4) / 2 ))
  sleep 1
}

open_app() {
  sh_ input keyevent KEYCODE_WAKEUP; sh_ wm dismiss-keyguard
  sh_ am start -n $PKG/.MainActivity; sleep 3
}
start_host() {
  open_app
  wait_until 10 tap_text "Bắt đầu phiên dịch" || return 1
  wait_until 15 service_on
}
end_session() {
  tap_text "Kết thúc" || return 1
  sleep 1
  PICK=tail tap_text "Kết thúc" || return 1 # nút trong hộp thoại xác nhận (nằm trên cùng)
  wait_until 10 seen "Bắt đầu phiên dịch"
}

# ================================================================ chuẩn bị
sh_ am force-stop $PKG
PREFS='<?xml version="1.0" encoding="utf-8" standalone="yes" ?><map><string name="flutter.linkMode">tether</string><string name="flutter.tetherSsid">KoviTest</string><string name="flutter.tetherSecurity">open</string></map>'
printf '%s' "$PREFS" | "$ADB" shell "run-as $PKG sh -c 'mkdir -p shared_prefs && cat > shared_prefs/FlutterSharedPreferences.xml'"
for p in RECORD_AUDIO ACCESS_FINE_LOCATION ACCESS_COARSE_LOCATION NEARBY_WIFI_DEVICES BLUETOOTH_CONNECT POST_NOTIFICATIONS CAMERA; do
  sh_ pm grant $PKG android.permission.$p
done
sh_ settings put system screen_off_timeout 1800000
sh_ dumpsys battery reset; sh_ cmd thermalservice reset
"$ADB" logcat -c

# ================================================================ bắt đầu / kết thúc
OK=0
start_host || OK=1
result "bấm Máy chủ: phiên bắt đầu, dịch vụ chạy nền bật" $OK "không bắt đầu được phiên"

OK=0
end_session || OK=1
wait_until 10 not service_on || OK=1
result "bấm Kết thúc + xác nhận: về màn hình đầu, dịch vụ chạy nền tắt" $OK "không kết thúc gọn"

OK=0
for i in 1 2 3 4 5; do
  tap_text "Bắt đầu phiên dịch" || OK=1
  sleep 1
  tap_text "Kết thúc" && sleep 1 && PICK=tail tap_text "Kết thúc"
  wait_until 10 seen "Bắt đầu phiên dịch" || OK=1
done
wait_until 15 not service_on || OK=1
result "bắt đầu rồi kết thúc ngay 5 lần liền (bấm thật trên màn hình)" $OK "kẹt / dịch vụ chạy nền không tắt"

# ================================================================ thông báo "Kết thúc"
OK=0
start_host || OK=1
sh_ input keyevent KEYCODE_HOME; sleep 1
sh_ cmd statusbar expand-notifications; sleep 2
seen 'text="Kết thúc"' || expand_kovi
tap_text "Kết thúc" || tap_text "KẾT THÚC" || OK=1
sleep 2
sh_ cmd statusbar collapse
wait_until 15 not service_on || OK=1
open_app
wait_until 10 seen "Bắt đầu phiên dịch" || OK=1
result "bấm Kết thúc trên thanh thông báo khi app đang chạy nền" $OK "phiên không dừng / app không về màn hình đầu"

# ================================================================ tạm dừng dồn dập
OK=0
start_host || OK=1
for i in 1 2 3 4 5 6 7 8; do
  tap_text "Tạm dừng" || tap_text "Tiếp tục"
done
sleep 3
seen "Đang tạm dừng" && { tap_text "Tiếp tục"; sleep 2; }
not seen "Đang tạm dừng" || OK=1
result "bấm Tạm dừng / Tiếp tục 8 lần thật nhanh → về đúng trạng thái đang chạy" $OK "kẹt ở tạm dừng"

# ================================================================ cảnh báo trên màn hình
OK=0
sh_ dumpsys battery unplug; sh_ dumpsys battery set level 11
wait_until 30 seen "Pin máy này còn 11%" || OK=1
sh_ dumpsys battery reset
wait_until 30 not seen "Pin máy này còn" || OK=1
result "pin 11% → hiện cảnh báo pin yếu; cắm sạc → cảnh báo tự tắt" $OK "cảnh báo pin không hiện / không tắt"

# Nóng máy chỉ ghi vào nhật ký sự kiện (không hiện, không bíp) → đọc file nhật ký mới nhất của phiên
event_log() {
  F=$("$ADB" shell "ls -t /sdcard/Android/data/$PKG/files/logs/ | grep su_kien_ | head -1" 2>/dev/null | tr -d '\r')
  [ -n "$F" ] && "$ADB" shell "cat /sdcard/Android/data/$PKG/files/logs/$F" 2>/dev/null
}
logged() { event_log | grep -qF "$1"; }
OK=0
sh_ cmd thermalservice override-status 3
wait_until 30 logged "– NÓNG" || OK=1
sh_ cmd thermalservice reset
wait_until 30 logged "– đã nguội" || OK=1
result "máy nóng → ghi 'NÓNG' vào nhật ký; hết nóng → ghi 'đã nguội'" $OK "nhật ký không ghi nóng / nguội"

OK=0
"$ADB" emu gsm call 0901234567 >/dev/null 2>&1
sleep 4
sh_ am start -n $PKG/.MainActivity # màn hình cuộc gọi đến che app → đưa app lên để xem
wait_until 15 seen "Đang có cuộc gọi" || OK=1
"$ADB" emu gsm cancel 0901234567 >/dev/null 2>&1
sh_ input keyevent KEYCODE_WAKEUP; sh_ wm dismiss-keyguard; sh_ am start -n $PKG/.MainActivity
wait_until 20 not seen "Đang có cuộc gọi" || OK=1
result "có cuộc gọi đến giữa phiên → hiện 'Đang có cuộc gọi'; gác máy → tự chạy lại" $OK "không báo / không tự chạy lại"

# ================================================================ gửi nhật ký
OK=0
{ tap_text "Thêm" && sleep 1 && tap_text "Chẩn đoán"; } || OK=1
sleep 2
# Nút gửi nhật ký nằm ngay đầu bảng Chẩn đoán (bản 5.23)
tap_text "Gửi nhật ký lỗi (một file)" || OK=1
sleep 1
tap_text "Lưu vào Tải về" || OK=1
wait_until 20 seen "Đã lưu: Tải về/KoVi Talk" || OK=1
tap_text "Đóng"; sleep 1
sh_ input keyevent KEYCODE_BACK
# (tên thư mục có dấu cách: phải đặt trong ngoặc ở phía máy Android)
FILE=$("$ADB" shell "ls -t '/sdcard/Download/KoVi Talk/'" 2>/dev/null | head -1 | tr -d '\r')
[ -n "$FILE" ] || OK=1
"$ADB" shell "cat '/sdcard/Download/KoVi Talk/$FILE'" 2>/dev/null | grep -q "Phiên đang chạy" || OK=1
result "Chẩn đoán → Gửi nhật ký → Lưu vào Tải về (file có trạng thái phiên)" $OK "không lưu được / file thiếu nội dung ($FILE)"

OK=0
end_session || OK=1
{ tap_text "Thêm" && sleep 1 && tap_text "Gửi nhật ký lỗi"; } || OK=1
sleep 1
tap_text "Gửi…" || OK=1
sleep 1
for i in 1 2 3; do sh_ input keyevent KEYCODE_BACK; done
sleep 4
sh_ input keyevent KEYCODE_BACK
open_app
wait_until 10 seen "Bắt đầu phiên dịch" || OK=1
result "Gửi nhật ký → Gửi… rồi bấm Back liên tục lúc đang gộp / bảng chia sẻ" $OK "app không về được màn hình đầu"

OK=0
{ tap_text "Thêm" && sleep 1 && tap_text "Gửi nhật ký lỗi"; } || OK=1
sleep 1
tap_text "Gửi…" || OK=1
# Android 10+ không hiện tiêu đề bảng chia sẻ – kiểm tra tên file đang được chia sẻ
wait_until 20 seen "kovi_nhat_ky_" || OK=1
sh_ input keyevent KEYCODE_BACK; sleep 2
tap_text "Đóng"
result "Gửi… mở bảng chia sẻ của Android" $OK "không thấy bảng chia sẻ"

# ================================================================ thẻ đỏ sau crash
OK=0
"$ADB" logcat -c
sh_ am crash $PKG; sleep 3
"$ADB" logcat -c
open_app
wait_until 15 seen "Lần trước app bị tắt bất thường" || OK=1
tap_text "Bỏ qua" || OK=1
sleep 2
not seen "Lần trước app bị tắt bất thường" || OK=1
sh_ am force-stop $PKG; open_app
not seen "Lần trước app bị tắt bất thường" || OK=1
result "app crash → lần mở sau hiện thẻ đỏ; Bỏ qua → thẻ mất, mở lại không hiện nữa" $OK "thẻ đỏ không hiện / không mất"

# ================================================================ cài đặt
OK=0
tap_text "Cài đặt" || OK=1
sleep 2
for i in 1 2 3; do "$ADB" shell input swipe 500 1800 500 300 200; done
sh_ input keyevent KEYCODE_BACK; sleep 1
for i in 1 2 3 4 5; do tap_text "Cài đặt"; sleep 1; sh_ input keyevent KEYCODE_BACK; sleep 1; done
open_app
wait_until 10 seen "Bắt đầu phiên dịch" || OK=1
result "mở / đóng Cài đặt dồn dập" $OK "kẹt"

say ""
say "Tổng: $PASSES đạt, $FAILS trượt. Chi tiết: $OUT"
