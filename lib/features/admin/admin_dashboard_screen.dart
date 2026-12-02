import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart' as intl;
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../core/services/mineral_access_service.dart';
import '../../core/theme/app_theme.dart';

/// Dedicated Admin Dashboard accessible only via `/admin`.
/// Protected by Supabase Auth + `public.admin_users` RLS authorization.
class AdminDashboardScreen extends StatefulWidget {
  const AdminDashboardScreen({super.key});

  @override
  State<AdminDashboardScreen> createState() => _AdminDashboardScreenState();
}

class _AdminDashboardScreenState extends State<AdminDashboardScreen> {
  final _service = MineralAccessService.instance;
  final _scaffoldKey = GlobalKey<ScaffoldState>();

  // Auth state
  bool _checkingAuth = true;
  bool _isAuthorizedAdmin = false;
  StreamSubscription<AuthState>? _authSub;

  // Sign-in form
  final _loginFormKey = GlobalKey<FormState>();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _obscurePassword = true;
  bool _signingIn = false;
  String? _authError;

  // Dashboard navigation & data state
  // 0 = Mineral Access Requests, 1 = Issued Passkeys, 2 = Restricted Minerals
  int _selectedSection = 0;
  bool _loadingData = false;
  String? _dataError;
  AdminDashboardSnapshot? _snapshot;
  RealtimeChannel? _realtimeChannel;
  bool _realtimeConnected = false;

  // Search & filters
  final _searchController = TextEditingController();
  final _requestsHorizontalCtrl = ScrollController();
  final _passkeysHorizontalCtrl = ScrollController();
  String _searchQuery = '';
  String _statusFilter = 'All'; // All, Pending, Approved, Rejected
  String _mineralFilter = 'All';
  String _passkeyStatusFilter = 'All'; // All, Active, Revoked, Expired

  @override
  void initState() {
    super.initState();
    _initAdminAuth();
    _authSub = Supabase.instance.client.auth.onAuthStateChange.listen((_) {
      if (mounted && !_signingIn) {
        _verifyAdminAccess();
      }
    });
  }

  @override
  void dispose() {
    _authSub?.cancel();
    _service.unsubscribeChannel(_realtimeChannel);
    _emailController.dispose();
    _passwordController.dispose();
    _searchController.dispose();
    _requestsHorizontalCtrl.dispose();
    _passkeysHorizontalCtrl.dispose();
    super.dispose();
  }

  Future<void> _initAdminAuth() async {
    await _verifyAdminAccess();
  }

  Future<void> _verifyAdminAccess() async {
    if (!mounted) return;
    setState(() {
      _checkingAuth = true;
      _authError = null;
    });

    final isAdmin = await _service.isCurrentUserAdmin();
    if (!mounted) return;

    if (isAdmin) {
      setState(() {
        _checkingAuth = false;
        _isAuthorizedAdmin = true;
      });
      await _loadDashboardData();
      _ensureRealtimeSubscribed();
    } else {
      await _service.unsubscribeChannel(_realtimeChannel);
      _realtimeChannel = null;
      if (!mounted) return;
      setState(() {
        _checkingAuth = false;
        _isAuthorizedAdmin = false;
        _realtimeConnected = false;
        _snapshot = null;
      });
    }
  }

  void _ensureRealtimeSubscribed() {
    if (_realtimeChannel != null) return;
    _realtimeChannel = _service.subscribeToAdminUpdates(() {
      if (mounted && _isAuthorizedAdmin) {
        _loadDashboardData(silent: true);
      }
    });
    setState(() => _realtimeConnected = true);
  }

