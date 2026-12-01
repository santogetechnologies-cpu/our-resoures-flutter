import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Tracks all mineral authorization, request submission, passkey verification,
/// and admin management operations against Supabase.
class MineralAccessService {
  MineralAccessService._();
  static final MineralAccessService instance = MineralAccessService._();

  SupabaseClient get _client => Supabase.instance.client;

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

  Set<String> _restrictedKeys = Set<String>.from(defaultRestrictedMinerals);
  final Map<String, UnlockedMineralSession> _unlockedSessions = {};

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

  /// Validates whether a previously unlocked mineral in this session still has
  /// an active, non-revoked, non-expired passkey on the server.
  Future<UnlockedMineralSession?> revalidateSessionAccess(
    String mineralKey,
  ) async {
    final existing = _unlockedSessions[mineralKey];
    if (existing == null) return null;

    final result = await verifyPasskeyAndUnlock(
      mineralKey: mineralKey,
      passkey: existing.passkey,
      email: existing.customerEmail,
    );
    if (result.valid && result.session != null) {
      return result.session;
    }
    _unlockedSessions.remove(mineralKey);
    return null;
  }

  /// Submits a customer mineral access request via Supabase RPC.
  Future<AccessRequestSubmitResult> submitAccessRequest({
    required String email,
    required String mineralKey,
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

    try {
      final response = await _client.rpc(
        'submit_mineral_access_request',
        params: {
          'p_email': cleanEmail,
          'p_mineral_key': mineralKey,
        },
      );

      final data = Map<String, dynamic>.from(response as Map);
      return AccessRequestSubmitResult(
        success: data['success'] == true,
        code: data['code']?.toString() ?? 'UNKNOWN',
        message: data['message']?.toString() ?? '',
        requestId: data['request_id']?.toString(),
        status: data['status']?.toString(),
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

  /// Checks the customer's own latest request status for a specific mineral.
  Future<CustomerRequestStatus?> checkCustomerRequestStatus({
    required String email,
    required String mineralKey,
  }) async {
    final cleanEmail = email.trim();
    if (cleanEmail.isEmpty || !emailRegex.hasMatch(cleanEmail)) return null;

    try {
      final response = await _client.rpc(
        'get_customer_request_status',
        params: {
          'p_email': cleanEmail,
          'p_mineral_key': mineralKey,
        },
      );
      final data = Map<String, dynamic>.from(response as Map);
      if (data['found'] != true) return null;
      return CustomerRequestStatus(
        requestId: data['request_id']?.toString() ?? '',
        status: data['status']?.toString() ?? 'Pending',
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

  /// Verifies a passkey server-side and returns unlocked mineral details.
  Future<PasskeyUnlockResult> verifyPasskeyAndUnlock({
    required String mineralKey,
    required String passkey,
    String? email,
  }) async {
    final cleanKey = passkey.trim();
    if (cleanKey.isEmpty) {
      return const PasskeyUnlockResult(
        valid: false,
        code: 'PASSKEY_REQUIRED',
        message: 'Please enter your passkey.',
      );
    }

    try {
      final response = await _client.rpc(
        'verify_and_unlock_mineral',
        params: {
          'p_mineral_key': mineralKey,
          'p_passkey': cleanKey,
          if (email != null && email.trim().isNotEmpty) 'p_email': email.trim(),
        },
      );

      final data = Map<String, dynamic>.from(response as Map);
      final valid = data['valid'] == true;

      if (!valid) {
        _unlockedSessions.remove(mineralKey);
        return PasskeyUnlockResult(
          valid: false,
          code: data['code']?.toString() ?? 'INVALID_PASSKEY',
          message: data['message']?.toString() ?? 'Invalid or expired passkey.',
        );
      }

      final mineralMap = Map<String, dynamic>.from(data['mineral'] as Map);
      final expiresAt =
          DateTime.tryParse(data['expires_at']?.toString() ?? '') ??
              DateTime.now().toUtc().add(const Duration(hours: 1));
      final customerEmail = data['customer_email']?.toString() ?? '';

      final session = UnlockedMineralSession(
        mineralKey: mineralKey,
        passkey: cleanKey,
        customerEmail: customerEmail,
        expiresAt: expiresAt,
        nameEn: mineralMap['name_en']?.toString() ?? mineralKey,
        nameAr: mineralMap['name_ar']?.toString() ?? mineralKey,
        buttonLabelAr: mineralMap['button_label_ar']?.toString() ?? mineralKey,
        description: mineralMap['description']?.toString() ?? '',
        photoAsset: mineralMap['photo_asset']?.toString() ?? '',
        iconAsset: mineralMap['icon_asset']?.toString() ?? '',
      );

      _unlockedSessions[mineralKey] = session;

      return PasskeyUnlockResult(
        valid: true,
        code: 'AUTHORIZED',
        message: data['message']?.toString() ?? 'Access granted.',
        session: session,
      );
    } on PostgrestException catch (e) {
      return PasskeyUnlockResult(
        valid: false,
        code: e.code ?? 'POSTGREST_ERROR',
        message: _friendlyBackendError(e),
      );
    } catch (e) {
      return PasskeyUnlockResult(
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
        .select('mineral_key, name_en, name_ar, button_label_ar, is_restricted, sort_order')
        .order('sort_order', ascending: true);

    final requestRows = await _client
        .from('mineral_access_requests')
        .select(
          'id, customer_email, mineral_key, status, requested_at, reviewed_at, reviewed_by, admin_notes, rejection_reason',
        )
        .order('requested_at', ascending: false);

    final passkeyRows = await _client
        .from('mineral_passkeys')
        .select(
          'id, request_id, mineral_key, customer_email, passkey_hint, status, issued_at, expires_at, revoked_at, revoke_reason, last_used_at, use_count',
        )
        .order('issued_at', ascending: false);

    final mineralsMap = <String, MineralCatalogItem>{};
    for (final r in mineralsRows) {
      final item = MineralCatalogItem.fromJson(Map<String, dynamic>.from(r));
      mineralsMap[item.mineralKey] = item;
    }

    final passkeys = <IssuedPasskeyRecord>[];
    final passkeysByRequest = <String, List<IssuedPasskeyRecord>>{};
    for (final r in passkeyRows) {
      final pk = IssuedPasskeyRecord.fromJson(Map<String, dynamic>.from(r));
      passkeys.add(pk);
      passkeysByRequest.putIfAbsent(pk.requestId, () => []).add(pk);
    }

    final requests = <MineralAccessRequestRecord>[];
    for (final r in requestRows) {
      final map = Map<String, dynamic>.from(r);
      final reqId = map['id']?.toString() ?? '';
      final mKey = map['mineral_key']?.toString() ?? '';
      requests.add(
        MineralAccessRequestRecord.fromJson(
          map,
          mineral: mineralsMap[mKey],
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
          table: 'mineral_passkeys',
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
    return IssuedPasskeyResponse(
      passkeyId: data['passkey_id']?.toString() ?? '',
      plainPasskey: data['plain_passkey']?.toString() ?? '',
      passkeyHint: data['passkey_hint']?.toString() ?? '',
      mineralKey: data['mineral_key']?.toString() ?? '',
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
      return 'Supabase tables/functions are not installed yet. Run supabase/migrations/001_mineral_access_system.sql in your Supabase SQL Editor.';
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

  const AccessRequestSubmitResult({
    required this.success,
    required this.code,
    required this.message,
    this.requestId,
    this.status,
  });
}

class CustomerRequestStatus {
  final String requestId;
  final String status;
  final DateTime? requestedAt;
  final DateTime? reviewedAt;
  final String? rejectionReason;
  final bool hasActivePasskey;

  const CustomerRequestStatus({
    required this.requestId,
    required this.status,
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
}

class PasskeyUnlockResult {
  final bool valid;
  final String code;
  final String message;
  final UnlockedMineralSession? session;

  const PasskeyUnlockResult({
    required this.valid,
    required this.code,
    required this.message,
    this.session,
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
}

class IssuedPasskeyRecord {
  final String id;
  final String requestId;
  final String mineralKey;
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
    required this.mineralKey,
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

  factory IssuedPasskeyRecord.fromJson(Map<String, dynamic> json) {
    return IssuedPasskeyRecord(
      id: json['id']?.toString() ?? '',
      requestId: json['request_id']?.toString() ?? '',
      mineralKey: json['mineral_key']?.toString() ?? '',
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
  final String mineralKey;
  final String status;
  final DateTime requestedAt;
  final DateTime? reviewedAt;
  final String? reviewedBy;
  final String? adminNotes;
  final String? rejectionReason;
  final MineralCatalogItem? mineral;
  final List<IssuedPasskeyRecord> passkeys;

  const MineralAccessRequestRecord({
    required this.id,
    required this.customerEmail,
    required this.mineralKey,
    required this.status,
    required this.requestedAt,
    this.reviewedAt,
    this.reviewedBy,
    this.adminNotes,
    this.rejectionReason,
    this.mineral,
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
    MineralCatalogItem? mineral,
    List<IssuedPasskeyRecord> passkeys = const [],
  }) {
    return MineralAccessRequestRecord(
      id: json['id']?.toString() ?? '',
      customerEmail: json['customer_email']?.toString() ?? '',
      mineralKey: json['mineral_key']?.toString() ?? '',
      status: json['status']?.toString() ?? 'Pending',
      requestedAt: DateTime.tryParse(json['requested_at']?.toString() ?? '') ??
          DateTime.now().toUtc(),
      reviewedAt: DateTime.tryParse(json['reviewed_at']?.toString() ?? ''),
      reviewedBy: json['reviewed_by']?.toString(),
      adminNotes: json['admin_notes']?.toString(),
      rejectionReason: json['rejection_reason']?.toString(),
      mineral: mineral,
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
  final String mineralKey;
  final String customerEmail;
  final DateTime expiresAt;

  const IssuedPasskeyResponse({
    required this.passkeyId,
    required this.plainPasskey,
    required this.passkeyHint,
    required this.mineralKey,
    required this.customerEmail,
    required this.expiresAt,
  });
}
