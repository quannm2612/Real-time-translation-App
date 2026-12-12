// Đối chiếu bản Dart với bản Python trên hàng nghìn đầu vào.
// Dữ liệu sinh bởi tool/gen_parity_fixtures.py chạy trên code Python của bản Windows.
// Mỗi test gom hết các trường hợp khác nhau rồi in tối đa 15 ví dụ để dễ sửa.
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:translator_core/translator_core.dart';

final Map<String, dynamic> fx =
    jsonDecode(File('test/fixtures/parity.json').readAsStringSync()) as Map<String, dynamic>;

List<Map<String, dynamic>> _maps(Object? list) => (list as List).cast<Map<String, dynamic>>();

double _num(Object? v) {
  if (v == 'NaN') return double.nan;
  if (v == 'Infinity') return double.infinity;
  if (v == '-Infinity') return double.negativeInfinity;
  return (v as num).toDouble();
}

bool _same(double a, double b) => (a.isNaN && b.isNaN) || a == b;

List<double> _sortedValues(Set<double> values) {
  final normal = values.where((v) => !v.isNaN).toList()..sort();
  final nans = values.where((v) => v.isNaN).length;
  return [...normal, for (var i = 0; i < nans; i++) double.nan];
}

bool _sameList(List<double> a, List<double> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (!_same(a[i], b[i])) return false;
  }
  return true;
}

void _expectNoFailures(List<String> failures) {
  expect(
    failures,
    isEmpty,
    reason: '${failures.length} trường hợp khác bản Python, ví dụ:\n${failures.take(15).join('\n')}',
  );
}

String _show(Object? v) => jsonEncode(v);

SubtitleItem _itemFromJson(Map<String, dynamic> d) {
  List<(int, int)> highlights(Object? v) =>
      [for (final h in (v as List)) ((h as List)[0] as int, h[1] as int)];
  return SubtitleItem(
    sentenceId: d['sentence_id'] as String,
    order: d['order'] as int,
    streamId: d['stream_id'] as String,
    speaker: d['speaker'] as String,
    sourceLang: d['source_lang'] as String,
    targetLang: d['target_lang'] as String?,
    sourceText: d['source_text'] as String,
    translatedText: d['translated_text'] as String,
    latencyMs: _num(d['latency_ms']),
    timestamp: _num(d['timestamp']),
    flags: (d['flags'] as List).cast<String>().toList(),
    errorMessage: d['error_message'] as String?,
    isFinal: d['is_final'] as bool,
    speechEndTime: _num(d['speech_end_time']),
    totalLatencyMs: _num(d['total_latency_ms']),
    sourceHighlights: highlights(d['source_highlights']),
    targetHighlights: highlights(d['target_highlights']),
  );
}

