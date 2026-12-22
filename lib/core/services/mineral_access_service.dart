import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../utils/supabase_auth_storage.dart';

/// Descriptor for each of the 11 restricted strategic minerals.
class RestrictedMineralOption {
  final String mineralKey;
  final String nameEn;
  final String nameAr;

  const RestrictedMineralOption({
    required this.mineralKey,
    required this.nameEn,
    required this.nameAr,
  });

  String get displayLabel => MineralAccessService.formatMineralLabel(
        nameAr: nameAr,
        nameEn: nameEn,
      );
}

/// Tracks all mineral authorization, multi-mineral request submission,
/// server-side passkey verification, persistent session revalidation,
/// and admin management operations against Supabase.
class MineralAccessService {
  MineralAccessService._();
  static final MineralAccessService instance = MineralAccessService._();

  SupabaseClient get _client => Supabase.instance.client;
  final SafeGotrueAsyncStorage _kvStorage = SafeGotrueAsyncStorage();
  static const String _persistedCredentialsKey =
      'alamri_mineral_customer_passkeys_v1';
  static const String _deviceIdStorageKey = 'alamri_device_identity_v1';
  static const String _persistedSessionsKey =
      'alamri_active_mineral_sessions_v1';

  /// Ordered list of the 11 restricted minerals for UI checkbox rendering.
  static const List<RestrictedMineralOption> restrictedMineralOptions = [
    RestrictedMineralOption(
        mineralKey: 'Gold', nameEn: 'Gold', nameAr: 'الذهب'),
    RestrictedMineralOption(
        mineralKey: 'Limestone', nameEn: 'Limestone', nameAr: 'الحجر الجيري'),
    RestrictedMineralOption(
        mineralKey: 'Zinc', nameEn: 'Zinc', nameAr: 'الزنك'),
    RestrictedMineralOption(
        mineralKey: 'Copper', nameEn: 'Copper', nameAr: 'النحاس'),
    RestrictedMineralOption(
        mineralKey: 'Marble', nameEn: 'Marble', nameAr: 'الرخام'),
    RestrictedMineralOption(
        mineralKey: 'Bauxite', nameEn: 'Bauxite', nameAr: 'البوكسيت'),
    RestrictedMineralOption(
        mineralKey: 'Phosphate', nameEn: 'Phosphate', nameAr: 'الفوسفات'),
    RestrictedMineralOption(
        mineralKey: 'Sandstone', nameEn: 'Sandstone', nameAr: 'الحجر الرملي'),
    RestrictedMineralOption(
        mineralKey: 'SilicaSand',
        nameEn: 'Silica Sand',
        nameAr: 'رمل السيليكا'),
    RestrictedMineralOption(
        mineralKey: 'Aluminium', nameEn: 'Aluminum', nameAr: 'الألومنيوم'),
    RestrictedMineralOption(
        mineralKey: 'Uranium', nameEn: 'Uranium', nameAr: 'اليورانيوم'),
  ];

  /// The 11 restricted mineral keys matching [MaterialsScreen] and Supabase seed.
  static const Set<String> defaultRestrictedMinerals = {
    'Gold',
    'Limestone',
    'Zinc',
    'Copper',
    'Marble',
    'Bauxite',
    'Phosphate',
    'Sandstone',
    'SilicaSand',
    'Aluminium',
    'Uranium',
  };

  static final RegExp emailRegex = RegExp(
    r'^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$',
  );

  static bool isValidPhoneNumber(String raw) {
    final clean = raw.trim();
    if (clean.isEmpty || !RegExp(r'^\+?[0-9\s\-()]{8,20}$').hasMatch(clean)) {
      return false;
    }
    final digits = clean.replaceAll(RegExp(r'\D'), '');
    return digits.length >= 8 && digits.length <= 15;
  }

  /// Validates that [raw] looks like an issued mineral access passkey
  /// (e.g. `ALM-9826-SW56-KPGU`), rejecting empty, whitespace, or placeholder text.
  static bool isValidPasskeyFormat(String raw) {
    final clean = raw.trim().toUpperCase();
    if (clean.isEmpty || clean == 'ALM-XXXX-XXXX-XXXX') return false;
    return RegExp(r'^ALM-[A-Z0-9]{4}-[A-Z0-9]{4}-[A-Z0-9]{4}$')
            .hasMatch(clean) ||
        RegExp(r'^[A-Z0-9]{3,}(?:-[A-Z0-9]{3,})+$').hasMatch(clean);
  }

  /// Formats mineral names consistently as `Arabic (English)`.
  static String formatMineralLabel({
    required String nameAr,
    required String nameEn,
  }) {
    final ar = nameAr.trim();
    final rawEn = nameEn.trim();
    final en = rawEn == 'SilicaSand' ? 'Silica Sand' : rawEn;
    if (ar.isEmpty) return en;
    if (en.isEmpty || ar == en) return ar;
    return '$ar ($en)';
  }

  /// Resolves the `Arabic (English)` display label for a restricted mineral key.
  static String formatMineralKeyFallback(String mineralKey) {
    for (final opt in restrictedMineralOptions) {
      if (opt.mineralKey == mineralKey) {
        return opt.displayLabel;
      }
    }
    return mineralKey;
  }

  Set<String> _restrictedKeys = Set<String>.from(defaultRestrictedMinerals);
  final Map<String, UnlockedMineralSession> _unlockedSessions = {};
  bool _hasRestoredPersisted = false;

  // Opaque server-issued passkey session tokens scoped strictly per approved mineral
  // (kept in memory; never stores plaintext passkeys or hashes in browser storage).
  final Map<String, String> _sessionTokensByMineral = {};
  final Map<String, DateTime> _sessionExpiresByMineral = {};
  String? _deviceId;
  String? _activeSessionToken;
  String? _activePasskeyHint;
  String? _activeVerifiedPasskey;
  DateTime? _activeSessionExpiresAt;
  Set<String> _activeSessionMinerals = {};

  bool get hasActivePasskeySession =>
      _sessionTokensByMineral.isNotEmpty || _activeSessionToken != null;
  String? get activeSessionToken => _activeSessionToken;
  String? get activePasskeyHint => _activePasskeyHint;
  String? get activeVerifiedPasskey => _activeVerifiedPasskey;
  DateTime? get activeSessionExpiresAt => _activeSessionExpiresAt;
  Set<String> get activeSessionMinerals =>
      Set<String>.unmodifiable(_activeSessionMinerals);

  String? sessionTokenForMineral(String mineralKey) {
    final key = mineralKey.trim();
    final exp = _sessionExpiresByMineral[key];
    if (exp != null && exp.isBefore(DateTime.now().toUtc())) {
      clearGuestAccessSession(mineralKey: key);
      return null;
    }
    return _sessionTokensByMineral[key];
  }

  void clearGuestAccessSession({String? mineralKey}) {
    if (mineralKey != null && mineralKey.trim().isNotEmpty) {
      final key = mineralKey.trim();
      final removedToken = _sessionTokensByMineral.remove(key);
      _sessionExpiresByMineral.remove(key);
      if (removedToken != null) {
        final expiredOrMatchingKeys = _sessionTokensByMineral.entries
            .where((e) => e.value == removedToken)
            .map((e) => e.key)
            .toList();
        for (final k in expiredOrMatchingKeys) {
          _sessionTokensByMineral.remove(k);
          _sessionExpiresByMineral.remove(k);
        }
      }
      _activeSessionMinerals = _sessionTokensByMineral.keys.toSet();
      if (_sessionTokensByMineral.isEmpty ||
          _activeSessionToken == removedToken) {
        _activeSessionToken = _sessionTokensByMineral.values.isNotEmpty
            ? _sessionTokensByMineral.values.last
            : null;
        if (_activeSessionToken == null) {
          _activePasskeyHint = null;
          _activeVerifiedPasskey = null;
          _activeSessionExpiresAt = null;
        }
      }
      unawaited(_persistSessions());
      return;
    }
    _sessionTokensByMineral.clear();
    _sessionExpiresByMineral.clear();
    _activeSessionToken = null;
    _activePasskeyHint = null;
    _activeVerifiedPasskey = null;
    _activeSessionExpiresAt = null;
    _activeSessionMinerals = {};
    unawaited(_persistSessions());
  }

