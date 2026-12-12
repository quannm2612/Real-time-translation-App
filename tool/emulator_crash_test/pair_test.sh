#!/bin/sh
# HAI MÁY ẢO NỐI NHAU, PHÁ THEO KIỂU THỰC TẾ.
#   Máy ảo 1 (emulator-5554) = máy chủ, máy ảo 2 (emulator-5556) = máy khách, cùng chạy bản thử pair_hunt.dart
#   (phiên LinkSession thật + phần Android thật). Nhận dạng: Soniox giả trên máy tính (10.0.2.2:8765, đi qua mạng
#   thật của máy ảo). Kết nối hai máy: máy khách → 10.0.2.2:<cổng> → adb forward → máy chủ (TCP thật).
#
#   ADB=... DART=... sh tool/emulator_crash_test/pair_test.sh
# Cần: hai máy ảo đang chạy, đã dựng bản thử: FLUTTER=... sh tool/emulator_crash_test/run.sh pair
ADB="${ADB:-adb}"
# Git Bash: không tự đổi đường dẫn trong lệnh adb shell; đường dẫn cho chương trình Windows đổi bằng cygpath
export MSYS_NO_PATHCONV=1
win() { cygpath -w "$1" 2>/dev/null || echo "$1"; }
# Mọi lệnh adb có giới hạn 120 giây: adb kẹt thì bước đó trượt, cả bài không bị treo
ADB_REAL="$ADB"
ADB="$(mktemp -d)/adb_t"
printf '#!/bin/sh
exec timeout 120 "%s" "$@"
' "$ADB_REAL" > "$ADB"; chmod +x "$ADB"
DART="${DART:-dart}"
HOST="${HOST_SERIAL:-emulator-5554}"
GUEST="${GUEST_SERIAL:-emulator-5556}"
PKG=com.kovi.kovi_talk
LOGS=/sdcard/Android/data/$PKG/files/logs
H="$(cd "$(dirname "$0")" && pwd)"
APK="$H/_app/build/app/outputs/flutter-apk/app-debug.apk"
OUT="$H/ket_qua_hai_may.txt"
SRV="$H/ket_qua_hai_may_soniox.txt"
: > "$OUT"
FAILS=0
PASSES=0
CMDN=1

say() { echo "$(date +%T) $*" | tee -a "$OUT"; }
a() { "$ADB" -s "$HOST" "$@"; }
b() { "$ADB" -s "$GUEST" "$@"; }
on() { "$ADB" -s "$1" shell "$2" >/dev/null 2>&1; }
put() { # put <serial> <file> <nội dung>
  printf '%s' "$3" | "$ADB" -s "$1" shell "run-as $PKG sh -c 'mkdir -p files && cat > files/$2'"
}
cmd() { # cmd <serial> <lệnh>
  CMDN=$((CMDN + 1))
  put "$1" cmd.txt "$CMDN $2"
}
stat() { "$ADB" -s "$1" logcat -d -s flutter:I 2>/dev/null | grep "PAIR|STAT|" | tail -1 | tr -d '\r'; }
field() { echo "$1" | tr '|' '\n' | grep "^$2=" | head -1 | cut -d= -f2-; }
alive() { "$ADB" -s "$1" shell pidof $PKG >/dev/null 2>&1; }
fatal() {
  "$ADB" -s "$1" logcat -d -s AndroidRuntime:E ActivityManager:E ActivityManager:W 2>/dev/null |
    grep -E "FATAL EXCEPTION|ANR in $PKG|Process: $PKG" | head -3
}
srv_open() { grep -a STAT "$SRV" | tail -1 | sed -n 's/.*đang mở \([0-9]*\) phiên.*/\1/p'; }

# Chờ tới khi đúng: wait_until <giây> <lệnh kiểm tra>
wait_until() {
  T=$1; shift
  i=0
  while [ $i -lt "$T" ]; do
    if "$@"; then return 0; fi
    sleep 1; i=$((i + 1))
  done
  return 1
}

