// HAI MÁY THẬT (hai máy ảo): một máy chạy phiên MÁY CHỦ thật, máy kia chạy phiên MÁY KHÁCH thật – đầy đủ micro,
// loa, giọng đọc, dịch vụ chạy nền, Wi-Fi, kết nối TCP giữa hai máy, nhận dạng (Soniox giả trên máy tính, đi
// qua mạng thật của máy ảo) và dịch (model giả, chậm như thật). Script pair_test.sh trên máy tính điều khiển và
// "phá" từ bên ngoài (mất Wi-Fi, đổi mạng, cuộc gọi, pin yếu, nóng máy, khóa màn hình, Android tắt app…).
//
// Vai trò đọc từ files/role.txt (host | guest). Máy khách đọc mã QR từ files/pairing.txt (đổi nội dung = quét lại).
// Lệnh từ máy tính: files/cmd.txt, mỗi dòng "<số> <lệnh>" (pause, resume, flap, restart, quit).
// In ra logcat: PAIR|QR|<mã>, PAIR|STAT|<vai>|k=v|k=v…, PAIR|EVENT|…, PAIR|CMD|<lệnh>|xong
import 'dart:async';
import 'dart:io';

import 'package:kovi_talk/link/link_session.dart';
import 'package:kovi_talk/link/protocol.dart';
import 'package:kovi_talk/native/native_bridge.dart';
import 'package:kovi_talk/settings/app_settings.dart';
import 'package:kovi_talk/stt/soniox.dart';
import 'package:kovi_talk/translation/model_translators.dart';
import 'package:kovi_talk/translation/translation_router.dart';
import 'package:translator_core/translator_core.dart' show TranslationError, TranslationOutput;

void _p(String line) {
  // ignore: avoid_print
  print('PAIR|$line');
}

/// Model dịch giả: chữ đầu sau 300 ms, xong sau 600 ms (giống Claude Haiku trên 4G).
class _SlowTranslator implements ModelTranslator {
  @override
  String get provider => 'anthropic';
  @override
  String get model => 'gia';
  @override
  String get displayName => 'Giả';

  @override
  TranslationCall start(String userMessage, {void Function(String text)? onPartial}) {
    final first = Completer<void>();
    final done = Completer<TranslationOutput>();
    var aborted = false;
    final toKorean = userMessage.contains('Korean') || userMessage.contains('tiếng Hàn') || userMessage.contains('ko');
    final text = toKorean ? '<dich>번역된 문장이에요</dich>' : '<dich>câu đã dịch</dich>';
    Timer(const Duration(milliseconds: 300), () {
      if (aborted) return;
      first.complete();
      onPartial?.call(text.substring(0, 12));
      Timer(const Duration(milliseconds: 300), () {
        if (!aborted && !done.isCompleted) done.complete(TranslationOutput(text: text, latencyMs: 600));
      });
    });
    unawaited(first.future.catchError((Object _) {}));
    unawaited(done.future.then((_) {}, onError: (Object _) {}));
    return TranslationCall(first.future, done.future, () {
      aborted = true;
      final e = TranslationError('Đã hủy');
      if (!first.isCompleted) first.completeError(e);
      if (!done.isCompleted) done.completeError(e);
    });
  }

  @override
  Future<List<ModelInfo>> listModels() async => const [];
  @override
  void close() {}
}

Future<String> _read(String dir, String name) async {
  try {
    return (await File('$dir/$name').readAsString()).trim();
  } catch (_) {
    return '';
  }
}

AppSettings _hostSettings() => AppSettings(
      linkMode: 'tether',
      tetherSsid: 'KoviTest',
      tetherPassword: 'matkhau123',
      keepScreenOn: true,
      speakWithoutHeadset: true,
      autoSleepMin: 0,
    );

