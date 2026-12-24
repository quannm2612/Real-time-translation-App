// Stub tối thiểu của package:flutter/widgets.dart (vòng đời app)
enum AppLifecycleState { detached, resumed, inactive, hidden, paused }

mixin WidgetsBindingObserver {
  void didChangeAppLifecycleState(AppLifecycleState state) {}
  void didChangePlatformBrightness() {}
}

class WidgetsBinding {
  WidgetsBinding._();
  static final WidgetsBinding instance = WidgetsBinding._();
  final List<WidgetsBindingObserver> observers = [];
  void addObserver(WidgetsBindingObserver o) => observers.add(o);
  bool removeObserver(WidgetsBindingObserver o) => observers.remove(o);
}
