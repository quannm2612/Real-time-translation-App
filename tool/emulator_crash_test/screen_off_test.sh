#!/bin/sh
# TẮT MÀN HÌNH CẢ HAI MÁY TRONG LÚC DỊCH (để tiết kiệm pin) – dùng chung phần chuẩn bị với pair_test.sh.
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
OUT="$H/ket_qua_tat_man_hinh.txt"
SRV="$H/ket_qua_tat_man_hinh_soniox.txt"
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
pair_guest
healthy "hai máy nối nhau, nói qua lại, dịch chạy (màn hình đang bật)" 60

# ================================================================ kiểm tra trong lúc màn hình TẮT
# Không chỉ "mở màn hình lại thì chạy tiếp" (pair_test.sh) mà kiểm tra NGAY TRONG LÚC màn hình tắt + ngủ sâu (Doze):
# micro không bị Android tắt tiếng, âm thanh máy khách vẫn tới máy chủ, câu dịch vẫn tới máy khách, dịch vụ chạy nền
# đúng kiểu "micro", CPU được giữ thức. Máy ảo KHÔNG được miễn tối ưu pin (giống máy chưa làm mục 3.1) → khó hơn máy thật
# đã cài "Không hạn chế".
screen_off() { on "$1" "input keyevent KEYCODE_HOME"; on "$1" "input keyevent KEYCODE_SLEEP"; }
screen_on() { on "$1" "input keyevent KEYCODE_WAKEUP"; on "$1" "wm dismiss-keyguard"; }
is_screen_off() { "$ADB" -s "$1" shell dumpsys power 2>/dev/null | grep -q "mWakefulness=Asleep\|mWakefulness=Dozing"; }
# dumpsys ghi kiểu chạy nền dạng số: types=0x00000090 (0x80 = micro, 0x10 = thiết bị kết nối)
fgs_types() { "$ADB" -s "$1" shell dumpsys activity services $PKG 2>/dev/null | grep -o "types=0x[0-9a-fA-F]*" | head -1 | cut -d= -f2; }
fgs_mic() { T=$(fgs_types "$1"); [ -n "$T" ] && [ $(( T & 0x80 )) -ne 0 ]; }
wakelock() { "$ADB" -s "$1" shell dumpsys power 2>/dev/null | grep -q "kovi:session"; }
# dumpsys audio: "... -- pack:com.kovi.kovi_talk -- ... -- silenced:false -- ..."
silenced() { "$ADB" -s "$1" shell dumpsys audio 2>/dev/null | grep "pack:$PKG" | grep -q "silenced:true"; }
in_doze() { "$ADB" -s "$1" shell dumpsys deviceidle get deep 2>/dev/null | grep -q IDLE; }
no_mic_problem() { ! echo "$(field "$(stat "$1")" local)" | grep -qE "(^|,)(mic|audio|service)(,|$)"; }

check() { # check <tên> <kết quả 0/1> <chi tiết khi trượt>
  if [ "$2" = 0 ]; then PASSES=$((PASSES + 1)); say "[ĐẠT]  $1"; else FAILS=$((FAILS + 1)); say "[TRƯỢT] $1 – $3"; fi
}

for d in "$HOST" "$GUEST"; do
  fgs_mic "$d"; check "$d: dịch vụ chạy nền kiểu micro" $? "types=$(fgs_types "$d")"
done

for d in "$HOST" "$GUEST"; do screen_off "$d"; done
sleep 3
for d in "$HOST" "$GUEST"; do
  is_screen_off "$d"; check "$d: màn hình đã tắt" $? "$("$ADB" -s "$d" shell dumpsys power | grep mWakefulness=)"
  on "$d" "dumpsys deviceidle force-idle"
done
sleep 2
for d in "$HOST" "$GUEST"; do
  in_doze "$d"; check "$d: đã vào ngủ sâu (Doze)" $? "$("$ADB" -s "$d" shell dumpsys deviceidle get deep)"
done

MINUTES=${MINUTES:-8}
m=1
while [ $m -le "$MINUTES" ]; do
  mark
  sleep 55
  P=0; DETAIL=""
  progressed || { P=1; DETAIL="âm thanh/phụ đề đứng: máy chủ{$(stat "$HOST")} máy khách{$(stat "$GUEST")}"; }
  for d in "$HOST" "$GUEST"; do
    is_screen_off "$d" || { P=1; DETAIL="$DETAIL [$d: màn hình bật lên]"; }
    alive "$d" || { P=1; DETAIL="$DETAIL [$d: app không còn chạy]"; }
    no_mic_problem "$d" || { P=1; DETAIL="$DETAIL [$d: cảnh báo micro/chạy nền: $(field "$(stat "$d")" local)]"; }
    silenced "$d" && { P=1; DETAIL="$DETAIL [$d: Android tắt tiếng micro]"; }
    wakelock "$d" || { P=1; DETAIL="$DETAIL [$d: không giữ CPU (wake lock)]"; }
    [ "$(field "$(stat "$d")" mic)" = true ] || { P=1; DETAIL="$DETAIL [$d: micro tắt]"; }
    [ "$(field "$(stat "$d")" connected)" = true ] || { P=1; DETAIL="$DETAIL [$d: mất kết nối]"; }
  done
  check "phút $m màn hình tắt + Doze: micro mở, không bị tắt tiếng, âm thanh + câu dịch vẫn chạy, hai máy vẫn nối" $P "$DETAIL"
  # Doze thật có lúc thoát / vào lại – ép vào lại cho chắc
  for d in "$HOST" "$GUEST"; do in_doze "$d" || on "$d" "dumpsys deviceidle force-idle"; done
  m=$((m + 1))
done

# Máy chủ tạm dừng rồi tiếp tục trong lúc cả hai màn hình tắt: máy khách phải tự mở lại micro khi đang chạy nền
cmd "$HOST" pause
expect "màn hình tắt: máy chủ tạm dừng → máy khách tắt micro" guest_paused_mic_off
sleep 15
cmd "$HOST" resume
sleep 6
mark
sleep 30
P=0; DETAIL=""
progressed || { P=1; DETAIL="máy chủ{$(stat "$HOST")} máy khách{$(stat "$GUEST")}"; }
for d in "$HOST" "$GUEST"; do
  silenced "$d" && { P=1; DETAIL="$DETAIL [$d: Android tắt tiếng micro]"; }
  no_mic_problem "$d" || { P=1; DETAIL="$DETAIL [$d: $(field "$(stat "$d")" local)]"; }
  [ "$(field "$(stat "$d")" mic)" = true ] || { P=1; DETAIL="$DETAIL [$d: micro tắt]"; }
done
check "màn hình tắt: tiếp tục → micro hai máy mở lại khi đang chạy nền, dịch chạy tiếp" $P "$DETAIL"

FAT=""
for d in "$HOST" "$GUEST"; do F=$(fatal "$d"); [ -n "$F" ] && FAT="$FAT [$d: $F]"; done
[ -z "$FAT" ]; check "không crash / ANR suốt lúc màn hình tắt" $? "$FAT"

for d in "$HOST" "$GUEST"; do on "$d" "dumpsys deviceidle unforce"; screen_on "$d"; done
healthy "mở màn hình lại: vẫn chạy bình thường" 40

cmd "$GUEST" quit; cmd "$HOST" quit
sleep 6
kill $SERVER 2>/dev/null
say ""
say "Tổng: $PASSES đạt, $FAILS trượt. Chi tiết: $OUT"
