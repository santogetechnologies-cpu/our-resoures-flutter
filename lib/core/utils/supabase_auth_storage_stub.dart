import 'package:supabase_flutter/supabase_flutter.dart';

/// Fallback in-memory [LocalStorage] for non-web platforms if native plugin
/// initialization is unavailable, delegating to [SharedPreferencesLocalStorage]
/// when possible.
class SafeLocalStorage extends LocalStorage {
  final String persistSessionKey;
  late final SharedPreferencesLocalStorage _delegate =
      SharedPreferencesLocalStorage(persistSessionKey: persistSessionKey);
  bool _useMemoryFallback = false;
  String? _memToken;

  SafeLocalStorage({required this.persistSessionKey});

  @override
  Future<void> initialize() async {
    try {
      await _delegate.initialize();
    } catch (_) {
      _useMemoryFallback = true;
    }
  }

  @override
  Future<bool> hasAccessToken() async {
    if (_useMemoryFallback) return _memToken != null;
    try {
      return await _delegate.hasAccessToken();
    } catch (_) {
      return _memToken != null;
    }
  }

  @override
  Future<String?> accessToken() async {
    if (_useMemoryFallback) return _memToken;
    try {
      return await _delegate.accessToken();
    } catch (_) {
      return _memToken;
    }
  }

  @override
  Future<void> removePersistedSession() async {
    _memToken = null;
    if (_useMemoryFallback) return;
    try {
      await _delegate.removePersistedSession();
    } catch (_) {}
  }

  @override
  Future<void> persistSession(String persistSessionString) async {
    _memToken = persistSessionString;
    if (_useMemoryFallback) return;
    try {
      await _delegate.persistSession(persistSessionString);
    } catch (_) {}
  }
}

/// Safe PKCE async storage with in-memory fallback.
class SafeGotrueAsyncStorage extends GotrueAsyncStorage {
  final SharedPreferencesGotrueAsyncStorage _delegate =
      SharedPreferencesGotrueAsyncStorage();
  final Map<String, String> _mem = {};

  @override
  Future<String?> getItem({required String key}) async {
    try {
      return await _delegate.getItem(key: key);
    } catch (_) {
      return _mem[key];
    }
  }

  @override
  Future<void> removeItem({required String key}) async {
    _mem.remove(key);
    try {
      await _delegate.removeItem(key: key);
    } catch (_) {}
  }

  @override
  Future<void> setItem({required String key, required String value}) async {
    _mem[key] = value;
    try {
      await _delegate.setItem(key: key, value: value);
    } catch (_) {}
  }
}
