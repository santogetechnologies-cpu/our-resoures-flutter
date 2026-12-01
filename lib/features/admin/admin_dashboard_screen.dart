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

  Future<T?> _showLtrDialog<T>({
    required WidgetBuilder builder,
    bool barrierDismissible = true,
  }) {
    return showDialog<T>(
      context: context,
      barrierDismissible: barrierDismissible,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.ltr,
        child: builder(ctx),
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
              title: const Text('Issue Access Passkey'),
              content: SizedBox(
                width: 480,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _kvLine('Customer', req.customerEmail),
                      const SizedBox(height: 6),
                      _kvLine(
                        'Minerals (${req.mineralKeys.length})',
                        _mineralsSummary(req.mineralKeys),
                      ),
                      const Divider(height: 22),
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
        data: Theme.of(context).copyWith(
          scaffoldBackgroundColor: const Color(0xFFF4F6FA),
        ),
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
          drawer: isDesktop ? null : Drawer(child: _buildSidebar()),
          appBar: isDesktop
              ? null
              : AppBar(
                  backgroundColor: const Color(0xFF1E2430),
                  foregroundColor: Colors.white,
                  title: Text(_sectionTitle()),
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
              if (isDesktop) SizedBox(width: 264, child: _buildSidebar()),
              Expanded(
                child: Column(
                  children: [
                    if (isDesktop) _buildDesktopTopBar(),
                    Expanded(child: _buildMainBody(isDesktop)),
                  ],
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
      backgroundColor: const Color(0xFFF3EFE6),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Container(
            width: 430,
            padding: const EdgeInsets.all(32),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: const Color(0xFFE5DFD3)),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.08),
                  blurRadius: 24,
                  offset: const Offset(0, 10),
                ),
              ],
            ),
            child: Form(
              key: _loginFormKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                          color: AppColors.solidBrown,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: const Icon(
                          Icons.admin_panel_settings_rounded,
                          color: Colors.white,
                          size: 26,
                        ),
                      ),
                      const SizedBox(width: 14),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Admin Portal',
                              style: TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.bold,
                                color: Color(0xFF1E2430),
                              ),
                            ),
                            Text(
                              'Mineral Access & Passkey Control',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: Color(0xFF64748B),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 24),
                  TextFormField(
                    controller: _emailController,
                    keyboardType: TextInputType.emailAddress,
                    decoration: const InputDecoration(
                      labelText: 'Administrator Email',
                      prefixIcon: Icon(Icons.email_outlined),
                      border: OutlineInputBorder(),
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
                      border: const OutlineInputBorder(),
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
                        color: const Color(0xFFFDECEC),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFFE57373)),
                      ),
                      child: Text(
                        _authError!,
                        style: const TextStyle(
                          color: Color(0xFF9E1F1F),
                          fontSize: 12.5,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 20),
                  ElevatedButton(
                    onPressed: _signingIn ? null : _handleSignIn,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.solidBrown,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 15),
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
                  const SizedBox(height: 14),
                  const Text(
                    'Protected by Supabase Authentication & Row Level Security.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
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

    return Container(
      color: const Color(0xFF1A202C),
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 22, 20, 18),
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: AppColors.solidBrown,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      Icons.diamond_outlined,
                      color: Color(0xFFFFE0A3),
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Al-Amri Admin',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          'Mineral Access Portal',
                          style: TextStyle(
                            color: Color(0xFF94A3B8),
                            fontSize: 11.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const Divider(color: Color(0xFF2D3748), height: 1),
            const SizedBox(height: 14),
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
              badgeColor: const Color(0xFF1F6E43),
            ),
            _sidebarNavItem(
              index: 2,
              icon: Icons.lock_outline_rounded,
              label: 'Restricted Minerals (11)',
            ),
            const Spacer(),
            Container(
              margin: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFF242C3D),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: _realtimeConnected
                              ? const Color(0xFF34D399)
                              : Colors.amber,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _realtimeConnected
                              ? 'Live Updates Active'
                              : 'Connecting Realtime...',
                          style: const TextStyle(
                            color: Color(0xFFE2E8F0),
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    adminEmail,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Color(0xFF94A3B8),
                      fontSize: 11.5,
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 4, 14, 18),
              child: OutlinedButton.icon(
                onPressed: _handleSignOut,
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFFFCA5A5),
                  side: const BorderSide(color: Color(0xFF475569)),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
                icon: const Icon(Icons.logout_rounded, size: 18),
                label: const Text('Sign Out'),
              ),
            ),
          ],
        ),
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
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
      child: Material(
        color: active ? const Color(0xFF2D3748) : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () {
            setState(() => _selectedSection = index);
            if (_scaffoldKey.currentState?.isDrawerOpen == true) {
              Navigator.of(context).pop();
            }
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                Icon(
                  icon,
                  size: 20,
                  color: active
                      ? const Color(0xFFFFE0A3)
                      : const Color(0xFF94A3B8),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    label,
                    style: TextStyle(
                      color: active ? Colors.white : const Color(0xFFCBD5E1),
                      fontSize: 13.5,
                      fontWeight: active ? FontWeight.w600 : FontWeight.normal,
                    ),
                  ),
                ),
                if (badgeCount != null && badgeCount > 0)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: badgeColor,
                      borderRadius: BorderRadius.circular(12),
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

  Widget _buildDesktopTopBar() {
    return Container(
      height: 68,
      padding: const EdgeInsets.symmetric(horizontal: 28),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
      ),
      child: Row(
        children: [
          Text(
            _sectionTitle(),
            style: const TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.bold,
              color: Color(0xFF1E293B),
            ),
          ),
          const Spacer(),
          OutlinedButton.icon(
            onPressed: _loadingData ? null : () => _loadDashboardData(),
            icon: const Icon(Icons.refresh_rounded, size: 18),
            label: const Text('Refresh'),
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
        padding: EdgeInsets.all(isDesktop ? 28 : 16),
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
        count: snapshot.totalRequests,
        icon: Icons.assignment_outlined,
        color: const Color(0xFF1E40AF),
        bgColor: const Color(0xFFEFF6FF),
      ),
      _StatCardData(
        title: 'Pending Requests',
        count: snapshot.pendingRequests,
        icon: Icons.hourglass_top_rounded,
        color: const Color(0xFFB45309),
        bgColor: const Color(0xFFFFFBEB),
      ),
      _StatCardData(
        title: 'Approved Requests',
        count: snapshot.approvedRequests,
        icon: Icons.check_circle_outline_rounded,
        color: const Color(0xFF15803D),
        bgColor: const Color(0xFFF0FDF4),
      ),
      _StatCardData(
        title: 'Rejected Requests',
        count: snapshot.rejectedRequests,
        icon: Icons.cancel_outlined,
        color: const Color(0xFFB91C1C),
        bgColor: const Color(0xFFFEF2F2),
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
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              color: data.bgColor,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(data.icon, color: data.color, size: 24),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  data.title,
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: Color(0xFF64748B),
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '${data.count}',
                  style: TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.bold,
                    color: data.color,
                  ),
                ),
              ],
            ),
          ),
        ],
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

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.all(20),
            child: Wrap(
              spacing: 12,
              runSpacing: 12,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SizedBox(
                  width: isDesktop ? 300 : double.infinity,
                  child: TextField(
                    controller: _searchController,
                    onChanged: (v) => setState(() => _searchQuery = v),
                    decoration: InputDecoration(
                      hintText: 'Search by customer email or mineral...',
                      prefixIcon: const Icon(Icons.search, size: 20),
                      suffixIcon: _searchQuery.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.clear, size: 18),
                              onPressed: () {
                                _searchController.clear();
                                setState(() => _searchQuery = '');
                              },
                            )
                          : null,
                      isDense: true,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                  ),
                ),
                SizedBox(
                  width: 170,
                  child: DropdownButtonFormField<String>(
                    initialValue: _statusFilter,
                    isExpanded: true,
                    isDense: true,
                    decoration: InputDecoration(
                      labelText: 'Status',
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    items: const [
                      DropdownMenuItem(value: 'All', child: Text('All Statuses', overflow: TextOverflow.ellipsis)),
                      DropdownMenuItem(value: 'Pending', child: Text('Pending', overflow: TextOverflow.ellipsis)),
                      DropdownMenuItem(
                          value: 'Approved', child: Text('Approved', overflow: TextOverflow.ellipsis)),
                      DropdownMenuItem(
                          value: 'Rejected', child: Text('Rejected', overflow: TextOverflow.ellipsis)),
                    ],
                    onChanged: (v) =>
                        setState(() => _statusFilter = v ?? 'All'),
                  ),
                ),
                SizedBox(
                  width: 240,
                  child: DropdownButtonFormField<String>(
                    initialValue: _mineralFilter,
                    isExpanded: true,
                    isDense: true,
                    decoration: InputDecoration(
                      labelText: 'Mineral',
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    items: [
                      const DropdownMenuItem(
                        value: 'All',
                        child: Text('All 11 Minerals', overflow: TextOverflow.ellipsis),
                      ),
                      ...restrictedMinerals.map(
                        (m) => DropdownMenuItem(
                          value: m.mineralKey,
                          child: Text(
                            '${m.nameEn} (${m.buttonLabelAr})',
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
          ),
          const Divider(height: 1, color: Color(0xFFE2E8F0)),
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
      ),
    );
  }

  Widget _buildRequestsDesktopTable(List<MineralAccessRequestRecord> requests) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 940),
        child: DataTable(
          headingRowColor: WidgetStateProperty.all(const Color(0xFFF8FAFC)),
          dataRowMinHeight: 62,
          dataRowMaxHeight: 112,
          columns: const [
            DataColumn(label: Text('Customer Email', style: _thStyle)),
            DataColumn(label: Text('Selected Minerals', style: _thStyle)),
            DataColumn(label: Text('Request Date & Time', style: _thStyle)),
            DataColumn(label: Text('Request Status', style: _thStyle)),
            DataColumn(label: Text('Passkey', style: _thStyle)),
            DataColumn(label: Text('Actions', style: _thStyle)),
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
                        backgroundColor: const Color(0xFFEFE6D8),
                        child: Text(
                          req.customerEmail.isNotEmpty
                              ? req.customerEmail[0].toUpperCase()
                              : '?',
                          style: const TextStyle(
                            color: AppColors.solidBrown,
                            fontWeight: FontWeight.bold,
                            fontSize: 13,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      SelectableText(
                        req.customerEmail,
                        style: const TextStyle(fontWeight: FontWeight.w500),
                      ),
                    ],
                  ),
                ),
                DataCell(
                  SizedBox(
                    width: 240,
                    child: _buildMineralChips(req.mineralKeys, maxCompact: 3),
                  ),
                ),
                DataCell(Text(_formatDateTime(req.requestedAt))),
                DataCell(_buildStatusPill(req.status)),
                DataCell(
                  activePk != null
                      ? Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: const Color(0xFFEAF7EE),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: const Color(0xFF81C784),
                            ),
                          ),
                          child: Text(
                            activePk.passkeyHint,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF1F6E43),
                            ),
                          ),
                        )
                      : Text(
                          req.passkeys.isNotEmpty
                              ? req.passkeys.first.effectiveStatus
                              : 'Not Issued',
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xFF64748B),
                          ),
                        ),
                ),
                DataCell(
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: 'View Details',
                        icon: const Icon(Icons.visibility_outlined, size: 19),
                        onPressed: () => _showRequestDetailsDialog(req),
                      ),
                      if (req.status != 'Approved')
                        IconButton(
                          tooltip: 'Approve Request',
                          icon: const Icon(
                            Icons.check_circle_outline,
                            size: 19,
                            color: Color(0xFF15803D),
                          ),
                          onPressed: () => _approveRequest(req),
                        ),
                      if (req.status != 'Rejected')
                        IconButton(
                          tooltip: 'Issue / Generate Passkey',
                          icon: const Icon(
                            Icons.vpn_key_outlined,
                            size: 19,
                            color: AppColors.solidBrown,
                          ),
                          onPressed: () => _issuePasskeyDialog(req),
                        ),
                      if (req.status == 'Pending')
                        IconButton(
                          tooltip: 'Reject Request',
                          icon: const Icon(
                            Icons.cancel_outlined,
                            size: 19,
                            color: Color(0xFFB3261E),
                          ),
                          onPressed: () => _rejectRequestDialog(req),
                        )
                      else if (req.status == 'Approved')
                        IconButton(
                          tooltip: 'Revoke Access',
                          icon: const Icon(
                            Icons.block_rounded,
                            size: 19,
                            color: Color(0xFFB3261E),
                          ),
                          onPressed: () => _revokeRequestAccessDialog(req),
                        ),
                    ],
                  ),
                ),
              ],
            );
          }).toList(),
        ),
      ),
    );
  }

  Widget _buildRequestsMobileList(List<MineralAccessRequestRecord> requests) {
    return ListView.separated(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: requests.length,
      separatorBuilder: (_, __) =>
          const Divider(height: 1, color: Color(0xFFE2E8F0)),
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
                  Expanded(
                    child: Text(
                      req.customerEmail,
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 14.5,
                      ),
                    ),
                  ),
                  _buildStatusPill(req.status),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'Selected Minerals (${req.mineralKeys.length}):',
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF475569),
                ),
              ),
              const SizedBox(height: 6),
              _buildMineralChips(req.mineralKeys, maxCompact: 11),
              const SizedBox(height: 3),
              Text(
                'Requested: ${_formatDateTime(req.requestedAt)}',
                style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
              ),
              if (activePk != null) ...[
                const SizedBox(height: 4),
                Text(
                  'Active Passkey: ${activePk.passkeyHint} (Expires ${_formatDateTime(activePk.expiresAt)})',
                  style: const TextStyle(
                    fontSize: 12,
                    color: Color(0xFF1F6E43),
                    fontWeight: FontWeight.w600,
                  ),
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
                        style: TextStyle(color: Color(0xFFB3261E)),
                      ),
                    )
                  else if (req.status == 'Approved')
                    TextButton(
                      onPressed: () => _revokeRequestAccessDialog(req),
                      child: const Text(
                        'Revoke',
                        style: TextStyle(color: Color(0xFFB3261E)),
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

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.all(20),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    'Issued Passkeys (Hashed in Database)',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                ),
                SizedBox(
                  width: 170,
                  child: DropdownButtonFormField<String>(
                    initialValue: _passkeyStatusFilter,
                    isExpanded: true,
                    isDense: true,
                    decoration: InputDecoration(
                      labelText: 'Passkey Status',
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    items: const [
                      DropdownMenuItem(value: 'All', child: Text('All')),
                      DropdownMenuItem(value: 'Active', child: Text('Active')),
                      DropdownMenuItem(
                          value: 'Revoked', child: Text('Revoked')),
                      DropdownMenuItem(
                          value: 'Expired', child: Text('Expired')),
                    ],
                    onChanged: (v) =>
                        setState(() => _passkeyStatusFilter = v ?? 'All'),
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: Color(0xFFE2E8F0)),
          if (filtered.isEmpty)
            _buildEmptyState(
              icon: Icons.vpn_key_off_outlined,
              title: 'No Passkeys Found',
              subtitle:
                  'Approve a request and issue a passkey to manage issued credentials here.',
            )
          else
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 920),
                child: DataTable(
                  headingRowColor:
                      WidgetStateProperty.all(const Color(0xFFF8FAFC)),
                  dataRowMinHeight: 56,
                  dataRowMaxHeight: 110,
                  columns: const [
                    DataColumn(label: Text('Passkey Hint', style: _thStyle)),
                    DataColumn(label: Text('Customer Email', style: _thStyle)),
                    DataColumn(label: Text('Authorized Minerals', style: _thStyle)),
                    DataColumn(label: Text('Status', style: _thStyle)),
                    DataColumn(label: Text('Issued At', style: _thStyle)),
                    DataColumn(label: Text('Expires At', style: _thStyle)),
                    DataColumn(label: Text('Uses', style: _thStyle)),
                    DataColumn(label: Text('Action', style: _thStyle)),
                  ],
                  rows: filtered.map((pk) {
                    return DataRow(
                      cells: [
                        DataCell(
                          Text(
                            pk.passkeyHint,
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                        DataCell(Text(pk.customerEmail)),
                        DataCell(
                          SizedBox(
                            width: 220,
                            child: _buildMineralChips(pk.mineralKeys,
                                maxCompact: 3),
                          ),
                        ),
                        DataCell(_buildStatusPill(pk.effectiveStatus)),
                        DataCell(Text(_formatDateTime(pk.issuedAt))),
                        DataCell(Text(_formatDateTime(pk.expiresAt))),
                        DataCell(Text('${pk.useCount}')),
                        DataCell(
                          pk.isEffectiveActive
                              ? TextButton.icon(
                                  onPressed: () => _revokeSinglePasskey(pk),
                                  icon: const Icon(Icons.block,
                                      size: 16, color: Color(0xFFB3261E)),
                                  label: const Text(
                                    'Revoke',
                                    style: TextStyle(color: Color(0xFFB3261E)),
                                  ),
                                )
                              : const Text(
                                  '—',
                                  style: TextStyle(color: Color(0xFF94A3B8)),
                                ),
                        ),
                      ],
                    );
                  }).toList(),
                ),
              ),
            ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Section 2: Restricted Minerals (11)
  // ---------------------------------------------------------------------------

  Widget _buildRestrictedMineralsSection(AdminDashboardSnapshot snapshot) {
    final restricted =
        snapshot.minerals.where((m) => m.isRestricted).toList();

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Protected Strategic Minerals (11)',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 4),
          const Text(
            'Normal customers cannot view these minerals directly without an approved server-verified passkey.',
            style: TextStyle(fontSize: 13, color: Color(0xFF64748B)),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 14,
            runSpacing: 14,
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
                width: 260,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.lock_outline_rounded,
                            size: 18, color: AppColors.solidBrown),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            m.nameEn,
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 14.5,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      m.nameAr,
                      style: const TextStyle(
                        fontSize: 13,
                        color: Color(0xFF475569),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Total Requests: $reqCount  •  Pending: $pendingCount',
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFF64748B),
                      ),
                    ),
                  ],
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Shared Helpers
  // ---------------------------------------------------------------------------

  static const TextStyle _thStyle = TextStyle(
    fontWeight: FontWeight.bold,
    fontSize: 12.5,
    color: Color(0xFF475569),
  );

  String _mineralDisplay(String mineralKey) {
    final list = _snapshot?.minerals ?? const [];
    for (final m in list) {
      if (m.mineralKey == mineralKey) {
        return '${m.nameEn} (${m.buttonLabelAr})';
      }
    }
    return mineralKey;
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
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: const Color(0xFFF3ECE0),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: const Color(0xFFC59965).withValues(alpha: 0.6),
              ),
            ),
            child: Text(
              _mineralDisplay(k),
              style: const TextStyle(
                fontSize: 11,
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
    switch (status) {
      case 'Approved':
      case 'Active':
        fg = const Color(0xFF15803D);
        bg = const Color(0xFFDCFCE7);
        break;
      case 'Rejected':
      case 'Revoked':
        fg = const Color(0xFFB91C1C);
        bg = const Color(0xFFFEE2E2);
        break;
      case 'Expired':
        fg = const Color(0xFF475569);
        bg = const Color(0xFFF1F5F9);
        break;
      default:
        fg = const Color(0xFFB45309);
        bg = const Color(0xFFFEF3C7);
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        status,
        style: TextStyle(
          color: fg,
          fontSize: 12,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }

  Widget _buildEmptyState({
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 48),
      child: Column(
        children: [
          Icon(icon, size: 46, color: const Color(0xFF94A3B8)),
          const SizedBox(height: 12),
          Text(
            title,
            style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.bold,
              color: Color(0xFF334155),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 13, color: Color(0xFF64748B)),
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

class _StatCardData {
  final String title;
  final int count;
  final IconData icon;
  final Color color;
  final Color bgColor;

  const _StatCardData({
    required this.title,
    required this.count,
    required this.icon,
    required this.color,
    required this.bgColor,
  });
}
