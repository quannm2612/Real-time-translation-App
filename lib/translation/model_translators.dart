/// Gọi model dịch của Anthropic (Claude), OpenAI (GPT) và Google (Gemini) dạng streaming, không cần thư viện ngoài.
///
/// - Prompt dùng chung (conversationSystemPrompt + buildTranslationMessage) cho mọi model.
/// - Mỗi lần dịch là một [TranslationCall] có thể hủy giữa chừng (để chuyển sang model dự phòng).
/// - Lỗi được phân loại: fatal (sai key, hết tiền, sai tên model) → không thử lại model đó;
///   tạm thời (mạng, quá tải, 429, 5xx) → có thể thử lại hoặc chuyển model.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:translator_core/translator_core.dart';

import 'conversation_prompt.dart';
import 'translation_request.dart';

/// Một model có thể chọn trong Cài đặt.
class ModelInfo {
  final String id;
  final String label;
  final bool recommended;

  const ModelInfo(this.id, this.label, {this.recommended = false});
}

/// Một lần dịch đang chạy.
class TranslationCall {
  /// Hoàn thành khi nhận được chữ đầu tiên (hoặc báo lỗi nếu hỏng trước đó).
  final Future<void> firstToken;
  final Future<TranslationOutput> result;
  final void Function() abort;

  TranslationCall(this.firstToken, this.result, this.abort);
}

abstract class ModelTranslator {
  /// 'anthropic' | 'openai' | 'gemini'
  String get provider;
  String get model;

  /// Tên hiển thị, ví dụ "Claude · claude-haiku-5-5".
  String get displayName;

  TranslationCall start(String userMessage, {void Function(String text)? onPartial});

  Future<List<ModelInfo>> listModels();

  void close();
}

// ---------------------------------------------------------------- SSE

/// Tách luồng Server-Sent Events thành từng sự kiện (event, data). Hàm thuần để kiểm thử.
class SseParser {
  final StringBuffer _line = StringBuffer();
  String? _event;
  final List<String> _data = [];

  /// Nhận một mẩu văn bản bất kỳ, trả về các sự kiện đã hoàn chỉnh.
  List<(String?, String)> add(String chunk) {
    final out = <(String?, String)>[];
    for (var i = 0; i < chunk.length; i++) {
      final c = chunk[i];
      if (c == '\n') {
        var line = _line.toString();
        _line.clear();
        if (line.endsWith('\r')) line = line.substring(0, line.length - 1);
        if (line.isEmpty) {
          if (_data.isNotEmpty) out.add((_event, _data.join('\n')));
          _event = null;
          _data.clear();
        } else if (line.startsWith('event:')) {
          _event = line.substring(6).trim();
        } else if (line.startsWith('data:')) {
          _data.add(line.substring(5).trimLeft());
        }
      } else {
        _line.write(c);
      }
    }
    return out;
  }
}

// ---------------------------------------------------------------- chung

/// Gọi khi điện thoại đổi mạng internet: các model dịch mở kết nối mới trên mạng mới.
void translatorsNetworkChanged() => _HttpTranslator.networkGeneration++;

abstract class _HttpTranslator implements ModelTranslator {
  final String apiKey;
  @override
  final String model;
  final int maxTokens;

  _HttpTranslator(this.apiKey, this.model, {this.maxTokens = 1024});

  /// Tăng mỗi khi điện thoại đổi mạng internet (Wi-Fi ↔ 4G). Kết nối giữ sẵn của mạng cũ sẽ bị Android cắt
  /// → câu dịch kế tiếp mở kết nối mới trên mạng mới thay vì dùng lại kết nối sắp chết.
  static int networkGeneration = 0;

  // Giữ kết nối 60 giây giữa hai câu: nhật ký thật 29/11, im lặng quá 20 giây (mức cũ) thì câu kế chậm hơn ~0,3 giây vì
  // phải nối lại. Không giữ lâu hơn: kết nối dễ "chết" mà không báo. Đổi mạng thì bỏ hết (xem [networkGeneration]).
  static HttpClient _newClient() => HttpClient()
    ..connectionTimeout = const Duration(seconds: 6)
    ..idleTimeout = const Duration(seconds: 60);

  HttpClient _httpClient = _newClient();
  int _clientGeneration = networkGeneration;

