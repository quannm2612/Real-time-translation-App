// BẢN 5.33: bản dịch bị cắt / con số lệch được dịch lại một lần trước khi đọc; vẫn còn đáng ngờ thì tai nghe chỉ đọc
// câu báo xem màn hình, không đọc nội dung có thể sai.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:kovi_talk/pipeline/caption.dart';
import 'package:kovi_talk/pipeline/host_pipeline.dart';
import 'package:kovi_talk/settings/app_settings.dart';
import 'package:kovi_talk/translation/model_translators.dart';
import 'package:kovi_talk/translation/translation_router.dart';
import 'package:test/test.dart';
import 'package:translator_core/translator_core.dart';

import 'link_session_sim_test.dart' as sim show FakeNative, connectedPair, native, tmp;
import 'soniox_resilience_test.dart' show waitFor;
import 'stt_translation_test.dart' show FakeStt;

/// Model giả: trả lần lượt các bản dịch cho trước (bản cuối lặp lại), có thể đánh dấu bị cắt.
class Scripted implements ModelTranslator {
  final List<(String, bool)> replies;
  int calls = 0;
  Scripted(this.replies);
  @override
  String get provider => 'fake';
  @override
  String get model => 'fake';
  @override
  String get displayName => 'fake';
  @override
  void close() {}
  @override
  Future<List<ModelInfo>> listModels() async => const [];
  @override
  TranslationCall start(String userMessage, {void Function(String text)? onPartial}) {
    final (text, cut) = replies[calls < replies.length ? calls : replies.length - 1];
    calls++;
    return TranslationCall(
        Future.value(), Future.value(TranslationOutput(text: text, latencyMs: 1, truncated: cut)), () {});
  }
}

void main() {
  group('HostPipeline dịch lại trước khi đọc', () {
    late Map<String, FakeStt> stt;
    late List<String> events;
    late List<Caption> finals;

    HostPipeline make(ModelTranslator primary, {ModelTranslator? fallback}) {
      stt = {'host': FakeStt(), 'guest': FakeStt()};
      events = [];
      finals = [];
      return HostPipeline(
        settings: AppSettings(),
        onCaption: (c) {
          if (c.isFinal) finals.add(c);
        },
        onLive: (a, b) {},
        onChanged: () {},
        onEvent: events.add,
        sttFactory: (speaker, _) => stt[speaker]!,
        routerOverride: TranslationRouter(primary: primary, fallback: fallback, retryDelay: Duration.zero),
      );
    }

    void say(String who, String text) {
      stt[who]!.say(text, who == 'host' ? 'vi' : 'ko');
      stt[who]!.end();
    }

    test('con số lệch → model dự phòng dịch lại, câu cuối không còn cờ', () async {
      final p = make(Scripted([('Có 20 người', false)]), fallback: Scripted([('Có 2 người', false)]))..start();
      say('guest', '2명이에요');
      await waitFor(() => finals.isNotEmpty);
      expect(finals.single.translatedText, 'Có 2 người');
      expect(finals.single.doubtful, isFalse);
      expect(events, contains('Dịch lại một câu (con số không khớp)'));
      await p.stop();
    });

    test('bị cắt → dịch lại; lần sau vẫn bị cắt thì giữ chữ, gắn cờ, tai nghe đọc câu báo', () async {
      final model = Scripted([('Ngày mai không được giao hàng', true)]);
      final p = make(model)..start();
      say('guest', '내일 품질 검사 전에는 배송하면 안 돼요');
      await waitFor(() => finals.isNotEmpty);
      final c = finals.single;
      expect(model.calls, 2);
      expect(c.translatedText, 'Ngày mai không được giao hàng');
      expect(c.flags, contains('truncated'));
      expect(c.spokenText, doubtNotice['vi']);
      await p.stop();
    });

    test('tiếng câu báo lọt vào micro người nghe → coi là tiếng vọng, không dịch', () async {
      final p = make(Scripted([('Có 20 người', false)]))..start();
      say('guest', '2명이에요');
      await waitFor(() => finals.isNotEmpty);
      final flagged = finals.single;
      expect(flagged.flags, contains('number_mismatch'));
      p.notePlayback('host', playing: true, captionId: flagged.id);
      say('host', doubtNotice['vi']!);
      await waitFor(() => finals.length == 2);
      expect(finals.last.ignored, isTrue);
      expect(finals.last.ignoreReason, 'echo');
      await p.stop();
    });
  });

  group('hai máy: tai nghe không đọc nội dung đáng ngờ', () {
    setUp(() {
      sim.tmp = Directory.systemTemp.createTempSync('kovi_v533');
      sim.native = sim.FakeNative(sim.tmp.path);
      FakePlatform.reset();
      FakePlatform.methodHandlers['kovi/native'] = sim.native.handle;
    });
    tearDown(() {
      try {
        sim.tmp.deleteSync(recursive: true);
      } catch (_) {}
    });

    Caption cap(String id, String speaker, String text, List<String> flags) {
      final now = DateTime.now().millisecondsSinceEpoch;
      return Caption(
        id: id,
        order: id.hashCode,
        speaker: speaker,
        sourceLang: speaker == 'host' ? 'vi' : 'ko',
        sourceText: 'câu $id',
        speechEndMs: now - 1000,
        targetLang: speaker == 'host' ? 'ko' : 'vi',
        translatedText: text,
        isFinal: true,
        translatedMs: now,
        flags: flags,
      );
    }

    test('máy khách: con số lệch → chỉ đọc câu báo tiếng Hàn', () async {
      final (host, guest) = await sim.connectedPair();
      host.pipeline!.onCaption(cap('a', 'host', '20명이에요', ['number_mismatch']));
      await waitFor(() => sim.native.spoken.contains(doubtNotice['ko']));
      expect(sim.native.spoken, isNot(contains('20명이에요')));
      await guest.stop();
      await host.stop();
    });

    test('máy chủ: bản dịch bị cắt → chỉ đọc câu báo tiếng Việt', () async {
      final (host, guest) = await sim.connectedPair();
      host.pipeline!.onCaption(cap('c', 'guest', 'Ngày mai không được giao hàng', ['truncated']));
      await waitFor(() => sim.native.spoken.contains(doubtNotice['vi']));
      expect(sim.native.spoken, isNot(contains('Ngày mai không được giao hàng')));
      await guest.stop();
      await host.stop();
    });
  });
}
