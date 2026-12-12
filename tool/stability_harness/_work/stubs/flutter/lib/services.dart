// Stub tối thiểu của package:flutter/services.dart để chạy LinkSession bằng Dart thuần trong test.
// Kênh Flutter ↔ Kotlin được thay bằng FakePlatform (test tự đóng vai phần Android).
import 'dart:async';

class PlatformException implements Exception {
  final String code;
  final String? message;
  final Object? details;
  PlatformException({required this.code, this.message, this.details});
  @override
  String toString() => 'PlatformException($code, $message)';
}

class MissingPluginException implements Exception {
  final String? message;
  MissingPluginException([this.message]);
}

typedef FakeMethodHandler = FutureOr<Object?> Function(String method, Object? args);

class FakePlatform {
  static final Map<String, FakeMethodHandler> methodHandlers = {};
  static final Map<String, StreamController<Object?>> _events = {};
  static final List<String> calls = [];

  static StreamController<Object?> events(String channel) =>
      _events.putIfAbsent(channel, () => StreamController<Object?>.broadcast(sync: true));

  static void emit(String channel, Object? value) => events(channel).add(value);

  static void reset() {
    methodHandlers.clear();
    calls.clear();
  }
}

class MethodChannel {
  final String name;
  const MethodChannel(this.name);

  Future<T?> invokeMethod<T>(String method, [Object? arguments]) async {
    FakePlatform.calls.add(method);
    final h = FakePlatform.methodHandlers[name];
    if (h == null) throw MissingPluginException('No handler for $name');
    final r = await h(method, arguments);
    return r as T?;
  }
}

class EventChannel {
  final String name;
  const EventChannel(this.name);

  Stream<dynamic> receiveBroadcastStream([Object? arguments]) => FakePlatform.events(name).stream;
}