  HttpClient get _client {
    if (_clientGeneration != networkGeneration) {
      _clientGeneration = networkGeneration;
      final old = _httpClient;
      _httpClient = _newClient();
      // Câu đang dịch dở trên mạng cũ vẫn chạy nốt (không cắt ngang)
      try {
        old.close();
      } catch (_) {}
    }
    return _httpClient;
  }

  Uri get endpoint;
  Map<String, String> get headers;
  Map<String, Object?> body(String userMessage);

  /// Đọc một sự kiện SSE: trả về chữ mới (nếu có); ghi nhận truncated; ném TranslationError nếu là lỗi.
  String? onEvent(String? event, String data, void Function() markTruncated);

  TranslationError classify(int status, String body);

  /// Gọi lại một lần nếu cần chỉnh yêu cầu (ví dụ model không nhận tham số reasoning_effort).
  bool adjustAfterError(int status, String body) => false;

  @override
  TranslationCall start(String userMessage, {void Function(String text)? onPartial}) {
    final first = Completer<void>();
    final done = Completer<TranslationOutput>();
    HttpClientRequest? request;
    void Function()? stopStream;
    var aborted = false;

    void fail(Object error) {
      if (!first.isCompleted) first.completeError(error);
      if (!done.isCompleted) done.completeError(error);
    }

    Future<void> run({int attempt = 0}) async {
      final started = DateTime.now();
      try {
        final req = await _client.postUrl(endpoint);
        request = req;
        if (aborted) {
          req.abort();
          return;
        }
        headers.forEach(req.headers.set);
        req.headers.contentType = ContentType.json;
        req.add(utf8.encode(jsonEncode(body(userMessage))));
        final resp = await req.close();
        if (resp.statusCode != 200) {
          final text = await utf8.decoder.bind(resp).join();
          if (attempt < 3 && adjustAfterError(resp.statusCode, text)) {
            await run(attempt: attempt + 1);
            return;
          }
          fail(classify(resp.statusCode, text));
          return;
        }
        final parser = SseParser();
        final out = StringBuffer();
        var truncated = false;
        // Đọc bằng StreamSubscription để abort() hủy được ngay (DE_XUAT_SUA_LOI_V523 mục 2.5): request.abort() không
        // ngắt phản hồi đang stream dở – bài thử v526 thấy kết nối vẫn mở > 5 giây sau khi hủy.
        final streamDone = Completer<void>();
        late final StreamSubscription<String> sub;
        sub = utf8.decoder.bind(resp).listen(
          (chunk) {
            if (aborted) return;
            try {
              for (final (event, data) in parser.add(chunk)) {
                final piece = onEvent(event, data, () => truncated = true);
                if (piece != null && piece.isNotEmpty) {
                  out.write(piece);
                  // Model đã trả chữ → còn sống (bản cũ chỉ tính khi thấy thẻ <dich>: model quên thẻ mà dịch lâu hơn
                  // firstTokenTimeout thì bị hủy oan, chuyển model dự phòng – DE_XUAT_SUA_LOI_V523 mục 1.6)
                  if (!first.isCompleted) first.complete();
                  // Chỉ hiện phần nằm trong thẻ <dich>: lời "suy nghĩ" của model (nếu có) không bao giờ hiện ra
                  final raw = out.toString();
                  final visible = extractTranslation(raw, partial: true);
                  if (visible.isNotEmpty) {
                    onPartial?.call(visible);
                  } else if (looksLikeRambling(raw)) {
                    // Viết hơn 300 ký tự "suy nghĩ" mà chưa dịch: hủy ngay để chuyển model dự phòng (không chờ 15 giây)
                    aborted = true;
                    stopStream?.call();
                    request?.abort();
                    fail(TranslationError('$displayName trả lời lan man, không có bản dịch trong thẻ'));
                    return;
                  }
                }
              }
            } catch (e) {
              // Ngoại lệ ném trong callback onData (ví dụ sự kiện SSE "error" của Claude/GPT) không đi vào onError
              // và không tự lọt ra try/catch của run() → chuyển vào streamDone để xử lý đúng (giữ nguyên cờ fatal).
              if (!streamDone.isCompleted) streamDone.completeError(e);
              unawaited(sub.cancel());
              request?.abort();
            }
          },
          onError: (Object e) {
            if (!streamDone.isCompleted) streamDone.completeError(e);
          },
          onDone: () {
            if (!streamDone.isCompleted) streamDone.complete();
          },
          cancelOnError: true,
        );
        stopStream = () {
          unawaited(sub.cancel());
          if (!streamDone.isCompleted) streamDone.complete();
        };
        if (aborted) stopStream!();
        await streamDone.future;
        if (aborted) return;
        final text = extractTranslation(out.toString());
        if (text.isEmpty) {
          fail(TranslationError('$displayName trả về bản dịch rỗng'));
          return;
        }
        if (!first.isCompleted) first.complete();
        if (!done.isCompleted) {
          final ms = DateTime.now().difference(started).inMicroseconds / 1000;
          done.complete(TranslationOutput(text: text, latencyMs: ms, truncated: truncated));
        }
      } on TranslationError catch (e) {
        fail(e);
      } catch (e) {
        if (aborted) {
          fail(TranslationError('Đã hủy'));
        } else {
          fail(TranslationError('Lỗi mạng khi gọi $displayName: $e'));
        }
      }
    }

    unawaited(run());
    // Tránh lỗi "chưa xử lý" nếu không ai chờ firstToken
    unawaited(first.future.catchError((Object _) {}));
    unawaited(done.future.then((_) {}, onError: (Object _) {}));
    return TranslationCall(first.future, done.future, () {
      aborted = true;
      stopStream?.call();
      request?.abort();
      fail(TranslationError('Đã hủy'));
    });
  }

