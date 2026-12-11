import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show TextInput;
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
  // 0 = Mineral Location Access Requests, 1 = User & Customer Approvals,
  // 2 = Email Notification Status, 3 = Coordinate Audit Log, 4 = Protected Minerals (11)
  int _selectedSection = 0;
  bool _loadingData = false;
  String? _dataError;
  AdminDashboardSnapshot? _snapshot;
  RealtimeChannel? _realtimeChannel;
  bool _realtimeConnected = false;

  // Search & filters
  final _locReqHorizontalCtrl = ScrollController();
  final _locReqSearchController = TextEditingController();
  final _userHorizontalCtrl = ScrollController();
  final _userSearchController = TextEditingController();
  final _emailLogHorizontalCtrl = ScrollController();
  final _emailLogSearchController = TextEditingController();
  final _logSearchController = TextEditingController();
  String _locReqSearchQuery = '';
  String _locReqStatusFilter = 'All'; // All, Pending, Approved, Rejected, Revoked
  String _locReqMineralFilter = 'All';
  String _userSearchQuery = '';
  String _userRoleFilter = 'All'; // All, Admin, Customer
  String _userStatusFilter =
      'All'; // All, Pending, Active, Rejected, Unverified, Suspended
  String _emailLogSearchQuery = '';
  String _emailLogStatusFilter = 'All'; // All, Sent, Failed, Pending
  String _logSearchQuery = '';
  String _logActionFilter = 'All';

  @override
  void initState() {
    super.initState();
    _applyInitialQueryParams();
    _initAdminAuth();
    _authSub = Supabase.instance.client.auth.onAuthStateChange.listen((data) {
      if (data.event == AuthChangeEvent.initialSession) return;
      if (mounted && !_signingIn) {
        _verifyAdminAccess();
      }
    });
  }

  void _applyInitialQueryParams() {
    final params = Uri.base.queryParameters;
    final section = params['section']?.toLowerCase().trim();
    if (section == 'users') {
      _selectedSection = 1;
    } else if (section == 'emails') {
      _selectedSection = 2;
    } else if (section == 'logs') {
      _selectedSection = 3;
    } else if (section == 'minerals') {
      _selectedSection = 4;
    } else if (section == 'requests') {
      _selectedSection = 0;
    }
    final userId = params['userId']?.trim() ?? '';
    if (userId.isNotEmpty) {
      _selectedSection = 1;
      _userSearchQuery = userId;
      _userSearchController.text = userId;
    }
  }

  @override
  void dispose() {
    _authSub?.cancel();
    _service.unsubscribeChannel(_realtimeChannel);
    _emailController.dispose();
    _passwordController.dispose();
    _locReqHorizontalCtrl.dispose();
    _locReqSearchController.dispose();
    _userHorizontalCtrl.dispose();
    _userSearchController.dispose();
    _emailLogHorizontalCtrl.dispose();
    _emailLogSearchController.dispose();
    _logSearchController.dispose();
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
    _realtimeChannel = _service.subscribeToAdminUpdates(
      () {
        if (mounted && _isAuthorizedAdmin) {
          _loadDashboardData(silent: true);
        }
      },
      onStatusChange: (connected) {
        if (mounted && _realtimeConnected != connected) {
          setState(() => _realtimeConnected = connected);
        }
      },
    );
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
      TextInput.finishAutofillContext();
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
  // Admin Theme & Helpers
  // ---------------------------------------------------------------------------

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
                    child: AutofillGroup(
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
                                      'Mineral Location Access Control',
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
                            autofillHints: const [AutofillHints.email],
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
                            autofillHints: const [AutofillHints.password],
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
                              'LOCATION ACCESS PORTAL',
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
                  icon: Icons.pin_drop_outlined,
                  label: 'Mineral Location Access',
                  badgeCount: _snapshot?.pendingLocationRequests,
                ),
                _sidebarNavItem(
                  index: 1,
                  icon: Icons.manage_accounts_outlined,
                  label: 'User Management',
                  badgeCount: (_snapshot?.pendingRegistrationCount ?? 0) > 0
                      ? _snapshot!.pendingRegistrationCount
                      : _snapshot?.totalUsersCount,
                  badgeColor: (_snapshot?.pendingRegistrationCount ?? 0) > 0
                      ? const Color(0xFFD97706)
                      : const Color(0xFF9E6B3B),
                ),
                _sidebarNavItem(
                  index: 2,
                  icon: Icons.mark_email_read_outlined,
                  label: 'Email Notification Status',
                  badgeCount: _snapshot?.failedEmailLogsCount,
                  badgeColor: const Color(0xFFB91C1C),
                ),
                _sidebarNavItem(
                  index: 3,
                  icon: Icons.history_rounded,
                  label: 'Coordinate Audit Log',
                ),
                _sidebarNavItem(
                  index: 4,
                  icon: Icons.shield_outlined,
                  label: 'Protected Minerals (11)',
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
        return 'Customer Approvals & User Management';
      case 2:
        return 'Email Notification Status';
      case 3:
        return 'Coordinate Access & Approval Audit Log';
      case 4:
        return 'Protected Minerals (11)';
      default:
        return '11 Minerals Location Access Requests';
    }
  }

  String _sectionSubtitle() {
    switch (_selectedSection) {
      case 1:
        return 'Review pending customer registrations, approve or reject accounts, and manage user status';
      case 2:
        return 'Monitor Resend email delivery logs for registrations, approvals, rejections, and passkeys';
      case 3:
        return 'Real-time audit history of exact Latitude & Longitude requests, passkeys, approvals, and views';
      case 4:
        return '11 strategic minerals whose exact coordinates require Admin approval and passkey verification';
      default:
        return 'Review customer 11 Minerals requests, generate secure passkeys, and send approval emails';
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
              _buildLocationRequestsSection(snapshot, isDesktop)
            else if (_selectedSection == 1)
              _buildUserManagementSection(snapshot, isDesktop)
            else if (_selectedSection == 2)
              _buildEmailLogsSection(snapshot, isDesktop)
            else if (_selectedSection == 3)
              _buildLocationAuditLogTabSection(snapshot)
            else
              _buildRestrictedMineralsSection(snapshot),
          ],
        ),
      ),
    );
  }

  Widget _buildSummaryCards(AdminDashboardSnapshot snapshot) {
    final isUsersView = _selectedSection == 1;
    final isEmailsView = _selectedSection == 2;
    final locTotal = snapshot.locationRequests.length;
    final locPending = snapshot.pendingLocationRequests;
    final locApproved = snapshot.approvedLocationRequests;
    final locRejectedOrRevoked = snapshot.rejectedLocationRequests;

    final cards = isUsersView
        ? [
            _StatCardData(
              title: 'Total Customers',
              subtitle: '${snapshot.adminsCount} portal admin(s)',
              count: snapshot.totalCustomersCount,
              icon: Icons.groups_outlined,
              color: _AdminColors.bronze,
              bgColor: _AdminColors.champagne,
            ),
            _StatCardData(
              title: 'Pending Registrations',
              subtitle: 'Awaiting registration approval',
              count: snapshot.pendingRegistrationCount,
              icon: Icons.hourglass_top_rounded,
              color: const Color(0xFFC2410C),
              bgColor: const Color(0xFFFFF7ED),
            ),
            _StatCardData(
              title: 'Approved Customers',
              subtitle: 'Verified & active access',
              count: snapshot.approvedCustomersCount,
              icon: Icons.verified_user_outlined,
              color: const Color(0xFF15803D),
              bgColor: const Color(0xFFDCFCE7),
            ),
            _StatCardData(
              title: 'Rejected Customers',
              subtitle: '${snapshot.suspendedUsersCount} suspended',
              count: snapshot.rejectedCustomersCount,
              icon: Icons.person_off_outlined,
              color: const Color(0xFFB91C1C),
              bgColor: const Color(0xFFFEF2F2),
            ),
          ]
        : isEmailsView
            ? [
                _StatCardData(
                  title: 'Total Emails',
                  subtitle: 'All logged notifications',
                  count: snapshot.emailLogs.length,
                  icon: Icons.mail_outline_rounded,
                  color: _AdminColors.bronze,
                  bgColor: _AdminColors.champagne,
                ),
                _StatCardData(
                  title: 'Delivered (Sent)',
                  subtitle: 'Dispatched via Resend',
                  count: snapshot.emailLogs
                      .where((e) => e.status == 'Sent')
                      .length,
                  icon: Icons.mark_email_read_outlined,
                  color: const Color(0xFF15803D),
                  bgColor: const Color(0xFFDCFCE7),
                ),
                _StatCardData(
                  title: 'Pending Delivery',
                  subtitle: 'Queued notifications',
                  count: snapshot.emailLogs
                      .where((e) => e.status == 'Pending')
                      .length,
                  icon: Icons.schedule_send_outlined,
                  color: const Color(0xFFC2410C),
                  bgColor: const Color(0xFFFFF7ED),
                ),
                _StatCardData(
                  title: 'Failed Deliveries',
                  subtitle: 'Requires attention',
                  count: snapshot.failedEmailLogsCount,
                  icon: Icons.error_outline_rounded,
                  color: const Color(0xFFB91C1C),
                  bgColor: const Color(0xFFFEF2F2),
                ),
              ]
            : [
                _StatCardData(
                  title: 'All Minerals Requests',
                  subtitle: 'Total submitted requests',
                  count: locTotal,
                  icon: Icons.pin_drop_outlined,
                  color: _AdminColors.bronze,
                  bgColor: _AdminColors.champagne,
                ),
                _StatCardData(
                  title: 'Pending Minerals Requests',
                  subtitle: 'Awaiting passkey approval',
                  count: locPending,
                  icon: Icons.hourglass_top_rounded,
                  color: const Color(0xFFC2410C),
                  bgColor: const Color(0xFFFFF7ED),
                ),
                _StatCardData(
                  title: 'Approved Minerals Requests',
                  subtitle: 'Passkey issued & active',
                  count: locApproved,
                  icon: Icons.verified_outlined,
                  color: const Color(0xFF15803D),
                  bgColor: const Color(0xFFDCFCE7),
                ),
                _StatCardData(
                  title: 'Rejected / Revoked',
                  subtitle: 'Denied or revoked access',
                  count: locRejectedOrRevoked,
                  icon: Icons.block_rounded,
                  color: const Color(0xFF475569),
                  bgColor: const Color(0xFFF1F5F9),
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
  // Shared Table & UI Primitives
  // ---------------------------------------------------------------------------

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

  // ---------------------------------------------------------------------------
  // Section 3: Mineral Location Access Requests (Exact Lat/Lon Approval)
  // ---------------------------------------------------------------------------

  Future<void> _approveLocationRequest(LocationAccessRequestRecord req) async {
    final noteCtrl = TextEditingController(
      text: '11 Minerals access approved. Use the emailed passkey to unlock protected coordinates.',
    );
    int selectedDays = 30;
    bool useCustomExpiry = false;
    DateTime customExpiry = DateTime.now().add(const Duration(days: 30));

    final siblingPending = (_snapshot?.locationRequests ?? const [])
        .where((r) =>
            r.userId == req.userId &&
            r.status == 'Pending' &&
            r.id != req.id)
        .toList();
    bool batchApproveSiblings = siblingPending.isNotEmpty;

    final confirmed = await _showLtrDialog<bool>(
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          return AlertDialog(
            title: const Text('Approve Access & Issue Passkey'),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 490),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _kvLine('Request ID', req.id),
                    _kvLine('Customer / User', req.userName),
                    if (req.userEmail.isNotEmpty)
                      _kvLine('Customer Email', req.userEmail),
                    _kvLine('User ID', req.userId),
                    _kvLine('Mineral', _mineralDisplay(req.mineralKey)),
                    _kvLine('Location', req.locationName),
                    if (req.region.isNotEmpty) _kvLine('Region', req.region),
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF6F1E9),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: _AdminColors.border),
                      ),
                      child: const Row(
                        children: [
                          Icon(Icons.vpn_key_outlined,
                              size: 18, color: _AdminColors.bronze),
                          SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'A secure cryptographic passkey will be generated on the backend, hashed in Supabase, and emailed directly to the customer.',
                              style: TextStyle(
                                fontSize: 12,
                                color: _AdminColors.inkMuted,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'Passkey Validity Period',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.bold,
                        color: _AdminColors.ink,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [7, 14, 30, 90].map((d) {
                        final selected = !useCustomExpiry && selectedDays == d;
                        return ChoiceChip(
                          label: Text('$d Days'),
                          selected: selected,
                          onSelected: (_) => setDialogState(() {
                            useCustomExpiry = false;
                            selectedDays = d;
                          }),
                        );
                      }).followedBy([
                        ChoiceChip(
                          label: const Text('Custom Date & Time'),
                          selected: useCustomExpiry,
                          onSelected: (_) async {
                            final pickedDate = await showDatePicker(
                              context: ctx,
                              initialDate: customExpiry,
                              firstDate: DateTime.now(),
                              lastDate: DateTime.now()
                                  .add(const Duration(days: 3650)),
                            );
                            if (pickedDate == null || !ctx.mounted) return;
                            final pickedTime = await showTimePicker(
                              context: ctx,
                              initialTime:
                                  TimeOfDay.fromDateTime(customExpiry),
                            );
                            if (!ctx.mounted) return;
                            final t = pickedTime ??
                                const TimeOfDay(hour: 23, minute: 59);
                            setDialogState(() {
                              useCustomExpiry = true;
                              customExpiry = DateTime(
                                pickedDate.year,
                                pickedDate.month,
                                pickedDate.day,
                                t.hour,
                                t.minute,
                              );
                            });
                          },
                        ),
                      ]).toList(),
                    ),
                    if (useCustomExpiry) ...[
                      const SizedBox(height: 6),
                      Text(
                        'Expires at: ${_formatDateTime(customExpiry)}',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: _AdminColors.bronzeDeep,
                        ),
                      ),
                    ],
                    if (siblingPending.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      CheckboxListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        controlAffinity: ListTileControlAffinity.leading,
                        value: batchApproveSiblings,
                        onChanged: (v) => setDialogState(
                            () => batchApproveSiblings = v == true),
                        title: Text(
                          'Approve all ${siblingPending.length + 1} pending requests from ${req.userName} together (single shared email passkey)',
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 10),
                    TextField(
                      controller: noteCtrl,
                      maxLines: 2,
                      decoration: const InputDecoration(
                        labelText: 'Admin Response / Approval Note (Optional)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('Cancel'),
              ),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF15803D),
                  foregroundColor: Colors.white,
                ),
                onPressed: () => Navigator.of(ctx).pop(true),
                icon: const Icon(Icons.send_rounded, size: 18),
                label: const Text('Approve & Email Passkey'),
              ),
            ],
          );
        },
      ),
    );
    final note = noteCtrl.text.trim();
    noteCtrl.dispose();
    if (confirmed != true) return;

    final targetIds = <String>[
      req.id,
      if (batchApproveSiblings) ...siblingPending.map((e) => e.id),
    ];

    try {
      final res = await _service.approveLocationRequestsWithPasskey(
        requestIds: targetIds,
        expiresInDays: selectedDays,
        expiresAt: useCustomExpiry ? customExpiry : null,
        adminResponse: note.isEmpty ? null : note,
        forceReissue: req.status == 'Approved',
      );
      if (!mounted) return;
      if (res.duplicatePrevented) {
        _showToast(res.message);
      } else if (res.emailSent) {
        _showToast(
          'Approved ${res.approvedCount} request(s) for ${req.userName}. Passkey (${res.passkeyHint ?? ''}) emailed to ${req.userEmail}.',
        );
      } else {
        _showToast(
          'Approved ${res.approvedCount} request(s) (${res.passkeyHint ?? ''}), but email delivery failed: ${res.emailError ?? 'Unknown error'}',
          isError: true,
        );
      }
      await _loadDashboardData(silent: true);
    } catch (e) {
      if (!mounted) return;
      _showToast('Failed to approve location request: $e', isError: true);
    }
  }

  Future<void> _rejectOrRevokeLocationRequestDialog(
    LocationAccessRequestRecord req, {
    required bool isRevoke,
  }) async {
    final reasonCtrl = TextEditingController(
      text: isRevoke
          ? 'Exact location access revoked by Administrator.'
          : 'Request declined by Administrator.',
    );
    final title =
        isRevoke ? 'Revoke Exact Location Access' : 'Reject Location Request';
    final confirmed = await _showLtrDialog<bool>(
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isRevoke
                    ? 'Revoking access immediately prevents ${req.userName} from retrieving or viewing the exact Latitude & Longitude of ${req.locationName}.'
                    : 'Reject this exact coordinate request from ${req.userName} for ${req.locationName}?',
                style: const TextStyle(fontSize: 13.5, height: 1.4),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: reasonCtrl,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Admin Response / Reason',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: isRevoke
                  ? const Color(0xFF475569)
                  : const Color(0xFFB91C1C),
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(isRevoke ? 'Confirm Revoke' : 'Confirm Reject'),
          ),
        ],
      ),
    );
    final reason = reasonCtrl.text.trim();
    reasonCtrl.dispose();
    if (confirmed != true) return;

    try {
      final res = await _service.reviewLocationAccessRequest(
        requestId: req.id,
        action: isRevoke ? 'Revoke' : 'Reject',
        adminResponse: reason.isEmpty ? null : reason,
      );
      if (!mounted) return;
      if (res.duplicatePrevented) {
        _showToast(res.message);
      } else if (res.emailSent) {
        _showToast(
          isRevoke
              ? 'Access revoked & notification emailed to ${req.userEmail}.'
              : 'Request rejected & notification emailed to ${req.userEmail}.',
        );
      } else {
        _showToast(
          'Status updated (${isRevoke ? 'Revoked' : 'Rejected'}), email delivery failed: ${res.emailError ?? 'Unknown'}',
          isError: true,
        );
      }
      await _loadDashboardData(silent: true);
    } catch (e) {
      if (!mounted) return;
      _showToast('Failed to update location request: $e', isError: true);
    }
  }

  Future<void> _showLocationRequestDetailsDialog(
      LocationAccessRequestRecord req) async {
    final coordFuture = _service.fetchExactCoordinatesForAdmin(req.locationKey);
    await _showLtrDialog<void>(
      builder: (ctx) => AlertDialog(
        title: const Text('Location Access Request Details'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 540),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                _kvLine('Request ID', req.id),
                _kvLine('Customer / User', req.userName),
                _kvLine('User ID', req.userId),
                if (req.userEmail.isNotEmpty)
                  _kvLine('Customer Email', req.userEmail),
                if (req.mobileNumber.isNotEmpty)
                  _kvLine('Mobile Number', req.mobileNumber),
                _kvLine('Mineral', _mineralDisplay(req.mineralKey)),
                _kvLine('Requested Location', req.locationName),
                _kvLine(
                  'Region / District',
                  req.region.isEmpty ? 'Unspecified' : req.region,
                ),
                _kvLine('Location Key', req.locationKey),
                _kvLine('Requested At', _formatDateTime(req.requestedAt)),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      const SizedBox(
                        width: 135,
                        child: Text(
                          'Status:',
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 13,
                            color: Color(0xFF475569),
                          ),
                        ),
                      ),
                      _buildStatusPill(req.status),
                    ],
                  ),
                ),
                if (req.requestNotes != null &&
                    req.requestNotes!.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  const Text(
                    'Customer Request Notes:',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                  ),
                  const SizedBox(height: 4),
                  SelectableText(req.requestNotes!),
                ],
                if (req.adminResponse != null &&
                    req.adminResponse!.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  _kvLine('Admin Response', req.adminResponse!),
                ],
                if (req.reviewedAt != null)
                  _kvLine('Reviewed At', _formatDateTime(req.reviewedAt!)),
                if (req.requiresPasskey) ...[
                  _kvLine(
                    'Passkey Hint',
                    req.passkeyHint ?? 'Issued (hidden hash)',
                  ),
                  _kvLine(
                    'Passkey Activation',
                    req.passkeyVerifiedAt != null
                        ? 'Verified by customer at ${_formatDateTime(req.passkeyVerifiedAt!)}'
                        : 'Awaiting customer passkey verification',
                  ),
                  if (req.passkeyExpiresAt != null)
                    _kvLine(
                      'Passkey Expires',
                      _formatDateTime(req.passkeyExpiresAt!),
                    ),
                ],
                const Divider(height: 22),
                const Text(
                  'Protected Coordinates (Admin Only View)',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                ),
                const SizedBox(height: 6),
                FutureBuilder<({double latitude, double longitude})?>(
                  future: coordFuture,
                  builder: (context, snap) {
                    if (snap.connectionState == ConnectionState.waiting) {
                      return const Padding(
                        padding: EdgeInsets.symmetric(vertical: 6),
                        child: LinearProgressIndicator(minHeight: 3),
                      );
                    }
                    final coords = snap.data;
                    if (coords == null) {
                      return const Text(
                        'Exact coordinates unavailable in database (ensure migration 003 is applied).',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: _AdminColors.inkMuted,
                        ),
                      );
                    }
                    return Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF6F1E9),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: _AdminColors.border),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _kvLine(
                            'Exact Latitude',
                            coords.latitude.toStringAsFixed(6),
                          ),
                          _kvLine(
                            'Exact Longitude',
                            coords.longitude.toStringAsFixed(6),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        ),
        actions: [
          if (req.status == 'Pending' ||
              req.status == 'Rejected' ||
              req.status == 'Revoked')
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF15803D),
                foregroundColor: Colors.white,
              ),
              onPressed: () {
                Navigator.of(ctx).pop();
                _approveLocationRequest(req);
              },
              icon: const Icon(Icons.check_circle_outline, size: 18),
              label: const Text('Approve'),
            ),
          if (req.status == 'Pending')
            OutlinedButton(
              style: OutlinedButton.styleFrom(
                foregroundColor: const Color(0xFFB91C1C),
              ),
              onPressed: () {
                Navigator.of(ctx).pop();
                _rejectOrRevokeLocationRequestDialog(req, isRevoke: false);
              },
              child: const Text('Reject'),
            ),
          if (req.status == 'Approved')
            OutlinedButton(
              style: OutlinedButton.styleFrom(
                foregroundColor: const Color(0xFF475569),
              ),
              onPressed: () {
                Navigator.of(ctx).pop();
                _rejectOrRevokeLocationRequestDialog(req, isRevoke: true);
              },
              child: const Text('Revoke Access'),
            ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Widget _buildLocationRequestsSection(
      AdminDashboardSnapshot snapshot, bool isDesktop) {
    final restrictedMinerals = MineralAccessService.defaultRestrictedMinerals
        .toList()
      ..sort();

    final q = _locReqSearchQuery.trim().toLowerCase();
    final filtered = snapshot.locationRequests.where((r) {
      if (_locReqStatusFilter != 'All' && r.status != _locReqStatusFilter) {
        return false;
      }
      if (_locReqMineralFilter != 'All' &&
          r.mineralKey != _locReqMineralFilter) {
        return false;
      }
      if (q.isNotEmpty) {
        final matches = r.id.toLowerCase().contains(q) ||
            r.userName.toLowerCase().contains(q) ||
            r.userId.toLowerCase().contains(q) ||
            r.userEmail.toLowerCase().contains(q) ||
            r.mineralKey.toLowerCase().contains(q) ||
            _mineralDisplay(r.mineralKey).toLowerCase().contains(q) ||
            r.locationName.toLowerCase().contains(q) ||
            r.region.toLowerCase().contains(q);
        if (!matches) return false;
      }
      return true;
    }).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (snapshot.locationSchemaMissing)
          Container(
            margin: const EdgeInsets.only(bottom: 16),
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: const Color(0xFFFFFBEB),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFFFCD34D)),
            ),
            child: const Row(
              children: [
                Icon(Icons.warning_amber_rounded, color: Color(0xFFB45309)),
                SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Supabase migration 003_mineral_location_access_system.sql is not yet applied to the live database. Execute it in Supabase SQL Editor to enable exact coordinate requests & approval storage.',
                    style: TextStyle(
                      fontSize: 13,
                      color: Color(0xFF92400E),
                      height: 1.4,
                    ),
                  ),
                ),
              ],
            ),
          ),
        _buildSurfaceCard(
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
                          'Mineral Location Access Requests',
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
                          controller: _locReqSearchController,
                          onChanged: (v) =>
                              setState(() => _locReqSearchQuery = v),
                          decoration: InputDecoration(
                            hintText:
                                'Search request ID, customer, mineral, or location...',
                            prefixIcon:
                                const Icon(Icons.search_rounded, size: 20),
                            suffixIcon: _locReqSearchQuery.isNotEmpty
                                ? IconButton(
                                    icon: const Icon(Icons.clear, size: 18),
                                    onPressed: () {
                                      _locReqSearchController.clear();
                                      setState(() => _locReqSearchQuery = '');
                                    },
                                  )
                                : null,
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 175,
                        child: DropdownButtonFormField<String>(
                          initialValue: _locReqStatusFilter,
                          isExpanded: true,
                          isDense: true,
                          decoration: const InputDecoration(labelText: 'Status'),
                          items: const [
                            DropdownMenuItem(
                              value: 'All',
                              child: Text('All Statuses',
                                  overflow: TextOverflow.ellipsis),
                            ),
                            DropdownMenuItem(
                              value: 'Pending',
                              child: Text('Pending',
                                  overflow: TextOverflow.ellipsis),
                            ),
                            DropdownMenuItem(
                              value: 'Approved',
                              child: Text('Approved',
                                  overflow: TextOverflow.ellipsis),
                            ),
                            DropdownMenuItem(
                              value: 'Rejected',
                              child: Text('Rejected',
                                  overflow: TextOverflow.ellipsis),
                            ),
                            DropdownMenuItem(
                              value: 'Revoked',
                              child: Text('Revoked',
                                  overflow: TextOverflow.ellipsis),
                            ),
                          ],
                          onChanged: (v) =>
                              setState(() => _locReqStatusFilter = v ?? 'All'),
                        ),
                      ),
                      SizedBox(
                        width: 245,
                        child: DropdownButtonFormField<String>(
                          initialValue: _locReqMineralFilter,
                          isExpanded: true,
                          isDense: true,
                          decoration:
                              const InputDecoration(labelText: 'Mineral'),
                          items: [
                            const DropdownMenuItem(
                              value: 'All',
                              child: Text('All 11 Minerals',
                                  overflow: TextOverflow.ellipsis),
                            ),
                            ...restrictedMinerals.map(
                              (k) => DropdownMenuItem(
                                value: k,
                                child: Text(
                                  _mineralDisplay(k),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                          ],
                          onChanged: (v) => setState(
                              () => _locReqMineralFilter = v ?? 'All'),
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
                icon: Icons.pin_drop_outlined,
                title: 'No Location Access Requests Found',
                subtitle: _locReqSearchQuery.isNotEmpty ||
                        _locReqStatusFilter != 'All' ||
                        _locReqMineralFilter != 'All'
                    ? 'Try clearing your search or filter criteria.'
                    : 'Customer requests for exact Latitude & Longitude of the 11 Minerals will appear here automatically.',
              )
            else if (isDesktop)
              _buildLocationRequestsDesktopTable(filtered)
            else
              _buildLocationRequestsMobileList(filtered),
          ],
        ),
        const SizedBox(height: 20),
        _buildLocationLogsCard(snapshot.locationLogs),
      ],
    );
  }

  String _shortUuid(String id) {
    if (id.length <= 12) return id;
    return '${id.substring(0, 8)}...';
  }

  Widget _buildLocationRequestsDesktopTable(
      List<LocationAccessRequestRecord> requests) {
    return _buildResponsiveDataTable(
      controller: _locReqHorizontalCtrl,
      child: DataTable(
        columnSpacing: 16,
        horizontalMargin: 18,
        headingRowHeight: 46,
        dividerThickness: 0.8,
        headingRowColor: WidgetStateProperty.all(_AdminColors.surfaceWarm),
        dataRowMinHeight: 68,
        dataRowMaxHeight: 112,
        columns: const [
          DataColumn(label: Text('REQUEST ID', style: _thStyle)),
          DataColumn(label: Text('CUSTOMER / USER', style: _thStyle)),
          DataColumn(label: Text('MINERAL', style: _thStyle)),
          DataColumn(label: Text('REQUESTED LOCATION', style: _thStyle)),
          DataColumn(label: Text('REQUESTED AT', style: _thStyle)),
          DataColumn(label: Text('STATUS', style: _thStyle)),
          DataColumn(label: Text('ACTIONS', style: _thStyle)),
        ],
        rows: requests.map((req) {
          return DataRow(
            cells: [
              DataCell(
                Tooltip(
                  message: req.id,
                  child: Text(
                    _shortUuid(req.id),
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 12,
                      color: _AdminColors.inkMuted,
                    ),
                  ),
                ),
              ),
              DataCell(
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 210),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        req.userName,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                          color: _AdminColors.ink,
                        ),
                      ),
                      if (req.mobileNumber.isNotEmpty)
                        Text(
                          req.mobileNumber,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: _AdminColors.inkMuted,
                          ),
                        ),
                      const SizedBox(height: 2),
                      Tooltip(
                        message: req.userId,
                        child: Text(
                          'ID: ${_shortUuid(req.userId)}',
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11,
                            color: _AdminColors.inkSubtle,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              DataCell(_buildMineralChips([req.mineralKey], maxCompact: 1)),
              DataCell(
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 210),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        req.locationName,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontFamily: 'NotoKufi',
                          fontWeight: FontWeight.w600,
                          fontSize: 12.5,
                          color: _AdminColors.ink,
                        ),
                      ),
                      if (req.region.isNotEmpty)
                        Text(
                          req.region,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontFamily: 'NotoKufi',
                            fontSize: 11,
                            color: _AdminColors.inkSubtle,
                          ),
                        ),
                    ],
                  ),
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
              DataCell(
                Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildStatusPill(req.status),
                    if (req.requiresPasskey &&
                        (req.passkeyHint ?? '').isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        req.passkeyVerifiedAt != null
                            ? '${req.passkeyHint} • Verified'
                            : '${req.passkeyHint} • Sent',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: req.passkeyVerifiedAt != null
                              ? const Color(0xFF15803D)
                              : _AdminColors.bronzeDeep,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              DataCell(
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _buildTableActionIcon(
                      tooltip: 'View Request Details',
                      icon: Icons.visibility_outlined,
                      color: const Color(0xFF334155),
                      onPressed: () => _showLocationRequestDetailsDialog(req),
                    ),
                    if (req.status == 'Pending' ||
                        req.status == 'Rejected' ||
                        req.status == 'Revoked')
                      _buildTableActionIcon(
                        tooltip: 'Approve Request',
                        icon: Icons.check_circle_outline,
                        color: const Color(0xFF15803D),
                        onPressed: () => _approveLocationRequest(req),
                      ),
                    if (req.status == 'Pending')
                      _buildTableActionIcon(
                        tooltip: 'Reject Request',
                        icon: Icons.cancel_outlined,
                        color: const Color(0xFFB91C1C),
                        onPressed: () => _rejectOrRevokeLocationRequestDialog(
                          req,
                          isRevoke: false,
                        ),
                      ),
                    if (req.status == 'Approved')
                      _buildTableActionIcon(
                        tooltip: 'Revoke Access',
                        icon: Icons.block_rounded,
                        color: const Color(0xFF475569),
                        onPressed: () => _rejectOrRevokeLocationRequestDialog(
                          req,
                          isRevoke: true,
                        ),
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

  Widget _buildLocationRequestsMobileList(
      List<LocationAccessRequestRecord> requests) {
    return ListView.separated(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: requests.length,
      separatorBuilder: (_, __) =>
          const Divider(height: 1, color: _AdminColors.border),
      itemBuilder: (context, index) {
        final req = requests[index];
        return Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          req.userName,
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 14.5,
                            color: _AdminColors.ink,
                          ),
                        ),
                        Text(
                          'Req: ${_shortUuid(req.id)}  •  User: ${_shortUuid(req.userId)}',
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: _AdminColors.inkSubtle,
                          ),
                        ),
                      ],
                    ),
                  ),
                  _buildStatusPill(req.status),
                ],
              ),
              const SizedBox(height: 8),
              _buildMineralChips([req.mineralKey], maxCompact: 1),
              const SizedBox(height: 6),
              Text(
                'Location: ${req.locationName}${req.region.isNotEmpty ? ' (${req.region})' : ''}',
                style: const TextStyle(
                  fontFamily: 'NotoKufi',
                  fontSize: 12.5,
                  color: _AdminColors.ink,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Requested: ${_formatDateTime(req.requestedAt)}',
                style: const TextStyle(
                  fontSize: 12,
                  color: _AdminColors.inkSubtle,
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: () => _showLocationRequestDetailsDialog(req),
                    icon: const Icon(Icons.visibility_outlined, size: 16),
                    label: const Text('Details'),
                  ),
                  if (req.status == 'Pending' ||
                      req.status == 'Rejected' ||
                      req.status == 'Revoked')
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF15803D),
                        foregroundColor: Colors.white,
                      ),
                      onPressed: () => _approveLocationRequest(req),
                      icon: const Icon(Icons.check_circle_outline, size: 16),
                      label: const Text('Approve'),
                    ),
                  if (req.status == 'Pending')
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFFB91C1C),
                      ),
                      onPressed: () => _rejectOrRevokeLocationRequestDialog(
                        req,
                        isRevoke: false,
                      ),
                      child: const Text('Reject'),
                    ),
                  if (req.status == 'Approved')
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFF475569),
                      ),
                      onPressed: () => _rejectOrRevokeLocationRequestDialog(
                        req,
                        isRevoke: true,
                      ),
                      child: const Text('Revoke'),
                    ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildLocationLogsCard(List<LocationAccessLogRecord> logs) {
    return _buildSurfaceCard(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
          child: Row(
            children: [
              const Icon(Icons.history_rounded,
                  size: 19, color: _AdminColors.bronzeDeep),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Coordinate Access & Approval Audit Log',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                    color: _AdminColors.ink,
                  ),
                ),
              ),
              _buildSectionCountBadge(logs.length, 'event'),
            ],
          ),
        ),
        const Divider(height: 1, color: _AdminColors.border),
        if (logs.isEmpty)
          const Padding(
            padding: EdgeInsets.all(20),
            child: Text(
              'No location request approvals, rejections, revocations, or coordinate access events recorded yet.',
              style: TextStyle(fontSize: 13, color: _AdminColors.inkMuted),
            ),
          )
        else
          ListView.separated(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: logs.length > 25 ? 25 : logs.length,
            separatorBuilder: (_, __) =>
                const Divider(height: 1, color: _AdminColors.border),
            itemBuilder: (context, index) {
              final log = logs[index];
              return ListTile(
                dense: true,
                leading: _buildStatusPill(_eventToStatusLabel(log.action)),
                title: Text(
                  '${log.mineralKey} — ${log.locationKey} (${log.action})',
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: _AdminColors.ink,
                  ),
                ),
                subtitle: Text(
                  '${log.userName.isNotEmpty ? log.userName : 'User'}${log.userEmail.isNotEmpty ? ' (${log.userEmail})' : ''}${(log.userId ?? '').isNotEmpty ? ' • ID: ${_shortUuid(log.userId!)}' : ''}',
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: _AdminColors.inkMuted,
                  ),
                ),
                trailing: Text(
                  _formatDateTime(log.createdAt),
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: _AdminColors.inkSubtle,
                  ),
                ),
              );
            },
          ),
      ],
    );
  }

  String _eventToStatusLabel(String action) {
    final normalized = action.toLowerCase();
    if (normalized.contains('denied') || normalized.contains('reject')) {
      return 'Rejected';
    }
    if (normalized.contains('revok')) {
      return 'Revoked';
    }
    if (normalized.contains('approv') ||
        normalized.contains('view') ||
        normalized.contains('coordinates_accessed')) {
      return 'Approved';
    }
    return 'Pending';
  }

  // ---------------------------------------------------------------------------
  // Section 1: User Management Dashboard
  // ---------------------------------------------------------------------------

  Future<void> _approveCustomerRegistration(AdminManagedUser user) async {
    final confirmed = await _showLtrDialog<bool>(
      builder: (ctx) => AlertDialog(
        title: const Text('Verify & Approve Customer Account'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _kvLine('Full Name', user.fullName),
              _kvLine('Email', user.email),
              _kvLine(
                'Mobile Number',
                user.mobileNumber.isNotEmpty ? user.mobileNumber : 'Not provided',
              ),
              _kvLine('User ID', user.id),
              const SizedBox(height: 10),
              const Text(
                'Verifying this customer confirms their account, activates sign-in and 11 Minerals access requests, and automatically sends a confirmation email to their registered email address.',
                style: TextStyle(fontSize: 13, height: 1.4),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF15803D),
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            icon: const Icon(Icons.verified_user_outlined, size: 18),
            label: const Text('Verify & Approve'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    try {
      final res = await _service.reviewCustomerRegistration(
        targetUserId: user.id,
        decision: 'APPROVE',
      );
      if (!mounted) return;
      if (res.duplicatePrevented) {
        _showToast(res.message);
      } else if (res.emailSent) {
        _showToast(
            'Customer account verified & confirmation email sent to ${user.email}.');
      } else {
        _showToast(
          'Customer account verified, but email failed: ${res.emailError ?? 'Unknown'}',
          isError: true,
        );
      }
      await _loadDashboardData(silent: true);
    } catch (e) {
      if (!mounted) return;
      _showToast('Failed to verify customer: $e', isError: true);
    }
  }

  Future<void> _rejectCustomerRegistration(AdminManagedUser user) async {
    final reasonCtrl = TextEditingController();
    final confirmed = await _showLtrDialog<bool>(
      builder: (ctx) => AlertDialog(
        title: const Text('Reject Customer Registration'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Reject registration for ${user.fullName} (${user.email})? They will remain blocked from protected customer features and receive a rejection email.',
                style: const TextStyle(fontSize: 13.5, height: 1.4),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: reasonCtrl,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Rejection Reason (Optional)',
                  hintText: 'Include an optional note for the customer',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFB91C1C),
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            icon: const Icon(Icons.person_off_outlined, size: 18),
            label: const Text('Reject & Send Email'),
          ),
        ],
      ),
    );
    final reason = reasonCtrl.text.trim();
    reasonCtrl.dispose();
    if (confirmed != true) return;

    try {
      final res = await _service.reviewCustomerRegistration(
        targetUserId: user.id,
        decision: 'REJECT',
        rejectionReason: reason.isEmpty ? null : reason,
      );
      if (!mounted) return;
      if (res.duplicatePrevented) {
        _showToast(res.message);
      } else if (res.emailSent) {
        _showToast('Customer rejected & notification sent to ${user.email}.');
      } else {
        _showToast(
          'Customer rejected, but email failed: ${res.emailError ?? 'Unknown'}',
          isError: true,
        );
      }
      await _loadDashboardData(silent: true);
    } catch (e) {
      if (!mounted) return;
      _showToast('Failed to reject customer: $e', isError: true);
    }
  }

  Future<void> _deleteCustomerAccountDialog(AdminManagedUser user) async {
    final reasonCtrl = TextEditingController();
    final confirmed = await _showLtrDialog<bool>(
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Customer Account'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Permanently delete ${user.fullName} (${user.email}) and all of their location access requests? A notification email will automatically be sent to ${user.email}. This action cannot be undone.',
                style: const TextStyle(fontSize: 13.5, height: 1.4),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: reasonCtrl,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Deletion Reason (Optional)',
                  hintText: 'Include an optional explanation in the email',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFB91C1C),
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            icon: const Icon(Icons.delete_outline_rounded, size: 18),
            label: const Text('Delete & Send Email'),
          ),
        ],
      ),
    );
    final reason = reasonCtrl.text.trim();
    reasonCtrl.dispose();
    if (confirmed != true) return;

    try {
      final res = await _service.deleteCustomerAccount(
        targetUserId: user.id,
        reason: reason.isEmpty ? null : reason,
      );
      if (!mounted) return;
      if (res.emailSent) {
        _showToast(
          'Customer deleted & notification email sent to ${user.email}.',
        );
      } else {
        _showToast(
          'Customer deleted, but email delivery failed: ${res.emailError ?? 'Unknown'}',
          isError: true,
        );
      }
      await _loadDashboardData(silent: true);
    } catch (e) {
      if (!mounted) return;
      _showToast('Failed to delete customer: $e', isError: true);
    }
  }

  Future<void> _confirmAndRunUserAction({
    required AdminManagedUser user,
    required String action,
    required String dialogTitle,
    required String dialogBody,
    required String confirmLabel,
    Color confirmColor = _AdminColors.bronze,
    required String successToast,
  }) async {
    final confirmed = await _showLtrDialog<bool>(
      builder: (ctx) => AlertDialog(
        title: Text(dialogTitle),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Text(
            dialogBody,
            style: const TextStyle(fontSize: 13.5, height: 1.45),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: confirmColor,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(confirmLabel),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    try {
      await _service.manageUserAccount(
        targetUserId: user.id,
        action: action,
      );
      if (!mounted) return;
      _showToast(successToast);
      await _loadDashboardData(silent: true);
    } catch (e) {
      if (!mounted) return;
      _showToast('Failed to update user: $e', isError: true);
    }
  }


  Future<void> _showUserDetailsDialog(
    AdminManagedUser user,
    List<LocationAccessRequestRecord> allRequests,
  ) async {
    final userRequests =
        allRequests.where((r) => r.userId == user.id).toList();
    final isSelf = _service.currentUser?.id == user.id;

    await _showLtrDialog<void>(
      builder: (ctx) => AlertDialog(
        title: const Text('User Account Details'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _kvLine('Full Name', user.fullName),
                _kvLine('Email', user.email),
                _kvLine(
                  'Mobile Number',
                  user.mobileNumber.isNotEmpty ? user.mobileNumber : 'Not provided',
                ),
                _kvLine('User ID', user.id),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      const SizedBox(
                        width: 135,
                        child: Text(
                          'Role & Status:',
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 13,
                            color: Color(0xFF475569),
                          ),
                        ),
                      ),
                      _buildUserRoleBadge(user),
                      const SizedBox(width: 8),
                      _buildStatusPill(user.accountStatusLabel),
                    ],
                  ),
                ),
                _kvLine('Registered At', _formatDateTime(user.createdAt)),
                _kvLine(
                  'Email Confirmed',
                  user.emailConfirmedAt != null
                      ? _formatDateTime(user.emailConfirmedAt!)
                      : 'Not verified yet',
                ),
                _kvLine(
                  'Last Sign-In',
                  user.lastSignInAt != null
                      ? _formatDateTime(user.lastSignInAt!)
                      : 'Never signed in',
                ),
                if (!user.isAdmin) ...[
                  _kvLine('Registration Approval', user.approvalStatus),
                  if ((user.rejectionReason ?? '').isNotEmpty)
                    _kvLine('Rejection Reason', user.rejectionReason!),
                ],
                const Divider(height: 22),
                Text(
                  'Location Access Requests (${userRequests.length})',
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 13.5,
                    color: _AdminColors.ink,
                  ),
                ),
                const SizedBox(height: 8),
                if (userRequests.isEmpty)
                  const Text(
                    'This user has not submitted any coordinate access requests yet.',
                    style: TextStyle(fontSize: 12.5, color: _AdminColors.inkMuted),
                  )
                else
                  ...userRequests.take(10).map(
                        (r) => Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: _AdminColors.surfaceWarm,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: _AdminColors.border),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '${_mineralDisplay(r.mineralKey)} — ${r.locationName}',
                                      style: const TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600,
                                        color: _AdminColors.ink,
                                      ),
                                    ),
                                    Text(
                                      'Requested: ${_formatDateTime(r.requestedAt)}',
                                      style: const TextStyle(
                                        fontSize: 11,
                                        color: _AdminColors.inkSubtle,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              _buildStatusPill(r.status),
                            ],
                          ),
                        ),
                      ),
              ],
            ),
          ),
        ),
        actions: [
          if (!isSelf && !user.isAdmin && user.approvalStatus != 'Approved')
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF15803D),
                foregroundColor: Colors.white,
              ),
              onPressed: () {
                Navigator.of(ctx).pop();
                _approveCustomerRegistration(user);
              },
              icon: const Icon(Icons.verified_user_outlined, size: 17),
              label: const Text('Verify & Approve'),
            ),
          if (!isSelf && !user.isAdmin && user.approvalStatus == 'Pending')
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: const Color(0xFFB91C1C),
              ),
              onPressed: () {
                Navigator.of(ctx).pop();
                _rejectCustomerRegistration(user);
              },
              icon: const Icon(Icons.person_off_outlined, size: 17),
              label: const Text('Reject'),
            ),
          if (!user.isEmailConfirmed && user.approvalStatus == 'Approved')
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF15803D),
                foregroundColor: Colors.white,
              ),
              onPressed: () {
                Navigator.of(ctx).pop();
                _confirmAndRunUserAction(
                  user: user,
                  action: 'CONFIRM_EMAIL',
                  dialogTitle: 'Verify User Email',
                  dialogBody:
                      'Confirm email address for ${user.email} and send a confirmation email?',
                  confirmLabel: 'Verify Email',
                  confirmColor: const Color(0xFF15803D),
                  successToast: '${user.email} verified & emailed.',
                );
              },
              icon: const Icon(Icons.mark_email_read_outlined, size: 17),
              label: const Text('Verify Email'),
            ),
          if (!isSelf && !user.isAdmin)
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: const Color(0xFFB91C1C),
              ),
              onPressed: () {
                Navigator.of(ctx).pop();
                _deleteCustomerAccountDialog(user);
              },
              icon: const Icon(Icons.delete_outline_rounded, size: 17),
              label: const Text('Delete'),
            ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Widget _buildUserRoleBadge(AdminManagedUser user) {
    final isSuper = user.adminRole == 'super_admin';
    final bg = user.isAdmin
        ? (isSuper ? const Color(0xFF3A2316) : _AdminColors.champagne)
        : const Color(0xFFF1F5F9);
    final fg = user.isAdmin
        ? (isSuper ? const Color(0xFFF6D38C) : _AdminColors.bronzeDeep)
        : const Color(0xFF475569);
    final border = user.isAdmin
        ? (isSuper
            ? const Color(0xFF6B442A)
            : _AdminColors.gold.withValues(alpha: 0.6))
        : const Color(0xFFCBD5E1);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: border),
      ),
      child: Text(
        user.roleLabel,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: fg,
        ),
      ),
    );
  }

  Widget _buildUserManagementSection(
      AdminDashboardSnapshot snapshot, bool isDesktop) {
    final q = _userSearchQuery.trim().toLowerCase();
    final filtered = snapshot.users.where((u) {
      if (_userRoleFilter == 'Admin' && !u.isAdmin) return false;
      if (_userRoleFilter == 'Customer' && u.isAdmin) return false;
      if (_userStatusFilter != 'All' &&
          u.accountStatusLabel != _userStatusFilter) {
        return false;
      }
      if (q.isNotEmpty) {
        final match = u.fullName.toLowerCase().contains(q) ||
            u.email.toLowerCase().contains(q) ||
            u.mobileNumber.toLowerCase().contains(q) ||
            u.id.toLowerCase().contains(q);
        if (!match) return false;
      }
      return true;
    }).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (snapshot.userSchemaMissing)
          Container(
            margin: const EdgeInsets.only(bottom: 16),
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: const Color(0xFFFFFBEB),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFFFCD34D)),
            ),
            child: const Row(
              children: [
                Icon(Icons.warning_amber_rounded, color: Color(0xFFB45309)),
                SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Supabase migration 004_admin_user_management.sql is not applied yet. Run it in Supabase SQL Editor to enable full user management.',
                    style: TextStyle(
                      fontSize: 13,
                      color: Color(0xFF92400E),
                      height: 1.4,
                    ),
                  ),
                ),
              ],
            ),
          ),
        _buildSurfaceCard(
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
                          'Registered Users & Role Directory',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            color: _AdminColors.ink,
                          ),
                        ),
                      ),
                      _buildSectionCountBadge(filtered.length, 'user'),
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
                          controller: _userSearchController,
                          onChanged: (v) =>
                              setState(() => _userSearchQuery = v),
                          decoration: InputDecoration(
                            hintText:
                                'Search name, email, mobile number, or user ID...',
                            prefixIcon:
                                const Icon(Icons.search_rounded, size: 20),
                            suffixIcon: _userSearchQuery.isNotEmpty
                                ? IconButton(
                                    icon: const Icon(Icons.clear, size: 18),
                                    onPressed: () {
                                      _userSearchController.clear();
                                      setState(() => _userSearchQuery = '');
                                    },
                                  )
                                : null,
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 170,
                        child: DropdownButtonFormField<String>(
                          initialValue: _userRoleFilter,
                          isExpanded: true,
                          isDense: true,
                          decoration: const InputDecoration(labelText: 'Role'),
                          items: const [
                            DropdownMenuItem(
                              value: 'All',
                              child: Text('All Roles',
                                  overflow: TextOverflow.ellipsis),
                            ),
                            DropdownMenuItem(
                              value: 'Customer',
                              child: Text('Customer',
                                  overflow: TextOverflow.ellipsis),
                            ),
                            DropdownMenuItem(
                              value: 'Admin',
                              child: Text('Admin',
                                  overflow: TextOverflow.ellipsis),
                            ),
                          ],
                          onChanged: (v) =>
                              setState(() => _userRoleFilter = v ?? 'All'),
                        ),
                      ),
                      SizedBox(
                        width: 190,
                        child: DropdownButtonFormField<String>(
                          initialValue: _userStatusFilter,
                          isExpanded: true,
                          isDense: true,
                          decoration:
                              const InputDecoration(labelText: 'Account Status'),
                          items: const [
                            DropdownMenuItem(
                              value: 'All',
                              child: Text('All Statuses',
                                  overflow: TextOverflow.ellipsis),
                            ),
                            DropdownMenuItem(
                              value: 'Pending',
                              child: Text('Pending Approval',
                                  overflow: TextOverflow.ellipsis),
                            ),
                            DropdownMenuItem(
                              value: 'Active',
                              child: Text('Approved / Active',
                                  overflow: TextOverflow.ellipsis),
                            ),
                            DropdownMenuItem(
                              value: 'Rejected',
                              child: Text('Rejected',
                                  overflow: TextOverflow.ellipsis),
                            ),
                            DropdownMenuItem(
                              value: 'Unverified',
                              child: Text('Unverified',
                                  overflow: TextOverflow.ellipsis),
                            ),
                            DropdownMenuItem(
                              value: 'Suspended',
                              child: Text('Suspended',
                                  overflow: TextOverflow.ellipsis),
                            ),
                          ],
                          onChanged: (v) =>
                              setState(() => _userStatusFilter = v ?? 'All'),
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
                icon: Icons.manage_accounts_outlined,
                title: 'No Matching Users Found',
                subtitle: _userSearchQuery.isNotEmpty ||
                        _userRoleFilter != 'All' ||
                        _userStatusFilter != 'All'
                    ? 'Try clearing your search or filter criteria.'
                    : 'Registered customers and portal administrators will appear here.',
              )
            else if (isDesktop)
              _buildUsersDesktopTable(filtered, snapshot.locationRequests)
            else
              _buildUsersMobileList(filtered, snapshot.locationRequests),
          ],
        ),
      ],
    );
  }

  Widget _buildUsersDesktopTable(
    List<AdminManagedUser> users,
    List<LocationAccessRequestRecord> allRequests,
  ) {
    final currentUid = _service.currentUser?.id;
    return _buildResponsiveDataTable(
      controller: _userHorizontalCtrl,
      child: DataTable(
        columnSpacing: 16,
        horizontalMargin: 18,
        headingRowHeight: 46,
        dividerThickness: 0.8,
        headingRowColor: WidgetStateProperty.all(_AdminColors.surfaceWarm),
        dataRowMinHeight: 70,
        dataRowMaxHeight: 112,
        columns: const [
          DataColumn(label: Text('USER', style: _thStyle)),
          DataColumn(label: Text('MOBILE', style: _thStyle)),
          DataColumn(label: Text('ROLE', style: _thStyle)),
          DataColumn(label: Text('STATUS', style: _thStyle)),
          DataColumn(label: Text('REQUESTS', style: _thStyle)),
          DataColumn(label: Text('JOINED', style: _thStyle)),
          DataColumn(label: Text('ACTIONS', style: _thStyle)),
        ],
        rows: users.map((u) {
          final isSelf = currentUid == u.id;
          final initial = u.fullName.isNotEmpty
              ? u.fullName[0].toUpperCase()
              : (u.email.isNotEmpty ? u.email[0].toUpperCase() : '?');
          return DataRow(
            cells: [
              DataCell(
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircleAvatar(
                      radius: 16,
                      backgroundColor: _AdminColors.champagne,
                      child: Text(
                        initial,
                        style: const TextStyle(
                          color: _AdminColors.bronzeDeep,
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 210),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            u.fullName,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 13,
                              color: _AdminColors.ink,
                            ),
                          ),
                          Text(
                            u.email,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: _AdminColors.inkMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              DataCell(
                Text(
                  u.mobileNumber.isNotEmpty ? u.mobileNumber : '—',
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: _AdminColors.inkMuted,
                  ),
                ),
              ),
              DataCell(_buildUserRoleBadge(u)),
              DataCell(_buildStatusPill(u.accountStatusLabel)),
              DataCell(
                Text(
                  '${u.totalRequests} total (${u.pendingRequests} pending / ${u.approvedRequests} approved)',
                  style: const TextStyle(
                    fontSize: 12,
                    color: _AdminColors.inkMuted,
                  ),
                ),
              ),
              DataCell(
                Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _formatDateTime(u.createdAt),
                      style: const TextStyle(
                        fontSize: 12,
                        color: _AdminColors.inkMuted,
                      ),
                    ),
                    Text(
                      u.lastSignInAt != null
                          ? 'Last: ${_formatDateTime(u.lastSignInAt!)}'
                          : 'Never signed in',
                      style: const TextStyle(
                        fontSize: 11,
                        color: _AdminColors.inkSubtle,
                      ),
                    ),
                  ],
                ),
              ),
              DataCell(
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _buildTableActionIcon(
                      tooltip: 'View User Details',
                      icon: Icons.visibility_outlined,
                      color: const Color(0xFF334155),
                      onPressed: () => _showUserDetailsDialog(u, allRequests),
                    ),
                    if (!isSelf && !u.isAdmin && u.approvalStatus != 'Approved')
                      _buildTableActionIcon(
                        tooltip: 'Verify & Approve Customer Account',
                        icon: Icons.verified_user_outlined,
                        color: const Color(0xFF15803D),
                        onPressed: () => _approveCustomerRegistration(u),
                      ),
                    if (!isSelf && !u.isAdmin && u.approvalStatus == 'Pending')
                      _buildTableActionIcon(
                        tooltip: 'Reject Customer Registration',
                        icon: Icons.person_off_outlined,
                        color: const Color(0xFFB91C1C),
                        onPressed: () => _rejectCustomerRegistration(u),
                      ),
                    if (!u.isEmailConfirmed && u.approvalStatus == 'Approved')
                      _buildTableActionIcon(
                        tooltip: 'Verify User Email',
                        icon: Icons.mark_email_read_outlined,
                        color: const Color(0xFF15803D),
                        onPressed: () => _confirmAndRunUserAction(
                          user: u,
                          action: 'CONFIRM_EMAIL',
                          dialogTitle: 'Verify User Email',
                          dialogBody:
                              'Confirm email address for ${u.email} and send a confirmation email?',
                          confirmLabel: 'Verify Email',
                          confirmColor: const Color(0xFF15803D),
                          successToast: '${u.email} verified & emailed.',
                        ),
                      ),
                    if (!isSelf)
                      _buildTableActionIcon(
                        tooltip: u.isSuspended
                            ? 'Reactivate User'
                            : 'Suspend User',
                        icon: u.isSuspended
                            ? Icons.check_circle_outline
                            : Icons.block_rounded,
                        color: u.isSuspended
                            ? const Color(0xFF15803D)
                            : const Color(0xFFB91C1C),
                        onPressed: () => _confirmAndRunUserAction(
                          user: u,
                          action: u.isSuspended ? 'UNSUSPEND' : 'SUSPEND',
                          dialogTitle: u.isSuspended
                              ? 'Reactivate User'
                              : 'Suspend User',
                          dialogBody: u.isSuspended
                              ? 'Allow ${u.email} to sign in and submit requests again?'
                              : 'Suspend ${u.email}? They will be blocked from signing in until reactivated.',
                          confirmLabel:
                              u.isSuspended ? 'Reactivate' : 'Suspend',
                          confirmColor: u.isSuspended
                              ? const Color(0xFF15803D)
                              : const Color(0xFFB91C1C),
                          successToast: u.isSuspended
                              ? '${u.email} reactivated.'
                              : '${u.email} suspended.',
                        ),
                      ),
                    if (!isSelf && !u.isAdmin)
                      _buildTableActionIcon(
                        tooltip: 'Delete Customer Account',
                        icon: Icons.delete_outline_rounded,
                        color: const Color(0xFFB91C1C),
                        onPressed: () => _deleteCustomerAccountDialog(u),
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

  Widget _buildUsersMobileList(
    List<AdminManagedUser> users,
    List<LocationAccessRequestRecord> allRequests,
  ) {
    final currentUid = _service.currentUser?.id;
    return ListView.separated(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: users.length,
      separatorBuilder: (_, __) =>
          const Divider(height: 1, color: _AdminColors.border),
      itemBuilder: (context, index) {
        final u = users[index];
        final isSelf = currentUid == u.id;
        return Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          u.fullName,
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 14.5,
                            color: _AdminColors.ink,
                          ),
                        ),
                        Text(
                          u.email,
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: _AdminColors.inkMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  _buildStatusPill(u.accountStatusLabel),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  _buildUserRoleBadge(u),
                  if (u.mobileNumber.isNotEmpty)
                    Text(
                      u.mobileNumber,
                      style: const TextStyle(
                        fontSize: 12,
                        color: _AdminColors.inkMuted,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'Requests: ${u.totalRequests} (${u.pendingRequests} pending, ${u.approvedRequests} approved)',
                style: const TextStyle(
                  fontSize: 12,
                  color: _AdminColors.inkMuted,
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: () => _showUserDetailsDialog(u, allRequests),
                    icon: const Icon(Icons.visibility_outlined, size: 16),
                    label: const Text('Details'),
                  ),
                  if (!isSelf && !u.isAdmin && u.approvalStatus != 'Approved')
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF15803D),
                        foregroundColor: Colors.white,
                      ),
                      onPressed: () => _approveCustomerRegistration(u),
                      icon: const Icon(Icons.verified_user_outlined, size: 16),
                      label: const Text('Verify & Approve'),
                    ),
                  if (!isSelf && !u.isAdmin && u.approvalStatus == 'Pending')
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFFB91C1C),
                      ),
                      onPressed: () => _rejectCustomerRegistration(u),
                      icon: const Icon(Icons.person_off_outlined, size: 16),
                      label: const Text('Reject'),
                    ),
                  if (!u.isEmailConfirmed && u.approvalStatus == 'Approved')
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF15803D),
                        foregroundColor: Colors.white,
                      ),
                      onPressed: () => _confirmAndRunUserAction(
                        user: u,
                        action: 'CONFIRM_EMAIL',
                        dialogTitle: 'Verify User Email',
                        dialogBody:
                            'Confirm email address for ${u.email} and send a confirmation email?',
                        confirmLabel: 'Verify Email',
                        confirmColor: const Color(0xFF15803D),
                        successToast: '${u.email} verified & emailed.',
                      ),
                      icon: const Icon(Icons.mark_email_read_outlined, size: 16),
                      label: const Text('Verify'),
                    ),
                  if (!isSelf)
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: u.isSuspended
                            ? const Color(0xFF15803D)
                            : const Color(0xFFB91C1C),
                      ),
                      onPressed: () => _confirmAndRunUserAction(
                        user: u,
                        action: u.isSuspended ? 'UNSUSPEND' : 'SUSPEND',
                        dialogTitle:
                            u.isSuspended ? 'Reactivate User' : 'Suspend User',
                        dialogBody: u.isSuspended
                            ? 'Allow ${u.email} to sign in again?'
                            : 'Suspend ${u.email}?',
                        confirmLabel: u.isSuspended ? 'Reactivate' : 'Suspend',
                        confirmColor: u.isSuspended
                            ? const Color(0xFF15803D)
                            : const Color(0xFFB91C1C),
                        successToast: u.isSuspended
                            ? '${u.email} reactivated.'
                            : '${u.email} suspended.',
                      ),
                      child: Text(u.isSuspended ? 'Reactivate' : 'Suspend'),
                    ),
                  if (!isSelf && !u.isAdmin)
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFFB91C1C),
                      ),
                      onPressed: () => _deleteCustomerAccountDialog(u),
                      icon: const Icon(Icons.delete_outline_rounded, size: 16),
                      label: const Text('Delete'),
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
  // Section 2: Email Notification Status Tab (Resend Delivery Monitoring)
  // ---------------------------------------------------------------------------

  Widget _buildEmailLogsSection(
      AdminDashboardSnapshot snapshot, bool isDesktop) {
    final q = _emailLogSearchQuery.trim().toLowerCase();
    final filtered = snapshot.emailLogs.where((log) {
      if (_emailLogStatusFilter != 'All' &&
          log.status != _emailLogStatusFilter) {
        return false;
      }
      if (q.isNotEmpty) {
        final match = log.recipientEmail.toLowerCase().contains(q) ||
            log.subject.toLowerCase().contains(q) ||
            log.eventType.toLowerCase().contains(q) ||
            (log.providerMessageId ?? '').toLowerCase().contains(q) ||
            (log.errorMessage ?? '').toLowerCase().contains(q);
        if (!match) return false;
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
                      'Email Notification Delivery Log (Resend)',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: _AdminColors.ink,
                      ),
                    ),
                  ),
                  _buildSectionCountBadge(filtered.length, 'email'),
                ],
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: isDesktop ? 320 : double.infinity,
                    child: TextField(
                      controller: _emailLogSearchController,
                      onChanged: (v) =>
                          setState(() => _emailLogSearchQuery = v),
                      decoration: InputDecoration(
                        hintText:
                            'Search recipient, subject, event, or message ID...',
                        prefixIcon:
                            const Icon(Icons.search_rounded, size: 20),
                        suffixIcon: _emailLogSearchQuery.isNotEmpty
                            ? IconButton(
                                icon: const Icon(Icons.clear, size: 18),
                                onPressed: () {
                                  _emailLogSearchController.clear();
                                  setState(() => _emailLogSearchQuery = '');
                                },
                              )
                            : null,
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 190,
                    child: DropdownButtonFormField<String>(
                      initialValue: _emailLogStatusFilter,
                      isExpanded: true,
                      isDense: true,
                      decoration:
                          const InputDecoration(labelText: 'Delivery Status'),
                      items: const [
                        DropdownMenuItem(
                            value: 'All', child: Text('All Statuses')),
                        DropdownMenuItem(value: 'Sent', child: Text('Sent')),
                        DropdownMenuItem(
                            value: 'Pending', child: Text('Pending')),
                        DropdownMenuItem(
                            value: 'Failed', child: Text('Failed')),
                      ],
                      onChanged: (v) =>
                          setState(() => _emailLogStatusFilter = v ?? 'All'),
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
            icon: Icons.mark_email_read_outlined,
            title: 'No Email Notifications Recorded',
            subtitle:
                'Registration alerts, customer approvals/rejections, and 11 Minerals passkey emails sent via Resend will appear here.',
          )
        else
          _buildResponsiveDataTable(
            controller: _emailLogHorizontalCtrl,
            child: DataTable(
              columnSpacing: 16,
              horizontalMargin: 18,
              headingRowHeight: 46,
              dividerThickness: 0.8,
              headingRowColor:
                  WidgetStateProperty.all(_AdminColors.surfaceWarm),
              dataRowMinHeight: 64,
              dataRowMaxHeight: 108,
              columns: const [
                DataColumn(label: Text('EVENT', style: _thStyle)),
                DataColumn(label: Text('RECIPIENT', style: _thStyle)),
                DataColumn(label: Text('SUBJECT', style: _thStyle)),
                DataColumn(label: Text('STATUS', style: _thStyle)),
                DataColumn(label: Text('DETAILS / ID', style: _thStyle)),
                DataColumn(label: Text('TIMESTAMP', style: _thStyle)),
              ],
              rows: filtered.map((log) {
                return DataRow(
                  cells: [
                    DataCell(
                      Text(
                        log.eventType,
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: _AdminColors.ink,
                        ),
                      ),
                    ),
                    DataCell(
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 210),
                        child: Text(
                          log.recipientEmail,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: _AdminColors.ink,
                          ),
                        ),
                      ),
                    ),
                    DataCell(
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 240),
                        child: Text(
                          log.subject,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            color: _AdminColors.inkMuted,
                          ),
                        ),
                      ),
                    ),
                    DataCell(_buildStatusPill(log.status)),
                    DataCell(
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 210),
                        child: Text(
                          log.status == 'Failed'
                              ? (log.errorMessage ?? 'Delivery failed')
                              : (log.providerMessageId ?? '—'),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: log.status == 'Failed'
                                ? const Color(0xFFB91C1C)
                                : _AdminColors.inkSubtle,
                          ),
                        ),
                      ),
                    ),
                    DataCell(
                      Text(
                        _formatDateTime(log.sentAt ?? log.createdAt),
                        style: const TextStyle(
                          fontSize: 12,
                          color: _AdminColors.inkMuted,
                        ),
                      ),
                    ),
                  ],
                );
              }).toList(),
            ),
          ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Section 3: Coordinate Audit Log Tab
  // ---------------------------------------------------------------------------

  Widget _buildLocationAuditLogTabSection(AdminDashboardSnapshot snapshot) {
    final q = _logSearchQuery.trim().toLowerCase();
    final filtered = snapshot.locationLogs.where((log) {
      if (_logActionFilter != 'All' && log.action != _logActionFilter) {
        return false;
      }
      if (q.isNotEmpty) {
        final match = log.mineralKey.toLowerCase().contains(q) ||
            _mineralDisplay(log.mineralKey).toLowerCase().contains(q) ||
            log.locationKey.toLowerCase().contains(q) ||
            log.userName.toLowerCase().contains(q) ||
            log.userEmail.toLowerCase().contains(q) ||
            (log.userId ?? '').toLowerCase().contains(q) ||
            log.action.toLowerCase().contains(q);
        if (!match) return false;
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
                      'Coordinate Access & Approval Audit Log',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: _AdminColors.ink,
                      ),
                    ),
                  ),
                  _buildSectionCountBadge(filtered.length, 'event'),
                ],
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: 310,
                    child: TextField(
                      controller: _logSearchController,
                      onChanged: (v) => setState(() => _logSearchQuery = v),
                      decoration: InputDecoration(
                        hintText:
                            'Search mineral, location key, user, or email...',
                        prefixIcon:
                            const Icon(Icons.search_rounded, size: 20),
                        suffixIcon: _logSearchQuery.isNotEmpty
                            ? IconButton(
                                icon: const Icon(Icons.clear, size: 18),
                                onPressed: () {
                                  _logSearchController.clear();
                                  setState(() => _logSearchQuery = '');
                                },
                              )
                            : null,
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 230,
                    child: DropdownButtonFormField<String>(
                      initialValue: _logActionFilter,
                      isExpanded: true,
                      isDense: true,
                      decoration: const InputDecoration(labelText: 'Event Action'),
                      items: const [
                        DropdownMenuItem(value: 'All', child: Text('All Events')),
                        DropdownMenuItem(
                          value: 'REQUEST_SUBMITTED',
                          child: Text('REQUEST_SUBMITTED'),
                        ),
                        DropdownMenuItem(
                          value: 'APPROVED',
                          child: Text('APPROVED'),
                        ),
                        DropdownMenuItem(
                          value: 'PASSKEY_GENERATED',
                          child: Text('PASSKEY_GENERATED'),
                        ),
                        DropdownMenuItem(
                          value: 'PASSKEY_VERIFIED',
                          child: Text('PASSKEY_VERIFIED'),
                        ),
                        DropdownMenuItem(
                          value: 'PASSKEY_INVALID',
                          child: Text('PASSKEY_INVALID'),
                        ),
                        DropdownMenuItem(
                          value: 'PASSKEY_EXPIRED',
                          child: Text('PASSKEY_EXPIRED'),
                        ),
                        DropdownMenuItem(
                          value: 'RATE_LIMITED',
                          child: Text('RATE_LIMITED'),
                        ),
                        DropdownMenuItem(
                          value: 'REJECTED',
                          child: Text('REJECTED'),
                        ),
                        DropdownMenuItem(
                          value: 'REVOKED',
                          child: Text('REVOKED'),
                        ),
                        DropdownMenuItem(
                          value: 'COORDINATES_ACCESSED',
                          child: Text('COORDINATES_ACCESSED'),
                        ),
                        DropdownMenuItem(
                          value: 'ACCESS_DENIED',
                          child: Text('ACCESS_DENIED'),
                        ),
                      ],
                      onChanged: (v) =>
                          setState(() => _logActionFilter = v ?? 'All'),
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
            icon: Icons.history_rounded,
            title: 'No Audit Events Recorded',
            subtitle:
                'Requests, admin approvals, rejections, revocations, and authorized coordinate lookups will appear here automatically.',
          )
        else
          ListView.separated(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: filtered.length,
            separatorBuilder: (_, __) =>
                const Divider(height: 1, color: _AdminColors.border),
            itemBuilder: (context, index) {
              final log = filtered[index];
              return ListTile(
                dense: true,
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
                leading: _buildStatusPill(_eventToStatusLabel(log.action)),
                title: Text(
                  '${_mineralDisplay(log.mineralKey)} — ${log.locationKey} (${log.action})',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: _AdminColors.ink,
                  ),
                ),
                subtitle: Text(
                  '${log.userName.isNotEmpty ? log.userName : 'User'}${log.userEmail.isNotEmpty ? ' (${log.userEmail})' : ''}${(log.userId ?? '').isNotEmpty ? ' • ID: ${_shortUuid(log.userId!)}' : ''}',
                  style: const TextStyle(
                    fontSize: 12,
                    color: _AdminColors.inkMuted,
                  ),
                ),
                trailing: Text(
                  _formatDateTime(log.createdAt),
                  style: const TextStyle(
                    fontSize: 12,
                    color: _AdminColors.inkSubtle,
                  ),
                ),
              );
            },
          ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Section 2: Protected Minerals (11)
  // ---------------------------------------------------------------------------

  Widget _buildRestrictedMineralsSection(AdminDashboardSnapshot snapshot) {
    final restricted =
        snapshot.minerals.where((m) => m.isRestricted).toList();
    final mineralKeys = restricted.isNotEmpty
        ? restricted.map((m) => m.mineralKey).toList()
        : (MineralAccessService.defaultRestrictedMinerals.toList()..sort());

    return _buildSurfaceCard(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
          child: Row(
            children: [
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Protected Coordinates — 11 Strategic Minerals',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: _AdminColors.ink,
                      ),
                    ),
                    SizedBox(height: 3),
                    Text(
                      'Customers can open and explore these 11 minerals freely on the map, while exact Latitude & Longitude require Admin location approval.',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: _AdminColors.inkMuted,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              _buildSectionCountBadge(mineralKeys.length, 'mineral'),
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
                children: mineralKeys.map((mineralKey) {
                  final locReqs = snapshot.locationRequests
                      .where((r) => r.mineralKey == mineralKey)
                      .toList();
                  final reqCount = locReqs.length;
                  final approvedCount =
                      locReqs.where((r) => r.status == 'Approved').length;
                  final pendingCount =
                      locReqs.where((r) => r.status == 'Pending').length;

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
                                Icons.pin_drop_outlined,
                                size: 17,
                                color: _AdminColors.bronze,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                _mineralDisplay(mineralKey),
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
                              'Requests: $reqCount  •  Approved: $approvedCount',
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
                                    ? const Color(0xFFFFF7ED)
                                    : _AdminColors.surface,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: pendingCount > 0
                                      ? const Color(0xFFFDBA74)
                                      : _AdminColors.border,
                                ),
                              ),
                              child: Text(
                                'Pending: $pendingCount',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: pendingCount > 0
                                      ? const Color(0xFFC2410C)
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
      case 'Sent':
        fg = const Color(0xFF15803D);
        bg = const Color(0xFFECFDF5);
        border = const Color(0xFFA7F3D0);
        break;
      case 'Rejected':
      case 'Suspended':
      case 'Failed':
        fg = const Color(0xFFB91C1C);
        bg = const Color(0xFFFEF2F2);
        border = const Color(0xFFFECACA);
        break;
      case 'Revoked':
      case 'Expired':
        fg = const Color(0xFF475569);
        bg = const Color(0xFFF1F5F9);
        border = const Color(0xFFCBD5E1);
        break;
      default:
        fg = const Color(0xFFC2410C);
        bg = const Color(0xFFFFF7ED);
        border = const Color(0xFFFDBA74);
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
