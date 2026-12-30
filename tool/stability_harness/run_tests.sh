#!/bin/sh
# Chạy test độ ổn định bằng Dart thuần (KHÔNG cần Flutter / điện thoại):
#   sh tool/stability_harness/run_tests.sh
# Cần lệnh `dart` (Dart SDK 3.4+) trong PATH.
# Cách làm: chép code app (trừ các màn hình Flutter) + test vào thư mục _work, thay package:flutter bằng
# bản giả tối thiểu (stubs/) để chạy được LinkSession, rồi chạy `dart test`.
set -e
H="$(cd "$(dirname "$0")" && pwd)"
P="$(cd "$H/../.." && pwd)"
W="$H/_work"
rm -rf "$W"
mkdir -p "$W/lib" "$W/test"
# Cấu hình riêng: analysis_options.yaml của app bỏ qua cả thư mục này
printf 'analyzer:\n  errors: {}\n' > "$W/analysis_options.yaml"
cp -r "$H/stubs" "$W/"
sed 's#path: ../../packages/translator_core#path: ../../../packages/translator_core#' "$H/pubspec.yaml" > "$W/pubspec.yaml"
cp -r "$P/lib/." "$W/lib/"
rm -rf "$W/lib/screens" "$W/lib/ui" "$W/lib/main.dart"
for f in "$P"/test/*.dart; do
  b=$(basename "$f")
  case "$b" in widget_test.dart|solo_screen_test.dart|send_log_test.dart) continue ;; esac # test giao diện: cần Flutter thật
  sed 's#package:flutter_test/flutter_test.dart#package:test/test.dart#' "$f" > "$W/test/$b"
done
cp "$H"/sim_test/*.dart "$W/test/"
cd "$W"
dart pub get
dart analyze lib
dart test "$@"