  Future<Map<String, dynamic>> getJson(Uri uri) async {
    final req = await _client.getUrl(uri);
    headers.forEach(req.headers.set);
    final resp = await req.close().timeout(const Duration(seconds: 10));
    final text = await utf8.decoder.bind(resp).join();
    if (resp.statusCode != 200) throw classify(resp.statusCode, text);
    return jsonDecode(text) as Map<String, dynamic>;
  }

  @override
  void close() => _httpClient.close(force: true);
}

String _errorMessage(String body) {
  try {
    final m = jsonDecode(body);
    if (m is Map && m['error'] is Map) return '${(m['error'] as Map)['message'] ?? body}';
  } catch (_) {}
  return body.length > 200 ? body.substring(0, 200) : body;
}

// ---------------------------------------------------------------- Claude

/// Tham số "suy nghĩ" của Claude theo từng đời model. Haiku 5.5 mặc định suy nghĩ trước khi trả lời: nhật ký thật 29/11,
/// chờ chữ đầu chiếm ~1,6 giây mỗi câu (câu "Ừ." cũng ~1,2 giây) còn phần chữ chỉ ~0,05 giây.
/// Model lạ → không gửi gì (để đúng mặc định của model).
Map<String, Object?> claudeThinkingParams(String model, String mode) {
  const low = {
    'output_config': {'effort': 'low'},
  };
  if (mode != 'off' && mode != 'low') return const {};
  bool has(List<String> ids) => ids.any(model.contains);
  if (!has(const ['haiku-5', 'sonnet-5', 'opus-5', 'opus-4-7', 'opus-4-8', 'fable-5'])) return const {};
  // Các model này không cho tắt hẳn → mức thấp nhất
  if (mode == 'low' || has(const ['opus-5-5', 'fable-5'])) return low;
  return {
    'thinking': {'type': model.contains('sonnet-5-5') ? 'between_tools' : 'disabled'},
  };
}

class AnthropicTranslator extends _HttpTranslator {
  /// 'off' | 'low' | 'default' – xem [claudeThinkingParams]
  final String thinkingMode;

  AnthropicTranslator(super.apiKey, super.model, {super.maxTokens, this.thinkingMode = 'default'});

  /// Model đã từ chối tham số suy nghĩ (lỗi 400): không gửi nữa trong suốt lúc app chạy.
  static final Set<String> _thinkingRejected = {};

  @override
  String get provider => 'anthropic';

  @override
  String get displayName => 'Claude · $model';

  @override
  Uri get endpoint => Uri.parse('https://api.anthropic.com/v1/messages');

  @override
  Map<String, String> get headers => {'x-api-key': apiKey, 'anthropic-version': '2023-06-01'};

  @override
  Map<String, Object?> body(String userMessage) => {
        'model': model,
        'max_tokens': maxTokens,
        'system': conversationSystemPrompt,
        'messages': [
          {'role': 'user', 'content': userMessage},
        ],
        'stream': true,
        if (!_thinkingRejected.contains(model)) ...claudeThinkingParams(model, thinkingMode),
      };