void main() {
  // ------------------------------------------------------------------ NumberCheck
  group('NumberCheck giống Python', () {
    final nc = fx['number_check'] as Map<String, dynamic>;

    test('parseDigitLiteral', () {
      final failures = <String>[];
      for (final c in _maps(nc['literals'])) {
        final got = _sortedValues(
          parseDigitLiteral(c['literal'] as String, preferThousands: c['prefer_thousands'] as bool),
        );
        final expected = [for (final v in c['values'] as List) _num(v)];
        if (!_sameList(got, expected)) failures.add('${_show(c['literal'])}: $got ≠ $expected');
      }
      _expectNoFailures(failures);
    });

    test('extractNumbers', () {
      final failures = <String>[];
      for (final c in _maps(nc['extract'])) {
        final text = c['text'] as String;
        final got = extractNumbers(text, c['lang'] as String);
        final expected = _maps(c['mentions']);
        var ok = got.length == expected.length;
        for (var i = 0; ok && i < got.length; i++) {
          final e = expected[i];
          ok = got[i].text == e['text'] &&
              got[i].start == e['start'] &&
              got[i].end == e['end'] &&
              _sameList(_sortedValues(got[i].values), [for (final v in e['values'] as List) _num(v)]);
        }
        if (!ok) failures.add('${c['lang']} ${_show(text)}: $got ≠ ${_show(expected)}');
      }
      _expectNoFailures(failures);
    });

    test('checkNumbers', () {
      final failures = <String>[];
      for (final c in _maps(nc['check'])) {
        final r = checkNumbers(
          c['source'] as String,
          c['source_lang'] as String,
          c['target'] as String,
          c['target_lang'] as String,
        );
        final got = {
          'ok': r.ok,
          'missing': [for (final m in r.missingInTarget) m.text],
          'unmatched': [for (final m in r.unmatchedTarget) m.text],
          'missing_pos': [for (final m in r.missingInTarget) [m.start, m.end]],
          'unmatched_pos': [for (final m in r.unmatchedTarget) [m.start, m.end]],
          'reason': r.reason,
        };
        final expected = {
          for (final k in ['ok', 'missing', 'unmatched', 'missing_pos', 'unmatched_pos', 'reason']) k: c[k],
        };
        if (_show(got) != _show(expected)) {
          failures.add('${_show(c['source'])} → ${_show(c['target'])}: ${_show(got)} ≠ ${_show(expected)}');
        }
      }
      _expectNoFailures(failures);
    });
  });

  // ------------------------------------------------------------------ SegmentBuilder
  test('SegmentBuilder giống Python (chạy lại từng kịch bản)', () {
    final failures = <String>[];
    var caseNo = 0;
    for (final c in _maps(fx['segment_builder'])) {
      caseNo++;
      final cfg = c['config'] as Map<String, dynamic>;
      final sb = SegmentBuilder(
        language: cfg['language'] as String,
        silenceThresholdMs: cfg['silence_threshold_ms'] as num,
        maxSentenceDurationS: _num(cfg['max_sentence_duration_s']),
        abandonTimeoutS: _num(cfg['abandon_timeout_s']),
        minWordsForEndpoint: cfg['min_words_for_endpoint'] as int,
        streamId: cfg['stream_id'] as String,
        speaker: cfg['speaker'] as String,
        finalizeOnSttEndpoint: cfg['finalize_on_stt_endpoint'] as bool,
      );
      var opNo = 0;
      for (final op in _maps(c['ops'])) {
        opNo++;
        CompletedSentence? res;
        switch (op['op'] as String) {
          case 'add':
            res = sb.addToken(
              SttToken(
                text: op['text'] as String,
                isFinal: op['is_final'] as bool,
                isEndpoint: op['is_endpoint'] as bool,
                language: op['language'] as String?,
              ),
              currentTime: _num(op['time']),
            );
          case 'check':
            res = sb.checkSilenceTimeout(currentTime: _num(op['time']));
          case 'flush':
            res = sb.flush(currentTime: _num(op['time']));
          case 'apply_config':
            final mds = op['max_sentence_duration_s'];
            final ats = op['abandon_timeout_s'];
            sb.applyConfig(
              silenceThresholdMs: op['silence_threshold_ms'] as num?,
              maxSentenceDurationS: mds == null ? null : _num(mds),
              abandonTimeoutS: ats == null ? null : _num(ats),
              minWordsForEndpoint: op['min_words_for_endpoint'] as int?,
              finalizeOnSttEndpoint: op['finalize_on_stt_endpoint'] as bool?,
            );
          case 'reset':
            sb.reset();
        }
        final got = <String, Object?>{
          'result': res == null
              ? null
              : {
                  'sentence_id': res.sentenceId,
                  'index': res.index,
                  'text': res.text,
                  'word_count': res.wordCount,
                  'duration_s': res.durationS,
                  'timestamp': res.timestamp,
                  'is_fallback_split': res.isFallbackSplit,
                  'language': res.language,
                  'stream_id': res.streamId,
                  'speaker': res.speaker,
                  'speech_end_time': res.speechEndTime,
                },
          'state': sb.state.value,
          'current_text': sb.currentText,
          'word_count': sb.wordCount,
          'current_language': sb.currentLanguage(),
        };
        final expected = {
          for (final k in ['result', 'state', 'current_text', 'word_count', 'current_language']) k: op[k],
        };
        // So sánh số thực theo giá trị (JSON có thể ghi 3 hoặc 3.0)
        if (_show(_normalizeNums(got)) != _show(_normalizeNums(expected))) {
          failures.add('Kịch bản $caseNo, bước $opNo (${_show(op['op'])} ${_show(op['text'])}):\n'
              '  Dart:   ${_show(got)}\n  Python: ${_show(expected)}');
          break; // các bước sau của kịch bản này sẽ lệch theo
        }
      }
    }
    _expectNoFailures(failures);
  });

  // ------------------------------------------------------------------ Glossary
  group('Glossary giống Python', () {
    final g = fx['glossary'] as Map<String, dynamic>;

    test('đọc file, cảnh báo, sttTerms, findInText', () {
      final failures = <String>[];
      var fileNo = 0;
      for (final c in _maps(g['files'])) {
        fileNo++;
        final bytes = base64Decode(c['bytes_b64'] as String);
        final (glossary, warnings) = parseGlossaryBytes(bytes);
        final got = <String, Object?>{
          'entries': [for (final e in glossary.entries) [e.ko, e.vi, e.note, e.line]],
          'warnings': warnings,
          'stt_terms': {
            for (final key in ['ko', 'vi', 'ko+vi', 'vi+ko']) key: glossary.sttTerms(key.split('+')),
          },
          'find_ko': [
            for (final q in (c['find_ko'] as List))
              [(q as List)[0], [for (final e in glossary.findInText(q[0] as String, 'ko')) glossary.entries.indexOf(e)]],
          ],
          'find_vi': [
            for (final q in (c['find_vi'] as List))
              [(q as List)[0], [for (final e in glossary.findInText(q[0] as String, 'vi')) glossary.entries.indexOf(e)]],
          ],
        };
        final expected = {for (final k in ['entries', 'warnings', 'stt_terms', 'find_ko', 'find_vi']) k: c[k]};
        if (_show(got) != _show(expected)) {
          final content = utf8.decode(bytes, allowMalformed: true);
          final preview = content.length > 300 ? '${content.substring(0, 300)}…' : content;
          failures.add('File $fileNo ${_show(preview)}:\n  Dart:   ${_show(got)}\n  Python: ${_show(expected)}');
        }
      }
      _expectNoFailures(failures);
    });

    test('chuẩn hóa từ khóa', () {
      final failures = <String>[];
      for (final c in _maps(g['normalize'])) {
        final text = c['text'] as String;
        final got = [normalizeTerm(text, 'ko'), normalizeTerm(text, 'vi'), wordString(text)];
        final expected = [c['ko'], c['vi'], c['words']];
        if (_show(got) != _show(expected)) failures.add('${_show(text)}: ${_show(got)} ≠ ${_show(expected)}');
      }
      _expectNoFailures(failures);
    });
  });

  // ------------------------------------------------------------------ Prompt
  test('Prompt dịch giống Python từng chữ', () {
    final p = fx['prompt'] as Map<String, dynamic>;
    expect(systemPrompt, equals(p['system_prompt']));
    final failures = <String>[];
    for (final c in _maps(p['user_messages'])) {
      final entries = [
        for (final e in c['entries'] as List)
          GlossaryEntry((e as List)[0] as String, e[1] as String, note: e[2] as String),
      ];
      final got = buildUserMessage(
        c['text'] as String,
        c['source'] as String,
        c['target'] as String,
        glossaryEntries: entries,
        koreanRegister: c['register'] as String,
        isIncomplete: c['incomplete'] as bool,
      );
      if (got != c['expected']) failures.add('${_show(c)}\n  Dart: ${_show(got)}');
    }
    _expectNoFailures(failures);
  });

  // ------------------------------------------------------------------ Biên bản
  group('Biên bản hội thoại giống Python', () {
    final tr = fx['transcript'] as Map<String, dynamic>;

    test('dòng .jsonl', () {
      final failures = <String>[];
      for (final c in _maps(tr['records'])) {
        final item = _itemFromJson(c['item'] as Map<String, dynamic>);
        final got = TranscriptLogger.formatRecord(item, toDateTime: utcDateTime);
        if (got != c['line']) failures.add('Dart:   $got\nPython: ${c['line']}');
      }
      _expectNoFailures(failures);
    });

    test('file .md', () {
      final failures = <String>[];
      for (final c in _maps(tr['markdowns'])) {
        setUiLanguage(c['ui_language'] as String);
        final items = [for (final d in _maps(c['items'])) _itemFromJson(d)];
        final got = TranscriptLogger.renderMarkdown(items, _num(c['session_started']), toDateTime: utcDateTime);
        if (got != c['markdown']) failures.add('Dart:\n$got\nPython:\n${c['markdown']}');
      }
      setUiLanguage('vi');
      _expectNoFailures(failures);
    });
  });

  // ------------------------------------------------------------------ Hàm mô phỏng Python
  group('Hàm mô phỏng Python', () {
    final h = fx['py_helpers'] as Map<String, dynamic>;

    test('repr(float)', () {
      final failures = <String>[];
      for (final c in (h['floats'] as List)) {
        final v = _num((c as List)[0]);
        final got = pyFloatRepr(v);
        if (got != c[1]) failures.add('$v: Dart "$got" ≠ Python "${c[1]}"');
      }
      _expectNoFailures(failures);
    });

    test('json.dumps(chuỗi)', () {
      final failures = <String>[];
      for (final c in (h['json_strings'] as List)) {
        final got = pyJsonString((c as List)[0] as String);
        if (got != c[1]) failures.add('${_show(c[0])}: Dart $got ≠ Python ${c[1]}');
      }
      _expectNoFailures(failures);
    });

    test('isalnum / isspace / lower trong các khối chữ dùng tới', () {
      final alnum = (h['alnum'] as List).cast<int>().toSet();
      final space = (h['space'] as List).cast<int>().toSet();
      final lower = {for (final e in (h['lower'] as List)) (e as List)[0] as int: e[1] as String};
      final failures = <String>[];
      for (final b in (h['unicode_blocks'] as List)) {
        final start = (b as List)[0] as int;
        final end = b[1] as int;
        for (var cp = start; cp <= end; cp++) {
          final hex = 'U+${cp.toRadixString(16).toUpperCase().padLeft(4, '0')}';
          if (isPyAlnum(cp) != alnum.contains(cp)) failures.add('$hex isalnum: Python ${alnum.contains(cp)}');
          if (isPyWhitespace(cp) != space.contains(cp)) failures.add('$hex isspace: Python ${space.contains(cp)}');
          final ch = String.fromCharCode(cp);
          final expectedLower = lower[cp] ?? ch;
          if (pyLower(ch) != expectedLower) {
            failures.add('$hex lower: Dart ${_show(pyLower(ch))} ≠ Python ${_show(expectedLower)}');
          }
        }
      }
      _expectNoFailures(failures);
    });

    test('split / strip / rstrip', () {
      final failures = <String>[];
      for (final c in (h['split'] as List)) {
        final s = (c as List)[0] as String;
        final got = [pySplit(s), pyStrip(s), pyRstrip(s)];
        final expected = [c[1], c[2], c[3]];
        if (_show(got) != _show(expected)) failures.add('${_show(s)}: ${_show(got)} ≠ ${_show(expected)}');
      }
      _expectNoFailures(failures);
    });
  });
}

/// Đổi mọi số nguyên trong cấu trúc JSON thành số thực để 3 và 3.0 so bằng nhau,
/// trừ các trường vốn là số nguyên (index, word_count) — chúng vẫn được so bằng giá trị.
Object? _normalizeNums(Object? v) {
  if (v is Map) return {for (final e in v.entries) e.key: _normalizeNums(e.value)};
  if (v is List) return [for (final x in v) _normalizeNums(x)];
  if (v is num) return v.toDouble();
  return v;
}
