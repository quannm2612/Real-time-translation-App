class FlutterSecureStorage {
  const FlutterSecureStorage();
  static final Map<String, String> store = {};
  Future<String?> read({required String key}) async => store[key];
  Future<void> write({required String key, String? value}) async { if (value != null) store[key] = value; }
}