  /// Lỗi 400 bị coi là lỗi nặng (bỏ model này tới hết phiên) → tham số suy nghĩ bị từ chối thì bỏ nó, gọi lại ngay.
  @override
  bool adjustAfterError(int status, String body) {
    if (status != 400 || _thinkingRejected.contains(model)) return false;
    if (claudeThinkingParams(model, thinkingMode).isEmpty) return false;
    final m = body.toLowerCase();
    if (!m.contains('thinking') && !m.contains('effort') && !m.contains('output_config')) return false;
    _thinkingRejected.add(model);
    return true;
  }

  @override
  String? onEvent(String? event, String data, void Function() markTruncated) {
    final Object? m;
    try {
      m = jsonDecode(data);
    } catch (_) {
      return null;
    }
    if (m is! Map) return null;
    final type = m['type'];
    if (type == 'content_block_delta') {
      final delta = m['delta'];
      if (delta is Map && delta['type'] == 'text_delta') return delta['text'] as String?;
    } else if (type == 'message_delta') {
      final delta = m['delta'];
      if (delta is Map && delta['stop_reason'] == 'max_tokens') markTruncated();
    } else if (type == 'error') {
      final err = m['error'];
      final errType = err is Map ? '${err['type']}' : '';
      final msg = err is Map ? '${err['message']}' : data;
      const fatalTypes = {'authentication_error', 'permission_error', 'not_found_error', 'invalid_request_error'};
      throw TranslationError('Claude báo lỗi: $msg', fatal: fatalTypes.contains(errType));
    }
    return null;
  }

  @override
  TranslationError classify(int status, String body) {
    final msg = _errorMessage(body);
    switch (status) {
      case 401:
        return TranslationError('API key Anthropic không hợp lệ – kiểm tra trong Cài đặt', fatal: true);
      case 403:
        return TranslationError('API key Anthropic không có quyền dùng model $model', fatal: true);
      case 404:
        return TranslationError('Sai tên model Claude "$model" – chọn lại trong Cài đặt', fatal: true);
      case 400:
        if (msg.toLowerCase().contains('credit')) {
          return TranslationError('Tài khoản Anthropic hết tiền (credit)', fatal: true);
        }
        return TranslationError('Claude từ chối yêu cầu (400): $msg', fatal: true);
      default:
        return TranslationError('Claude lỗi tạm thời ($status): $msg');
    }
  }

  @override
  Future<List<ModelInfo>> listModels() async {
    final json = await getJson(Uri.parse('https://api.anthropic.com/v1/models?limit=100'));
    final data = (json['data'] as List?) ?? const [];
    final models = <ModelInfo>[];
    for (final m in data) {
      if (m is! Map) continue;
      final id = '${m['id']}';
      final name = '${m['display_name'] ?? id}';
      models.add(ModelInfo(id, name, recommended: id.contains('haiku')));
    }
    return models;
  }
}

// ---------------------------------------------------------------- GPT

class OpenAITranslator extends _HttpTranslator {
  OpenAITranslator(super.apiKey, super.model, {super.maxTokens});

  /// Mức suy luận thử lần lượt (thấp → cao) cho model suy luận; model không nhận thì bỏ tham số.
  static const List<String?> _effortLadder = ['none', 'minimal', 'low', null];

  /// Ghi nhớ mức suy luận model chấp nhận (theo tên model) trong suốt lúc app chạy.
  static final Map<String, int> _effortIndex = {};

  @override
  String get provider => 'openai';

  @override
  String get displayName => 'GPT · $model';

  @override
  Uri get endpoint => Uri.parse('https://api.openai.com/v1/chat/completions');

  @override
  Map<String, String> get headers => {'Authorization': 'Bearer $apiKey'};

  @override
  Map<String, Object?> body(String userMessage) {
    final effort = _effortLadder[_effortIndex[model] ?? 0];
    return {
      'model': model,
      'messages': [
        {'role': 'system', 'content': conversationSystemPrompt},
        {'role': 'user', 'content': userMessage},
      ],
      'max_completion_tokens': maxTokens,
      'stream': true,
      if (effort != null) 'reasoning_effort': effort,
    };
  }

  @override
  bool adjustAfterError(int status, String body) {
    if (status != 400 || !body.contains('reasoning_effort')) return false;
    final i = _effortIndex[model] ?? 0;
    if (i >= _effortLadder.length - 1) return false;
    _effortIndex[model] = i + 1;
    return true;
  }

