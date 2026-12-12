class SharedPreferences {
  static final Map<String, Object> store = {};
  static Future<SharedPreferences> getInstance() async => SharedPreferences();
  String? getString(String k) => store[k] as String?;
  bool? getBool(String k) => store[k] as bool?;
  int? getInt(String k) => store[k] as int?;
  double? getDouble(String k) => store[k] as double?;
  Future<bool> setString(String k, String v) async { store[k] = v; return true; }
  Future<bool> setBool(String k, bool v) async { store[k] = v; return true; }
  Future<bool> setInt(String k, int v) async { store[k] = v; return true; }
  Future<bool> setDouble(String k, double v) async { store[k] = v; return true; }
  Future<bool> remove(String k) async { store.remove(k); return true; }
}