both_ok() {
  HS=$(stat "$HOST"); GS=$(stat "$GUEST")
  [ "$(field "$HS" connected)" = true ] && [ "$(field "$GS" connected)" = true ] &&
    [ "$(field "$HS" paused)" = false ] && [ "$(field "$GS" paused)" = false ] &&
    [ "$(field "$HS" mic)" = true ] && [ "$(field "$GS" mic)" = true ]
}

# Ghi mốc tiến độ (âm thanh máy khách tới máy chủ, câu dịch tới máy khách)
mark() {
  M_AUDIO=$(field "$(stat "$HOST")" recvAudio); M_ORDER=$(field "$(stat "$GUEST")" lastOrder)
  M_AUDIO=${M_AUDIO:-0}; M_ORDER=${M_ORDER:-0}
}
progressed() {
  HA=$(field "$(stat "$HOST")" recvAudio); GO=$(field "$(stat "$GUEST")" lastOrder)
  [ "${HA:-0}" -gt $((M_AUDIO + 20)) ] && [ "${GO:-0}" -ne "$M_ORDER" ]
}

# Kiểm tra sau mỗi tình huống: hai app còn sống, không crash, tự hồi phục (nối lại, micro mở, âm thanh + phụ đề
# chạy tiếp) trong <giây>.
healthy() {
  NAME="$1"; T="${2:-40}"
  START=$(date +%s)
  PROBLEM=""
  for d in "$HOST" "$GUEST"; do
    F=$(fatal "$d")
    [ -n "$F" ] && PROBLEM="$PROBLEM [$d crash: $F]"
    alive "$d" || PROBLEM="$PROBLEM [$d: app không còn chạy]"
  done
  if [ -z "$PROBLEM" ]; then
    if ! wait_until "$T" both_ok; then
      PROBLEM="không tự hồi phục sau ${T}s: máy chủ{$(stat "$HOST")} máy khách{$(stat "$GUEST")}"
    else
      mark
      wait_until 25 progressed || PROBLEM="đã nối nhưng âm thanh / phụ đề không chạy tiếp: máy chủ{$(stat "$HOST")} máy khách{$(stat "$GUEST")}"
    fi
  fi
  SECS=$(( $(date +%s) - START ))
  if [ -n "$PROBLEM" ]; then
    FAILS=$((FAILS + 1))
    say "[TRƯỢT] $NAME – $PROBLEM"
    for d in "$HOST" "$GUEST"; do
      "$ADB" -s "$d" logcat -d -s AndroidRuntime:E flutter:I 2>/dev/null | grep -vE "PAIR\|STAT" | tail -25 >> "$OUT"
    done
  else
    PASSES=$((PASSES + 1))
    say "[ĐẠT]  $NAME (hồi phục + chạy tiếp sau ${SECS}s)"
  fi
  a logcat -c; b logcat -c
}

# Kiểm tra một điều kiện trong lúc đang phá (không cần hồi phục)
expect() {
  NAME="$1"; shift
  if wait_until 30 "$@"; then
    PASSES=$((PASSES + 1)); say "[ĐẠT]  $NAME"
  else
    FAILS=$((FAILS + 1)); say "[TRƯỢT] $NAME – máy chủ{$(stat "$HOST")} máy khách{$(stat "$GUEST")}"
  fi
}