  @override
  String? onEvent(String? event, String data, void Function() markTruncated) {
    if (data == '[DONE]') return null;
    final Object? m;
    try {
      m = jsonDecode(data);
    } catch (_) {
      return null;
    }
    if (m is! Map) return null;
    if (m['error'] is Map) {
      throw TranslationError('GPT báo lỗi: ${(m['error'] as Map)['message']}');
    }
    final choices = m['choices'];
    if (choices is! List || choices.isEmpty) return null;
    final c = choices.first;
    if (c is! Map) return null;
    if (c['finish_reason'] == 'length') markTruncated();
    final delta = c['delta'];
    if (delta is Map) return delta['content'] as String?;
    return null;
  }

  @override
  TranslationError classify(int status, String body) {
    final msg = _errorMessage(body);
    switch (status) {
      case 401:
        return TranslationError('API key OpenAI không hợp lệ – kiểm tra trong Cài đặt', fatal: true);
      case 403:
        return TranslationError('API key OpenAI không có quyền dùng model $model', fatal: true);
      case 404:
        return TranslationError('Sai tên model GPT "$model" – chọn lại trong Cài đặt', fatal: true);
      case 400:
        return TranslationError('GPT từ chối yêu cầu (400): $msg', fatal: true);
      case 429:
        if (msg.toLowerCase().contains('quota')) {
          return TranslationError('Tài khoản OpenAI hết hạn mức (quota)', fatal: true);
        }
        return TranslationError('GPT quá tải (429): $msg');
      default:
        return TranslationError('GPT lỗi tạm thời ($status): $msg');
    }
  }

  static const List<String> _excluded = [
    'audio', 'realtime', 'tts', 'transcribe', 'image', 'search', 'embedding', 'instruct', 'codex', 'moderation',
  ];

  @override
  Future<List<ModelInfo>> listModels() async {
    final json = await getJson(Uri.parse('https://api.openai.com/v1/models'));
    final data = (json['data'] as List?) ?? const [];
    final items = <(int, ModelInfo)>[];
    for (final m in data) {
      if (m is! Map) continue;
      final id = '${m['id']}';
      final isChat = id.startsWith('gpt-') || RegExp(r'^o\d').hasMatch(id);
      if (!isChat || _excluded.any(id.contains)) continue;
      final created = (m['created'] as num?)?.toInt() ?? 0;
      final fast = id.contains('mini') || id.contains('nano') || id.contains('luna');
      final heavy = id.contains('pro');
      items.add((created, ModelInfo(id, id, recommended: fast && !heavy)));
    }
    items.sort((a, b) => b.$1.compareTo(a.$1));
    return [for (final i in items) i.$2];
  }
}

// ---------------------------------------------------------------- Gemini

/// Tham số suy nghĩ của Gemini (generationConfig.thinkingConfig). Gemini 3 trở đi dùng thinkingLevel; mức thấp nhất
/// MINIMAL chỉ có ở các bản flash / flash-lite đời 3.x (không có ở Gemini 4, bản pro, gemini-3.8-flash) → nơi khác
/// dùng LOW. Gemini 2.5 flash tắt hẳn được bằng thinkingBudget 0. Model không nhận thì [GeminiTranslator] tự lùi nấc.
List<Map<String, Object?>?> geminiThinkingLadder(String model, String mode) {
  if (mode != 'off' && mode != 'low') return const [null];
  final m = model.toLowerCase();
  if (m.contains('gemini-2')) {
    return [
      if (mode == 'off' && m.contains('flash')) {'thinkingBudget': 0},
      null,
    ];
  }
  if (!m.contains('gemini-')) return const [null];
  final minimal = mode == 'off' &&
      !m.contains('gemini-4') &&
      !m.contains('pro') &&
      !m.contains('3.8-flash') &&
      (m.contains('flash-lite') || m.contains('flash'));
  return [
    if (minimal) {'thinkingLevel': 'MINIMAL'},
    {'thinkingLevel': 'LOW'},
    null,
  ];
}

class GeminiTranslator extends _HttpTranslator {
  /// 'off' | 'low' | 'default' – xem [geminiThinkingLadder]
  final String thinkingMode;

  GeminiTranslator(super.apiKey, super.model, {super.maxTokens, this.thinkingMode = 'default'});

