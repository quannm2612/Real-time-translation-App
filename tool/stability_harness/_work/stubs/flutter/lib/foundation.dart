// Stub tối thiểu của package:flutter/foundation.dart
class ChangeNotifier {
  final List<void Function()> _listeners = [];
  int notifyCount = 0;

  void addListener(void Function() l) => _listeners.add(l);
  void removeListener(void Function() l) => _listeners.remove(l);

  void notifyListeners() {
    notifyCount++;
    for (final l in List.of(_listeners)) {
      l();
    }
  }

  void dispose() => _listeners.clear();
}

const bool kDebugMode = true;