  Future<void> _loadDashboardData({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _loadingData = true;
        _dataError = null;
      });
    }
    try {
      final data = await _service.fetchAdminDashboardData();
      if (!mounted) return;
      setState(() {
        _snapshot = data;
        _loadingData = false;
        _dataError = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingData = false;
        _dataError = e.toString();
      });
    }
  }

  Future<void> _handleSignIn() async {
    if (!(_loginFormKey.currentState?.validate() ?? false)) return;
    setState(() {
      _signingIn = true;
      _authError = null;
    });

    final res = await _service.signInAdmin(
      email: _emailController.text,
      password: _passwordController.text,
    );

    if (!mounted) return;
    setState(() => _signingIn = false);

    if (res.success) {
      _passwordController.clear();
      await _verifyAdminAccess();
    } else {
      setState(() => _authError = res.message);
    }
  }

  Future<void> _handleSignOut() async {
    await _service.unsubscribeChannel(_realtimeChannel);
    _realtimeChannel = null;
    await _service.signOutAdmin();
    if (!mounted) return;
    setState(() {
      _isAuthorizedAdmin = false;
      _realtimeConnected = false;
      _snapshot = null;
    });
  }

  // ---------------------------------------------------------------------------
  // Admin Actions
  // ---------------------------------------------------------------------------

  Future<void> _approveRequest(MineralAccessRequestRecord req) async {
    try {
      await _service.reviewRequest(requestId: req.id, action: 'Approve');
      await _loadDashboardData(silent: true);
      _showToast('Request for ${req.customerEmail} approved.');
    } catch (e) {
      _showToast('Failed to approve request: $e', isError: true);
    }
  }

  ThemeData _buildAdminTheme(BuildContext context) {
    final base = Theme.of(context);
    const radius12 = BorderRadius.all(Radius.circular(12));
    return base.copyWith(
      scaffoldBackgroundColor: _AdminColors.canvas,
      colorScheme: base.colorScheme.copyWith(
        primary: _AdminColors.bronze,
        secondary: _AdminColors.gold,
        surface: _AdminColors.surface,
      ),
      dividerColor: _AdminColors.border,
      dialogTheme: DialogThemeData(
        backgroundColor: _AdminColors.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 16,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: const BorderSide(color: _AdminColors.border),
        ),
        titleTextStyle: const TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.bold,
          color: _AdminColors.ink,
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: _AdminColors.surfaceWarm,
        isDense: true,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        labelStyle: const TextStyle(
          color: _AdminColors.inkMuted,
          fontSize: 13,
          fontWeight: FontWeight.w500,
        ),
        hintStyle: const TextStyle(
          color: _AdminColors.inkSubtle,
          fontSize: 13,
        ),
        border: const OutlineInputBorder(
          borderRadius: radius12,
          borderSide: BorderSide(color: _AdminColors.borderStrong),
        ),
        enabledBorder: const OutlineInputBorder(
          borderRadius: radius12,
          borderSide: BorderSide(color: _AdminColors.border),
        ),
        focusedBorder: const OutlineInputBorder(
          borderRadius: radius12,
          borderSide: BorderSide(color: _AdminColors.bronze, width: 1.5),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: _AdminColors.bronze,
          foregroundColor: Colors.white,
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          shape: const RoundedRectangleBorder(borderRadius: radius12),
          textStyle: const TextStyle(
            fontWeight: FontWeight.w600,
            fontSize: 13.5,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: _AdminColors.ink,
          side: const BorderSide(color: _AdminColors.borderStrong),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          shape: const RoundedRectangleBorder(borderRadius: radius12),
          textStyle: const TextStyle(
            fontWeight: FontWeight.w600,
            fontSize: 13,
          ),
        ),
      ),
      chipTheme: base.chipTheme.copyWith(
        backgroundColor: _AdminColors.surfaceWarm,
        selectedColor: _AdminColors.champagne,
        side: const BorderSide(color: _AdminColors.border),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        labelStyle: const TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
          color: _AdminColors.ink,
        ),
      ),
    );
  }

  Future<T?> _showLtrDialog<T>({
    required WidgetBuilder builder,
    bool barrierDismissible = true,
  }) {
    return showDialog<T>(
      context: context,
      barrierDismissible: barrierDismissible,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.ltr,
        child: Theme(
          data: _buildAdminTheme(ctx),
          child: builder(ctx),
        ),
      ),
    );
  }

  Future<void> _rejectRequestDialog(MineralAccessRequestRecord req) async {
    final reasonCtrl = TextEditingController(text: req.rejectionReason ?? '');
    final confirmed = await _showLtrDialog<bool>(
      builder: (ctx) => AlertDialog(
        title: const Text('Reject Access Request'),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Reject request from ${req.customerEmail} for ${_mineralsSummary(req.mineralKeys)}? Any active passkeys for this request will also be revoked.',
                style: const TextStyle(fontSize: 13.5, height: 1.45),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: reasonCtrl,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Rejection Reason (Optional)',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFB3261E),
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Reject Request'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;
    try {
      await _service.reviewRequest(
        requestId: req.id,
        action: 'Reject',
        rejectionReason: reasonCtrl.text.trim(),
      );
      await _loadDashboardData(silent: true);
      _showToast('Request rejected.');
    } catch (e) {
      _showToast('Failed to reject request: $e', isError: true);
    }
  }

  Future<void> _issuePasskeyDialog(MineralAccessRequestRecord req) async {
    int selectedDays = 30;
    bool useCustomExpiry = false;
    final now = DateTime.now();
    DateTime customExpiryLocal = DateTime(now.year, now.month, now.day + 1, 23, 59);
    final customCtrl = TextEditingController();
    bool useCustom = false;
    bool issuing = false;
    String? errorText;

    final issued = await _showLtrDialog<IssuedPasskeyResponse>(
      barrierDismissible: false,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            return AlertDialog(
              title: Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: _AdminColors.champagne,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: _AdminColors.gold.withValues(alpha: 0.5),
                      ),
                    ),
                    child: const Icon(
                      Icons.vpn_key_rounded,
                      size: 19,
                      color: _AdminColors.bronze,
                    ),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(child: Text('Issue Access Passkey')),
                ],
              ),
              content: SizedBox(
                width: 480,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: _AdminColors.surfaceWarm,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: _AdminColors.border),
                        ),
                        child: Column(
                          children: [
                            _kvLine('Customer', req.customerEmail),
                            const SizedBox(height: 6),
                            _kvLine(
                              'Minerals (${req.mineralKeys.length})',
                              _mineralsSummary(req.mineralKeys),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                      const Text(
                        'Passkey Validity Period',
                        style: TextStyle(
                            fontWeight: FontWeight.w600, fontSize: 13),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          ...[7, 30, 90, 365].map((days) {
                            final active =
                                !useCustomExpiry && selectedDays == days;
                            return ChoiceChip(
                              label: Text('$days days'),
                              selected: active,
                              onSelected: (_) => setModalState(() {
                                useCustomExpiry = false;
                                selectedDays = days;
                                errorText = null;
                              }),
                            );
                          }),
                          ChoiceChip(
                            avatar: const Icon(Icons.event_available_outlined,
                                size: 16),
                            label: const Text('Custom Date & Time'),
                            selected: useCustomExpiry,
                            onSelected: (_) => setModalState(() {
                              useCustomExpiry = true;
                              errorText = null;
                            }),
                          ),
                        ],
                      ),
                      if (useCustomExpiry) ...[
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF8FAFC),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: const Color(0xFFE2E8F0)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: OutlinedButton.icon(
                                      icon: const Icon(
                                          Icons.calendar_today_outlined,
                                          size: 16),
                                      label: Text(
                                        intl.DateFormat('yyyy-MM-dd')
                                            .format(customExpiryLocal),
                                      ),
                                      onPressed: () async {
                                        final today = DateTime.now();
                                        final picked = await showDatePicker(
                                          context: ctx,
                                          initialDate: customExpiryLocal.isBefore(
                                                  DateTime(today.year,
                                                      today.month, today.day))
                                              ? today
                                              : customExpiryLocal,
                                          firstDate: DateTime(today.year,
                                              today.month, today.day),
                                          lastDate: DateTime(today.year + 10),
                                          builder: (c, child) => Directionality(
                                            textDirection: TextDirection.ltr,
                                            child: child!,
                                          ),
                                        );
                                        if (picked != null) {
                                          setModalState(() {
                                            customExpiryLocal = DateTime(
                                              picked.year,
                                              picked.month,
                                              picked.day,
                                              customExpiryLocal.hour,
                                              customExpiryLocal.minute,
                                            );
                                            errorText = null;
                                          });
                                        }
                                      },
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: OutlinedButton.icon(
                                      icon: const Icon(
                                          Icons.access_time_outlined,
                                          size: 16),
                                      label: Text(
                                        intl.DateFormat('HH:mm')
                                            .format(customExpiryLocal),
                                      ),
                                      onPressed: () async {
                                        final picked = await showTimePicker(
                                          context: ctx,
                                          initialTime: TimeOfDay.fromDateTime(
                                              customExpiryLocal),
                                          builder: (c, child) => Directionality(
                                            textDirection: TextDirection.ltr,
                                            child: child!,
                                          ),
                                        );
                                        if (picked != null) {
                                          setModalState(() {
                                            customExpiryLocal = DateTime(
                                              customExpiryLocal.year,
                                              customExpiryLocal.month,
                                              customExpiryLocal.day,
                                              picked.hour,
                                              picked.minute,
                                            );
                                            errorText = null;
                                          });
                                        }
                                      },
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Text(
                                'Expires at: ${intl.DateFormat('yyyy-MM-dd HH:mm').format(customExpiryLocal)} (Local time)',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                  color: Color(0xFF475569),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 14),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text(
                          'Specify Custom Passkey (Optional)',
                          style: TextStyle(fontSize: 13.5),
                        ),
                        subtitle: const Text(
                          'Leave off for cryptographically random server generation',
                          style: TextStyle(fontSize: 11.5),
                        ),
                        value: useCustom,
                        onChanged: (v) => setModalState(() => useCustom = v),
                      ),
                      if (useCustom) ...[
                        const SizedBox(height: 8),
                        TextField(
                          controller: customCtrl,
                          textCapitalization: TextCapitalization.characters,
                          decoration: const InputDecoration(
                            labelText: 'Custom Passkey (min 8 characters)',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ],
                      if (errorText != null) ...[
                        const SizedBox(height: 12),
                        Text(
                          errorText!,
                          style: const TextStyle(
                            color: Color(0xFFB3261E),
                            fontSize: 12.5,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: issuing ? null : () => Navigator.pop(ctx),
                  child: const Text('Cancel'),
                ),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF1F6E43),
                    foregroundColor: Colors.white,
                  ),
                  onPressed: issuing
                      ? null
                      : () async {
                          if (useCustomExpiry &&
                              !customExpiryLocal.isAfter(DateTime.now())) {
                            setModalState(() => errorText =
                                'Selected expiry date and time must be in the future.');
                            return;
                          }
                          if (useCustom && customCtrl.text.trim().length < 8) {
                            setModalState(() => errorText =
                                'Custom passkey must be at least 8 characters.');
                            return;
                          }
                          setModalState(() {
                            issuing = true;
                            errorText = null;
                          });
                          try {
                            final response = await _service.issuePasskey(
                              requestId: req.id,
                              expiresInDays: selectedDays,
                              expiresAt:
                                  useCustomExpiry ? customExpiryLocal : null,
                              customPasskey: useCustom ? customCtrl.text : null,
                            );
                            if (ctx.mounted) Navigator.pop(ctx, response);
                          } catch (e) {
                            setModalState(() {
                              issuing = false;
                              errorText = e.toString();
                            });
                          }
                        },
                  icon: issuing
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.vpn_key_rounded, size: 18),
                  label: Text(issuing ? 'Generating...' : 'Generate Passkey'),
                ),
              ],
            );
          },
        );
      },
    );

    if (issued != null && mounted) {
      await _loadDashboardData(silent: true);
      await _showIssuedPasskeyModal(issued);
    }
  }

  Future<void> _showIssuedPasskeyModal(IssuedPasskeyResponse issued) async {
    await _showLtrDialog<void>(
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.verified_rounded, color: Color(0xFF1F6E43)),
            SizedBox(width: 10),
            Text('Passkey Generated Securely'),
          ],
        ),
        content: SizedBox(
          width: 460,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Share this passkey with ${issued.customerEmail} for ${_mineralsSummary(issued.mineralKeys)}:',
                style: const TextStyle(fontSize: 13.5),
              ),
              const SizedBox(height: 14),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                decoration: BoxDecoration(
                  color: const Color(0xFFF3F6F4),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFF1F6E43)),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: SelectableText(
                        issued.plainPasskey,
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 1.4,
                          color: Color(0xFF134E2E),
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Copy Passkey',
                      icon: const Icon(Icons.copy_rounded),
                      onPressed: () {
                        Clipboard.setData(
                            ClipboardData(text: issued.plainPasskey));
                        _showToast('Passkey copied to clipboard.');
                      },
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              _kvLine('Expires At', _formatDateTime(issued.expiresAt)),
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFF8E1),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFFFFD54F)),
                ),
                child: const Text(
                  'Security Notice: Only a cryptographic SHA-256 hash is stored in Supabase. Copy this passkey now — it cannot be retrieved again in plain text.',
                  style: TextStyle(fontSize: 12, color: Color(0xFF6D4C00)),
                ),
              ),
            ],
          ),
        ),
        actions: [
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Done'),
          ),
        ],
      ),
    );
  }

  Future<void> _revokeRequestAccessDialog(
      MineralAccessRequestRecord req) async {
    final reasonCtrl = TextEditingController();
    final confirmed = await _showLtrDialog<bool>(
      builder: (ctx) => AlertDialog(
        title: const Text('Revoke Customer Access'),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Revoke all active passkeys and mark request as Rejected for ${req.customerEmail} (${_mineralsSummary(req.mineralKeys)})?',
                style: const TextStyle(fontSize: 13.5, height: 1.45),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: reasonCtrl,
                decoration: const InputDecoration(
                  labelText: 'Revocation Reason (Optional)',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFB3261E),
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Revoke Access'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;
    try {
      await _service.revokeRequestAccess(
        requestId: req.id,
        reason: reasonCtrl.text.trim(),
      );
      await _loadDashboardData(silent: true);
      _showToast('Access revoked.');
    } catch (e) {
      _showToast('Failed to revoke access: $e', isError: true);
    }
  }

  Future<void> _revokeSinglePasskey(IssuedPasskeyRecord pk) async {
    final confirmed = await _showLtrDialog<bool>(
      builder: (ctx) => AlertDialog(
        title: const Text('Revoke Passkey'),
        content: Text(
          'Revoke passkey ${pk.passkeyHint} for ${pk.customerEmail} (${_mineralsSummary(pk.mineralKeys)}) immediately?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFB3261E),
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Revoke'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;
    try {
      await _service.revokePasskey(
        passkeyId: pk.id,
        reason: 'Revoked via Admin Dashboard',
      );
      await _loadDashboardData(silent: true);
      _showToast('Passkey revoked.');
    } catch (e) {
      _showToast('Failed to revoke passkey: $e', isError: true);
    }
  }

  Future<void> _showRequestDetailsDialog(MineralAccessRequestRecord req) async {
    await _showLtrDialog<void>(
      builder: (ctx) => AlertDialog(
        title: const Text('Access Request Details'),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _kvLine('Request ID', req.id),
                _kvLine('Customer Email', req.customerEmail),
                _kvLine('Status', req.status),
                _kvLine('Requested At', _formatDateTime(req.requestedAt)),
                if (req.reviewedAt != null)
                  _kvLine('Reviewed At', _formatDateTime(req.reviewedAt!)),
                if ((req.rejectionReason ?? '').isNotEmpty)
                  _kvLine('Rejection Reason', req.rejectionReason!),
                const SizedBox(height: 10),
                Text(
                  'Selected Minerals (${req.mineralKeys.length})',
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
                    color: Color(0xFF475569),
                  ),
                ),
                const SizedBox(height: 8),
                _buildMineralChips(req.mineralKeys, maxCompact: 20),
                const Divider(height: 24),
                const Text(
                  'Issued Passkeys for This Request',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5),
                ),
                const SizedBox(height: 8),
                if (req.passkeys.isEmpty)
                  const Text(
                    'No passkey has been issued yet.',
                    style: TextStyle(color: Colors.black54, fontSize: 13),
                  )
                else
                  ...req.passkeys.map(
                    (pk) => Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8F9FB),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFFE5E7EB)),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${pk.passkeyHint}  •  ${pk.effectiveStatus}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                    fontSize: 13,
                                  ),
                                ),
                                Text(
                                  'Issued: ${_formatDateTime(pk.issuedAt)} | Expires: ${_formatDateTime(pk.expiresAt)} | Uses: ${pk.useCount}',
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    color: Colors.black54,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (pk.isEffectiveActive)
                            TextButton(
                              onPressed: () {
                                Navigator.pop(ctx);
                                _revokeSinglePasskey(pk);
                              },
                              child: const Text(
                                'Revoke',
                                style: TextStyle(color: Color(0xFFB3261E)),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          if (req.status == 'Pending') ...[
            TextButton(
              onPressed: () {
                Navigator.pop(ctx);
                _rejectRequestDialog(req);
              },
              child: const Text(
                'Reject',
                style: TextStyle(color: Color(0xFFB3261E)),
              ),
            ),
            ElevatedButton(
              onPressed: () {
                Navigator.pop(ctx);
                _approveRequest(req);
              },
              child: const Text('Approve'),
            ),
          ],
          if (req.status != 'Rejected')
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF1F6E43),
                foregroundColor: Colors.white,
              ),
              onPressed: () {
                Navigator.pop(ctx);
                _issuePasskeyDialog(req);
              },
              icon: const Icon(Icons.vpn_key_rounded, size: 16),
              label: const Text('Issue Passkey'),
            ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Theme(
        data: _buildAdminTheme(context),
        child: _buildRootContent(),
      ),
    );
  }

  Widget _buildRootContent() {
    if (_checkingAuth) {
      return const Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(color: AppColors.solidBrown),
              SizedBox(height: 16),
              Text('Verifying administrator authorization...'),
            ],
          ),
        ),
      );
    }

    if (!_isAuthorizedAdmin) {
      return _buildAdminSignInScreen();
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final isDesktop = constraints.maxWidth >= 960;
        return Scaffold(
          key: _scaffoldKey,
          drawer: isDesktop
              ? null
              : Drawer(
                  width: 292,
                  backgroundColor: Colors.transparent,
                  child: _buildSidebar(),
                ),
          appBar: isDesktop
              ? null
              : AppBar(
                  backgroundColor: _AdminColors.espressoDark,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  title: Text(
                    _sectionTitle(),
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 0.2,
                    ),
                  ),
                  actions: [
                    IconButton(
                      tooltip: 'Refresh',
                      icon: const Icon(Icons.refresh_rounded),
                      onPressed: () => _loadDashboardData(),
                    ),
                  ],
                ),
          body: Row(
            children: [
              if (isDesktop) SizedBox(width: 292, child: _buildSidebar()),
              Expanded(
                child: Container(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Color(0xFFFAF7F2),
                        Color(0xFFF3EEE6),
                      ],
                    ),
                  ),
                  child: Stack(
                    children: [
                      const Positioned.fill(
                        child: IgnorePointer(
                          child: CustomPaint(
                            painter: _CanvasWatermarkPainter(),
                          ),
                        ),
                      ),
                      Column(
                        children: [
                          if (isDesktop) _buildDesktopTopBar(),
                          Expanded(child: _buildMainBody(isDesktop)),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  // ---------------------------------------------------------------------------
  // Admin Sign-In Screen (/admin gate)
  // ---------------------------------------------------------------------------

  Widget _buildAdminSignInScreen() {
    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color(0xFFF6F1E8),
              Color(0xFFEBE1D1),
            ],
          ),
        ),
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Container(
              width: 440,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: _AdminColors.surface,
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: _AdminColors.border),
                boxShadow: [
                  BoxShadow(
                    color: _AdminColors.espressoDark.withValues(alpha: 0.12),
                    blurRadius: 34,
                    offset: const Offset(0, 16),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    height: 5,
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          _AdminColors.bronzeDeep,
                          _AdminColors.bronze,
                          _AdminColors.gold,
                        ],
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(32),
                    child: Form(
                      key: _loginFormKey,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Container(
                                width: 52,
                                height: 52,
                                decoration: BoxDecoration(
                                  gradient: const LinearGradient(
                                    begin: Alignment.topLeft,
                                    end: Alignment.bottomRight,
                                    colors: [
                                      _AdminColors.bronze,
                                      _AdminColors.bronzeDeep,
                                    ],
                                  ),
                                  borderRadius: BorderRadius.circular(15),
                                  boxShadow: [
                                    BoxShadow(
                                      color: _AdminColors.bronze
                                          .withValues(alpha: 0.3),
                                      blurRadius: 12,
                                      offset: const Offset(0, 4),
                                    ),
                                  ],
                                ),
                                child: const Icon(
                                  Icons.admin_panel_settings_rounded,
                                  color: Color(0xFFFFE6B8),
                                  size: 27,
                                ),
                              ),
                              const SizedBox(width: 14),
                              const Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'AL-AMRI EXECUTIVE',
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w700,
                                        letterSpacing: 1.4,
                                        color: _AdminColors.bronze,
                                      ),
                                    ),
                                    SizedBox(height: 2),
                                    Text(
                                      'Admin Portal',
                                      style: TextStyle(
                                        fontSize: 21,
                                        fontWeight: FontWeight.bold,
                                        color: _AdminColors.ink,
                                      ),
                                    ),
                                    Text(
                                      'Mineral Access & Passkey Control',
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        color: _AdminColors.inkMuted,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 26),
                          TextFormField(
                            controller: _emailController,
                            keyboardType: TextInputType.emailAddress,
                            decoration: const InputDecoration(
                              labelText: 'Administrator Email',
                              prefixIcon: Icon(Icons.email_outlined),
                            ),
                            validator: (v) {
                              final t = (v ?? '').trim();
                              if (t.isEmpty) return 'Email is required';
                              if (!MineralAccessService.emailRegex.hasMatch(t)) {
                                return 'Enter a valid email address';
                              }
                              return null;
                            },
                          ),
                          const SizedBox(height: 16),
                          TextFormField(
                            controller: _passwordController,
                            obscureText: _obscurePassword,
                            onFieldSubmitted: (_) => _handleSignIn(),
                            decoration: InputDecoration(
                              labelText: 'Password',
                              prefixIcon: const Icon(Icons.lock_outline),
                              suffixIcon: IconButton(
                                icon: Icon(_obscurePassword
                                    ? Icons.visibility_outlined
                                    : Icons.visibility_off_outlined),
                                onPressed: () => setState(
                                    () => _obscurePassword = !_obscurePassword),
                              ),
                            ),
                            validator: (v) =>
                                (v ?? '').isEmpty ? 'Password is required' : null,
                          ),
                          if (_authError != null) ...[
                            const SizedBox(height: 14),
                            Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: const Color(0xFFFEF2F2),
                                borderRadius: BorderRadius.circular(12),
                                border:
                                    Border.all(color: const Color(0xFFFCA5A5)),
                              ),
                              child: Row(
                                children: [
                                  const Icon(Icons.error_outline,
                                      size: 18, color: Color(0xFFB91C1C)),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      _authError!,
                                      style: const TextStyle(
                                        color: Color(0xFF991B1B),
                                        fontSize: 12.5,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                          const SizedBox(height: 22),
                          ElevatedButton(
                            onPressed: _signingIn ? null : _handleSignIn,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: _AdminColors.bronze,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(vertical: 16),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            child: _signingIn
                                ? const SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : const Text(
                                    'Sign In to Admin Dashboard',
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                          ),
                          const SizedBox(height: 16),
                          const Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(Icons.verified_user_outlined,
                                  size: 14, color: _AdminColors.inkSubtle),
                              SizedBox(width: 6),
                              Text(
                                'Protected by Supabase Auth & RLS',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: _AdminColors.inkSubtle,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Sidebar & Top Bar
  // ---------------------------------------------------------------------------

  Widget _buildSidebar() {
    final adminEmail = _service.currentUser?.email ?? 'Administrator';
    final adminInitial =
        adminEmail.isNotEmpty ? adminEmail[0].toUpperCase() : 'A';

    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color(0xFF23140C),
            Color(0xFF2D1A10),
            Color(0xFF1A0F09),
          ],
        ),
        border: Border(
          right: BorderSide(color: Color(0xFF3E2B1F)),
        ),
      ),
      child: Stack(
        children: [
          const Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(
                painter: _SidebarAtmospherePainter(),
              ),
            ),
          ),
          SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 24, 20, 20),
                  child: Row(
                    children: [
                      Container(
                        width: 46,
                        height: 46,
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [
                              Color(0xFFF6D38C),
                              Color(0xFFC5823A),
                            ],
                          ),
                          borderRadius: BorderRadius.circular(13),
                          boxShadow: [
                            BoxShadow(
                              color: const Color(0xFFE5AE62)
                                  .withValues(alpha: 0.36),
                              blurRadius: 18,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                        child: const Icon(
                          Icons.diamond_outlined,
                          color: Color(0xFF22140C),
                          size: 24,
                        ),
                      ),
                      const SizedBox(width: 14),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Al-Amri Admin',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 17.5,
                                fontWeight: FontWeight.bold,
                                letterSpacing: 0.15,
                              ),
                            ),
                            SizedBox(height: 2),
                            Text(
                              'MINERAL ACCESS PORTAL',
                              style: TextStyle(
                                color: Color(0xFFD9A760),
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 1.15,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const Divider(color: Color(0xFF3C291E), height: 1),
                const Padding(
                  padding: EdgeInsets.fromLTRB(22, 20, 22, 10),
                  child: Text(
                    'MANAGEMENT',
                    style: TextStyle(
                      color: Color(0xFF9F8B7B),
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.25,
                    ),
                  ),
                ),
                _sidebarNavItem(
                  index: 0,
                  icon: Icons.inbox_rounded,
                  label: 'Mineral Access Requests',
                  badgeCount: _snapshot?.pendingRequests,
                ),
                _sidebarNavItem(
                  index: 1,
                  icon: Icons.vpn_key_rounded,
                  label: 'Issued Passkeys',
                  badgeCount: _snapshot?.activePasskeysCount,
                  badgeColor: const Color(0xFF138F4F),
                ),
                _sidebarNavItem(
                  index: 2,
                  icon: Icons.lock_outline_rounded,
                  label: 'Restricted Minerals (11)',
                ),
                const Spacer(),
                Container(
                  margin:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  padding: const EdgeInsets.all(15),
                  decoration: BoxDecoration(
                    color: const Color(0xFF21140E).withValues(alpha: 0.90),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: const Color(0xFF4B3427)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 9,
                            height: 9,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: _realtimeConnected
                                  ? const Color(0xFF2BD97C)
                                  : Colors.amber,
                              boxShadow: [
                                BoxShadow(
                                  color: (_realtimeConnected
                                          ? const Color(0xFF2BD97C)
                                          : Colors.amber)
                                      .withValues(alpha: 0.45),
                                  blurRadius: 6,
                                  spreadRadius: 1,
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 9),
                          Expanded(
                            child: Text(
                              _realtimeConnected
                                  ? 'Live Updates Active'
                                  : 'Connecting Realtime...',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      const Divider(color: Color(0xFF39271D), height: 1),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Container(
                            width: 30,
                            height: 30,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: const Color(0xFF5D3E25),
                              border: Border.all(
                                color: const Color(0xFF8B623E),
                              ),
                            ),
                            child: Text(
                              adminInitial,
                              style: const TextStyle(
                                color: Color(0xFFF3D5A5),
                                fontSize: 12.5,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              adminEmail,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Color(0xFFE7DDD3),
                                fontSize: 12.5,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                  child: SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: _handleSignOut,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFFF6C2B8),
                        side: const BorderSide(color: Color(0xFF72332A)),
                        backgroundColor:
                            const Color(0xFF3A1914).withValues(alpha: 0.88),
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      icon: const Icon(Icons.logout_rounded, size: 18),
                      label: const Text(
                        'Sign Out',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _sidebarNavItem({
    required int index,
    required IconData icon,
    required String label,
    int? badgeCount,
    Color badgeColor = const Color(0xFFD97706),
  }) {
    final active = _selectedSection == index;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 3),
      child: Material(
        color: active
            ? const Color(0xFF3B2518).withValues(alpha: 0.90)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          hoverColor: const Color(0xFF362217).withValues(alpha: 0.60),
          onTap: () {
            setState(() => _selectedSection = index);
            if (_scaffoldKey.currentState?.isDrawerOpen == true) {
              Navigator.of(context).pop();
            }
          },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: active
                    ? const Color(0xFFC9985A).withValues(alpha: 0.55)
                    : Colors.transparent,
              ),
            ),
            child: Row(
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  width: 3,
                  height: 20,
                  margin: const EdgeInsets.only(right: 11),
                  decoration: BoxDecoration(
                    color: active
                        ? const Color(0xFFE7B66F)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                Icon(
                  icon,
                  size: 19,
                  color: active
                      ? const Color(0xFFF0C27B)
                      : const Color(0xFFC89B62),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    label,
                    style: TextStyle(
                      color: active ? Colors.white : const Color(0xFFF0E8E0),
                      fontSize: 13.5,
                      fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                    ),
                  ),
                ),
                if (badgeCount != null && badgeCount > 0)
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 8.5, vertical: 3),
                    decoration: BoxDecoration(
                      color: badgeColor,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Text(
                      '$badgeCount',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _sectionTitle() {
    switch (_selectedSection) {
      case 1:
        return 'Issued Passkeys';
      case 2:
        return 'Restricted Minerals (11)';
      default:
        return 'Mineral Access Requests';
    }
  }

  String _sectionSubtitle() {
    switch (_selectedSection) {
      case 1:
        return 'Monitor active hashed credentials, expiry schedules, and usage counts';
      case 2:
        return 'Strategic minerals protected by passkey verification and row-level policy';
      default:
        return 'Review customer inquiries, approve access, and issue time-bound passkeys';
    }
  }

  Widget _buildDesktopTopBar() {
    return Container(
      padding: const EdgeInsets.fromLTRB(28, 22, 28, 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _sectionTitle(),
                  style: const TextStyle(
                    fontSize: 25,
                    fontWeight: FontWeight.bold,
                    color: _AdminColors.ink,
                    letterSpacing: -0.4,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  _sectionSubtitle(),
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    color: _AdminColors.inkMuted,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 16),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
            decoration: BoxDecoration(
              color: _realtimeConnected
                  ? const Color(0xFFE7F6EC)
                  : const Color(0xFFFFFBEB),
              borderRadius: BorderRadius.circular(24),
              border: Border.all(
                color: _realtimeConnected
                    ? const Color(0xFFB5E3C5)
                    : const Color(0xFFFDE68A),
              ),
              boxShadow: [
                BoxShadow(
                  color: _AdminColors.espressoDark.withValues(alpha: 0.04),
                  blurRadius: 8,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 7.5,
                  height: 7.5,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: _realtimeConnected
                        ? const Color(0xFF10B981)
                        : const Color(0xFFD97706),
                  ),
                ),
                const SizedBox(width: 7),
                Text(
                  _realtimeConnected ? 'Live Sync' : 'Syncing...',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: _realtimeConnected
                        ? const Color(0xFF157347)
                        : const Color(0xFF92400E),
                  ),
                ),
                if (_realtimeConnected) ...[
                  const SizedBox(width: 5),
                  const Icon(
                    Icons.sensors_rounded,
                    size: 14,
                    color: Color(0xFF157347),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 10),
          OutlinedButton.icon(
            onPressed: _loadingData ? null : () => _loadDashboardData(),
            style: OutlinedButton.styleFrom(
              backgroundColor: _AdminColors.surface,
              foregroundColor: _AdminColors.ink,
              side: const BorderSide(color: _AdminColors.borderStrong),
              padding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(24),
              ),
            ),
            icon: _loadingData
                ? const SizedBox(
                    width: 15,
                    height: 15,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: _AdminColors.bronze,
                    ),
                  )
                : const Icon(Icons.refresh_rounded, size: 17),
            label: Text(_loadingData ? 'Refreshing' : 'Refresh'),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Main Body
  // ---------------------------------------------------------------------------

  Widget _buildMainBody(bool isDesktop) {
    if (_loadingData && _snapshot == null) {
      return const Center(
        child: CircularProgressIndicator(color: AppColors.solidBrown),
      );
    }

    if (_dataError != null && _snapshot == null) {
      return Center(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 520),
          margin: const EdgeInsets.all(24),
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFFFCA5A5)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline,
                  color: Color(0xFFB3261E), size: 40),
              const SizedBox(height: 12),
              const Text(
                'Unable to Load Dashboard Data',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              Text(
                _dataError!,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 13, color: Color(0xFF475569)),
              ),
              const SizedBox(height: 16),
              ElevatedButton.icon(
                onPressed: () => _loadDashboardData(),
                icon: const Icon(Icons.refresh),
                label: const Text('Retry'),
              ),
            ],
          ),
        ),
      );
    }

    final snapshot = _snapshot ??
        const AdminDashboardSnapshot(minerals: [], requests: [], passkeys: []);

    return RefreshIndicator(
      onRefresh: () => _loadDashboardData(),
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(
          isDesktop ? 28 : 16,
          isDesktop ? 18 : 16,
          isDesktop ? 28 : 16,
          28,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildSummaryCards(snapshot),
            const SizedBox(height: 24),
            if (_selectedSection == 0)
              _buildRequestsSection(snapshot, isDesktop)
            else if (_selectedSection == 1)
              _buildPasskeysSection(snapshot, isDesktop)
            else
              _buildRestrictedMineralsSection(snapshot),
          ],
        ),
      ),
    );
  }

  Widget _buildSummaryCards(AdminDashboardSnapshot snapshot) {
    final cards = [
      _StatCardData(
        title: 'Total Requests',
        subtitle: 'All customer submissions',
        count: snapshot.totalRequests,
        icon: Icons.assignment_outlined,
        color: _AdminColors.bronze,
        bgColor: _AdminColors.champagne,
      ),
      _StatCardData(
        title: 'Pending Review',
        subtitle: 'Awaiting admin decision',
        count: snapshot.pendingRequests,
        icon: Icons.hourglass_top_rounded,
        color: const Color(0xFFB45309),
        bgColor: const Color(0xFFFEF3C7),
      ),
      _StatCardData(
        title: 'Approved Access',
        subtitle: '${snapshot.activePasskeysCount} active passkeys',
        count: snapshot.approvedRequests,
        icon: Icons.verified_outlined,
        color: const Color(0xFF15803D),
        bgColor: const Color(0xFFDCFCE7),
      ),
      _StatCardData(
        title: 'Rejected / Revoked',
        subtitle: 'Declined or revoked access',
        count: snapshot.rejectedRequests,
        icon: Icons.block_rounded,
        color: const Color(0xFFB91C1C),
        bgColor: const Color(0xFFFEE2E2),
      ),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final cols = w >= 980 ? 4 : (w >= 540 ? 2 : 1);
        const spacing = 16.0;
        final cardWidth = (w - spacing * (cols - 1)) / cols;

        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: cards
              .map(
                (c) => SizedBox(
                  width: cardWidth,
                  child: _buildStatCard(c),
                ),
              )
              .toList(),
        );
      },
    );
  }

  Widget _buildStatCard(_StatCardData data) {
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: _AdminColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: _AdminColors.border),
        boxShadow: [
          BoxShadow(
            color: _AdminColors.espressoDark.withValues(alpha: 0.05),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: 3,
            color: data.color.withValues(alpha: 0.85),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
            child: Row(
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: data.bgColor,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: data.color.withValues(alpha: 0.18),
                    ),
                  ),
                  child: Icon(data.icon, color: data.color, size: 23),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        data.title,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: _AdminColors.inkMuted,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${data.count}',
                        style: TextStyle(
                          fontSize: 26,
                          height: 1.15,
                          fontWeight: FontWeight.bold,
                          color: data.color,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        data.subtitle,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11,
                          color: _AdminColors.inkSubtle,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSurfaceCard({required List<Widget> children}) {
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: _AdminColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: _AdminColors.border),
        boxShadow: [
          BoxShadow(
            color: _AdminColors.espressoDark.withValues(alpha: 0.045),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }

  Widget _buildSectionCountBadge(int count, String singular) {
    final label = count == 1 ? '$count $singular' : '$count ${singular}s';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: _AdminColors.champagne,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: _AdminColors.gold.withValues(alpha: 0.5)),
      ),
      child: Text(
        label,
        style: const TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          color: _AdminColors.bronzeDeep,
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Section 0: Mineral Access Requests
  // ---------------------------------------------------------------------------

  Widget _buildRequestsSection(
      AdminDashboardSnapshot snapshot, bool isDesktop) {
    final restrictedMinerals =
        snapshot.minerals.where((m) => m.isRestricted).toList();

    final q = _searchQuery.trim().toLowerCase();
    final filtered = snapshot.requests.where((r) {
      if (_statusFilter != 'All' && r.status != _statusFilter) return false;
      if (_mineralFilter != 'All' && !r.mineralKeys.contains(_mineralFilter)) {
        return false;
      }
      if (q.isNotEmpty) {
        final emailMatch = r.customerEmail.toLowerCase().contains(q);
        final keyMatch = r.mineralKeys.any(
          (k) =>
              k.toLowerCase().contains(q) ||
              _mineralDisplay(k).toLowerCase().contains(q),
        );
        final hintMatch = r.passkeys
            .any((p) => p.passkeyHint.toLowerCase().contains(q));
        if (!emailMatch && !keyMatch && !hintMatch) return false;
      }
      return true;
    }).toList();

    return _buildSurfaceCard(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Access Request Queue',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: _AdminColors.ink,
                      ),
                    ),
                  ),
                  _buildSectionCountBadge(filtered.length, 'request'),
                ],
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: isDesktop ? 310 : double.infinity,
                    child: TextField(
                      controller: _searchController,
                      onChanged: (v) => setState(() => _searchQuery = v),
                      decoration: InputDecoration(
                        hintText: 'Search customer email, mineral, or passkey...',
                        prefixIcon: const Icon(Icons.search_rounded, size: 20),
                        suffixIcon: _searchQuery.isNotEmpty
                            ? IconButton(
                                icon: const Icon(Icons.clear, size: 18),
                                onPressed: () {
                                  _searchController.clear();
                                  setState(() => _searchQuery = '');
                                },
                              )
                            : null,
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 170,
                    child: DropdownButtonFormField<String>(
                      initialValue: _statusFilter,
                      isExpanded: true,
                      isDense: true,
                      decoration: const InputDecoration(labelText: 'Status'),
                      items: const [
                        DropdownMenuItem(
                            value: 'All',
                            child: Text('All Statuses',
                                overflow: TextOverflow.ellipsis)),
                        DropdownMenuItem(
                            value: 'Pending',
                            child: Text('Pending',
                                overflow: TextOverflow.ellipsis)),
                        DropdownMenuItem(
                            value: 'Approved',
                            child: Text('Approved',
                                overflow: TextOverflow.ellipsis)),
                        DropdownMenuItem(
                            value: 'Rejected',
                            child: Text('Rejected',
                                overflow: TextOverflow.ellipsis)),
                      ],
                      onChanged: (v) =>
                          setState(() => _statusFilter = v ?? 'All'),
                    ),
                  ),
                  SizedBox(
                    width: 255,
                    child: DropdownButtonFormField<String>(
                      initialValue: _mineralFilter,
                      isExpanded: true,
                      isDense: true,
                      decoration: const InputDecoration(labelText: 'Mineral'),
                      items: [
                        const DropdownMenuItem(
                          value: 'All',
                          child: Text('All 11 Minerals',
                              overflow: TextOverflow.ellipsis),
                        ),
                        ...restrictedMinerals.map(
                          (m) => DropdownMenuItem(
                            value: m.mineralKey,
                            child: Text(
                              m.displayLabel,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                      ],
                      onChanged: (v) =>
                          setState(() => _mineralFilter = v ?? 'All'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const Divider(height: 1, color: _AdminColors.border),
        if (filtered.isEmpty)
          _buildEmptyState(
            icon: Icons.inbox_outlined,
            title: 'No Mineral Access Requests Found',
            subtitle: _searchQuery.isNotEmpty ||
                    _statusFilter != 'All' ||
                    _mineralFilter != 'All'
                ? 'Try clearing your search or filter criteria.'
                : 'New customer requests submitted from the 11 restricted minerals will appear here automatically.',
          )
        else if (isDesktop)
          _buildRequestsDesktopTable(filtered)
        else
          _buildRequestsMobileList(filtered),
      ],
    );
  }

  Widget _buildResponsiveDataTable({
    required ScrollController controller,
    required Widget child,
  }) {
    return LayoutBuilder(
      builder: (context, constraints) {
        return Directionality(
          textDirection: TextDirection.ltr,
          child: Scrollbar(
            controller: controller,
            thumbVisibility: true,
            scrollbarOrientation: ScrollbarOrientation.bottom,
            child: SingleChildScrollView(
              controller: controller,
              scrollDirection: Axis.horizontal,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: ConstrainedBox(
                  constraints: BoxConstraints(minWidth: constraints.maxWidth),
                  child: child,
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildPasskeyTokenBadge(String hint, {bool isActive = false}) {
    final bg = isActive ? const Color(0xFFE6F6EC) : const Color(0xFFF6F1E9);
    final border = isActive ? const Color(0xFFB5E3C5) : _AdminColors.border;
    final fg = isActive ? const Color(0xFF156E3E) : _AdminColors.ink;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.key_rounded, size: 13.5, color: fg),
          const SizedBox(width: 6),
          Text(
            hint,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.45,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTableActionIcon({
    required String tooltip,
    required IconData icon,
    required Color color,
    required VoidCallback onPressed,
  }) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          width: 32,
          height: 32,
          margin: const EdgeInsets.only(right: 4),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.09),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(icon, size: 17, color: color),
        ),
      ),
    );
  }

  Widget _buildRequestsDesktopTable(List<MineralAccessRequestRecord> requests) {
    return _buildResponsiveDataTable(
      controller: _requestsHorizontalCtrl,
      child: DataTable(
        columnSpacing: 18,
        horizontalMargin: 18,
        headingRowHeight: 46,
        dividerThickness: 0.8,
        headingRowColor: WidgetStateProperty.all(_AdminColors.surfaceWarm),
        dataRowMinHeight: 64,
        dataRowMaxHeight: 112,
        columns: const [
          DataColumn(label: Text('CUSTOMER EMAIL', style: _thStyle)),
          DataColumn(label: Text('SELECTED MINERALS', style: _thStyle)),
          DataColumn(label: Text('REQUESTED', style: _thStyle)),
          DataColumn(label: Text('STATUS', style: _thStyle)),
          DataColumn(label: Text('PASSKEY', style: _thStyle)),
          DataColumn(label: Text('ACTIONS', style: _thStyle)),
        ],
        rows: requests.map((req) {
          final activePk = req.activePasskey;
          return DataRow(
            cells: [
              DataCell(
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircleAvatar(
                      radius: 15,
                      backgroundColor: _AdminColors.champagne,
                      child: Text(
                        req.customerEmail.isNotEmpty
                            ? req.customerEmail[0].toUpperCase()
                            : '?',
                        style: const TextStyle(
                          color: _AdminColors.bronzeDeep,
                          fontWeight: FontWeight.bold,
                          fontSize: 12.5,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 180),
                      child: Tooltip(
                        message: req.customerEmail,
                        child: Text(
                          req.customerEmail,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 13,
                            color: _AdminColors.ink,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              DataCell(
                SizedBox(
                  width: 205,
                  child: _buildMineralChips(req.mineralKeys, maxCompact: 3),
                ),
              ),
              DataCell(
                Text(
                  _formatDateTime(req.requestedAt),
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: _AdminColors.inkMuted,
                  ),
                ),
              ),
              DataCell(_buildStatusPill(req.status)),
              DataCell(
                activePk != null
                    ? _buildPasskeyTokenBadge(activePk.passkeyHint,
                        isActive: true)
                    : Text(
                        req.passkeys.isNotEmpty
                            ? req.passkeys.first.effectiveStatus
                            : 'Not Issued',
                        style: const TextStyle(
                          fontSize: 12,
                          color: _AdminColors.inkSubtle,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
              ),
              DataCell(
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _buildTableActionIcon(
                      tooltip: 'View Details',
                      icon: Icons.visibility_outlined,
                      color: _AdminColors.inkMuted,
                      onPressed: () => _showRequestDetailsDialog(req),
                    ),
                    if (req.status != 'Approved')
                      _buildTableActionIcon(
                        tooltip: 'Approve Request',
                        icon: Icons.check_circle_outline,
                        color: const Color(0xFF15803D),
                        onPressed: () => _approveRequest(req),
                      ),
                    if (req.status != 'Rejected')
                      _buildTableActionIcon(
                        tooltip: 'Issue / Generate Passkey',
                        icon: Icons.vpn_key_outlined,
                        color: _AdminColors.bronze,
                        onPressed: () => _issuePasskeyDialog(req),
                      ),
                    if (req.status == 'Pending')
                      _buildTableActionIcon(
                        tooltip: 'Reject Request',
                        icon: Icons.cancel_outlined,
                        color: const Color(0xFFB3261E),
                        onPressed: () => _rejectRequestDialog(req),
                      )
                    else if (req.status == 'Approved')
                      _buildTableActionIcon(
                        tooltip: 'Revoke Access',
                        icon: Icons.block_rounded,
                        color: const Color(0xFFB3261E),
                        onPressed: () => _revokeRequestAccessDialog(req),
                      ),
                  ],
                ),
              ),
            ],
          );
        }).toList(),
      ),
    );
  }

  Widget _buildRequestsMobileList(List<MineralAccessRequestRecord> requests) {
    return ListView.separated(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: requests.length,
      separatorBuilder: (_, __) =>
          const Divider(height: 1, color: _AdminColors.border),
      itemBuilder: (context, index) {
        final req = requests[index];
        final activePk = req.activePasskey;

        return Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  CircleAvatar(
                    radius: 15,
                    backgroundColor: _AdminColors.champagne,
                    child: Text(
                      req.customerEmail.isNotEmpty
                          ? req.customerEmail[0].toUpperCase()
                          : '?',
                      style: const TextStyle(
                        color: _AdminColors.bronzeDeep,
                        fontWeight: FontWeight.bold,
                        fontSize: 12.5,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      req.customerEmail,
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 14.5,
                        color: _AdminColors.ink,
                      ),
                    ),
                  ),
                  _buildStatusPill(req.status),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                'Selected Minerals (${req.mineralKeys.length})',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: _AdminColors.inkMuted,
                ),
              ),
              const SizedBox(height: 6),
              _buildMineralChips(req.mineralKeys, maxCompact: 11),
              const SizedBox(height: 8),
              Text(
                'Requested: ${_formatDateTime(req.requestedAt)}',
                style: const TextStyle(
                    fontSize: 12, color: _AdminColors.inkSubtle),
              ),
              if (activePk != null) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    _buildPasskeyTokenBadge(activePk.passkeyHint,
                        isActive: true),
                    Text(
                      'Expires ${_formatDateTime(activePk.expiresAt)}',
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: Color(0xFF15803D),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton(
                    onPressed: () => _showRequestDetailsDialog(req),
                    child: const Text('Details'),
                  ),
                  if (req.status != 'Approved')
                    ElevatedButton(
                      onPressed: () => _approveRequest(req),
                      child: const Text('Approve'),
                    ),
                  if (req.status != 'Rejected')
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF1F6E43),
                        foregroundColor: Colors.white,
                      ),
                      onPressed: () => _issuePasskeyDialog(req),
                      icon: const Icon(Icons.vpn_key, size: 16),
                      label: const Text('Passkey'),
                    ),
                  if (req.status == 'Pending')
                    TextButton(
                      onPressed: () => _rejectRequestDialog(req),
                      child: const Text(
                        'Reject',
                        style: TextStyle(color: Color(0xFFB91C1C)),
                      ),
                    )
                  else if (req.status == 'Approved')
                    TextButton(
                      onPressed: () => _revokeRequestAccessDialog(req),
                      child: const Text(
                        'Revoke',
                        style: TextStyle(color: Color(0xFFB91C1C)),
                      ),
                    ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  // ---------------------------------------------------------------------------
  // Section 1: Issued Passkeys
  // ---------------------------------------------------------------------------

  Widget _buildPasskeysSection(
      AdminDashboardSnapshot snapshot, bool isDesktop) {
    final filtered = snapshot.passkeys.where((pk) {
      if (_passkeyStatusFilter != 'All' &&
          pk.effectiveStatus != _passkeyStatusFilter) {
        return false;
      }
      return true;
    }).toList();

    return _buildSurfaceCard(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 12,
            children: [
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 10,
                runSpacing: 8,
                children: [
                  Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: _AdminColors.champagne,
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(
                        color: _AdminColors.gold.withValues(alpha: 0.45),
                      ),
                    ),
                    child: const Icon(
                      Icons.vpn_key_rounded,
                      size: 16,
                      color: _AdminColors.bronze,
                    ),
                  ),
                  const Text(
                    'Issued Passkeys (Hashed in Database)',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: _AdminColors.ink,
                    ),
                  ),
                  _buildSectionCountBadge(filtered.length, 'passkey'),
                ],
              ),
              SizedBox(
                width: 175,
                child: DropdownButtonFormField<String>(
                  initialValue: _passkeyStatusFilter,
                  isExpanded: true,
                  isDense: true,
                  decoration: const InputDecoration(
                    labelText: 'Passkey Status',
                    fillColor: _AdminColors.surface,
                  ),
                  items: const [
                    DropdownMenuItem(value: 'All', child: Text('All')),
                    DropdownMenuItem(value: 'Active', child: Text('Active')),
                    DropdownMenuItem(value: 'Revoked', child: Text('Revoked')),
                    DropdownMenuItem(value: 'Expired', child: Text('Expired')),
                  ],
                  onChanged: (v) =>
                      setState(() => _passkeyStatusFilter = v ?? 'All'),
                ),
              ),
            ],
          ),
        ),
        const Divider(height: 1, color: _AdminColors.border),
        if (filtered.isEmpty)
          _buildEmptyState(
            icon: Icons.vpn_key_off_outlined,
            title: 'No Passkeys Found',
            subtitle:
                'Approve a request and issue a passkey to manage issued credentials here.',
          )
        else if (isDesktop)
          _buildPasskeysDesktopTable(filtered)
        else
          _buildPasskeysMobileList(filtered),
      ],
    );
  }

  Widget _buildPasskeysDesktopTable(List<IssuedPasskeyRecord> passkeys) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: _buildResponsiveDataTable(
        controller: _passkeysHorizontalCtrl,
        child: DataTable(
          columnSpacing: 14,
          horizontalMargin: 20,
          headingRowHeight: 46,
          dividerThickness: 0.8,
          headingRowColor: WidgetStateProperty.all(const Color(0xFFF7F3EC)),
          dataRowMinHeight: 66,
          dataRowMaxHeight: 112,
          columns: const [
            DataColumn(label: Text('PASSKEY HINT', style: _thStyle)),
            DataColumn(label: Text('CUSTOMER EMAIL', style: _thStyle)),
            DataColumn(label: Text('AUTHORIZED MINERALS', style: _thStyle)),
            DataColumn(label: Text('STATUS', style: _thStyle)),
            DataColumn(label: Text('ISSUED AT', style: _thStyle)),
            DataColumn(label: Text('EXPIRES AT', style: _thStyle)),
            DataColumn(label: Text('USES', style: _thStyle)),
            DataColumn(label: Text('ACTION', style: _thStyle)),
          ],
          rows: passkeys.map((pk) {
            return DataRow(
              cells: [
                DataCell(
                  _buildPasskeyTokenBadge(
                    pk.passkeyHint,
                    isActive: pk.isEffectiveActive,
                  ),
                ),
                DataCell(
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 165),
                    child: Tooltip(
                      message: pk.customerEmail,
                      child: Text(
                        pk.customerEmail,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          color: _AdminColors.ink,
                        ),
                      ),
                    ),
                  ),
                ),
                DataCell(
                  SizedBox(
                    width: 185,
                    child: _buildMineralChips(pk.mineralKeys, maxCompact: 3),
                  ),
                ),
                DataCell(_buildStatusPill(pk.effectiveStatus)),
                DataCell(
                  Text(
                    _formatDateTime(pk.issuedAt),
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: _AdminColors.inkMuted,
                    ),
                  ),
                ),
                DataCell(
                  Text(
                    _formatDateTime(pk.expiresAt),
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: _AdminColors.inkMuted,
                    ),
                  ),
                ),
                DataCell(
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF6F1E9),
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(color: _AdminColors.border),
                    ),
                    child: Text(
                      '${pk.useCount}',
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: _AdminColors.ink,
                      ),
                    ),
                  ),
                ),
                DataCell(
                  pk.isEffectiveActive
                      ? TextButton.icon(
                          style: TextButton.styleFrom(
                            backgroundColor: const Color(0xFFFDECEC),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 7),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(20),
                              side: const BorderSide(color: Color(0xFFF5BDBD)),
                            ),
                          ),
                          onPressed: () => _revokeSinglePasskey(pk),
                          icon: const Icon(Icons.block,
                              size: 14, color: Color(0xFFB91C1C)),
                          label: const Text(
                            'Revoke',
                            style: TextStyle(
                              color: Color(0xFFB91C1C),
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        )
                      : const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 14),
                          child: Text(
                            '—',
                            style: TextStyle(color: _AdminColors.inkSubtle),
                          ),
                        ),
                ),
              ],
            );
          }).toList(),
        ),
      ),
    );
  }

  Widget _buildPasskeysMobileList(List<IssuedPasskeyRecord> passkeys) {
    return ListView.separated(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: passkeys.length,
      separatorBuilder: (_, __) =>
          const Divider(height: 1, color: _AdminColors.border),
      itemBuilder: (context, index) {
        final pk = passkeys[index];
        return Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      pk.customerEmail,
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 14.5,
                        color: _AdminColors.ink,
                      ),
                    ),
                  ),
                  _buildStatusPill(pk.effectiveStatus),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 10,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  _buildPasskeyTokenBadge(
                    pk.passkeyHint,
                    isActive: pk.isEffectiveActive,
                  ),
                  Text(
                    'Uses: ${pk.useCount}',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: _AdminColors.inkMuted,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                'Authorized Minerals (${pk.mineralKeys.length})',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: _AdminColors.inkMuted,
                ),
              ),
              const SizedBox(height: 6),
              _buildMineralChips(pk.mineralKeys, maxCompact: 11),
              const SizedBox(height: 8),
              Text(
                'Issued: ${_formatDateTime(pk.issuedAt)}  •  Expires: ${_formatDateTime(pk.expiresAt)}',
                style: const TextStyle(
                    fontSize: 12, color: _AdminColors.inkSubtle),
              ),
              if (pk.isEffectiveActive) ...[
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFFB91C1C),
                    side: const BorderSide(color: Color(0xFFFCA5A5)),
                    backgroundColor: const Color(0xFFFEF2F2),
                  ),
                  onPressed: () => _revokeSinglePasskey(pk),
                  icon: const Icon(Icons.block, size: 16),
                  label: const Text('Revoke Passkey'),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  // ---------------------------------------------------------------------------
  // Section 2: Restricted Minerals (11)
  // ---------------------------------------------------------------------------

  Widget _buildRestrictedMineralsSection(AdminDashboardSnapshot snapshot) {
    final restricted =
        snapshot.minerals.where((m) => m.isRestricted).toList();

    return _buildSurfaceCard(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Protected Strategic Minerals',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: _AdminColors.ink,
                      ),
                    ),
                    const SizedBox(height: 3),
                    const Text(
                      'Normal customers cannot view these minerals directly without an approved server-verified passkey.',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: _AdminColors.inkMuted,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              _buildSectionCountBadge(restricted.length, 'mineral'),
            ],
          ),
        ),
        const Divider(height: 1, color: _AdminColors.border),
        Padding(
          padding: const EdgeInsets.all(20),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final w = constraints.maxWidth;
              final cols = w >= 920 ? 3 : (w >= 560 ? 2 : 1);
              const spacing = 14.0;
              final cardWidth = (w - spacing * (cols - 1)) / cols;

              return Wrap(
                spacing: spacing,
                runSpacing: spacing,
                children: restricted.map((m) {
                  final reqCount = snapshot.requests
                      .where((r) => r.mineralKeys.contains(m.mineralKey))
                      .length;
                  final pendingCount = snapshot.requests
                      .where((r) =>
                          r.mineralKeys.contains(m.mineralKey) &&
                          r.status == 'Pending')
                      .length;

                  return Container(
                    width: cardWidth,
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: _AdminColors.surfaceWarm,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: _AdminColors.border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              width: 34,
                              height: 34,
                              decoration: BoxDecoration(
                                color: _AdminColors.champagne,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color:
                                      _AdminColors.gold.withValues(alpha: 0.45),
                                ),
                              ),
                              child: const Icon(
                                Icons.lock_outline_rounded,
                                size: 17,
                                color: _AdminColors.bronze,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                m.displayLabel,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 14.5,
                                  color: _AdminColors.ink,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        const Divider(height: 1, color: _AdminColors.border),
                        const SizedBox(height: 10),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'Requests: $reqCount',
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: _AdminColors.inkMuted,
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(
                                color: pendingCount > 0
                                    ? const Color(0xFFFEF3C7)
                                    : _AdminColors.surface,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: pendingCount > 0
                                      ? const Color(0xFFFDE68A)
                                      : _AdminColors.border,
                                ),
                              ),
                              child: Text(
                                'Pending: $pendingCount',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: pendingCount > 0
                                      ? const Color(0xFFB45309)
                                      : _AdminColors.inkSubtle,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  );
                }).toList(),
              );
            },
          ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Shared Helpers
  // ---------------------------------------------------------------------------

  static const TextStyle _thStyle = TextStyle(
    fontWeight: FontWeight.w700,
    fontSize: 11.5,
    letterSpacing: 0.45,
    color: _AdminColors.inkMuted,
  );

  String _mineralDisplay(String mineralKey) {
    final list = _snapshot?.minerals ?? const [];
    for (final m in list) {
      if (m.mineralKey == mineralKey) {
        return m.displayLabel;
      }
    }
    return MineralAccessService.formatMineralKeyFallback(mineralKey);
  }

  String _mineralsSummary(List<String> keys) {
    if (keys.isEmpty) return 'None';
    return keys.map(_mineralDisplay).join(', ');
  }

  Widget _buildMineralChips(List<String> keys, {int maxCompact = 3}) {
    if (keys.isEmpty) {
      return const Text(
        'None',
        style: TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
      );
    }

    final visibleKeys = keys.take(maxCompact).toList();
    final extraCount = keys.length - visibleKeys.length;

    return Wrap(
      spacing: 5,
      runSpacing: 5,
      children: [
        ...visibleKeys.map(
          (k) => Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: const Color(0xFFF4EAD9),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: const Color(0xFFCFA772).withValues(alpha: 0.55),
              ),
            ),
            child: Text(
              _mineralDisplay(k),
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: Color(0xFF4A2E1B),
              ),
            ),
          ),
        ),
        if (extraCount > 0)
          Tooltip(
            message: keys.skip(maxCompact).map(_mineralDisplay).join(', '),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: AppColors.solidBrown.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                '+$extraCount more',
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                  color: AppColors.solidBrown,
                ),
              ),
            ),
          ),
      ],
    );
  }

  String _formatDateTime(DateTime dt) {
    return intl.DateFormat('yyyy-MM-dd HH:mm').format(dt.toLocal());
  }

  Widget _buildStatusPill(String status) {
    Color fg;
    Color bg;
    Color border;
    switch (status) {
      case 'Approved':
      case 'Active':
        fg = const Color(0xFF15803D);
        bg = const Color(0xFFECFDF5);
        border = const Color(0xFFA7F3D0);
        break;
      case 'Rejected':
      case 'Revoked':
        fg = const Color(0xFFB91C1C);
        bg = const Color(0xFFFEF2F2);
        border = const Color(0xFFFECACA);
        break;
      case 'Expired':
        fg = const Color(0xFF475569);
        bg = const Color(0xFFF1F5F9);
        border = const Color(0xFFCBD5E1);
        break;
      default:
        fg = const Color(0xFFB45309);
        bg = const Color(0xFFFFFBEB);
        border = const Color(0xFFFDE68A);
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(shape: BoxShape.circle, color: fg),
          ),
          const SizedBox(width: 6),
          Text(
            status,
            style: TextStyle(
              color: fg,
              fontSize: 11.5,
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState({
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 52),
      child: Column(
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              color: _AdminColors.surfaceWarm,
              shape: BoxShape.circle,
              border: Border.all(color: _AdminColors.border),
            ),
            child: Icon(icon, size: 30, color: _AdminColors.bronze),
          ),
          const SizedBox(height: 14),
          Text(
            title,
            style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.bold,
              color: _AdminColors.ink,
            ),
          ),
          const SizedBox(height: 6),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Text(
              subtitle,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 13,
                color: _AdminColors.inkMuted,
                height: 1.45,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _kvLine(String k, String v) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 135,
            child: Text(
              '$k:',
              style: const TextStyle(
                fontWeight: FontWeight.w600,
                fontSize: 13,
                color: Color(0xFF475569),
              ),
            ),
          ),
          Expanded(
            child: SelectableText(
              v,
              style: const TextStyle(fontSize: 13, color: Color(0xFF0F172A)),
            ),
          ),
        ],
      ),
    );
  }

  void _showToast(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor:
            isError ? const Color(0xFFB3261E) : const Color(0xFF1F6E43),
      ),
    );
  }
}