  /// Nấc suy nghĩ model đã nhận (theo tên model + mức) trong suốt lúc app chạy.
  static final Map<String, int> _thinkingIndex = {};

  String get _ladderKey => '$model|$thinkingMode';

  /// Tên model không kèm tiền tố "models/" (danh sách model của Google trả về dạng "models/gemini-…").
  String get _id => model.startsWith('models/') ? model.substring(7) : model;

  @override
  String get provider => 'gemini';

  @override
  String get displayName => 'Gemini · $_id';

  @override
  Uri get endpoint => Uri.parse(
      'https://generativelanguage.googleapis.com/v1beta/models/${Uri.encodeComponent(_id)}:streamGenerateContent?alt=sse');

  @override
  Map<String, String> get headers => {'x-goog-api-key': apiKey};

  @override
  Map<String, Object?> body(String userMessage) {
    final ladder = geminiThinkingLadder(model, thinkingMode);
    final thinking = ladder[(_thinkingIndex[_ladderKey] ?? 0).clamp(0, ladder.length - 1)];
    return {
      'systemInstruction': {
        'parts': [
          {'text': conversationSystemPrompt},
        ],
      },
      'contents': [
        {
          'role': 'user',
          'parts': [
            {'text': userMessage},
          ],
        },
      ],
      'generationConfig': {
        'maxOutputTokens': maxTokens,
        if (thinking != null) 'thinkingConfig': thinking,
      },
    };
  }

  /// Model không nhận mức suy nghĩ đã gửi (lỗi 400 nhắc tới thinking) → lùi một nấc rồi gọi lại ngay.
  @override
  bool adjustAfterError(int status, String body) {
    if (status != 400 || !body.toLowerCase().contains('thinking')) return false;
    final ladder = geminiThinkingLadder(model, thinkingMode);
    final i = _thinkingIndex[_ladderKey] ?? 0;
    if (i >= ladder.length - 1) return false;
    _thinkingIndex[_ladderKey] = i + 1;
    return true;
  }

  static const Set<String> _blocked = {
    'SAFETY', 'RECITATION', 'BLOCKLIST', 'PROHIBITED_CONTENT', 'SPII', 'LANGUAGE', 'OTHER',
  };

  @override
  String? onEvent(String? event, String data, void Function() markTruncated) {
    final Object? m;
    try {
      m = jsonDecode(data);
    } catch (_) {
      return null;
    }
    if (m is! Map) return null;
    if (m['error'] is Map) {
      final err = m['error'] as Map;
      final code = err['code'];
      throw TranslationError('Gemini báo lỗi: ${err['message'] ?? data}',
          fatal: code == 400 || code == 401 || code == 403 || code == 404);
    }
    final feedback = m['promptFeedback'];
    if (feedback is Map && feedback['blockReason'] != null) {
      throw TranslationError('Gemini từ chối dịch câu này (${feedback['blockReason']})');
    }
    final candidates = m['candidates'];
    if (candidates is! List || candidates.isEmpty) return null;
    final c = candidates.first;
    if (c is! Map) return null;
    final out = StringBuffer();
    final content = c['content'];
    final parts = content is Map ? content['parts'] : null;
    if (parts is List) {
      for (final p in parts) {
        // Phần "suy nghĩ" của model (thought: true) không phải bản dịch
        if (p is Map && p['thought'] != true && p['text'] is String) out.write(p['text']);
      }
    }
    final reason = c['finishReason'];
    if (reason == 'MAX_TOKENS') markTruncated();
    if (out.isEmpty && _blocked.contains(reason)) {
      throw TranslationError('Gemini không dịch câu này ($reason)');
    }
    return out.isEmpty ? null : out.toString();
  }