guest_has_notice() { echo "$(field "$(stat "$GUEST")" notices)" | grep -q "$1"; }
guest_no_notice() { ! guest_has_notice "$1"; }
host_has_notice() { echo "$(field "$(stat "$HOST")" notices)" | grep -q "$1"; }
guest_local() { echo "$(field "$(stat "$GUEST")" local)" | grep -q "$1"; }
host_local() { echo "$(field "$(stat "$HOST")" local)" | grep -q "$1"; }
guest_paused_mic_off() { GS=$(stat "$GUEST"); [ "$(field "$GS" paused)" = true ] && [ "$(field "$GS" mic)" = false ]; }
guest_still_connected() { [ "$(field "$(stat "$GUEST")" connected)" = true ]; }
guest_disconnected() { [ "$(field "$(stat "$GUEST")" connected)" = false ]; }
host_reported_bad_network() { "$ADB" -s "$HOST" logcat -d -s KoviWifi:I 2>/dev/null | grep -q "không vào được internet"; }
host_weak() { [ "$(field "$(stat "$HOST")" weak)" = true ]; }
host_low() { L=$(field "$(stat "$HOST")" low); [ "${L:-0}" -ge 1 ]; }
host_lag_ok() { L=$(field "$(stat "$HOST")" lag); [ "${L:-99999}" -lt 2500 ]; }
host_no_low() { [ "$(field "$(stat "$HOST")" low)" = 0 ]; }
alerts() { A=$(field "$(stat "$1")" alerts); echo "${A:-0}"; }
# Số lần KoVi rung (Android ghi lại) – kiểm tra rung THẬT, không chỉ app tưởng đã rung
vib() { "$ADB" -s "$1" shell dumpsys vibrator_manager 2>/dev/null | grep -c "usage: ALARM | com.kovi.kovi_talk"; }
both_alerted() { [ "$(alerts "$HOST")" -gt "$AL_H" ] && [ "$(alerts "$GUEST")" -gt "$AL_G" ]; }
both_vibrated() { [ "$(vib "$HOST")" -gt "$VB_H" ] && [ "$(vib "$GUEST")" -gt "$VB_G" ]; }
guest_alerted() { [ "$(alerts "$GUEST")" -gt "$AL_G" ]; }
guest_vibrated() { [ "$(vib "$GUEST")" -gt "$VB_G" ]; }
host_alerted_ever() { [ "$(alerts "$HOST")" -ge 1 ] && [ "$(vib "$HOST")" -ge 1 ]; }
# Chờ dòng STAT mới (logcat vừa bị xóa thì đọc ra 0) rồi mới ghi mốc
alert_mark() { sleep 3; AL_H=$(alerts "$HOST"); AL_G=$(alerts "$GUEST"); VB_H=$(vib "$HOST"); VB_G=$(vib "$GUEST"); }
guest_ended() { [ "$(field "$(stat "$GUEST")" ended)" = true ]; }
host_ended() { [ "$(field "$(stat "$HOST")" ended)" = true ]; }
host_internet_lost() { [ "$(field "$(stat "$HOST")" internet)" = false ]; }