class _AdminColors {
  static const Color canvas = Color(0xFFF6F3EE);
  static const Color surface = Color(0xFFFFFFFF);
  static const Color surfaceWarm = Color(0xFFFAF7F2);
  static const Color border = Color(0xFFE7DFD3);
  static const Color borderStrong = Color(0xFFD6C9B8);

  static const Color espressoDark = Color(0xFF1A1411);

  static const Color bronze = AppColors.solidBrown; // #7F4D2C
  static const Color bronzeDeep = Color(0xFF5D361D);
  static const Color gold = Color(0xFFD4A86A);
  static const Color champagne = Color(0xFFF5E9D6);

  static const Color ink = Color(0xFF1F1916);
  static const Color inkMuted = Color(0xFF63584F);
  static const Color inkSubtle = Color(0xFF8E8276);
}

class _StatCardData {
  final String title;
  final String subtitle;
  final int count;
  final IconData icon;
  final Color color;
  final Color bgColor;

  const _StatCardData({
    required this.title,
    required this.subtitle,
    required this.count,
    required this.icon,
    required this.color,
    required this.bgColor,
  });
}

class _SidebarAtmospherePainter extends CustomPainter {
  const _SidebarAtmospherePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final glowPaint = Paint()
      ..shader = RadialGradient(
        center: const Alignment(0.10, 0.25),
        radius: 0.85,
        colors: [
          const Color(0xFFB87B42).withValues(alpha: 0.22),
          const Color(0xFF5D371B).withValues(alpha: 0.08),
          Colors.transparent,
        ],
      ).createShader(Rect.fromLTWH(0, 0, size.width, size.height));
    canvas.drawRect(Rect.fromLTWH(0, 0, size.width, size.height), glowPaint);