  Future<String> _getOrCreateDeviceId() async {
    if (_deviceId != null && _deviceId!.length >= 16) {
      return _deviceId!;
    }
    try {
      final saved = await _kvStorage.getItem(key: _deviceIdStorageKey);
      if (saved != null && saved.trim().length >= 16) {
        _deviceId = saved.trim();
        return _deviceId!;
      }
    } catch (_) {}

    final rng = Random.secure();
    final bytes = List<int>.generate(32, (_) => rng.nextInt(256));
    final generated =
        bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    _deviceId = generated;
    try {
      await _kvStorage.setItem(key: _deviceIdStorageKey, value: generated);
    } catch (_) {}
    return generated;
  }

  Future<void> _persistSessions() async {
    try {
      if (_sessionTokensByMineral.isEmpty) {
        await _kvStorage.removeItem(key: _persistedSessionsKey);
        return;
      }
      final expiresMap = <String, String>{
        for (final entry in _sessionExpiresByMineral.entries)
          entry.key: entry.value.toIso8601String(),
      };
      final payload = jsonEncode({
        'tokens': _sessionTokensByMineral,
        'expiresMap': expiresMap,
        'activeToken': _activeSessionToken,
        'hint': _activePasskeyHint,
        'expiresAt': _activeSessionExpiresAt?.toIso8601String(),
      });
      await _kvStorage.setItem(key: _persistedSessionsKey, value: payload);
    } catch (_) {}
  }

  bool isRestricted(String mineralKey) {
    return _restrictedKeys.contains(mineralKey);
  }

  bool isSessionUnlockedLocally(String mineralKey) {
    final session = _unlockedSessions[mineralKey];
    if (session == null) return false;
    if (session.expiresAt.isBefore(DateTime.now().toUtc())) {
      _unlockedSessions.remove(mineralKey);
      return false;
    }
    return true;
  }

  Set<String> get unlockedMineralKeys {
    final now = DateTime.now().toUtc();
    _unlockedSessions.removeWhere((_, s) => s.expiresAt.isBefore(now));
    return Set<String>.from(_unlockedSessions.keys);
  }

  UnlockedMineralSession? getUnlockedSession(String mineralKey) =>
      _unlockedSessions[mineralKey];

  /// Syncs the restricted flag from Supabase `public.minerals` while always
  /// keeping [defaultRestrictedMinerals] enforced if offline or unmigrated.
  Future<Set<String>> syncRestrictedMinerals() async {
    try {
      final rows = await _client
          .from('minerals')
          .select('mineral_key, is_restricted')
          .eq('is_restricted', true);

      final fetched = <String>{};
      for (final row in rows) {
        final key = row['mineral_key']?.toString();
        if (key != null && key.isNotEmpty) {
          fetched.add(key);
        }
      }
      if (fetched.isNotEmpty) {
        _restrictedKeys = {...defaultRestrictedMinerals, ...fetched};
      }
    } catch (e) {
      debugPrint('MineralAccessService.syncRestrictedMinerals fallback: $e');
    }
    return _restrictedKeys;
  }

  // ---------------------------------------------------------------------------
  // Passkey Browser-Storage Purge (Passkeys are NEVER stored in browser storage)
  // ---------------------------------------------------------------------------