  @override
  TranslationError classify(int status, String body) {
    final msg = _errorMessage(body);
    final lower = '$msg $body'.toLowerCase();
    switch (status) {
      case 400:
        if (lower.contains('api_key_invalid') || lower.contains('api key not valid') || lower.contains('api key expired')) {
          return TranslationError('API key Google (Gemini) không hợp lệ – kiểm tra trong Cài đặt', fatal: true);
        }
        if (lower.contains('failed_precondition') || lower.contains('billing') || lower.contains('location')) {
          return TranslationError('Tài khoản Google chưa dùng được Gemini (thanh toán / khu vực): $msg', fatal: true);
        }
        return TranslationError('Gemini từ chối yêu cầu (400): $msg', fatal: true);
      case 401:
        return TranslationError('API key Google (Gemini) không hợp lệ – kiểm tra trong Cài đặt', fatal: true);
      case 403:
        return TranslationError('API key Google không có quyền dùng model $_id: $msg', fatal: true);
      case 404:
        return TranslationError('Sai tên model Gemini "$_id" – chọn lại trong Cài đặt', fatal: true);
      case 429:
        // Lời báo 429 nào của Google cũng có câu "check your plan and billing details", nên không dựa vào chữ
        // "billing". Hết hẳn hạn mức (limit: 0) hoặc hạn mức trong ngày → bỏ model này; giới hạn mỗi phút của gói
        // miễn phí (15 câu / phút với flash-lite, nhật ký 19/12) → tạm thời, câu sau gọi lại được.
        if (lower.contains('limit: 0')) {
          return TranslationError('Tài khoản Google hết hạn mức dùng Gemini (quota)', fatal: true);
        }
        if (lower.contains('perday') || lower.contains('per day')) {
          return TranslationError('Tài khoản Google hết hạn mức dùng Gemini trong ngày (quota)', fatal: true);
        }
        if (lower.contains('perminute') || lower.contains('per minute')) {
          return TranslationError('Gemini quá số câu mỗi phút của gói miễn phí (429) – bật thanh toán để dịch nhanh liên tục');
        }
        return TranslationError('Gemini quá tải (429): $msg');
      default:
        return TranslationError('Gemini lỗi tạm thời ($status): $msg');
    }
  }

  static const List<String> _excluded = [
    'embedding', 'image', 'tts', 'live', 'audio', 'aqa', 'robotics', 'computer-use', 'translate', 'vision', 'veo',
    'imagen', 'learnlm', 'nano-banana',
  ];

  @override
  Future<List<ModelInfo>> listModels() async {
    final items = <ModelInfo>[];
    String? page;
    for (var round = 0; round < 5; round++) {
      final q = page == null ? '' : '&pageToken=${Uri.encodeQueryComponent(page)}';
      final json = await getJson(Uri.parse('https://generativelanguage.googleapis.com/v1beta/models?pageSize=1000$q'));
      for (final m in (json['models'] as List?) ?? const []) {
        if (m is! Map) continue;
        final name = '${m['name']}';
        final id = name.startsWith('models/') ? name.substring(7) : name;
        final methods = m['supportedGenerationMethods'];
        if (!id.startsWith('gemini-') || _excluded.any(id.contains)) continue;
        if (methods is List && !methods.contains('generateContent')) continue;
        items.add(ModelInfo(id, '${m['displayName'] ?? id}', recommended: id.contains('flash-lite')));
      }
      page = json['nextPageToken'] as String?;
      if (page == null || page.isEmpty) break;
    }
    // Mới trước (tên lớn hơn), model nhanh lên đầu
    items.sort((a, b) => a.recommended == b.recommended ? b.id.compareTo(a.id) : (a.recommended ? -1 : 1));
    return items;
  }
}

/// Hãng dịch có thể chọn. 'soniox' = Soniox dịch thẳng từ giọng nói (không qua model chữ) – chỉ làm model chính.
const List<String> translationProviders = ['soniox', 'anthropic', 'openai', 'gemini'];

/// Hãng dùng model chữ (gọi qua [createTranslator]).
const List<String> textModelProviders = ['anthropic', 'openai', 'gemini'];

/// Model gợi sẵn khi đổi hãng.
const Map<String, String> suggestedModels = {
  'anthropic': 'claude-haiku-5-5',
  'openai': 'gpt-6-luna',
  'gemini': 'gemini-3.5-flash-lite',
};

/// Tên hãng trong thông báo.
String providerName(String provider) => switch (provider) {
      'soniox' => 'Soniox',
      'openai' => 'OpenAI',
      'gemini' => 'Google (Gemini)',
      _ => 'Anthropic',
    };

ModelTranslator createTranslator(String provider, String apiKey, String model, {String thinkingMode = 'default'}) =>
    switch (provider) {
      'openai' => OpenAITranslator(apiKey, model),
      'gemini' => GeminiTranslator(apiKey, model, thinkingMode: thinkingMode),
      _ => AnthropicTranslator(apiKey, model, thinkingMode: thinkingMode),
    };