    // Distant warm desert ridge silhouette
    final farRidge = Path()
      ..moveTo(0, size.height * 0.60)
      ..lineTo(size.width * 0.34, size.height * 0.54)
      ..lineTo(size.width * 0.62, size.height * 0.58)
      ..lineTo(size.width, size.height * 0.52)
      ..lineTo(size.width, size.height * 0.82)
      ..lineTo(0, size.height * 0.82)
      ..close();
    canvas.drawPath(
      farRidge,
      Paint()..color = const Color(0xFF472C1A).withValues(alpha: 0.42),
    );

    // Sunlit left slope of primary dune peak
    final sunlitSlope = Path()
      ..moveTo(0, size.height * 0.66)
      ..lineTo(size.width * 0.52, size.height * 0.525)
      ..lineTo(size.width * 0.48, size.height * 0.72)
      ..lineTo(0, size.height * 0.74)
      ..close();
    canvas.drawPath(
      sunlitSlope,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            const Color(0xFF8C5A31).withValues(alpha: 0.45),
            const Color(0xFF382112).withValues(alpha: 0.22),
          ],
        ).createShader(Rect.fromLTWH(0, size.height * 0.52, size.width * 0.55, size.height * 0.24)),
    );

    // Shadowed right slope of primary dune peak
    final shadowSlope = Path()
      ..moveTo(size.width * 0.52, size.height * 0.525)
      ..lineTo(size.width, size.height * 0.65)
      ..lineTo(size.width, size.height * 0.78)
      ..lineTo(size.width * 0.45, size.height * 0.75)
      ..close();
    canvas.drawPath(
      shadowSlope,
      Paint()..color = const Color(0xFF1B1009).withValues(alpha: 0.60),
    );

    // Subtle bottom fade behind the Live Updates card & Sign Out button
    final bottomFade = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Colors.transparent,
          const Color(0xFF150B06).withValues(alpha: 0.85),
        ],
      ).createShader(
          Rect.fromLTWH(0, size.height * 0.66, size.width, size.height * 0.34));
    canvas.drawRect(
      Rect.fromLTWH(0, size.height * 0.66, size.width, size.height * 0.34),
      bottomFade,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _CanvasWatermarkPainter extends CustomPainter {
  const _CanvasWatermarkPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final crystal = Path()
      ..moveTo(size.width * 0.64, 0)
      ..lineTo(size.width * 0.73, size.height * 0.14)
      ..lineTo(size.width * 0.86, size.height * 0.09)
      ..lineTo(size.width * 0.82, 0)
      ..close();
    canvas.drawPath(
      crystal,
      Paint()..color = const Color(0xFFD6C5AE).withValues(alpha: 0.16),
    );

    final facet = Path()
      ..moveTo(size.width * 0.73, size.height * 0.14)
      ..lineTo(size.width * 0.86, size.height * 0.09)
      ..lineTo(size.width * 0.81, size.height * 0.19)
      ..close();
    canvas.drawPath(
      facet,
      Paint()..color = const Color(0xFFC2AE93).withValues(alpha: 0.12),
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
