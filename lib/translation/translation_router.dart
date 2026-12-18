/// Chọn model dịch cho từng câu, có model dự phòng (thường là hãng còn lại).
///
/// Thứ tự cho mỗi câu:
/// 1. Model chính. Nếu quá [firstTokenTimeout] chưa có chữ đầu tiên, hoặc báo lỗi → hủy, chuyển model dự phòng.
/// 2. Model dự phòng (nếu có).
/// 3. Không có model dự phòng mà lỗi chỉ là tạm thời → thử lại model chính 1 lần.
/// Model gặp lỗi fatal (sai key, hết tiền, sai tên model) bị bỏ qua cho các câu sau trong phiên.
library;

import 'dart:async';

import 'package:translator_core/translator_core.dart';

import 'model_translators.dart';

class RoutedTranslation {
  final String text;
  final bool truncated;
  final String modelName;
  final bool usedFallback;

  /// Thời gian từ lúc gửi tới khi có chữ đầu tiên / xong hẳn (mili giây), tính cho lần dịch thành công.
  final int firstTokenMs;
  final int totalMs;

  const RoutedTranslation({
    required this.text,
    required this.truncated,
    required this.modelName,
    required this.usedFallback,
    required this.firstTokenMs,
    required this.totalMs,
  });
}

class TranslationRouter {
  final ModelTranslator primary;
  final ModelTranslator? fallback;
  final Duration firstTokenTimeout;
  final Duration totalTimeout;
  final Duration retryDelay;

  /// Báo lên giao diện khi một model bị lỗi fatal (cần sửa Cài đặt).
  final void Function(String message)? onFatal;

  TranslationRouter({
    required this.primary,
    this.fallback,
    this.firstTokenTimeout = const Duration(seconds: 4),
    this.totalTimeout = const Duration(seconds: 15),
    this.retryDelay = const Duration(milliseconds: 500),
    this.onFatal,
  });

  final Set<ModelTranslator> _disabled = {};

  List<ModelTranslator> _order() {
    final all = [primary, if (fallback != null) fallback!];
    final healthy = all.where((t) => !_disabled.contains(t)).toList();
    return healthy.isEmpty ? [primary] : healthy;
  }

  /// [onPartial] nhận phần bản dịch đã có (chuỗi rỗng khi chuyển sang model khác).
  /// [validate] trả về lý do nếu bản dịch hỏng (ví dụ model kèm lời giải thích) → coi như lỗi tạm thời,
  /// chuyển sang model dự phòng hoặc thử lại.
  /// [recheck] trả về lý do nếu bản dịch dùng được nhưng đáng ngờ (bị cắt, con số lệch) → dịch lại một lần như trên;
  /// lần cuối vẫn đáng ngờ thì vẫn trả bản dịch đó (để hiện chữ), phía gọi tự gắn cờ (5.33).
  Future<RoutedTranslation> translate(
    String userMessage, {
    void Function(String text, String modelName)? onPartial,
    String? Function(String text)? validate,
    String? Function(TranslationOutput output)? recheck,
  }) async {
    final order = _order();
    TranslationError? lastError;
    var usedFallback = false;
    for (var i = 0; i < order.length; i++) {
      final translator = order[i];
      final isLast = i == order.length - 1;
      final attempts = (isLast && order.length == 1) ? 2 : 1;
      for (var attempt = 0; attempt < attempts; attempt++) {
        if (attempt > 0) await Future<void>.delayed(retryDelay);
        try {
          final result = await _attempt(translator, userMessage, canGiveUpEarly: !isLast, onPartial: onPartial);
          final problem = validate?.call(result.$1.text);
          if (problem != null) throw TranslationError('${translator.displayName}: $problem');
          final lastTry = isLast && attempt == attempts - 1;
          final doubt = lastTry ? null : recheck?.call(result.$1);
          if (doubt != null) throw TranslationError('${translator.displayName}: $doubt');
          return RoutedTranslation(
            text: result.$1.text,
            truncated: result.$1.truncated,
            modelName: translator.displayName,
            usedFallback: usedFallback,
            firstTokenMs: result.$2,
            totalMs: result.$3,
          );
        } on TranslationError catch (e) {
          lastError = e;
          if (e.fatal) {
            _disabled.add(translator);
            onFatal?.call('${translator.displayName}: ${e.message}');
            break; // không thử lại model này
          }
        }
      }
      onPartial?.call('', translator.displayName);
      usedFallback = true;
    }
    throw lastError ?? TranslationError('Không dịch được');
  }

  /// Trả về (kết quả, ms tới chữ đầu, ms tổng).
  Future<(TranslationOutput, int, int)> _attempt(
    ModelTranslator translator,
    String userMessage, {
    required bool canGiveUpEarly,
    void Function(String text, String modelName)? onPartial,
  }) async {
    final watch = Stopwatch()..start();
    final call = translator.start(
      userMessage,
      onPartial: onPartial == null ? null : (t) => onPartial(t, translator.displayName),
    );
    var firstMs = -1;
    try {
      if (canGiveUpEarly) {
        final gotFirst = await call.firstToken
            .then((_) => true)
            .timeout(firstTokenTimeout, onTimeout: () => false);
        if (!gotFirst) {
          call.abort();
          throw TranslationError('${translator.displayName} quá ${firstTokenTimeout.inSeconds} giây chưa trả lời');
        }
        firstMs = watch.elapsedMilliseconds;
      } else {
        unawaited(call.firstToken.then((_) => firstMs = watch.elapsedMilliseconds, onError: (Object _) => -1));
      }
      final output = await call.result.timeout(totalTimeout, onTimeout: () {
        call.abort();
        throw TranslationError('${translator.displayName} quá ${totalTimeout.inSeconds} giây chưa dịch xong');
      });
      if (firstMs < 0) firstMs = watch.elapsedMilliseconds;
      return (output, firstMs, watch.elapsedMilliseconds);
    } on TranslationError {
      rethrow;
    } catch (e) {
      call.abort();
      throw TranslationError('${translator.displayName}: $e');
    }
  }

  void close() {
    primary.close();
    fallback?.close();
  }
}