  /// Purges any legacy locally cached passkeys from browser storage.
  /// All passkey verification and authorization persistence live exclusively
  /// on the Supabase backend.
  Future<void> restoreAndValidatePersistedAccess({bool force = false}) async {
    if (_hasRestoredPersisted && !force) return;
    _hasRestoredPersisted = true;
    _unlockedSessions.clear();
    try {
      await _kvStorage.removeItem(key: _persistedCredentialsKey);
    } catch (_) {}
    await _getOrCreateDeviceId();
    try {
      final raw = await _kvStorage.getItem(key: _persistedSessionsKey);
      if (raw != null && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          final nowUtc = DateTime.now().toUtc();
          final fallbackExpiresAt = DateTime.tryParse(
            decoded['expiresAt']?.toString() ?? '',
          );
          final expiresMap = decoded['expiresMap'];
          final parsedExpires = <String, DateTime>{};
          if (expiresMap is Map) {
            expiresMap.forEach((k, v) {
              final dt = DateTime.tryParse(v?.toString() ?? '');
              if (dt != null) parsedExpires[k.toString().trim()] = dt;
            });
          }

          final tokens = decoded['tokens'];
          if (tokens is Map) {
            tokens.forEach((k, v) {
              final mk = k.toString().trim();
              final tok = v?.toString().trim() ?? '';
              final mkExp = parsedExpires[mk] ?? fallbackExpiresAt;
              final expired = mkExp != null && mkExp.isBefore(nowUtc);
              if (mk.isNotEmpty && tok.isNotEmpty && !expired) {
                _sessionTokensByMineral[mk] = tok;
                if (mkExp != null) {
                  _sessionExpiresByMineral[mk] = mkExp;
                }
              }
            });
          }
          if (_sessionTokensByMineral.isEmpty) {
            await _kvStorage.removeItem(key: _persistedSessionsKey);
            return;
          }
          _activeSessionToken = decoded['activeToken']?.toString();
          _activePasskeyHint = decoded['hint']?.toString();
          _activeSessionExpiresAt = fallbackExpiresAt;
          _activeSessionMinerals = _sessionTokensByMineral.keys.toSet();
        }
      }
    } catch (_) {}
  }

  Future<Map<String, dynamic>> _invokeNotifications(
    Map<String, dynamic> body,
  ) async {
    final res = await _client.functions.invoke(
      'alamri-notifications',
      body: body,
    );
    final raw = res.data;
    if (raw is Map) {
      return Map<String, dynamic>.from(raw);
    }
    return const {
      'success': false,
      'message': 'Unexpected Edge Function response.'
    };
  }

  Future<UnlockedMineralSession?> revalidateSessionAccess(
    String mineralKey,
  ) async {
    return _unlockedSessions[mineralKey];
  }

  // ---------------------------------------------------------------------------
  // Customer Request & Multi-Mineral Passkey Verification
  // ---------------------------------------------------------------------------

  /// Submits a single request containing customer email + one or more selected minerals.
  Future<AccessRequestSubmitResult> submitAccessRequest({
    required String email,
    required List<String> mineralKeys,
  }) async {
    final cleanEmail = email.trim();
    if (cleanEmail.isEmpty) {
      return const AccessRequestSubmitResult(
        success: false,
        code: 'EMAIL_REQUIRED',
        message: 'Email address is required.',
      );
    }
    if (!emailRegex.hasMatch(cleanEmail)) {
      return const AccessRequestSubmitResult(
        success: false,
        code: 'INVALID_EMAIL',
        message: 'Please enter a valid email address.',
      );
    }

    final cleanKeys = mineralKeys
        .map((k) => k.trim())
        .where((k) => k.isNotEmpty)
        .toSet()
        .toList();

    if (cleanKeys.isEmpty) {
      return const AccessRequestSubmitResult(
        success: false,
        code: 'MINERALS_REQUIRED',
        message: 'Please select at least one mineral to request access.',
      );
    }

    try {
      final response = await _client.rpc(
        'submit_mineral_access_request',
        params: {
          'p_email': cleanEmail,
          'p_mineral_keys': cleanKeys,
        },
      );

      final data = Map<String, dynamic>.from(response as Map);
      final returnedKeys = (data['mineral_keys'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          cleanKeys;

      return AccessRequestSubmitResult(
        success: data['success'] == true,
        code: data['code']?.toString() ?? 'UNKNOWN',
        message: data['message']?.toString() ?? '',
        requestId: data['request_id']?.toString(),
        status: data['status']?.toString(),
        mineralKeys: returnedKeys,
      );
    } on PostgrestException catch (e) {
      return AccessRequestSubmitResult(
        success: false,
        code: e.code ?? 'POSTGREST_ERROR',
        message: _friendlyBackendError(e),
      );
    } catch (e) {
      return AccessRequestSubmitResult(
        success: false,
        code: 'NETWORK_ERROR',
        message: 'Unable to submit request right now: $e',
      );
    }
  }

  /// Checks the customer's own latest request status for their email.
  Future<CustomerRequestStatus?> checkCustomerRequestStatus({
    required String email,
    String? mineralKey,
  }) async {
    final cleanEmail = email.trim();
    if (cleanEmail.isEmpty || !emailRegex.hasMatch(cleanEmail)) return null;

    try {
      final response = await _client.rpc(
        'get_customer_request_status',
        params: {
          'p_email': cleanEmail,
          if (mineralKey != null && mineralKey.isNotEmpty)
            'p_mineral_key': mineralKey,
        },
      );
      final data = Map<String, dynamic>.from(response as Map);
      if (data['found'] != true) return null;
      final minerals = (data['mineral_keys'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          const <String>[];
      return CustomerRequestStatus(
        requestId: data['request_id']?.toString() ?? '',
        status: data['status']?.toString() ?? 'Pending',
        mineralKeys: minerals,
        requestedAt: DateTime.tryParse(data['requested_at']?.toString() ?? ''),
        reviewedAt: DateTime.tryParse(data['reviewed_at']?.toString() ?? ''),
        rejectionReason: data['rejection_reason']?.toString(),
        hasActivePasskey: data['has_active_passkey'] == true,
      );
    } catch (e) {
      debugPrint('checkCustomerRequestStatus error: $e');
      return null;
    }
  }

  /// Verifies email + passkey server-side and unlocks ONLY the minerals
  /// approved in that request. Unselected minerals stay locked.
  Future<MultiMineralUnlockResult> verifyAndUnlockMinerals({
    required String email,
    required String passkey,
    bool persistCredential = true,
  }) async {
    final cleanEmail = email.trim();
    final cleanKey = passkey.trim();

    if (cleanEmail.isEmpty) {
      return const MultiMineralUnlockResult(
        valid: false,
        code: 'EMAIL_REQUIRED',
        message: 'Please enter your email address.',
      );
    }
    if (!emailRegex.hasMatch(cleanEmail)) {
      return const MultiMineralUnlockResult(
        valid: false,
        code: 'INVALID_EMAIL',
        message: 'Please enter a valid email address.',
      );
    }
    if (cleanKey.isEmpty) {
      return const MultiMineralUnlockResult(
        valid: false,
        code: 'PASSKEY_REQUIRED',
        message: 'Please enter your passkey.',
      );
    }

    try {
      final response = await _client.rpc(
        'verify_and_unlock_minerals',
        params: {
          'p_email': cleanEmail,
          'p_passkey': cleanKey,
        },
      );

      final data = Map<String, dynamic>.from(response as Map);
      final valid = data['valid'] == true;

      if (!valid) {
        _unlockedSessions.removeWhere(
          (_, s) => s.passkey.toUpperCase() == cleanKey.toUpperCase(),
        );
        return MultiMineralUnlockResult(
          valid: false,
          code: data['code']?.toString() ?? 'INVALID_PASSKEY',
          message: data['message']?.toString() ?? 'Invalid or expired passkey.',
        );
      }

      final expiresAt =
          DateTime.tryParse(data['expires_at']?.toString() ?? '') ??
              DateTime.now().toUtc().add(const Duration(hours: 1));
      final customerEmail = data['customer_email']?.toString() ?? cleanEmail;
      final mineralsList = (data['minerals'] as List<dynamic>?) ?? const [];

      final unlocked = <UnlockedMineralSession>[];
      for (final raw in mineralsList) {
        final m = Map<String, dynamic>.from(raw as Map);
        final key = m['mineral_key']?.toString() ?? '';
        if (key.isEmpty) continue;
        final session = UnlockedMineralSession(
          mineralKey: key,
          passkey: cleanKey,
          customerEmail: customerEmail,
          expiresAt: expiresAt,
          nameEn: m['name_en']?.toString() ?? key,
          nameAr: m['name_ar']?.toString() ?? key,
          buttonLabelAr: m['button_label_ar']?.toString() ?? key,
          description: m['description']?.toString() ?? '',
          photoAsset: m['photo_asset']?.toString() ?? '',
          iconAsset: m['icon_asset']?.toString() ?? '',
        );
        _unlockedSessions[key] = session;
        unlocked.add(session);
      }

      return MultiMineralUnlockResult(
        valid: true,
        code: 'AUTHORIZED',
        message: data['message']?.toString() ?? 'Access granted.',
        unlockedMinerals: unlocked,
      );
    } on PostgrestException catch (e) {
      return MultiMineralUnlockResult(
        valid: false,
        code: e.code ?? 'POSTGREST_ERROR',
        message: _friendlyBackendError(e),
      );
    } catch (e) {
      return MultiMineralUnlockResult(
        valid: false,
        code: 'NETWORK_ERROR',
        message: 'Unable to verify passkey right now: $e',
      );
    }
  }

  // ---------------------------------------------------------------------------
  // Admin Auth & Dashboard API
  // ---------------------------------------------------------------------------

  User? get currentUser => _client.auth.currentUser;

  Future<bool> isCurrentUserAdmin({bool rethrowBackendError = false}) async {
    if (_client.auth.currentUser == null) return false;
    try {
      final result = await _client.rpc('is_admin');
      return result == true;
    } on PostgrestException catch (e) {
      debugPrint('isCurrentUserAdmin error: $e');
      if (rethrowBackendError) rethrow;
      return false;
    } catch (e) {
      debugPrint('isCurrentUserAdmin error: $e');
      return false;
    }
  }

  Future<AdminSignInResult> signInAdmin({
    required String email,
    required String password,
  }) async {
    final cleanEmail = email.trim();
    if (cleanEmail.isEmpty || password.isEmpty) {
      return const AdminSignInResult(
        success: false,
        message: 'Email and password are required.',
      );
    }

    try {
      await _client.auth.signInWithPassword(
        email: cleanEmail,
        password: password,
      );

      final isAdmin = await isCurrentUserAdmin(rethrowBackendError: true);
      if (!isAdmin) {
        try {
          await _client.auth.signOut();
        } catch (_) {}
        return const AdminSignInResult(
          success: false,
          message:
              'Access denied: This account is not registered in public.admin_users. Add it via Supabase SQL Editor.',
        );
      }

      return const AdminSignInResult(success: true, message: 'Signed in.');
    } on AuthException catch (e) {
      return AdminSignInResult(success: false, message: e.message);
    } on PostgrestException catch (e) {
      try {
        await _client.auth.signOut();
      } catch (_) {}
      return AdminSignInResult(
        success: false,
        message: _friendlyBackendError(e),
      );
    } catch (e) {
      return AdminSignInResult(success: false, message: e.toString());
    }
  }

  Future<void> signOutAdmin() async {
    try {
      await _client.auth.signOut();
    } catch (_) {}
  }

  Future<AdminDashboardSnapshot> fetchAdminDashboardData() async {
    final isAdmin = await isCurrentUserAdmin();
    if (!isAdmin) {
      throw StateError('Unauthorized: Administrator privileges required.');
    }

    final mineralsRows = await _client
        .from('minerals')
        .select(
            'mineral_key, name_en, name_ar, button_label_ar, is_restricted, sort_order')
        .order('sort_order', ascending: true);

    List<LocationAccessRequestRecord> locationRequests = const [];
    List<LocationAccessLogRecord> locationLogs = const [];
    List<EmailNotificationLogRecord> emailLogs = const [];
    bool locationSchemaMissing = false;
    try {
      List<dynamic> locReqRows;
      try {
        locReqRows = await _client
            .from('mineral_location_access_requests')
            .select(
              'id, user_id, user_name, user_email, mobile_number, mineral_key, requested_minerals, location_key, location_name, region, request_notes, status, admin_response, requested_at, reviewed_at, reviewed_by, requires_passkey, passkey_id, passkey_verified_at, consolidated_into_id',
            )
            .order('requested_at', ascending: false);
      } on PostgrestException catch (colErr) {
        final colMsg = colErr.message.toLowerCase();
        if (colErr.code == '42703' ||
            colErr.code == 'PGRST204' ||
            colMsg.contains('requested_minerals') ||
            colMsg.contains('consolidated_into_id')) {
          locReqRows = await _client
              .from('mineral_location_access_requests')
              .select(
                'id, user_id, user_name, user_email, mobile_number, mineral_key, location_key, location_name, region, request_notes, status, admin_response, requested_at, reviewed_at, reviewed_by, requires_passkey, passkey_id, passkey_verified_at',
              )
              .order('requested_at', ascending: false);
        } else {
          rethrow;
        }
      }

      // Admin-only safe summary lookup for passkey hints/status/expiry (never passkey_hash)
      final passkeySummaryMap = <String, Map<String, dynamic>>{};
      try {
        final pkRows = await _client
            .from('mineral_passkeys')
            .select(
              'id, passkey_hint, status, issued_at, expires_at, activated_at, use_count',
            )
            .order('issued_at', ascending: false);
        for (final p in pkRows) {
          final m = Map<String, dynamic>.from(p);
          final id = m['id']?.toString() ?? '';
          if (id.isNotEmpty) passkeySummaryMap[id] = m;
        }
      } catch (e) {
        debugPrint('passkey summary lookup warning: $e');
      }

      locationRequests = locReqRows
          .where((r) => r['consolidated_into_id'] == null)
          .map((r) {
        final map = Map<String, dynamic>.from(r);
        final pkId = map['passkey_id']?.toString();
        if (pkId != null && passkeySummaryMap.containsKey(pkId)) {
          map['_passkey'] = passkeySummaryMap[pkId];
        }
        return LocationAccessRequestRecord.fromJson(map);
      }).toList();

      final locLogRows = await _client
          .from('mineral_location_access_logs')
          .select(
            'id, request_id, user_id, user_name, user_email, mineral_key, location_key, action, created_at',
          )
          .order('created_at', ascending: false)
          .limit(150);
      locationLogs = locLogRows
          .map((r) =>
              LocationAccessLogRecord.fromJson(Map<String, dynamic>.from(r)))
          .toList();
    } on PostgrestException catch (e) {
      if (e.code == 'PGRST205' ||
          e.code == '42P01' ||
          e.message.contains('Could not find the')) {
        locationSchemaMissing = true;
      } else {
        debugPrint('location access fetch warning: $e');
      }
    } catch (e) {
      debugPrint('location access fetch warning: $e');
    }

    try {
      final emailRows = await _client
          .from('email_notification_logs')
          .select(
            'id, event_type, idempotency_key, recipient_email, subject, related_user_id, related_request_id, status, provider_message_id, error_message, attempts, created_at, sent_at',
          )
          .order('created_at', ascending: false)
          .limit(150);
      emailLogs = emailRows
          .map((r) =>
              EmailNotificationLogRecord.fromJson(Map<String, dynamic>.from(r)))
          .toList();
    } catch (e) {
      debugPrint('email_notification_logs fetch warning: $e');
    }

    final mineralsMap = <String, MineralCatalogItem>{};
    for (final r in mineralsRows) {
      final item = MineralCatalogItem.fromJson(Map<String, dynamic>.from(r));
      mineralsMap[item.mineralKey] = item;
    }

    return AdminDashboardSnapshot(
      minerals: mineralsMap.values.toList(),
      requests: const [],
      passkeys: const [],
      locationRequests: locationRequests,
      locationLogs: locationLogs,
      locationSchemaMissing: locationSchemaMissing,
      emailLogs: emailLogs,
    );
  }

  int _realtimeChannelSeq = 0;

  RealtimeChannel subscribeToAdminUpdates(
    VoidCallback onChanged, {
    void Function(bool connected)? onStatusChange,
  }) {
    final seq = ++_realtimeChannelSeq;
    final channel = _client.channel('admin-location-access-live-$seq');
    channel
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'mineral_location_access_requests',
          callback: (_) => onChanged(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'mineral_location_access_logs',
          callback: (_) => onChanged(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'admin_users',
          callback: (_) => onChanged(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'email_notification_logs',
          callback: (_) => onChanged(),
        )
        .subscribe((status, error) {
      if (status == RealtimeSubscribeStatus.subscribed) {
        onStatusChange?.call(true);
      } else if (status == RealtimeSubscribeStatus.channelError ||
          status == RealtimeSubscribeStatus.timedOut ||
          status == RealtimeSubscribeStatus.closed) {
        onStatusChange?.call(false);
        if (error != null) {
          debugPrint('Admin realtime warning: $error');
        }
      }
    });
    return channel;
  }

  Future<void> unsubscribeChannel(RealtimeChannel? channel) async {
    if (channel != null) {
      try {
        await _client.removeChannel(channel);
      } catch (e) {
        debugPrint('unsubscribeChannel warning: $e');
      }
    }
  }

  Future<void> reviewRequest({
    required String requestId,
    required String action,
    String? notes,
    String? rejectionReason,
  }) async {
    final response = await _client.rpc(
      'admin_review_request',
      params: {
        'p_request_id': requestId,
        'p_action': action,
        'p_notes': notes,
        'p_rejection_reason': rejectionReason,
      },
    );
    final data = Map<String, dynamic>.from(response as Map);
    if (data['success'] != true) {
      throw Exception(
          data['message']?.toString() ?? 'Failed to update request.');
    }
  }

  Future<IssuedPasskeyResponse> issuePasskey({
    required String requestId,
    int expiresInDays = 30,
    DateTime? expiresAt,
    String? customPasskey,
  }) async {
    final response = await _client.rpc(
      'admin_issue_passkey',
      params: {
        'p_request_id': requestId,
        'p_expires_in_days': expiresInDays,
        if (expiresAt != null)
          'p_expires_at': expiresAt.toUtc().toIso8601String(),
        if (customPasskey != null && customPasskey.trim().isNotEmpty)
          'p_custom_passkey': customPasskey.trim(),
      },
    );
    final data = Map<String, dynamic>.from(response as Map);
    if (data['success'] != true) {
      throw Exception(
          data['message']?.toString() ?? 'Failed to issue passkey.');
    }
    final keys = (data['mineral_keys'] as List<dynamic>?)
            ?.map((e) => e.toString())
            .toList() ??
        const <String>[];
    return IssuedPasskeyResponse(
      passkeyId: data['passkey_id']?.toString() ?? '',
      plainPasskey: data['plain_passkey']?.toString() ?? '',
      passkeyHint: data['passkey_hint']?.toString() ?? '',
      mineralKeys: keys,
      customerEmail: data['customer_email']?.toString() ?? '',
      expiresAt: DateTime.parse(data['expires_at'].toString()),
    );
  }

  Future<void> revokePasskey({
    required String passkeyId,
    String? reason,
  }) async {
    final response = await _client.rpc(
      'admin_revoke_passkey',
      params: {
        'p_passkey_id': passkeyId,
        'p_reason': reason,
      },
    );
    final data = Map<String, dynamic>.from(response as Map);
    if (data['success'] != true) {
      throw Exception(
          data['message']?.toString() ?? 'Failed to revoke passkey.');
    }
  }

  Future<void> revokeRequestAccess({
    required String requestId,
    String? reason,
  }) async {
    final response = await _client.rpc(
      'admin_revoke_request_access',
      params: {
        'p_request_id': requestId,
        'p_reason': reason,
      },
    );
    final data = Map<String, dynamic>.from(response as Map);
    if (data['success'] != true) {
      throw Exception(
          data['message']?.toString() ?? 'Failed to revoke access.');
    }
  }

  // ---------------------------------------------------------------------------
  // 11 Minerals — No-Login Passkey Access Control & Exact Coordinate APIs
  // ---------------------------------------------------------------------------

  /// Checks whether the caller has backend authorization (Admin or verified
  /// passkey session) to open a restricted mineral and view its map markers.
  Future<MineralAccessGateResult> getMineralAccessGate(
    String mineralKey,
  ) async {
    try {
      await restoreAndValidatePersistedAccess();
      final deviceId = await _getOrCreateDeviceId();
      final token = sessionTokenForMineral(mineralKey);
      final response = await _client.rpc(
        'get_mineral_access_gate',
        params: {
          'p_mineral_key': mineralKey,
          if (token != null) 'p_session_token': token,
          'p_device_id': deviceId,
        },
      );
      final data = Map<String, dynamic>.from(response as Map);
      final status = data['status']?.toString() ?? 'PasskeyRequired';
      if (status == 'Revoked' || status == 'PasskeyExpired') {
        clearGuestAccessSession(mineralKey: mineralKey);
      }
      return MineralAccessGateResult.fromJson(data);
    } on PostgrestException catch (e) {
      final missing = e.code == 'PGRST202' ||
          e.code == 'PGRST205' ||
          e.code == '42883' ||
          e.message.contains('Could not find the');
      return MineralAccessGateResult(
        authorized: false,
        status: missing ? 'SchemaMissing' : 'Error',
        mineralKey: mineralKey,
        errorMessage: _friendlyBackendError(e),
      );
    } catch (e) {
      return MineralAccessGateResult(
        authorized: false,
        status: 'Error',
        mineralKey: mineralKey,
        errorMessage: e.toString(),
      );
    }
  }

  /// Queries server-side authorization for a restricted mineral location.
  /// Returns exact Latitude & Longitude ONLY for Admin or active passkey session.
  Future<LocationAccessCoordinateResult> getLocationAccessAndCoordinates(
    String locationKey, {
    String? mineralKey,
  }) async {
    final resolvedMineral = (mineralKey ?? '').trim().isNotEmpty
        ? mineralKey!.trim()
        : locationKey.split('_').first.trim();
    try {
      await restoreAndValidatePersistedAccess();
      final deviceId = await _getOrCreateDeviceId();
      final token = sessionTokenForMineral(resolvedMineral);
      final response = await _client.rpc(
        'get_location_access_and_coordinates',
        params: {
          'p_location_key': locationKey,
          if (token != null) 'p_session_token': token,
          'p_device_id': deviceId,
        },
      );
      final data = Map<String, dynamic>.from(response as Map);
      final authorized = data['authorized'] == true;
      final status = data['status']?.toString() ?? 'PasskeyRequired';
      if (!authorized && (status == 'Revoked' || status == 'PasskeyExpired')) {
        clearGuestAccessSession(mineralKey: resolvedMineral);
      }
      return LocationAccessCoordinateResult(
        authorized: authorized,
        status: status,
        locationKey: data['location_key']?.toString() ?? locationKey,
        requestId: data['request_id']?.toString(),
        requestedAt: DateTime.tryParse(data['requested_at']?.toString() ?? ''),
        reviewedAt: DateTime.tryParse(data['reviewed_at']?.toString() ?? ''),
        adminResponse: data['admin_response']?.toString(),
        passkeyRequired: data['passkey_required'] == true,
        passkeyHint: data['passkey_hint']?.toString(),
        passkeyExpiresAt:
            DateTime.tryParse(data['passkey_expires_at']?.toString() ?? ''),
        exactLatitude:
            authorized ? (data['exact_latitude'] as num?)?.toDouble() : null,
        exactLongitude:
            authorized ? (data['exact_longitude'] as num?)?.toDouble() : null,
      );
    } on PostgrestException catch (e) {
      final missing = e.code == 'PGRST202' ||
          e.code == 'PGRST205' ||
          e.code == '42883' ||
          e.message.contains('Could not find the');
      return LocationAccessCoordinateResult(
        authorized: false,
        status: missing ? 'SchemaMissing' : 'Error',
        locationKey: locationKey,
        errorMessage: _friendlyBackendError(e),
        schemaMissing: missing,
      );
    } catch (e) {
      return LocationAccessCoordinateResult(
        authorized: false,
        status: 'Error',
        locationKey: locationKey,
        errorMessage: e.toString(),
      );
    }
  }

  /// Submits a no-login 11 Minerals access request with Name, Phone Number, and
  /// Email Address, prevents duplicate pending requests, saves in Supabase,
  /// and notifies Administrators by email.
  Future<LocationAccessSubmitResult> submitGuestAccessRequest({
    required String fullName,
    required String phoneNumber,
    required String email,
    List<String>? mineralKeys,
    String? primaryLocationKey,
    String? notes,
  }) async {
    final cleanName = fullName.trim();
    final cleanPhone = phoneNumber.trim();
    final cleanEmail = email.trim().toLowerCase();
    final cleanNotes = (notes ?? '').trim();

    if (cleanName.length < 2) {
      return const LocationAccessSubmitResult(
        success: false,
        code: 'NAME_REQUIRED',
        status: 'Error',
        message: 'Full name is required (at least 2 characters).',
      );
    }
    if (!isValidPhoneNumber(cleanPhone)) {
      return const LocationAccessSubmitResult(
        success: false,
        code: 'INVALID_PHONE',
        status: 'Error',
        message: 'Please enter a valid phone number (8 to 15 digits).',
      );
    }
    if (cleanEmail.isEmpty || !emailRegex.hasMatch(cleanEmail)) {
      return const LocationAccessSubmitResult(
        success: false,
        code: 'INVALID_EMAIL',
        status: 'Error',
        message: 'Please enter a valid email address.',
      );
    }
    if (cleanNotes.isEmpty) {
      return const LocationAccessSubmitResult(
        success: false,
        code: 'NOTES_REQUIRED',
        status: 'Error',
        message: 'Purpose / request note is required.',
      );
    }

    final cleanKeys = (mineralKeys == null || mineralKeys.isEmpty)
        ? restrictedMineralOptions.map((e) => e.mineralKey).toList()
        : mineralKeys
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toSet()
            .toList();

    try {
      final data = await _invokeNotifications({
        'action': 'submit_guest_mineral_request',
        'full_name': cleanName,
        'phone_number': cleanPhone,
        'email': cleanEmail,
        'mineral_keys': cleanKeys,
        if (primaryLocationKey != null && primaryLocationKey.trim().isNotEmpty)
          'primary_location_key': primaryLocationKey.trim(),
        'notes': cleanNotes,
      });
      final returnedMinerals =
          ((data['requested_minerals'] ?? data['created_minerals']) as List<dynamic>?)
                  ?.map((e) => e.toString())
                  .where((e) => e.isNotEmpty)
                  .toList() ??
              cleanKeys;
      return LocationAccessSubmitResult(
        success: data['success'] == true,
        code: data['code']?.toString() ?? 'UNKNOWN',
        status: data['status']?.toString() ?? 'Pending',
        message: data['message']?.toString() ??
            'Your access request has been submitted successfully. You will receive an email after administrator approval.',
        requestId: data['request_id']?.toString(),
        requestedMinerals: returnedMinerals,
      );
    } catch (e) {
      try {
        final response = await _client.rpc(
          'submit_guest_mineral_access_request',
          params: {
            'p_full_name': cleanName,
            'p_phone_number': cleanPhone,
            'p_email': cleanEmail,
            'p_mineral_keys': cleanKeys,
            if (primaryLocationKey != null &&
                primaryLocationKey.trim().isNotEmpty)
              'p_primary_location_key': primaryLocationKey.trim(),
            'p_notes': cleanNotes,
          },
        );
        final data = Map<String, dynamic>.from(response as Map);
        final ok = data['success'] == true;
        if (ok) {
          final ids = (data['created_request_ids'] as List<dynamic>?)
                  ?.map((e) => e.toString())
                  .where((e) => e.isNotEmpty)
                  .toList() ??
              [if (data['request_id'] != null) data['request_id'].toString()];
          if (ids.isNotEmpty) {
            try {
              await _invokeNotifications({
                'action': 'notify_guest_mineral_request',
                'request_ids': ids,
              });
            } catch (_) {}
          }
        }
        final fallbackMinerals =
            ((data['requested_minerals'] ?? data['created_minerals']) as List<dynamic>?)
                    ?.map((e) => e.toString())
                    .where((e) => e.isNotEmpty)
                    .toList() ??
                cleanKeys;
        return LocationAccessSubmitResult(
          success: ok,
          code: data['code']?.toString() ?? 'UNKNOWN',
          status: data['status']?.toString() ?? 'Pending',
          message: data['message']?.toString() ?? '',
          requestId: data['request_id']?.toString(),
          requestedMinerals: fallbackMinerals,
        );
      } on PostgrestException catch (pe) {
        return LocationAccessSubmitResult(
          success: false,
          code: pe.code ?? 'POSTGREST_ERROR',
          status: 'Error',
          message: _friendlyBackendError(pe),
        );
      } catch (err2) {
        return LocationAccessSubmitResult(
          success: false,
          code: 'NETWORK_ERROR',
          status: 'Error',
          message: 'Unable to submit request right now: $err2',
        );
      }
    }
  }

  /// Verifies an Admin-issued passkey without customer login, establishing an
  /// active server-side session token that unlocks ONLY the authorized minerals
  /// linked to that passkey.
  Future<PasskeyVerificationResult> verifyGuestPasskey(
    String passkey, {
    String? expectedMineralKey,
  }) async {
    final cleanKey = passkey.trim();
    if (cleanKey.isEmpty) {
      return const PasskeyVerificationResult(
        valid: false,
        code: 'PASSKEY_REQUIRED',
        message: 'Please enter your access passkey.',
      );
    }
    final expectedClean = expectedMineralKey?.trim();
    try {
      final deviceId = await _getOrCreateDeviceId();
      final response = await _client.rpc(
        'verify_guest_passkey',
        params: {
          'p_passkey': cleanKey,
          if (expectedClean != null && expectedClean.isNotEmpty)
            'p_mineral_key': expectedClean,
          'p_device_id': deviceId,
        },
      );
      final data = Map<String, dynamic>.from(response as Map);
      final valid = data['valid'] == true;
      final code = data['code']?.toString() ?? 'INVALID_PASSKEY';
      final unlocked = (data['mineral_keys'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .where((e) => e.isNotEmpty)
              .toSet() ??
          {};
      final hint = data['passkey_hint']?.toString();
      final expiresAt = DateTime.tryParse(data['expires_at']?.toString() ?? '');

      if (valid) {
        if (expectedClean != null &&
            expectedClean.isNotEmpty &&
            !unlocked.contains(expectedClean)) {
          final allowedLabels =
              unlocked.map(formatMineralKeyFallback).join(', ');
          return PasskeyVerificationResult(
            valid: false,
            code: 'WRONG_MINERAL',
            message: allowedLabels.isNotEmpty
                ? 'This passkey is only authorized for $allowedLabels, not ${formatMineralKeyFallback(expectedClean)}.'
                : 'This passkey does not cover ${formatMineralKeyFallback(expectedClean)}.',
            passkeyHint: hint,
            expiresAt: expiresAt,
            unlockedCount: unlocked.length,
            unlockedMinerals: unlocked.toList(),
          );
        }

        final token = data['session_token']?.toString();
        if (token != null && token.isNotEmpty) {
          for (final mk in unlocked) {
            _sessionTokensByMineral[mk] = token;
            if (expiresAt != null) {
              _sessionExpiresByMineral[mk] = expiresAt;
            }
          }
          _activeSessionToken = token;
          _activePasskeyHint = hint;
          _activeVerifiedPasskey = cleanKey;
          _activeSessionExpiresAt = expiresAt;
          _activeSessionMinerals = _sessionTokensByMineral.keys.toSet();
          await _persistSessions();
        }
        return PasskeyVerificationResult(
          valid: true,
          code: code,
          message:
              data['message']?.toString() ?? 'Passkey verified successfully.',
          passkeyHint: hint,
          expiresAt: expiresAt,
          unlockedCount: unlocked.length,
          unlockedMinerals: unlocked.toList(),
        );
      }

      String errorMessage =
          data['message']?.toString() ?? 'Invalid or expired passkey.';
      if (code == 'WRONG_MINERAL' &&
          expectedClean != null &&
          expectedClean.isNotEmpty) {
        final allowedLabels = unlocked.map(formatMineralKeyFallback).join(', ');
        errorMessage = allowedLabels.isNotEmpty
            ? 'Invalid passkey for ${formatMineralKeyFallback(expectedClean)}. This passkey is only authorized for $allowedLabels.'
            : 'Invalid passkey for ${formatMineralKeyFallback(expectedClean)}.';
      }
      return PasskeyVerificationResult(
        valid: false,
        code: code,
        message: errorMessage,
        passkeyHint: hint,
        expiresAt: expiresAt,
        unlockedCount: 0,
        unlockedMinerals: const [],
      );
    } on PostgrestException catch (e) {
      return PasskeyVerificationResult(
        valid: false,
        code: e.code ?? 'POSTGREST_ERROR',
        message: _friendlyBackendError(e),
      );
    } catch (e) {
      return PasskeyVerificationResult(
        valid: false,
        code: 'NETWORK_ERROR',
        message: 'Unable to verify passkey right now: $e',
      );
    }
  }

  Future<AdminPasskeyApprovalResult> approveLocationRequestsWithPasskey({
    required List<String> requestIds,
    int expiresInDays = 30,
    DateTime? expiresAt,
    String? adminResponse,
    bool forceReissue = false,
  }) async {
    final data = await _invokeNotifications({
      'action': 'admin_approve_mineral_request',
      'request_ids': requestIds,
      'expires_in_days': expiresInDays,
      if (expiresAt != null) 'expires_at': expiresAt.toUtc().toIso8601String(),
      if (adminResponse != null && adminResponse.trim().isNotEmpty)
        'admin_response': adminResponse.trim(),
      if (forceReissue) 'force_reissue': true,
    });
    if (data['success'] != true) {
      throw Exception(
          data['message']?.toString() ?? 'Failed to approve location request.');
    }
    return AdminPasskeyApprovalResult(
      success: true,
      approvedCount:
          (data['approved_count'] as num?)?.toInt() ?? requestIds.length,
      passkeyHint: data['passkey_hint']?.toString(),
      expiresAt: DateTime.tryParse(data['expires_at']?.toString() ?? ''),
      emailSent: data['email_sent'] == true,
      emailError: data['email_error']?.toString(),
      duplicatePrevented: data['duplicate_prevented'] == true,
      message: data['message']?.toString() ?? 'Approved & passkey emailed.',
    );
  }

  Future<AdminActionResult> reviewLocationAccessRequest({
    required String requestId,
    required String action,
    String? adminResponse,
    int expiresInDays = 30,
    DateTime? expiresAt,
  }) async {
    if (action == 'Approve') {
      final res = await approveLocationRequestsWithPasskey(
        requestIds: [requestId],
        expiresInDays: expiresInDays,
        expiresAt: expiresAt,
        adminResponse: adminResponse,
      );
      return AdminActionResult(
        success: res.success,
        message: res.message,
        emailSent: res.emailSent,
        emailError: res.emailError,
        duplicatePrevented: res.duplicatePrevented,
      );
    }

    final data = await _invokeNotifications({
      'action': 'admin_reject_or_revoke_mineral_request',
      'request_id': requestId,
      'review_action': action, // 'Reject' or 'Revoke'
      if (adminResponse != null && adminResponse.trim().isNotEmpty)
        'admin_response': adminResponse.trim(),
    });
    if (data['success'] != true) {
      throw Exception(
          data['message']?.toString() ?? 'Failed to update location request.');
    }
    return AdminActionResult(
      success: true,
      message: data['message']?.toString() ?? 'Request updated.',
      emailSent: data['email_sent'] == true,
      emailError: data['email_error']?.toString(),
      duplicatePrevented: data['duplicate_prevented'] == true,
    );
  }

  Future<void> deleteLocationAccessRequest(String requestId) async {
    final response = await _client.rpc(
      'admin_delete_location_access_request',
      params: {'p_request_id': requestId},
    );
    final data = Map<String, dynamic>.from(response as Map);
    if (data['success'] != true) {
      throw Exception(
        data['message']?.toString() ?? 'Failed to delete location request.',
      );
    }
  }

  Future<({double latitude, double longitude})?> fetchExactCoordinatesForAdmin(
    String locationKey,
  ) async {
    if (!await isCurrentUserAdmin()) return null;
    try {
      final row = await _client
          .from('restricted_mineral_exact_coordinates')
          .select('exact_latitude, exact_longitude')
          .eq('location_key', locationKey)
          .maybeSingle();
      if (row == null) return null;
      return (
        latitude: (row['exact_latitude'] as num).toDouble(),
        longitude: (row['exact_longitude'] as num).toDouble(),
      );
    } catch (_) {
      return null;
    }
  }

  String _friendlyBackendError(PostgrestException e) {
    final msg = e.message;
    if (e.code == 'PGRST205' ||
        e.code == 'PGRST202' ||
        e.code == '42P01' ||
        msg.contains('Could not find the')) {
      return 'Supabase tables/functions are not updated yet. Run supabase/migrations/001 and 002 in your Supabase SQL Editor.';
    }
    return msg;
  }
}

// =============================================================================
// Data Models
// =============================================================================

class AccessRequestSubmitResult {
  final bool success;
  final String code;
  final String message;
  final String? requestId;
  final String? status;
  final List<String> mineralKeys;

  const AccessRequestSubmitResult({
    required this.success,
    required this.code,
    required this.message,
    this.requestId,
    this.status,
    this.mineralKeys = const [],
  });
}

class CustomerRequestStatus {
  final String requestId;
  final String status;
  final List<String> mineralKeys;
  final DateTime? requestedAt;
  final DateTime? reviewedAt;
  final String? rejectionReason;
  final bool hasActivePasskey;

  const CustomerRequestStatus({
    required this.requestId,
    required this.status,
    this.mineralKeys = const [],
    this.requestedAt,
    this.reviewedAt,
    this.rejectionReason,
    this.hasActivePasskey = false,
  });
}

class UnlockedMineralSession {
  final String mineralKey;
  final String passkey;
  final String customerEmail;
  final DateTime expiresAt;
  final String nameEn;
  final String nameAr;
  final String buttonLabelAr;
  final String description;
  final String photoAsset;
  final String iconAsset;

  const UnlockedMineralSession({
    required this.mineralKey,
    required this.passkey,
    required this.customerEmail,
    required this.expiresAt,
    required this.nameEn,
    required this.nameAr,
    required this.buttonLabelAr,
    required this.description,
    required this.photoAsset,
    required this.iconAsset,
  });

  String get displayLabel => MineralAccessService.formatMineralLabel(
        nameAr: buttonLabelAr.isNotEmpty ? buttonLabelAr : nameAr,
        nameEn: nameEn,
      );
}

class MultiMineralUnlockResult {
  final bool valid;
  final String code;
  final String message;
  final List<UnlockedMineralSession> unlockedMinerals;

  const MultiMineralUnlockResult({
    required this.valid,
    required this.code,
    required this.message,
    this.unlockedMinerals = const [],
  });
}

class AdminSignInResult {
  final bool success;
  final String message;

  const AdminSignInResult({required this.success, required this.message});
}

class MineralCatalogItem {
  final String mineralKey;
  final String nameEn;
  final String nameAr;
  final String buttonLabelAr;
  final bool isRestricted;
  final int sortOrder;

  const MineralCatalogItem({
    required this.mineralKey,
    required this.nameEn,
    required this.nameAr,
    required this.buttonLabelAr,
    required this.isRestricted,
    required this.sortOrder,
  });

  factory MineralCatalogItem.fromJson(Map<String, dynamic> json) {
    return MineralCatalogItem(
      mineralKey: json['mineral_key']?.toString() ?? '',
      nameEn: json['name_en']?.toString() ?? '',
      nameAr: json['name_ar']?.toString() ?? '',
      buttonLabelAr: json['button_label_ar']?.toString() ?? '',
      isRestricted: json['is_restricted'] == true,
      sortOrder: (json['sort_order'] as num?)?.toInt() ?? 0,
    );
  }

  String get displayLabel => MineralAccessService.formatMineralLabel(
        nameAr: buttonLabelAr.isNotEmpty ? buttonLabelAr : nameAr,
        nameEn: nameEn,
      );
}

class IssuedPasskeyRecord {
  final String id;
  final String requestId;
  final List<String> mineralKeys;
  final String customerEmail;
  final String passkeyHint;
  final String status;
  final DateTime issuedAt;
  final DateTime expiresAt;
  final DateTime? revokedAt;
  final String? revokeReason;
  final DateTime? lastUsedAt;
  final int useCount;

  const IssuedPasskeyRecord({
    required this.id,
    required this.requestId,
    required this.mineralKeys,
    required this.customerEmail,
    required this.passkeyHint,
    required this.status,
    required this.issuedAt,
    required this.expiresAt,
    this.revokedAt,
    this.revokeReason,
    this.lastUsedAt,
    required this.useCount,
  });

  bool get isEffectiveActive =>
      status == 'Active' && expiresAt.isAfter(DateTime.now().toUtc());

  String get effectiveStatus {
    if (status == 'Active' && !expiresAt.isAfter(DateTime.now().toUtc())) {
      return 'Expired';
    }
    return status;
  }

  factory IssuedPasskeyRecord.fromJson(
    Map<String, dynamic> json, {
    List<String> mineralKeys = const [],
  }) {
    return IssuedPasskeyRecord(
      id: json['id']?.toString() ?? '',
      requestId: json['request_id']?.toString() ?? '',
      mineralKeys: mineralKeys,
      customerEmail: json['customer_email']?.toString() ?? '',
      passkeyHint: json['passkey_hint']?.toString() ?? '••••',
      status: json['status']?.toString() ?? 'Active',
      issuedAt: DateTime.tryParse(json['issued_at']?.toString() ?? '') ??
          DateTime.now().toUtc(),
      expiresAt: DateTime.tryParse(json['expires_at']?.toString() ?? '') ??
          DateTime.now().toUtc(),
      revokedAt: DateTime.tryParse(json['revoked_at']?.toString() ?? ''),
      revokeReason: json['revoke_reason']?.toString(),
      lastUsedAt: DateTime.tryParse(json['last_used_at']?.toString() ?? ''),
      useCount: (json['use_count'] as num?)?.toInt() ?? 0,
    );
  }
}

class MineralAccessRequestRecord {
  final String id;
  final String customerEmail;
  final List<String> mineralKeys;
  final String status;
  final DateTime requestedAt;
  final DateTime? reviewedAt;
  final String? reviewedBy;
  final String? adminNotes;
  final String? rejectionReason;
  final List<IssuedPasskeyRecord> passkeys;

  const MineralAccessRequestRecord({
    required this.id,
    required this.customerEmail,
    required this.mineralKeys,
    required this.status,
    required this.requestedAt,
    this.reviewedAt,
    this.reviewedBy,
    this.adminNotes,
    this.rejectionReason,
    this.passkeys = const [],
  });

  IssuedPasskeyRecord? get activePasskey {
    for (final p in passkeys) {
      if (p.isEffectiveActive) return p;
    }
    return null;
  }

  factory MineralAccessRequestRecord.fromJson(
    Map<String, dynamic> json, {
    List<String> mineralKeys = const [],
    List<IssuedPasskeyRecord> passkeys = const [],
  }) {
    return MineralAccessRequestRecord(
      id: json['id']?.toString() ?? '',
      customerEmail: json['customer_email']?.toString() ?? '',
      mineralKeys: mineralKeys,
      status: json['status']?.toString() ?? 'Pending',
      requestedAt: DateTime.tryParse(json['requested_at']?.toString() ?? '') ??
          DateTime.now().toUtc(),
      reviewedAt: DateTime.tryParse(json['reviewed_at']?.toString() ?? ''),
      reviewedBy: json['reviewed_by']?.toString(),
      adminNotes: json['admin_notes']?.toString(),
      rejectionReason: json['rejection_reason']?.toString(),
      passkeys: passkeys,
    );
  }
}

class EmailNotificationLogRecord {
  final String id;
  final String eventType;
  final String recipientEmail;
  final String subject;
  final String status; // Pending, Sent, Failed
  final String? providerMessageId;
  final String? errorMessage;
  final int attempts;
  final DateTime createdAt;
  final DateTime? sentAt;

  const EmailNotificationLogRecord({
    required this.id,
    required this.eventType,
    required this.recipientEmail,
    required this.subject,
    required this.status,
    this.providerMessageId,
    this.errorMessage,
    this.attempts = 1,
    required this.createdAt,
    this.sentAt,
  });

  factory EmailNotificationLogRecord.fromJson(Map<String, dynamic> json) {
    return EmailNotificationLogRecord(
      id: json['id']?.toString() ?? '',
      eventType: json['event_type']?.toString() ?? '',
      recipientEmail: json['recipient_email']?.toString() ?? '',
      subject: json['subject']?.toString() ?? '',
      status: json['status']?.toString() ?? 'Pending',
      providerMessageId: json['provider_message_id']?.toString(),
      errorMessage: json['error_message']?.toString(),
      attempts: (json['attempts'] as num?)?.toInt() ?? 1,
      createdAt: DateTime.tryParse(json['created_at']?.toString() ?? '') ??
          DateTime.now().toUtc(),
      sentAt: DateTime.tryParse(json['sent_at']?.toString() ?? ''),
    );
  }
}

class AdminDashboardSnapshot {
  final List<MineralCatalogItem> minerals;
  final List<MineralAccessRequestRecord> requests;
  final List<IssuedPasskeyRecord> passkeys;
  final List<LocationAccessRequestRecord> locationRequests;
  final List<LocationAccessLogRecord> locationLogs;
  final bool locationSchemaMissing;
  final List<EmailNotificationLogRecord> emailLogs;

  const AdminDashboardSnapshot({
    required this.minerals,
    required this.requests,
    required this.passkeys,
    this.locationRequests = const [],
    this.locationLogs = const [],
    this.locationSchemaMissing = false,
    this.emailLogs = const [],
  });

  int get totalRequests => requests.length;
  int get pendingRequests =>
      requests.where((r) => r.status == 'Pending').length;
  int get approvedRequests =>
      requests.where((r) => r.status == 'Approved').length;
  int get rejectedRequests =>
      requests.where((r) => r.status == 'Rejected').length;
  int get activePasskeysCount =>
      passkeys.where((p) => p.isEffectiveActive).length;
  int get pendingLocationRequests =>
      locationRequests.where((r) => r.status == 'Pending').length;
  int get approvedLocationRequests =>
      locationRequests.where((r) => r.status == 'Approved').length;
  int get rejectedLocationRequests => locationRequests
      .where((r) => r.status == 'Rejected' || r.status == 'Revoked')
      .length;
  int get failedEmailLogsCount =>
      emailLogs.where((e) => e.status == 'Failed').length;
}

class PasskeyVerificationResult {
  final bool valid;
  final String code;
  final String message;
  final String? passkeyHint;
  final DateTime? expiresAt;
  final int unlockedCount;
  final List<String> unlockedMinerals;

  const PasskeyVerificationResult({
    required this.valid,
    required this.code,
    required this.message,
    this.passkeyHint,
    this.expiresAt,
    this.unlockedCount = 0,
    this.unlockedMinerals = const [],
  });
}

class MineralAccessGateResult {
  final bool authorized;
  final String status;
  final String mineralKey;
  final String? requestId;
  final bool passkeyRequired;
  final String? passkeyHint;
  final DateTime? passkeyExpiresAt;
  final String? adminResponse;
  final String? defaultLocationKey;
  final String? defaultLocationName;
  final String? defaultRegion;
  final String? errorMessage;

  const MineralAccessGateResult({
    required this.authorized,
    required this.status,
    required this.mineralKey,
    this.requestId,
    this.passkeyRequired = false,
    this.passkeyHint,
    this.passkeyExpiresAt,
    this.adminResponse,
    this.defaultLocationKey,
    this.defaultLocationName,
    this.defaultRegion,
    this.errorMessage,
  });

  factory MineralAccessGateResult.fromJson(Map<String, dynamic> json) {
    return MineralAccessGateResult(
      authorized: json['authorized'] == true,
      status: json['status']?.toString() ?? 'PasskeyRequired',
      mineralKey: json['mineral_key']?.toString() ?? '',
      requestId: json['request_id']?.toString(),
      passkeyRequired: json['passkey_required'] == true,
      passkeyHint: json['passkey_hint']?.toString(),
      passkeyExpiresAt:
          DateTime.tryParse(json['passkey_expires_at']?.toString() ?? ''),
      adminResponse: json['admin_response']?.toString(),
      defaultLocationKey: json['default_location_key']?.toString(),
      defaultLocationName: json['default_location_name']?.toString(),
      defaultRegion: json['default_region']?.toString(),
    );
  }
}

class AdminActionResult {
  final bool success;
  final String message;
  final bool emailSent;
  final String? emailError;
  final bool duplicatePrevented;

  const AdminActionResult({
    required this.success,
    required this.message,
    this.emailSent = false,
    this.emailError,
    this.duplicatePrevented = false,
  });
}

class AdminPasskeyApprovalResult {
  final bool success;
  final int approvedCount;
  final String? passkeyHint;
  final DateTime? expiresAt;
  final bool emailSent;
  final String? emailError;
  final bool duplicatePrevented;
  final String message;

  const AdminPasskeyApprovalResult({
    required this.success,
    required this.approvedCount,
    this.passkeyHint,
    this.expiresAt,
    this.emailSent = false,
    this.emailError,
    this.duplicatePrevented = false,
    required this.message,
  });
}

class LocationAccessCoordinateResult {
  final bool authorized;
  final String status;
  final String locationKey;
  final String? requestId;
  final DateTime? requestedAt;
  final DateTime? reviewedAt;
  final String? adminResponse;
  final bool passkeyRequired;
  final String? passkeyHint;
  final DateTime? passkeyExpiresAt;
  final double? exactLatitude;
  final double? exactLongitude;
  final String? errorMessage;
  final bool schemaMissing;

  const LocationAccessCoordinateResult({
    required this.authorized,
    required this.status,
    required this.locationKey,
    this.requestId,
    this.requestedAt,
    this.reviewedAt,
    this.adminResponse,
    this.passkeyRequired = false,
    this.passkeyHint,
    this.passkeyExpiresAt,
    this.exactLatitude,
    this.exactLongitude,
    this.errorMessage,
    this.schemaMissing = false,
  });
}

class LocationAccessSubmitResult {
  final bool success;
  final String code;
  final String status;
  final String message;
  final String? requestId;
  final List<String> requestedMinerals;

  const LocationAccessSubmitResult({
    required this.success,
    required this.code,
    required this.status,
    required this.message,
    this.requestId,
    this.requestedMinerals = const [],
  });
}

class LocationAccessRequestRecord {
  final String id;
  final String userId;
  final String userName;
  final String userEmail;
  final String mobileNumber;
  final String mineralKey;
  final List<String> requestedMinerals;
  final String locationKey;
  final String locationName;
  final String region;
  final String? requestNotes;
  final String status;
  final String? adminResponse;
  final DateTime requestedAt;
  final DateTime? reviewedAt;
  final String? reviewedBy;
  final bool requiresPasskey;
  final String? passkeyId;
  final DateTime? passkeyVerifiedAt;
  final String? passkeyHint;
  final String? passkeyStatus;
  final DateTime? passkeyExpiresAt;

  const LocationAccessRequestRecord({
    required this.id,
    required this.userId,
    required this.userName,
    required this.userEmail,
    this.mobileNumber = '',
    required this.mineralKey,
    List<String>? requestedMinerals,
    required this.locationKey,
    required this.locationName,
    required this.region,
    this.requestNotes,
    required this.status,
    this.adminResponse,
    required this.requestedAt,
    this.reviewedAt,
    this.reviewedBy,
    this.requiresPasskey = false,
    this.passkeyId,
    this.passkeyVerifiedAt,
    this.passkeyHint,
    this.passkeyStatus,
    this.passkeyExpiresAt,
  }) : requestedMinerals = requestedMinerals ?? const [];

  List<String> get effectiveMinerals {
    if (requestedMinerals.isNotEmpty) return requestedMinerals;
    return mineralKey.trim().isNotEmpty ? [mineralKey.trim()] : const [];
  }

  bool get needsPasskeyActivation =>
      status == 'Approved' && requiresPasskey && passkeyVerifiedAt == null;

  factory LocationAccessRequestRecord.fromJson(Map<String, dynamic> json) {
    final pk = json['_passkey'] is Map
        ? Map<String, dynamic>.from(json['_passkey'] as Map)
        : null;
    final mineralKey = json['mineral_key']?.toString() ?? '';
    final parsedList = (json['requested_minerals'] as List<dynamic>?)
            ?.map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty)
            .toSet()
            .toList() ??
        const <String>[];
    final effectiveList = parsedList.isNotEmpty
        ? parsedList
        : (mineralKey.trim().isNotEmpty ? [mineralKey.trim()] : const <String>[]);

    return LocationAccessRequestRecord(
      id: json['id']?.toString() ?? '',
      userId: json['user_id']?.toString() ?? '',
      userName: json['user_name']?.toString() ?? '',
      userEmail: json['user_email']?.toString() ?? '',
      mobileNumber: json['mobile_number']?.toString() ?? '',
      mineralKey: mineralKey,
      requestedMinerals: effectiveList,
      locationKey: json['location_key']?.toString() ?? '',
      locationName: json['location_name']?.toString() ?? '',
      region: json['region']?.toString() ?? '',
      requestNotes: json['request_notes']?.toString(),
      status: json['status']?.toString() ?? 'Pending',
      adminResponse: json['admin_response']?.toString(),
      requestedAt: DateTime.tryParse(json['requested_at']?.toString() ?? '') ??
          DateTime.now().toUtc(),
      reviewedAt: DateTime.tryParse(json['reviewed_at']?.toString() ?? ''),
      reviewedBy: json['reviewed_by']?.toString(),
      requiresPasskey: json['requires_passkey'] == true,
      passkeyId: json['passkey_id']?.toString(),
      passkeyVerifiedAt:
          DateTime.tryParse(json['passkey_verified_at']?.toString() ?? ''),
      passkeyHint: pk?['passkey_hint']?.toString(),
      passkeyStatus: pk?['status']?.toString(),
      passkeyExpiresAt: DateTime.tryParse(pk?['expires_at']?.toString() ?? ''),
    );
  }
}

class LocationAccessLogRecord {
  final String id;
  final String? requestId;
  final String? userId;
  final String userName;
  final String userEmail;
  final String mineralKey;
  final String locationKey;
  final String action;
  final DateTime createdAt;

  const LocationAccessLogRecord({
    required this.id,
    this.requestId,
    this.userId,
    required this.userName,
    required this.userEmail,
    required this.mineralKey,
    required this.locationKey,
    required this.action,
    required this.createdAt,
  });

  factory LocationAccessLogRecord.fromJson(Map<String, dynamic> json) {
    return LocationAccessLogRecord(
      id: json['id']?.toString() ?? '',
      requestId: json['request_id']?.toString(),
      userId: json['user_id']?.toString(),
      userName: json['user_name']?.toString() ?? '',
      userEmail: json['user_email']?.toString() ?? '',
      mineralKey: json['mineral_key']?.toString() ?? '',
      locationKey: json['location_key']?.toString() ?? '',
      action: json['action']?.toString() ?? '',
      createdAt: DateTime.tryParse(json['created_at']?.toString() ?? '') ??
          DateTime.now().toUtc(),
    );
  }
}

class IssuedPasskeyResponse {
  final String passkeyId;
  final String plainPasskey;
  final String passkeyHint;
  final List<String> mineralKeys;
  final String customerEmail;
  final DateTime expiresAt;

  const IssuedPasskeyResponse({
    required this.passkeyId,
    required this.plainPasskey,
    required this.passkeyHint,
    required this.mineralKeys,
    required this.customerEmail,
    required this.expiresAt,
  });
}
