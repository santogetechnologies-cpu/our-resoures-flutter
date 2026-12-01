// ignore_for_file: avoid_web_libraries_in_flutter
import 'dart:html' as html;
import 'package:supabase_flutter/supabase_flutter.dart';

/// Web-safe [LocalStorage] backed directly by browser `window.localStorage`
/// so hot-restarts or missing `shared_preferences_web` registrations never throw.
class SafeLocalStorage extends LocalStorage {
  final String persistSessionKey;

  SafeLocalStorage({required this.persistSessionKey});

  @override
  Future<void> initialize() async {}

  @override
  Future<bool> hasAccessToken() async {
    return html.window.localStorage.containsKey(persistSessionKey);
  }

  @override
  Future<String?> accessToken() async {
    return html.window.localStorage[persistSessionKey];
  }

  @override
  Future<void> removePersistedSession() async {
    html.window.localStorage.remove(persistSessionKey);
  }

  @override
  Future<void> persistSession(String persistSessionString) async {
    html.window.localStorage[persistSessionKey] = persistSessionString;
  }
}

/// Web-safe [GotrueAsyncStorage] backed directly by browser `window.localStorage`.
class SafeGotrueAsyncStorage extends GotrueAsyncStorage {
  @override
  Future<String?> getItem({required String key}) async {
    return html.window.localStorage[key];
  }

  @override
  Future<void> removeItem({required String key}) async {
    html.window.localStorage.remove(key);
  }

  @override
  Future<void> setItem({required String key, required String value}) async {
    html.window.localStorage[key] = value;
  }
}