# Mã QR của máy chủ: đổi IP thành 10.0.2.2 (máy khách tới máy chủ qua máy tính), mở cổng chuyển tiếp
pair_guest() {
  QR=""
  i=0
  while [ -z "$QR" ] && [ $i -lt 60 ]; do
    QR=$(a logcat -d -s flutter:I | grep "PAIR|QR|KOVI2:" | tail -1 | sed 's/.*PAIR|QR|//' | tr -d '\r')
    sleep 1; i=$((i + 1))
  done
  [ -z "$QR" ] && { say "!!! máy chủ không in mã QR"; return 1; }
  RES=$(python -I -c "
import base64, json, sys
q = sys.argv[1][6:]
d = json.loads(base64.urlsafe_b64decode(q + '=' * (-len(q) % 4)))
d['i'] = '10.0.2.2'
print(d['o'], 'KOVI2:' + base64.urlsafe_b64encode(json.dumps(d).encode()).decode().rstrip('='))
" "$QR")
  PORT=${RES%% *}; GQR=${RES#* }
  "$ADB" -s "$HOST" forward tcp:"$PORT" tcp:"$PORT" >/dev/null
  put "$GUEST" pairing.txt "$GQR"
  say "(mã QR: cổng $PORT)"
}

launch() { # launch <serial> <vai>
  on "$1" "am force-stop $PKG"
  put "$1" role.txt "$2"
  put "$1" cmd.txt "0 none"
  [ "$2" = guest ] || on "$1" "run-as $PKG rm -f files/pairing.txt"
  on "$1" "input keyevent KEYCODE_WAKEUP"; on "$1" "wm dismiss-keyguard"
  on "$1" "am start -n $PKG/.MainActivity"
}

# ================================================================ chuẩn bị
for d in "$HOST" "$GUEST"; do
  "$ADB" -s "$d" install -r -g "$(win "$APK")" >/dev/null || { say "!!! không cài được lên $d"; exit 1; }
  on "$d" "logcat -G 16M"
  on "$d" "svc wifi enable"; on "$d" "svc data enable"
  on "$d" "settings put system screen_off_timeout 1800000"
  on "$d" "dumpsys battery reset"; on "$d" "cmd thermalservice reset"
  on "$d" "run-as $PKG rm -f files/pairing.txt"
  "$ADB" -s "$d" logcat -c
done
# Máy ảo phải đang nối Wi-Fi ảo (bật/tắt nhiều giờ liền, có lúc Wi-Fi của máy ảo hỏng) – hỏng thì báo rõ, không thử nữa
for d in "$HOST" "$GUEST"; do
  ok=""
  for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
    if "$ADB" -s "$d" shell cmd wifi status 2>/dev/null | grep -q "connected to"; then ok=1; break; fi
    [ $i = 5 ] && on "$d" "cmd wifi connect-network AndroidWifi open"
    sleep 2
  done
  [ -z "$ok" ] && { say "!!! máy ảo $d không vào được Wi-Fi ảo – khởi động lại máy ảo rồi chạy lại"; exit 1; }
done
# Soniox giả của lần chạy trước (bị dừng ngang) còn giữ cổng → app nói chuyện với nó, số phiên đọc sai
if curl -s -m 2 http://127.0.0.1:8767/off >/dev/null 2>&1; then
  say "!!! cổng 8765–8767 đang bị Soniox giả cũ giữ – tắt nó (tiến trình dart fake_soniox_server) rồi chạy lại"; exit 1
fi
"$DART" run "$(win "$H/fake_soniox_server.dart")" 8765 > "$SRV" 2>&1 &
SERVER=$!
sleep 4
launch "$HOST" host
launch "$GUEST" guest
sleep 6
# 12 phiên cũ giả (tháng 1) trong thư mục nhật ký thật – SAU khi app đã tự tạo thư mục (adb tạo trước thì thư mục
# thuộc về adb, app không ghi được). Các phiên mở sau đó phải xóa bớt: cuối bài còn tối đa 10 phiên.
for d in "$HOST" "$GUEST"; do
  on "$d" "for i in 01 02 03 04 05 06 07 08 09 10 11 12; do echo CU > $LOGS/su_kien_may_chu_2026-01-\${i}T08-00-00.txt; done"
done
pair_guest
healthy "hai máy nối nhau, nói qua lại, dịch chạy" 60

# ================================================================ mạng
alert_mark
on "$GUEST" "svc wifi disable"
expect "máy khách đi xa (mất Wi-Fi): thấy mất kết nối" guest_disconnected
expect "mất kết nối: máy khách báo lỗi (bíp + rung)" guest_alerted
expect "mất kết nối: Android ghi nhận máy khách rung thật" guest_vibrated
# Máy chủ trên máy ảo không có Điểm phát di động thật → lúc bắt đầu đã báo "điểm phát đang tắt" (đúng), lần mất kết
# nối ngay sau đó hiện lại cùng lỗi đó nên không báo lại (quy tắc 2 phút). Máy thật: báo "mất kết nối" như máy khách.
expect "máy chủ đã báo lỗi + rung thật ít nhất một lần (máy ảo: điểm phát đang tắt)" host_alerted_ever
sleep 12
on "$GUEST" "svc wifi enable"
healthy "máy khách quay lại gần (có Wi-Fi lại) → tự nối lại, không cần quét mã" 60

on "$HOST" "svc wifi disable"; sleep 20
healthy "máy chủ mất Wi-Fi → chuyển sang 4G giữa lúc đang nói" 40
on "$HOST" "svc wifi enable"; sleep 20
healthy "máy chủ có Wi-Fi lại → chuyển về Wi-Fi" 40

on "$HOST" "cmd connectivity airplane-mode enable"
expect "máy chủ mất hẳn internet: máy chủ biết mất internet" host_internet_lost
expect "máy chủ mất hẳn internet: máy khách được báo" guest_has_notice internet
sleep 5
on "$HOST" "cmd connectivity airplane-mode disable"; sleep 3
on "$HOST" "svc wifi enable"; on "$HOST" "svc data enable"
healthy "máy chủ có internet lại → nhận dạng + dịch tự chạy tiếp" 60
expect "thông báo mất internet trên máy khách tự tắt" guest_no_notice internet

# Wi-Fi CÒN SÓNG NHƯNG KHÔNG CÓ INTERNET: chặn internet của riêng app trên máy chủ – Android vẫn báo mạng "có
# internet" (giống Wi-Fi quán đứt đường truyền, đi xa router sóng còn 1 vạch). Kết nối hai máy vẫn đi bình thường.
# (Không dùng lệnh chặn mạng của Android – trên máy ảo nó cắt luôn adb. Soniox giả "nuốt gói" thay vào.)
NOINET_AT=$(date +%s)
curl -s http://127.0.0.1:8767/on >/dev/null
expect "Wi-Fi có sóng mà không có internet (Android vẫn tưởng có): máy khách được báo" guest_has_notice internet
say "  (nhận ra sau $(( $(date +%s) - NOINET_AT )) giây)"
expect "… máy chủ nhờ Android kiểm tra lại mạng (để chuyển 4G)" host_reported_bad_network
sleep 5
curl -s http://127.0.0.1:8767/off >/dev/null
healthy "Wi-Fi có internet lại → tự chạy tiếp" 60
expect "thông báo 'mất internet' tự tắt trên máy khách" guest_no_notice internet

# ================================================================ XUỐNG HẦM (máy chủ chỉ có 4G)
# Máy chủ tắt Wi-Fi (đi ngoài đường bằng 4G), rồi xuống hầm / thang máy: sóng yếu, mất sóng hẳn, có sóng mà không có
# data, sóng chập chờn. Kết nối hai máy (Điểm phát của máy chủ) không phụ thuộc sóng 4G nên vẫn phải giữ.
on "$HOST" "svc wifi disable"
healthy "máy chủ chỉ dùng 4G (tắt Wi-Fi)" 60

# 4G yếu: gửi lên chỉ 160 kbps (hai micro cần 512), trễ 300 ms. Giới hạn ở proxy của Soniox giả trên máy tính:
# lệnh `network speed` của máy ảo KHÔNG tác động lên kết nối này (đã thử: Soniox giả vẫn nhận đủ tốc độ).
curl -s "http://127.0.0.1:8767/slow?up=20000&delay=300" >/dev/null
WEAK_AT=$(date +%s)
expect "4G yếu (xuống hầm): máy chủ biết sóng yếu" host_weak
say "  (nhận ra sau $(( $(date +%s) - WEAK_AT )) giây)"
expect "4G yếu: máy khách được báo sóng yếu" guest_has_notice weak
expect "4G yếu: tự chuyển sang âm thanh nhẹ (8 kHz mu-law)" host_low
sleep 10
healthy "4G yếu: vẫn nối, vẫn nhận dạng + dịch bằng âm thanh nhẹ" 40
expect "4G yếu: câu dịch không trễ dần (dưới 2,5 giây)" host_lag_ok
curl -s "http://127.0.0.1:8767/slow?up=0&delay=0" >/dev/null
healthy "lên mặt đất (4G khỏe lại)" 40
expect "lên mặt đất: hết báo sóng yếu trên máy khách" guest_no_notice weak

# Mất sóng hẳn 60 giây (hầm sâu): Android báo mất mạng di động. (`gsm data unregistered` của máy ảo không cắt mạng
# trên Android 17 – tắt dữ liệu di động cho kết quả giống hệt với app: mạng di động mất.)
on "$HOST" "svc data disable"
expect "mất sóng hẳn dưới hầm: máy chủ biết mất internet" host_internet_lost
expect "mất sóng hẳn: máy khách được báo" guest_has_notice internet
sleep 60
expect "mất sóng 60 giây: hai máy vẫn nối với nhau" guest_still_connected
on "$HOST" "svc data enable"
healthy "có sóng lại sau 60 giây → nhận dạng + dịch tự chạy tiếp" 60
expect "có sóng lại: thông báo mất internet tự tắt" guest_no_notice internet

# Có vạch sóng mà không có data (trạm quá tải / hết dung lượng): Android vẫn tưởng có internet
NOINET_AT=$(date +%s)
curl -s http://127.0.0.1:8767/on >/dev/null
expect "4G có sóng mà không có data: máy khách được báo" guest_has_notice internet
say "  (nhận ra sau $(( $(date +%s) - NOINET_AT )) giây)"
sleep 5
curl -s http://127.0.0.1:8767/off >/dev/null
healthy "4G có data lại → tự chạy tiếp" 60
expect "4G có data lại: thông báo tự tắt" guest_no_notice internet

# Sóng chập chờn (đi trong hầm, lúc có lúc mất) 6 lần
for i in 1 2 3 4 5 6; do on "$HOST" "svc data disable"; sleep 4; on "$HOST" "svc data enable"; sleep 6; done
healthy "4G chập chờn 6 lần (mất 4 giây / có 6 giây)" 60

on "$HOST" "svc wifi enable"
sleep 5
healthy "máy chủ có Wi-Fi lại" 60

b emu network delay gprs >/dev/null 2>&1; b emu network speed edge >/dev/null 2>&1
sleep 30
expect "mạng chậm / trễ cao 30 giây (sóng yếu): hai máy vẫn nối" guest_still_connected
b emu network delay none >/dev/null 2>&1; b emu network speed full >/dev/null 2>&1
healthy "mạng nhanh lại" 40

for i in 1 2 3 4 5 6; do on "$GUEST" "svc wifi disable"; sleep 2; on "$GUEST" "svc wifi enable"; sleep 3; done
healthy "Wi-Fi máy khách chập chờn 6 lần (đi ra đi vào vùng sóng)" 60

# ================================================================ cuộc gọi
b emu gsm call 0901234567 >/dev/null 2>&1
expect "máy khách có cuộc gọi đến: máy khách tạm dừng micro" guest_local call
expect "máy khách có cuộc gọi đến: máy chủ được báo" host_has_notice peer_call
sleep 4
b emu gsm cancel 0901234567 >/dev/null 2>&1
healthy "máy khách hết cuộc gọi → micro tự mở lại" 40

a emu gsm call 0907654321 >/dev/null 2>&1
expect "máy chủ có cuộc gọi đến: máy chủ tạm dừng micro" host_local call
sleep 4
a emu gsm cancel 0907654321 >/dev/null 2>&1
healthy "máy chủ hết cuộc gọi → micro tự mở lại" 40

# ================================================================ pin / nhiệt độ
on "$HOST" "dumpsys battery unplug"; on "$HOST" "dumpsys battery set level 12"
expect "máy chủ pin 12%: máy khách được báo" guest_has_notice host_device
on "$GUEST" "dumpsys battery unplug"; on "$GUEST" "dumpsys battery set level 9"
expect "máy khách pin 9%: máy chủ được báo" host_has_notice guest_device
on "$HOST" "dumpsys battery reset"; on "$GUEST" "dumpsys battery reset"
expect "cắm sạc lại: hết cảnh báo pin trên máy khách" guest_no_notice host_device
on "$HOST" "cmd thermalservice override-status 3"
expect "máy chủ nóng (mức nặng): hiện cảnh báo nóng" host_local battery
on "$HOST" "cmd thermalservice reset"
healthy "pin yếu / nóng máy xong → vẫn chạy bình thường" 40

# ================================================================ màn hình / chạy nền
on "$GUEST" "input keyevent KEYCODE_HOME"; on "$GUEST" "input keyevent KEYCODE_POWER"
on "$GUEST" "dumpsys deviceidle force-idle"
sleep 40
expect "máy khách khóa màn hình + ngủ sâu (Doze) 40 giây: vẫn nối" guest_still_connected
on "$GUEST" "dumpsys deviceidle unforce"; on "$GUEST" "input keyevent KEYCODE_WAKEUP"; on "$GUEST" "wm dismiss-keyguard"
healthy "máy khách mở màn hình lại" 40

on "$HOST" "input keyevent KEYCODE_HOME"; on "$HOST" "input keyevent KEYCODE_POWER"
on "$HOST" "dumpsys deviceidle force-idle"
sleep 40
on "$HOST" "dumpsys deviceidle unforce"
healthy "máy chủ khóa màn hình + ngủ sâu 40 giây (đang dịch trong túi)" 40
on "$HOST" "input keyevent KEYCODE_WAKEUP"; on "$HOST" "wm dismiss-keyguard"
on "$HOST" "am start -n $PKG/.MainActivity"

for d in "$HOST" "$GUEST"; do
  on "$d" "settings put system accelerometer_rotation 0"
  for r in 1 0 3 0; do on "$d" "settings put system user_rotation $r"; sleep 1; done
done
healthy "xoay màn hình cả hai máy giữa phiên" 30

for d in "$HOST" "$GUEST"; do
  for lv in RUNNING_LOW RUNNING_CRITICAL; do on "$d" "am send-trim-memory $PKG $lv"; sleep 1; done
done
healthy "Android báo thiếu RAM trên cả hai máy" 30

# ================================================================ tạm dừng
cmd "$HOST" pause
expect "máy chủ Tạm dừng: máy khách tắt micro" guest_paused_mic_off
cmd "$HOST" resume
healthy "máy chủ Tiếp tục: hai máy chạy lại" 30
cmd "$HOST" flap
sleep 6
healthy "máy chủ bấm Tạm dừng / Tiếp tục dồn dập 8 lần (lỡ tay) → micro máy khách vẫn mở" 30

# ================================================================ Android tắt app / bắt đầu lại
on "$GUEST" "am force-stop $PKG"; sleep 3
launch "$GUEST" guest
healthy "app máy khách bị tắt hẳn rồi mở lại → tự nối lại" 60

a logcat -c
cmd "$HOST" restart
sleep 10
pair_guest
healthy "máy chủ Kết thúc / Bắt đầu lại liền 4 lần (có lần giữa lúc đang khởi động) → máy khách quét mã mới" 60
sleep 6
OPEN=$(srv_open)
if [ "${OPEN:-9}" -le 2 ]; then
  PASSES=$((PASSES + 1)); say "[ĐẠT]  không còn phiên Soniox chạy ngầm sau khi kết thúc ($OPEN phiên đang mở = 2 micro)"
else
  FAILS=$((FAILS + 1)); say "[TRƯỢT] còn $OPEN phiên Soniox đang mở (chỉ được 2) – phiên cũ chạy ngầm"
fi

# ================================================================ chạy lâu
say "(chạy liền 3 phút…)"
LONG_OK=1
for i in 1 2 3 4 5 6; do
  mark; sleep 30
  if ! both_ok || ! progressed; then LONG_OK=0; say "  ! lúc $((i * 30))s: máy chủ{$(stat "$HOST")} máy khách{$(stat "$GUEST")}"; fi
done
HS=$(stat "$HOST"); GS=$(stat "$GUEST")
say "  máy chủ: nhận $(field "$HS" recvAudio) gói âm thanh, mất $(field "$HS" lost), trễ $(field "$HS" rtt) ms, nối lại $(field "$HS" reconnects), kẹt $(field "$HS" stalls), chuyển Soniox không ngắt $(field "$HS" handovers)"
say "  máy khách: gửi $(field "$GS" sentAudio) gói, câu dịch tới số $(field "$GS" lastOrder)"
if [ $LONG_OK = 1 ]; then PASSES=$((PASSES + 1)); say "[ĐẠT]  chạy liền 3 phút không đứt"; else FAILS=$((FAILS + 1)); say "[TRƯỢT] chạy liền 3 phút có lúc đứt"; fi

# ================================================================ bấm Kết thúc trên một máy
sleep 22 # qua khoảng cách tối thiểu giữa hai lần báo lỗi, để lần báo nhầm (nếu có) hiện ra
alert_mark
cmd "$HOST" end
expect "máy chủ bấm Kết thúc → máy khách kết thúc theo" guest_ended
sleep 6
if [ "$(alerts "$GUEST")" = "$AL_G" ] && [ "$(vib "$GUEST")" = "$VB_G" ]; then
  PASSES=$((PASSES + 1)); say "[ĐẠT]  máy chủ Kết thúc: máy khách không bíp / không rung"
else
  FAILS=$((FAILS + 1)); say "[TRƯỢT] máy chủ Kết thúc: máy khách vẫn báo lỗi (alerts $AL_G→$(alerts "$GUEST"), rung $VB_G→$(vib "$GUEST"))"
fi
a logcat -c
cmd "$HOST" start
sleep 10
pair_guest
healthy "bắt đầu lại sau khi kết thúc → máy khách quét mã mới, nối lại" 60
sleep 22
alert_mark
cmd "$GUEST" end
expect "máy khách bấm Kết thúc → máy chủ kết thúc theo" host_ended
sleep 6
if [ "$(alerts "$HOST")" = "$AL_H" ] && [ "$(vib "$HOST")" = "$VB_H" ]; then
  PASSES=$((PASSES + 1)); say "[ĐẠT]  máy khách Kết thúc: máy chủ không bíp / không rung"
else
  FAILS=$((FAILS + 1)); say "[TRƯỢT] máy khách Kết thúc: máy chủ vẫn báo lỗi (alerts $AL_H→$(alerts "$HOST"), rung $VB_H→$(vib "$HOST"))"
fi

# ================================================================ kết thúc
cmd "$GUEST" quit; cmd "$HOST" quit
sleep 8
for d in "$HOST" "$GUEST"; do
  if "$ADB" -s "$d" shell dumpsys activity services $PKG | grep -q "SessionService"; then
    FAILS=$((FAILS + 1)); say "[TRƯỢT] $d: dịch vụ chạy nền vẫn chạy sau khi kết thúc"
  else
    PASSES=$((PASSES + 1)); say "[ĐẠT]  $d: kết thúc gọn (dịch vụ chạy nền đã tắt)"
  fi
done
for d in "$HOST" "$GUEST"; do
  N=$("$ADB" -s "$d" shell "ls $LOGS 2>/dev/null | grep -c '^su_kien_'" | tr -d '\r')
  OLDEST=$("$ADB" -s "$d" shell "ls $LOGS 2>/dev/null | grep -c 'su_kien_may_chu_2026-01-01T'" | tr -d '\r')
  if [ "${N:-0}" -ge 1 ] && [ "${N:-99}" -le 10 ] && [ "${OLDEST:-1}" = 0 ]; then
    PASSES=$((PASSES + 1)); say "[ĐẠT]  $d: nhật ký giữ $N phiên (tối đa 10), phiên cũ nhất đã tự xóa"
  else
    FAILS=$((FAILS + 1)); say "[TRƯỢT] $d: nhật ký còn ${N:-?} phiên (phiên cũ nhất còn: ${OLDEST:-?})"
  fi
done
sleep 3
OPEN=$(srv_open)
[ "${OPEN:-9}" = 0 ] && { PASSES=$((PASSES + 1)); say "[ĐẠT]  Soniox: mọi phiên đã đóng"; } ||
  { FAILS=$((FAILS + 1)); say "[TRƯỢT] Soniox: còn ${OPEN} phiên mở sau khi kết thúc"; }
kill $SERVER 2>/dev/null
say ""
say "Tổng: $PASSES đạt, $FAILS trượt. Chi tiết: $OUT"