Future<void> runPair() async {
  final dir = await NativeBridge.appDir();
  var role = '';
  for (var i = 0; i < 60 && role.isEmpty; i++) {
    role = await _read(dir, 'role.txt');
    if (role.isEmpty) await Future<void>.delayed(const Duration(milliseconds: 500));
  }
  _p('ROLE|$role');
  const url = String.fromEnvironment('NET_URL', defaultValue: 'ws://10.0.2.2:8765');
  LinkSession.debugSttFactory = (speaker, own) => SonioxStream(
        apiKey: 'k',
        label: speaker,
        url: url,
        startRequest: buildSonioxStartRequest(languageHints: [own, 'en']),
      );
  LinkSession.debugRouterFactory = () => TranslationRouter(primary: _SlowTranslator());

  LinkSession? s;
  var lastCmd = 0;
  var pairing = '';
  var quit = false;

  Future<void> startHost() async {
    final h = LinkSession.host(_hostSettings());
    s = h;
    await h.start();
    _p('QR|${h.pairing?.toQr() ?? ''}');
  }

  Future<void> guestPairingChanged(String qr) async {
    final info = PairingInfo.fromQr(qr);
    if (info == null) {
      _p('EVENT|mã QR hỏng');
      return;
    }
    final g = s;
    // Máy chủ đã kết thúc phiên → máy khách cũng đã kết thúc (như app thật: về màn hình đầu, quét mã mới)
    if (g == null || g.endedByPeer) {
      final n = LinkSession.guest(info);
      s = n;
      await n.start();
      _p('EVENT|máy khách bắt đầu');
    } else {
      await g.rejoin(info);
      _p('EVENT|máy khách quét lại mã');
    }
  }

  if (role == 'host') await startHost();

  // Ảnh chụp trạng thái mỗi 2 giây
  final statTimer = Timer.periodic(const Duration(seconds: 2), (_) {
    final x = s;
    if (x == null) {
      _p('STAT|$role|session=none');
      return;
    }
    final p = x.pipeline;
    _p([
      'STAT',
      role,
      'connected=${x.connected}',
      'state=${x.state}',
      'rtt=${x.rttMs ?? -1}',
      'sentAudio=${x.sentAudio}',
      'recvAudio=${x.receivedAudio.received}',
      'lost=${x.receivedAudio.lost}',
      'reconnects=${x.reconnects}',
      'stalls=${x.stallResets}',
      'captions=${x.captions.length}',
      'lastOrder=${x.captions.isEmpty ? 0 : x.captions.last.order}',
      'translated=${x.captions.where((c) => c.isFinal && c.translatedText.isNotEmpty).length}',
      'paused=${x.paused}',
      'alerts=${x.errorAlerter.alerts}',
      'ended=${x.endedByPeer}',
      'mic=${x.route.running}',
      'notices=${x.notices.keys.join(',')}',
      'local=${x.localStatus.keys.join(',')}',
      if (p != null) ...[
        'stt=${p.sttStatus['host']}/${p.sttStatus['guest']}',
        'handovers=${p.sonioxHandovers}',
        'weak=${p.weakSignal}',
        'low=${[for (final sp in ['host', 'guest']) p.streamOf(sp)?.stt].whereType<SonioxStream>().where((s) => s.lowBandwidth).length}',
        'lag=${[for (final sp in ['host', 'guest']) p.streamOf(sp)?.stt].whereType<SonioxStream>().fold<int>(0, (m, s) => s.lagMs > m ? s.lagMs : m)}',
        'lowSwitches=${[for (final sp in ['host', 'guest']) p.streamOf(sp)?.stt].whereType<SonioxStream>().fold<int>(0, (m, s) => m + s.lowBandwidthSwitches)}',
        'net=${x.networkType}',
        'netChanges=${x.networkChanges}',
        'internet=${p.internetOk}',
        'battery=${x.health.level}',
        'lowBattery=${x.health.lowBattery}',
        'hot=${x.health.hot}',
      ],
    ].join('|'));
  });

  while (!quit) {
    await Future<void>.delayed(const Duration(milliseconds: 500));
    if (role == 'guest') {
      final qr = await _read(dir, 'pairing.txt');
      if (qr.isNotEmpty && qr != pairing) {
        pairing = qr;
        await guestPairingChanged(qr);
      }
    }
    final lines = (await _read(dir, 'cmd.txt')).split('\n');
    for (final line in lines) {
      final parts = line.trim().split(' ');
      final n = int.tryParse(parts.first);
      if (n == null || n <= lastCmd || parts.length < 2) continue;
      lastCmd = n;
      final cmd = parts[1];
      final x = s;
      try {
        switch (cmd) {
          case 'pause':
            await x?.setPaused(true);
          case 'resume':
            await x?.setPaused(false);
          case 'flap':
            // Bấm Tạm dừng / Tiếp tục dồn dập như người lỡ tay, kết thúc ở "đang chạy"
            for (var i = 0; i < 8; i++) {
              unawaited(x?.setPaused(i.isEven));
              await Future<void>.delayed(Duration(milliseconds: 40 * (i % 3)));
            }
            await x?.setPaused(false);
          case 'restart':
            // Kết thúc rồi bắt đầu lại ngay nhiều lần (có lần kết thúc giữa lúc đang khởi động)
            for (var i = 0; i < 4; i++) {
              final old = s;
              await old?.stop();
              final n = role == 'host' ? LinkSession.host(_hostSettings()) : null;
              if (n == null) break;
              s = n;
              final starting = n.start();
              await Future<void>.delayed(Duration(milliseconds: 150 * i));
              if (i < 3) {
                await n.stop();
                await starting;
              } else {
                await starting;
              }
            }
            if (role == 'host') _p('QR|${s?.pairing?.toQr() ?? ''}');
          case 'end':
            // Bấm Kết thúc (không bắt đầu lại)
            await x?.stop();
          case 'start':
            // Bắt đầu phiên mới sau khi đã kết thúc (máy chủ: mã QR mới)
            await x?.stop();
            if (role == 'host') await startHost();
          case 'quit':
            quit = true;
        }
        _p('CMD|$cmd|xong');
      } catch (e) {
        _p('CMD|$cmd|LỖI $e');
      }
    }
  }
  statTimer.cancel();
  await s?.stop();
  _p('DONE');
}
