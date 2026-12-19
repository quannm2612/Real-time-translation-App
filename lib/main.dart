import 'dart:async';
import 'dart:io';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/material.dart';

import 'l10n/ui_lang_store.dart';
import 'native/native_bridge.dart';
import 'screens/home_screen.dart';
import 'stt/soniox.dart';
import 'ui/kovi_theme.dart';

/// Lỗi Dart không bắt được (không làm tắt app, nhưng có thể làm một nút / màn hình đứng) được ghi vào
/// Android/data/com.kovi.kovi_talk/files/logs/loi_app.txt để tìm nguyên nhân khi dùng thật.
/// Crash phía Android (Kotlin) do CrashGuard.kt ghi vào crash_<giờ>.txt cùng thư mục.
Future<void> _recordError(String source, Object error, StackTrace? stack) async {
  try {
    final dir = await NativeBridge.logDir().timeout(const Duration(seconds: 3));
    if (dir == null) return;
    final lines = (stack?.toString() ?? '').split('\n').take(12).join('\n');
    await File('$dir${Platform.pathSeparator}loi_app.txt').writeAsString(
      '${DateTime.now().toIso8601String()} [$source] $error\n$lines\n\n',
      mode: FileMode.append,
      flush: true,
    );
  } catch (_) {}
}

void main() {
  runZonedGuarded(() async {
    WidgetsFlutterBinding.ensureInitialized();
    FlutterError.onError = (details) {
      FlutterError.presentError(details);
      unawaited(_recordError('giao diện', details.exception, details.stack));
    };
    PlatformDispatcher.instance.onError = (error, stack) {
      unawaited(_recordError('nền', error, stack));
      return true;
    };
    await loadUiLang(PlatformDispatcher.instance.locale.languageCode);
    SonioxStream.opusFactory = NativeOpusEncoder.create; // âm thanh nhẹ bằng Opus 16 kHz (5.33)
    runApp(const KoviApp());
  }, (error, stack) => unawaited(_recordError('zone', error, stack)));
}

class KoviApp extends StatelessWidget {
  const KoviApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'KoVi Talk',
      debugShowCheckedModeBanner: false,
      theme: koviTheme(Brightness.light),
      darkTheme: koviTheme(Brightness.dark),
      themeMode: ThemeMode.system,
      home: const HomeScreen(),
    );
  }
}
