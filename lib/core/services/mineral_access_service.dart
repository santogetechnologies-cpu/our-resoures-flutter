import 'dart:convert';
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
        mineralKey: 'SilicaSand', nameEn: 'Silica Sand', nameAr: 'رمل السيليكا'),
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
  // Persistent Passkey Storage & Server Re-Validation
  // ---------------------------------------------------------------------------

  Future<List<Map<String, String>>> _readPersistedCredentials() async {
    try {
      final raw = await _kvStorage.getItem(key: _persistedCredentialsKey);
      if (raw == null || raw.trim().isEmpty) return [];
      final decoded = jsonDecode(raw) as List<dynamic>;
      return decoded
          .whereType<Map>()
          .map((e) => {
                'email': e['email']?.toString() ?? '',
                'passkey': e['passkey']?.toString() ?? '',
              })
          .where((e) => e['email']!.isNotEmpty && e['passkey']!.isNotEmpty)
          .toList();
    } catch (e) {
      debugPrint('_readPersistedCredentials error: $e');
      return [];
    }
  }

  Future<void> _savePersistedCredential(String email, String passkey) async {
    final cleanEmail = email.trim().toLowerCase();
    final cleanKey = passkey.trim().toUpperCase();
    final current = await _readPersistedCredentials();
    current.removeWhere(
      (c) =>
          c['email']?.toLowerCase() == cleanEmail &&
          c['passkey']?.toUpperCase() == cleanKey,
    );
    current.add({'email': cleanEmail, 'passkey': cleanKey});
    try {
      await _kvStorage.setItem(
        key: _persistedCredentialsKey,
        value: jsonEncode(current),
      );
    } catch (e) {
      debugPrint('_savePersistedCredential error: $e');
    }
  }

  Future<void> _removePersistedCredential(String email, String passkey) async {
    final cleanEmail = email.trim().toLowerCase();
    final cleanKey = passkey.trim().toUpperCase();
    final current = await _readPersistedCredentials();
    current.removeWhere(
      (c) =>
          c['email']?.toLowerCase() == cleanEmail &&
          c['passkey']?.toUpperCase() == cleanKey,
    );
    try {
      if (current.isEmpty) {
        await _kvStorage.removeItem(key: _persistedCredentialsKey);
      } else {
        await _kvStorage.setItem(
          key: _persistedCredentialsKey,
          value: jsonEncode(current),
        );
      }
    } catch (e) {
      debugPrint('_removePersistedCredential error: $e');
    }
  }

  /// Restores persisted passkeys across browser reloads/sessions and validates
  /// each one against Supabase so revoked or expired passkeys are removed
  /// immediately and only currently authorized minerals stay unlocked.
  Future<void> restoreAndValidatePersistedAccess({bool force = false}) async {
    if (_hasRestoredPersisted && !force) return;
    _hasRestoredPersisted = true;

    final creds = await _readPersistedCredentials();
    if (creds.isEmpty) return;

    for (final cred in creds) {
      final res = await verifyAndUnlockMinerals(
        email: cred['email']!,
        passkey: cred['passkey']!,
        persistCredential: false,
      );
      if (!res.valid &&
          (res.code == 'INVALID_PASSKEY' ||
              res.code == 'EMAIL_MISMATCH' ||
              res.code == 'REVOKED' ||
              res.code == 'EXPIRED' ||
              res.code == 'NOT_APPROVED')) {
        await _removePersistedCredential(cred['email']!, cred['passkey']!);
      }
    }
  }

  /// Re-validates authorization with Supabase whenever a user taps a restricted
  /// mineral, ensuring revoked or expired passkeys take effect immediately.
  Future<UnlockedMineralSession?> revalidateSessionAccess(
    String mineralKey,
  ) async {
    await restoreAndValidatePersistedAccess();

    final existing = _unlockedSessions[mineralKey];
    if (existing == null) return null;

    final result = await verifyAndUnlockMinerals(
      email: existing.customerEmail,
      passkey: existing.passkey,
      persistCredential: false,
    );

    if (!result.valid) {
      _unlockedSessions.removeWhere(
        (_, s) => s.passkey.toUpperCase() == existing.passkey.toUpperCase(),
      );
      if (result.code == 'INVALID_PASSKEY' ||
          result.code == 'EMAIL_MISMATCH' ||
          result.code == 'REVOKED' ||
          result.code == 'EXPIRED' ||
          result.code == 'NOT_APPROVED') {
        await _removePersistedCredential(
            existing.customerEmail, existing.passkey);
      }
      return null;
    }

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

      if (persistCredential && unlocked.isNotEmpty) {
        await _savePersistedCredential(customerEmail, cleanKey);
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

    final requestRows = await _client
        .from('mineral_access_requests')
        .select(
          'id, customer_email, mineral_key, status, requested_at, reviewed_at, reviewed_by, admin_notes, rejection_reason',
        )
        .order('requested_at', ascending: false);

    final requestItemRows = await _client
        .from('mineral_access_request_items')
        .select('request_id, mineral_key');

    final passkeyRows = await _client
        .from('mineral_passkeys')
        .select(
          'id, request_id, mineral_key, customer_email, passkey_hint, status, issued_at, expires_at, revoked_at, revoke_reason, last_used_at, use_count',
        )
        .order('issued_at', ascending: false);

    final passkeyMineralRows = await _client
        .from('mineral_passkey_minerals')
        .select('passkey_id, mineral_key');

    final mineralsMap = <String, MineralCatalogItem>{};
    for (final r in mineralsRows) {
      final item = MineralCatalogItem.fromJson(Map<String, dynamic>.from(r));
      mineralsMap[item.mineralKey] = item;
    }

    final itemsByRequest = <String, List<String>>{};
    for (final r in requestItemRows) {
      final reqId = r['request_id']?.toString() ?? '';
      final mKey = r['mineral_key']?.toString() ?? '';
      if (reqId.isNotEmpty && mKey.isNotEmpty) {
        itemsByRequest.putIfAbsent(reqId, () => []).add(mKey);
      }
    }

    final mineralsByPasskey = <String, List<String>>{};
    for (final r in passkeyMineralRows) {
      final pkId = r['passkey_id']?.toString() ?? '';
      final mKey = r['mineral_key']?.toString() ?? '';
      if (pkId.isNotEmpty && mKey.isNotEmpty) {
        mineralsByPasskey.putIfAbsent(pkId, () => []).add(mKey);
      }
    }

    int sortMineralKeys(String a, String b) {
      final sa = mineralsMap[a]?.sortOrder ?? 999;
      final sb = mineralsMap[b]?.sortOrder ?? 999;
      return sa.compareTo(sb);
    }

    final passkeys = <IssuedPasskeyRecord>[];
    final passkeysByRequest = <String, List<IssuedPasskeyRecord>>{};
    for (final r in passkeyRows) {
      final map = Map<String, dynamic>.from(r);
      final pkId = map['id']?.toString() ?? '';
      final fallbackKey = map['mineral_key']?.toString() ?? '';
      final keys = List<String>.from(mineralsByPasskey[pkId] ?? const []);
      if (keys.isEmpty && fallbackKey.isNotEmpty) {
        keys.add(fallbackKey);
      }
      keys.sort(sortMineralKeys);
      final pk = IssuedPasskeyRecord.fromJson(map, mineralKeys: keys);
      passkeys.add(pk);
      passkeysByRequest.putIfAbsent(pk.requestId, () => []).add(pk);
    }

    final requests = <MineralAccessRequestRecord>[];
    for (final r in requestRows) {
      final map = Map<String, dynamic>.from(r);
      final reqId = map['id']?.toString() ?? '';
      final fallbackKey = map['mineral_key']?.toString() ?? '';
      final keys = List<String>.from(itemsByRequest[reqId] ?? const []);
      if (keys.isEmpty && fallbackKey.isNotEmpty) {
        keys.add(fallbackKey);
      }
      keys.sort(sortMineralKeys);
      requests.add(
        MineralAccessRequestRecord.fromJson(
          map,
          mineralKeys: keys,
          passkeys: passkeysByRequest[reqId] ?? const [],
        ),
      );
    }

    return AdminDashboardSnapshot(
      minerals: mineralsMap.values.toList(),
      requests: requests,
      passkeys: passkeys,
    );
  }

  RealtimeChannel subscribeToAdminUpdates(VoidCallback onChanged) {
    final channel = _client.channel('admin-mineral-access-live');
    channel
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'mineral_access_requests',
          callback: (_) => onChanged(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'mineral_access_request_items',
          callback: (_) => onChanged(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'mineral_passkeys',
          callback: (_) => onChanged(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'mineral_passkey_minerals',
          callback: (_) => onChanged(),
        )
        .subscribe();
    return channel;
  }

  Future<void> unsubscribeChannel(RealtimeChannel? channel) async {
    if (channel != null) {
      await _client.removeChannel(channel);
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
      throw Exception(data['message']?.toString() ?? 'Failed to update request.');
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
        if (expiresAt != null) 'p_expires_at': expiresAt.toUtc().toIso8601String(),
        if (customPasskey != null && customPasskey.trim().isNotEmpty)
          'p_custom_passkey': customPasskey.trim(),
      },
    );
    final data = Map<String, dynamic>.from(response as Map);
    if (data['success'] != true) {
      throw Exception(data['message']?.toString() ?? 'Failed to issue passkey.');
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
      throw Exception(data['message']?.toString() ?? 'Failed to revoke passkey.');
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
      throw Exception(data['message']?.toString() ?? 'Failed to revoke access.');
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

class AdminDashboardSnapshot {
  final List<MineralCatalogItem> minerals;
  final List<MineralAccessRequestRecord> requests;
  final List<IssuedPasskeyRecord> passkeys;

  const AdminDashboardSnapshot({
    required this.minerals,
    required this.requests,
    required this.passkeys,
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
