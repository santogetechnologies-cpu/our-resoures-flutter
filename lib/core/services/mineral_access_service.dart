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

    List<LocationAccessRequestRecord> locationRequests = const [];
    List<LocationAccessLogRecord> locationLogs = const [];
    bool locationSchemaMissing = false;
    try {
      final locReqRows = await _client
          .from('mineral_location_access_requests')
          .select(
            'id, user_id, user_name, user_email, mobile_number, mineral_key, location_key, location_name, region, request_notes, status, admin_response, requested_at, reviewed_at, reviewed_by',
          )
          .order('requested_at', ascending: false);
      locationRequests = locReqRows
          .map((r) => LocationAccessRequestRecord.fromJson(
              Map<String, dynamic>.from(r)))
          .toList();

      final locLogRows = await _client
          .from('mineral_location_access_logs')
          .select(
            'id, request_id, user_id, user_name, user_email, mineral_key, location_key, action, created_at',
          )
          .order('created_at', ascending: false)
          .limit(100);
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

    List<AdminManagedUser> users = const [];
    bool userSchemaMissing = false;
    try {
      final userRpc = await _client.rpc('admin_list_users');
      final userData = Map<String, dynamic>.from(userRpc as Map);
      final rawUsers = userData['users'] as List<dynamic>? ?? const [];
      users = rawUsers
          .map((r) => AdminManagedUser.fromJson(Map<String, dynamic>.from(r)))
          .toList();
    } on PostgrestException catch (e) {
      if (e.code == 'PGRST202' ||
          e.code == 'PGRST205' ||
          e.code == '42883' ||
          e.message.contains('Could not find the')) {
        userSchemaMissing = true;
      } else {
        debugPrint('admin_list_users warning: $e');
      }
    } catch (e) {
      debugPrint('admin_list_users warning: $e');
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
      users: users,
      userSchemaMissing: userSchemaMissing,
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
  // 11 Minerals — Exact Location (Latitude & Longitude) Access Control APIs
  // ---------------------------------------------------------------------------

  Stream<AuthState> get onAuthStateChanged => _client.auth.onAuthStateChange;

  String get currentUserDisplayName {
    final user = _client.auth.currentUser;
    if (user == null) return '';
    final metaName = user.userMetadata?['full_name']?.toString().trim() ?? '';
    if (metaName.isNotEmpty) return metaName;
    final email = user.email ?? '';
    if (email.contains('@')) return email.split('@').first;
    return 'Customer';
  }

  Future<CustomerAuthResult> signInCustomer({
    required String email,
    required String password,
  }) async {
    final cleanEmail = email.trim();
    if (cleanEmail.isEmpty || !emailRegex.hasMatch(cleanEmail)) {
      return const CustomerAuthResult(
        success: false,
        message: 'Please enter a valid email address.',
      );
    }
    if (password.isEmpty) {
      return const CustomerAuthResult(
        success: false,
        message: 'Password is required.',
      );
    }
    try {
      await _client.auth.signInWithPassword(
        email: cleanEmail,
        password: password,
      );
      return const CustomerAuthResult(
        success: true,
        message: 'Signed in successfully.',
      );
    } on AuthException catch (e) {
      return CustomerAuthResult(success: false, message: e.message);
    } catch (e) {
      return CustomerAuthResult(success: false, message: e.toString());
    }
  }

  Future<CustomerAuthResult> signUpCustomer({
    required String fullName,
    required String mobileNumber,
    required String email,
    required String password,
  }) async {
    final cleanName = fullName.trim();
    final cleanMobile = mobileNumber.trim();
    final mobileDigits = cleanMobile.replaceAll(RegExp(r'\D'), '');
    final cleanEmail = email.trim();
    if (cleanName.length < 2) {
      return const CustomerAuthResult(
        success: false,
        message: 'Full name must be at least 2 characters.',
      );
    }
    if (cleanMobile.isEmpty ||
        !RegExp(r'^\+?[0-9\s\-()]{8,20}$').hasMatch(cleanMobile) ||
        mobileDigits.length < 8 ||
        mobileDigits.length > 15) {
      return const CustomerAuthResult(
        success: false,
        message: 'Please enter a valid mobile number (8–15 digits).',
      );
    }
    if (cleanEmail.isEmpty || !emailRegex.hasMatch(cleanEmail)) {
      return const CustomerAuthResult(
        success: false,
        message: 'Please enter a valid email address.',
      );
    }
    if (password.length < 6) {
      return const CustomerAuthResult(
        success: false,
        message: 'Password must be at least 6 characters.',
      );
    }
    try {
      final res = await _client.auth.signUp(
        email: cleanEmail,
        password: password,
        data: {
          'full_name': cleanName,
          'mobile_number': cleanMobile,
        },
      );
      if (res.session == null) {
        return const CustomerAuthResult(
          success: true,
          requiresEmailConfirmation: true,
          message:
              'Account created! Please check your email inbox to confirm your address, then sign in.',
        );
      }
      return const CustomerAuthResult(
        success: true,
        message: 'Account created and signed in.',
      );
    } on AuthException catch (e) {
      return CustomerAuthResult(success: false, message: e.message);
    } catch (e) {
      return CustomerAuthResult(success: false, message: e.toString());
    }
  }

  Future<void> signOutCustomer() async {
    try {
      await _client.auth.signOut();
    } catch (_) {}
  }

  /// Queries server-side authorization for a restricted mineral location.
  /// Returns exact Latitude & Longitude ONLY when authenticated & Approved.
  Future<LocationAccessCoordinateResult> getLocationAccessAndCoordinates(
    String locationKey,
  ) async {
    try {
      final response = await _client.rpc(
        'get_location_access_and_coordinates',
        params: {'p_location_key': locationKey},
      );
      final data = Map<String, dynamic>.from(response as Map);
      final authorized = data['authorized'] == true;
      return LocationAccessCoordinateResult(
        authorized: authorized,
        status: data['status']?.toString() ?? 'NotRequested',
        locationKey: data['location_key']?.toString() ?? locationKey,
        requestId: data['request_id']?.toString(),
        requestedAt: DateTime.tryParse(data['requested_at']?.toString() ?? ''),
        reviewedAt: DateTime.tryParse(data['reviewed_at']?.toString() ?? ''),
        adminResponse: data['admin_response']?.toString(),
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

  Future<LocationAccessSubmitResult> submitLocationAccessRequest({
    required String locationKey,
    String? userName,
    String? notes,
  }) async {
    if (_client.auth.currentUser == null) {
      return const LocationAccessSubmitResult(
        success: false,
        code: 'AUTH_REQUIRED',
        status: 'Unauthenticated',
        message: 'Please sign in before submitting a location access request.',
      );
    }
    final cleanNotes = (notes ?? '').trim();
    if (cleanNotes.length < 3) {
      return const LocationAccessSubmitResult(
        success: false,
        code: 'NOTES_REQUIRED',
        status: 'Error',
        message: 'Purpose / request note is required (min 3 characters).',
      );
    }
    try {
      final response = await _client.rpc(
        'submit_location_access_request',
        params: {
          'p_location_key': locationKey,
          if (userName != null && userName.trim().isNotEmpty)
            'p_user_name': userName.trim(),
          'p_notes': cleanNotes,
        },
      );
      final data = Map<String, dynamic>.from(response as Map);
      return LocationAccessSubmitResult(
        success: data['success'] == true,
        code: data['code']?.toString() ?? 'UNKNOWN',
        status: data['status']?.toString() ?? 'Pending',
        message: data['message']?.toString() ?? '',
        requestId: data['request_id']?.toString(),
      );
    } on PostgrestException catch (e) {
      return LocationAccessSubmitResult(
        success: false,
        code: e.code ?? 'POSTGREST_ERROR',
        status: 'Error',
        message: _friendlyBackendError(e),
      );
    } catch (e) {
      return LocationAccessSubmitResult(
        success: false,
        code: 'NETWORK_ERROR',
        status: 'Error',
        message: 'Failed to submit request: $e',
      );
    }
  }

  Future<LocationAccessSubmitResult> submitMultiMineralLocationRequests({
    required String primaryLocationKey,
    required List<String> mineralKeys,
    String? userName,
    String? notes,
  }) async {
    if (_client.auth.currentUser == null) {
      return const LocationAccessSubmitResult(
        success: false,
        code: 'AUTH_REQUIRED',
        status: 'Unauthenticated',
        message: 'Please sign in before submitting location access requests.',
      );
    }
    final cleanKeys = mineralKeys
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toSet()
        .toList();
    if (cleanKeys.isEmpty) {
      return const LocationAccessSubmitResult(
        success: false,
        code: 'INVALID_SELECTION',
        status: 'Error',
        message: 'Please select at least one mineral to request.',
      );
    }
    final cleanNotes = (notes ?? '').trim();
    if (cleanNotes.length < 3) {
      return const LocationAccessSubmitResult(
        success: false,
        code: 'NOTES_REQUIRED',
        status: 'Error',
        message: 'Purpose / request note is required (min 3 characters).',
      );
    }
    try {
      final response = await _client.rpc(
        'submit_multi_mineral_location_requests',
        params: {
          'p_primary_location_key': primaryLocationKey,
          'p_mineral_keys': cleanKeys,
          if (userName != null && userName.trim().isNotEmpty)
            'p_user_name': userName.trim(),
          'p_notes': cleanNotes,
        },
      );
      final data = Map<String, dynamic>.from(response as Map);
      return LocationAccessSubmitResult(
        success: data['success'] == true,
        code: data['code']?.toString() ?? 'UNKNOWN',
        status: data['status']?.toString() ?? 'Pending',
        message: data['message']?.toString() ?? '',
        requestId: data['request_id']?.toString(),
      );
    } on PostgrestException catch (e) {
      return LocationAccessSubmitResult(
        success: false,
        code: e.code ?? 'POSTGREST_ERROR',
        status: 'Error',
        message: _friendlyBackendError(e),
      );
    } catch (e) {
      return LocationAccessSubmitResult(
        success: false,
        code: 'NETWORK_ERROR',
        status: 'Error',
        message: 'Failed to submit requests: $e',
      );
    }
  }

  Future<List<LocationAccessRequestRecord>>
      fetchMyLocationAccessRequests() async {
    final user = _client.auth.currentUser;
    if (user == null) return const [];

    final rows = await _client
        .from('mineral_location_access_requests')
        .select(
          'id, user_id, user_name, user_email, mobile_number, mineral_key, location_key, location_name, region, request_notes, status, admin_response, requested_at, reviewed_at, reviewed_by',
        )
        .eq('user_id', user.id)
        .order('requested_at', ascending: false);

    return rows
        .map((r) =>
            LocationAccessRequestRecord.fromJson(Map<String, dynamic>.from(r)))
        .toList();
  }

  RealtimeChannel? subscribeToMyLocationRequests(VoidCallback onChanged) {
    final user = _client.auth.currentUser;
    if (user == null) return null;
    final seq = ++_realtimeChannelSeq;
    final channel = _client.channel('my-location-requests-${user.id}-$seq');
    channel
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'mineral_location_access_requests',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'user_id',
            value: user.id,
          ),
          callback: (_) => onChanged(),
        )
        .subscribe((status, error) {
      if (error != null) {
        debugPrint('Customer realtime warning: $error');
      }
    });
    return channel;
  }

  Future<void> manageUserAccount({
    required String targetUserId,
    required String action,
    String? fullName,
    String? mobileNumber,
  }) async {
    final response = await _client.rpc(
      'admin_manage_user',
      params: {
        'p_target_user_id': targetUserId,
        'p_action': action,
        if (fullName != null) 'p_full_name': fullName.trim(),
        if (mobileNumber != null) 'p_mobile_number': mobileNumber.trim(),
      },
    );
    final data = Map<String, dynamic>.from(response as Map);
    if (data['success'] != true) {
      throw Exception(
          data['message']?.toString() ?? 'Failed to update user account.');
    }
  }

  Future<void> reviewLocationAccessRequest({
    required String requestId,
    required String action,
    String? adminResponse,
  }) async {
    final response = await _client.rpc(
      'admin_review_location_access_request',
      params: {
        'p_request_id': requestId,
        'p_action': action,
        'p_admin_response': adminResponse,
      },
    );
    final data = Map<String, dynamic>.from(response as Map);
    if (data['success'] != true) {
      throw Exception(
          data['message']?.toString() ?? 'Failed to update location request.');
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

class AdminManagedUser {
  final String id;
  final String email;
  final String fullName;
  final String mobileNumber;
  final bool isAdmin;
  final String? adminRole;
  final DateTime? emailConfirmedAt;
  final DateTime? lastSignInAt;
  final DateTime? bannedUntil;
  final DateTime createdAt;
  final int totalRequests;
  final int pendingRequests;
  final int approvedRequests;
  final int rejectedRequests;
  final int revokedRequests;

  const AdminManagedUser({
    required this.id,
    required this.email,
    required this.fullName,
    this.mobileNumber = '',
    this.isAdmin = false,
    this.adminRole,
    this.emailConfirmedAt,
    this.lastSignInAt,
    this.bannedUntil,
    required this.createdAt,
    this.totalRequests = 0,
    this.pendingRequests = 0,
    this.approvedRequests = 0,
    this.rejectedRequests = 0,
    this.revokedRequests = 0,
  });

  bool get isEmailConfirmed => emailConfirmedAt != null;

  bool get isSuspended =>
      bannedUntil != null && bannedUntil!.isAfter(DateTime.now().toUtc());

  String get accountStatusLabel {
    if (isSuspended) return 'Suspended';
    if (!isEmailConfirmed) return 'Unverified';
    return 'Active';
  }

  String get roleLabel {
    if (!isAdmin) return 'Customer';
    if (adminRole == 'super_admin') return 'Super Admin';
    return 'Admin';
  }

  factory AdminManagedUser.fromJson(Map<String, dynamic> json) {
    return AdminManagedUser(
      id: json['user_id']?.toString() ?? '',
      email: json['email']?.toString() ?? '',
      fullName: json['full_name']?.toString() ?? '',
      mobileNumber: json['mobile_number']?.toString() ?? '',
      isAdmin: json['is_admin'] == true,
      adminRole: json['admin_role']?.toString(),
      emailConfirmedAt:
          DateTime.tryParse(json['email_confirmed_at']?.toString() ?? ''),
      lastSignInAt:
          DateTime.tryParse(json['last_sign_in_at']?.toString() ?? ''),
      bannedUntil: DateTime.tryParse(json['banned_until']?.toString() ?? ''),
      createdAt: DateTime.tryParse(json['created_at']?.toString() ?? '') ??
          DateTime.now().toUtc(),
      totalRequests: (json['total_requests'] as num?)?.toInt() ?? 0,
      pendingRequests: (json['pending_requests'] as num?)?.toInt() ?? 0,
      approvedRequests: (json['approved_requests'] as num?)?.toInt() ?? 0,
      rejectedRequests: (json['rejected_requests'] as num?)?.toInt() ?? 0,
      revokedRequests: (json['revoked_requests'] as num?)?.toInt() ?? 0,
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
  final List<AdminManagedUser> users;
  final bool userSchemaMissing;

  const AdminDashboardSnapshot({
    required this.minerals,
    required this.requests,
    required this.passkeys,
    this.locationRequests = const [],
    this.locationLogs = const [],
    this.locationSchemaMissing = false,
    this.users = const [],
    this.userSchemaMissing = false,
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
  int get totalUsersCount => users.length;
  int get activeUsersCount =>
      users.where((u) => !u.isSuspended && u.isEmailConfirmed).length;
  int get unverifiedUsersCount =>
      users.where((u) => !u.isSuspended && !u.isEmailConfirmed).length;
  int get suspendedUsersCount => users.where((u) => u.isSuspended).length;
  int get adminsCount => users.where((u) => u.isAdmin).length;
}

class CustomerAuthResult {
  final bool success;
  final String message;
  final bool requiresEmailConfirmation;

  const CustomerAuthResult({
    required this.success,
    required this.message,
    this.requiresEmailConfirmation = false,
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

  const LocationAccessSubmitResult({
    required this.success,
    required this.code,
    required this.status,
    required this.message,
    this.requestId,
  });
}

class LocationAccessRequestRecord {
  final String id;
  final String userId;
  final String userName;
  final String userEmail;
  final String mobileNumber;
  final String mineralKey;
  final String locationKey;
  final String locationName;
  final String region;
  final String? requestNotes;
  final String status;
  final String? adminResponse;
  final DateTime requestedAt;
  final DateTime? reviewedAt;
  final String? reviewedBy;

  const LocationAccessRequestRecord({
    required this.id,
    required this.userId,
    required this.userName,
    required this.userEmail,
    this.mobileNumber = '',
    required this.mineralKey,
    required this.locationKey,
    required this.locationName,
    required this.region,
    this.requestNotes,
    required this.status,
    this.adminResponse,
    required this.requestedAt,
    this.reviewedAt,
    this.reviewedBy,
  });

  factory LocationAccessRequestRecord.fromJson(Map<String, dynamic> json) {
    return LocationAccessRequestRecord(
      id: json['id']?.toString() ?? '',
      userId: json['user_id']?.toString() ?? '',
      userName: json['user_name']?.toString() ?? '',
      userEmail: json['user_email']?.toString() ?? '',
      mobileNumber: json['mobile_number']?.toString() ?? '',
      mineralKey: json['mineral_key']?.toString() ?? '',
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
