import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData, TextInput;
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
  // 0 = 11 Minerals Access Requests, 1 = Email Notification Status,
  // 2 = Coordinate Audit Log, 3 = Protected Minerals (11)
  int _selectedSection = 0;
  bool _loadingData = false;
  String? _dataError;
  AdminDashboardSnapshot? _snapshot;
  RealtimeChannel? _realtimeChannel;
  bool _realtimeConnected = false;

  // Search & filters
  final _locReqHorizontalCtrl = ScrollController();
  final _locReqSearchController = TextEditingController();
  final _emailLogHorizontalCtrl = ScrollController();
  final _emailLogSearchController = TextEditingController();
  final _logSearchController = TextEditingController();
  String _locReqSearchQuery = '';
  String _locReqStatusFilter = 'All'; // All, Pending, Approved, Rejected, Revoked
  String _locReqMineralFilter = 'All';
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
    if (section == 'emails') {
      _selectedSection = 1;
    } else if (section == 'logs') {
      _selectedSection = 2;
    } else if (section == 'minerals') {
      _selectedSection = 3;
    } else if (section == 'requests') {
      _selectedSection = 0;
    }
    final requestId = params['requestId']?.trim() ?? '';
    if (requestId.isNotEmpty) {
      _selectedSection = 0;
      _locReqSearchQuery = requestId;
      _locReqSearchController.text = requestId;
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
    const fieldTextStyle = TextStyle(
      fontFamily: 'sans-serif',
      fontSize: 14.5,
      color: _AdminColors.ink,
    );
    const reservedMessageStyle = TextStyle(
      fontFamily: 'sans-serif',
      fontSize: 12,
      height: 1.2,
    );

    return Scaffold(
      backgroundColor: _AdminColors.canvas,
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Color(0xFFF8F4ED),
              Color(0xFFEFE7DA),
            ],
          ),
        ),
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 400),
                child: Container(
                  padding: const EdgeInsets.fromLTRB(28, 32, 28, 24),
                  decoration: BoxDecoration(
                    color: _AdminColors.surface,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: _AdminColors.border),
                    boxShadow: [
                      BoxShadow(
                        color:
                            _AdminColors.espressoDark.withValues(alpha: 0.08),
                        blurRadius: 28,
                        offset: const Offset(0, 12),
                      ),
                    ],
                  ),
                  child: AutofillGroup(
                    child: Form(
                      key: _loginFormKey,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Center(
                            child: Container(
                              width: 56,
                              height: 56,
                              decoration: BoxDecoration(
                                gradient: const LinearGradient(
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                  colors: [
                                    Color(0xFFDFB87C),
                                    Color(0xFF9C6937),
                                  ],
                                ),
                                borderRadius: BorderRadius.circular(16),
                                boxShadow: [
                                  BoxShadow(
                                    color: _AdminColors.bronze
                                        .withValues(alpha: 0.24),
                                    blurRadius: 12,
                                    offset: const Offset(0, 4),
                                  ),
                                ],
                              ),
                              child: const Icon(
                                Icons.diamond_outlined,
                                color: Color(0xFF28170C),
                                size: 28,
                              ),
                            ),
                          ),
                          const SizedBox(height: 16),
                          const Text(
                            'Al-Amri Admin',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontFamily: 'sans-serif',
                              fontSize: 22,
                              fontWeight: FontWeight.bold,
                              color: _AdminColors.ink,
                              letterSpacing: -0.3,
                            ),
                          ),
                          const SizedBox(height: 4),
                          const Text(
                            'Sign in to continue to the portal',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontFamily: 'sans-serif',
                              fontSize: 13.5,
                              color: _AdminColors.inkMuted,
                            ),
                          ),
                          const SizedBox(height: 24),
                          const Text(
                            'Email',
                            style: TextStyle(
                              fontFamily: 'sans-serif',
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: _AdminColors.ink,
                            ),
                          ),
                          const SizedBox(height: 6),
                          TextFormField(
                            controller: _emailController,
                            style: fieldTextStyle,
                            textDirection: TextDirection.ltr,
                            textAlign: TextAlign.left,
                            keyboardType: TextInputType.emailAddress,
                            textInputAction: TextInputAction.next,
                            autofillHints: const [AutofillHints.email],
                            onChanged: (_) {
                              if (_authError != null) {
                                setState(() => _authError = null);
                              }
                            },
                            decoration: InputDecoration(
                              hintText: 'Enter Admin Email',
                              helperText: ' ',
                              helperStyle: reservedMessageStyle,
                              errorStyle: reservedMessageStyle.copyWith(
                                color: const Color(0xFFB91C1C),
                              ),
                              errorMaxLines: 1,
                              isDense: false,
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 14,
                              ),
                              prefixIcon: const Icon(
                                Icons.mail_outline_rounded,
                                size: 20,
                              ),
                              filled: true,
                              fillColor: _AdminColors.surfaceWarm,
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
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
                          const SizedBox(height: 6),
                          const Text(
                            'Password',
                            style: TextStyle(
                              fontFamily: 'sans-serif',
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: _AdminColors.ink,
                            ),
                          ),
                          const SizedBox(height: 6),
                          TextFormField(
                            controller: _passwordController,
                            style: fieldTextStyle,
                            textDirection: TextDirection.ltr,
                            textAlign: TextAlign.left,
                            obscureText: _obscurePassword,
                            textInputAction: TextInputAction.done,
                            autofillHints: const [AutofillHints.password],
                            onChanged: (_) {
                              if (_authError != null) {
                                setState(() => _authError = null);
                              }
                            },
                            onFieldSubmitted: (_) => _handleSignIn(),
                            decoration: InputDecoration(
                              hintText: 'Enter your password',
                              helperText: ' ',
                              helperStyle: reservedMessageStyle,
                              errorStyle: reservedMessageStyle.copyWith(
                                color: const Color(0xFFB91C1C),
                              ),
                              errorMaxLines: 1,
                              isDense: false,
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 14,
                              ),
                              prefixIcon: const Icon(
                                Icons.lock_outline_rounded,
                                size: 20,
                              ),
                              filled: true,
                              fillColor: _AdminColors.surfaceWarm,
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                              suffixIcon: IconButton(
                                tooltip: _obscurePassword
                                    ? 'Show password'
                                    : 'Hide password',
                                icon: Icon(
                                  _obscurePassword
                                      ? Icons.visibility_outlined
                                      : Icons.visibility_off_outlined,
                                  size: 20,
                                ),
                                onPressed: () => setState(
                                    () => _obscurePassword = !_obscurePassword),
                              ),
                            ),
                            validator: (v) =>
                                (v ?? '').isEmpty ? 'Password is required' : null,
                          ),
                          const SizedBox(height: 10),
                          SizedBox(
                            height: 48,
                            child: ElevatedButton(
                              onPressed: _signingIn ? null : _handleSignIn,
                              style: ElevatedButton.styleFrom(
                                backgroundColor: _AdminColors.bronze,
                                foregroundColor: Colors.white,
                                elevation: 0,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                              child: _signingIn
                                  ? const SizedBox(
                                      width: 20,
                                      height: 20,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2.2,
                                        color: Colors.white,
                                      ),
                                    )
                                  : const Text(
                                      'Sign In',
                                      style: TextStyle(
                                        fontFamily: 'sans-serif',
                                        fontSize: 15,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                            ),
                          ),
                          const SizedBox(height: 12),
                          SizedBox(
                            height: 44,
                            child: _authError != null
                                ? Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 12, vertical: 8),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFFEF2F2),
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(
                                          color: const Color(0xFFFCA5A5)),
                                    ),
                                    child: Row(
                                      children: [
                                        const Icon(Icons.error_outline,
                                            size: 16,
                                            color: Color(0xFFB91C1C)),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            _authError!,
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontFamily: 'sans-serif',
                                              color: Color(0xFF991B1B),
                                              fontSize: 12,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  )
                                : const SizedBox.shrink(),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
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
                  label: '11 Minerals Access Requests',
                  badgeCount: _snapshot?.pendingLocationRequests,
                ),
                _sidebarNavItem(
                  index: 1,
                  icon: Icons.mark_email_read_outlined,
                  label: 'Email Notification Status',
                  badgeCount: _snapshot?.failedEmailLogsCount,
                  badgeColor: const Color(0xFFB91C1C),
                ),
                _sidebarNavItem(
                  index: 2,
                  icon: Icons.history_rounded,
                  label: 'Access & Approval Audit Log',
                ),
                _sidebarNavItem(
                  index: 3,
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
        return 'Email Notification Status';
      case 2:
        return 'Access & Approval Audit Log';
      case 3:
        return 'Protected Minerals (11)';
      default:
        return '11 Minerals Access Requests';
    }
  }

  String _sectionSubtitle() {
    switch (_selectedSection) {
      case 1:
        return 'Monitor Resend email delivery logs for access requests, passkeys, rejections, and revocations';
      case 2:
        return 'Real-time audit history of exact Latitude & Longitude requests, passkeys, approvals, and views';
      case 3:
        return '11 strategic minerals whose exact coordinates require Admin approval and passkey verification';
      default:
        return 'Review customer 11 Minerals access requests, generate secure passkeys, and send approval emails';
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
              _buildEmailLogsSection(snapshot, isDesktop)
            else if (_selectedSection == 2)
              _buildLocationAuditLogTabSection(snapshot)
            else
              _buildRestrictedMineralsSection(snapshot),
          ],
        ),
      ),
    );
  }

  Widget _buildSummaryCards(AdminDashboardSnapshot snapshot) {
    final isEmailsView = _selectedSection == 1;
    final isAuditLogView = _selectedSection == 2;
    final locTotal = snapshot.locationRequests.length;
    final locPending = snapshot.pendingLocationRequests;
    final locApproved = snapshot.approvedLocationRequests;
    final locRejectedOrRevoked = snapshot.rejectedLocationRequests;

    final auditLogs = snapshot.locationLogs;
    final auditApprovalsAndPasskeys = auditLogs
        .where((e) =>
            e.action == 'APPROVED' || e.action == 'PASSKEY_GENERATED')
        .length;
    final auditVerifiedAndViews = auditLogs
        .where((e) =>
            e.action == 'PASSKEY_VERIFIED' ||
            e.action == 'COORDINATES_ACCESSED')
        .length;
    final auditDeniedOrRevoked = auditLogs
        .where((e) =>
            e.action == 'REJECTED' ||
            e.action == 'REVOKED' ||
            e.action == 'PASSKEY_INVALID' ||
            e.action == 'PASSKEY_EXPIRED' ||
            e.action == 'RATE_LIMITED' ||
            e.action == 'ACCESS_DENIED')
        .length;

    final cards = isEmailsView
        ? [
            _StatCardData(
              title: 'Total Emails',
              subtitle: 'All logged notifications',
              count: snapshot.emailLogs.length,
              icon: Icons.mail_outline_rounded,
              color: _AdminColors.bronze,
              bgColor: _AdminColors.champagne,
              isSelected: _emailLogStatusFilter == 'All',
              onTap: () => setState(() => _emailLogStatusFilter = 'All'),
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
              isSelected: _emailLogStatusFilter == 'Sent',
              onTap: () => setState(() => _emailLogStatusFilter =
                  _emailLogStatusFilter == 'Sent' ? 'All' : 'Sent'),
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
              isSelected: _emailLogStatusFilter == 'Pending',
              onTap: () => setState(() => _emailLogStatusFilter =
                  _emailLogStatusFilter == 'Pending' ? 'All' : 'Pending'),
            ),
            _StatCardData(
              title: 'Failed Deliveries',
              subtitle: 'Requires attention',
              count: snapshot.failedEmailLogsCount,
              icon: Icons.error_outline_rounded,
              color: const Color(0xFFB91C1C),
              bgColor: const Color(0xFFFEF2F2),
              isSelected: _emailLogStatusFilter == 'Failed',
              onTap: () => setState(() => _emailLogStatusFilter =
                  _emailLogStatusFilter == 'Failed' ? 'All' : 'Failed'),
            ),
          ]
        : isAuditLogView
            ? [
                _StatCardData(
                  title: 'Total Audit Events',
                  subtitle: 'Recorded security & access logs',
                  count: auditLogs.length,
                  icon: Icons.history_rounded,
                  color: _AdminColors.bronze,
                  bgColor: _AdminColors.champagne,
                  isSelected: _logActionFilter == 'All',
                  onTap: () => setState(() => _logActionFilter = 'All'),
                ),
                _StatCardData(
                  title: 'Approvals & Passkeys',
                  subtitle: 'Admin grants & issued keys',
                  count: auditApprovalsAndPasskeys,
                  icon: Icons.verified_user_outlined,
                  color: const Color(0xFF15803D),
                  bgColor: const Color(0xFFDCFCE7),
                  isSelected: _logActionFilter == 'APPROVED',
                  onTap: () => setState(() => _logActionFilter =
                      _logActionFilter == 'APPROVED' ? 'All' : 'APPROVED'),
                ),
                _StatCardData(
                  title: 'Verified & Unlocks',
                  subtitle: 'Passkey checks & coordinate reads',
                  count: auditVerifiedAndViews,
                  icon: Icons.vpn_key_outlined,
                  color: const Color(0xFF0369A1),
                  bgColor: const Color(0xFFE0F2FE),
                  isSelected: _logActionFilter == 'PASSKEY_VERIFIED',
                  onTap: () => setState(() => _logActionFilter =
                      _logActionFilter == 'PASSKEY_VERIFIED'
                          ? 'All'
                          : 'PASSKEY_VERIFIED'),
                ),
                _StatCardData(
                  title: 'Denied / Revoked',
                  subtitle: 'Rejections, blocks & invalid keys',
                  count: auditDeniedOrRevoked,
                  icon: Icons.gpp_bad_outlined,
                  color: const Color(0xFFB91C1C),
                  bgColor: const Color(0xFFFEF2F2),
                  isSelected: _logActionFilter == 'REVOKED',
                  onTap: () => setState(() => _logActionFilter =
                      _logActionFilter == 'REVOKED' ? 'All' : 'REVOKED'),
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
                  isSelected:
                      _selectedSection == 0 && _locReqStatusFilter == 'All',
                  onTap: _selectedSection == 0
                      ? () => setState(() => _locReqStatusFilter = 'All')
                      : null,
                ),
                _StatCardData(
                  title: 'Pending Review',
                  subtitle: 'Awaiting passkey approval',
                  count: locPending,
                  icon: Icons.hourglass_top_rounded,
                  color: const Color(0xFFC2410C),
                  bgColor: const Color(0xFFFFF7ED),
                  isSelected:
                      _selectedSection == 0 && _locReqStatusFilter == 'Pending',
                  onTap: _selectedSection == 0
                      ? () => setState(() => _locReqStatusFilter =
                          _locReqStatusFilter == 'Pending' ? 'All' : 'Pending')
                      : null,
                ),
                _StatCardData(
                  title: 'Approved Access',
                  subtitle: 'Passkey issued & emailed',
                  count: locApproved,
                  icon: Icons.verified_outlined,
                  color: const Color(0xFF15803D),
                  bgColor: const Color(0xFFDCFCE7),
                  isSelected: _selectedSection == 0 &&
                      _locReqStatusFilter == 'Approved',
                  onTap: _selectedSection == 0
                      ? () => setState(() => _locReqStatusFilter =
                          _locReqStatusFilter == 'Approved'
                              ? 'All'
                              : 'Approved')
                      : null,
                ),
                _StatCardData(
                  title: 'Rejected / Revoked',
                  subtitle: 'Denied or revoked access',
                  count: locRejectedOrRevoked,
                  icon: Icons.block_rounded,
                  color: const Color(0xFF475569),
                  bgColor: const Color(0xFFF1F5F9),
                  isSelected: _selectedSection == 0 &&
                      (_locReqStatusFilter == 'Rejected' ||
                          _locReqStatusFilter == 'Revoked'),
                  onTap: _selectedSection == 0
                      ? () => setState(() => _locReqStatusFilter =
                          _locReqStatusFilter == 'Rejected'
                              ? 'All'
                              : 'Rejected')
                      : null,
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
    final activeBorder = data.isSelected
        ? data.color.withValues(alpha: 0.65)
        : _AdminColors.border;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: data.onTap,
        borderRadius: BorderRadius.circular(18),
        hoverColor: data.color.withValues(alpha: 0.04),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: _AdminColors.surface,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: activeBorder,
              width: data.isSelected ? 1.6 : 1.0,
            ),
            boxShadow: [
              BoxShadow(
                color: data.isSelected
                    ? data.color.withValues(alpha: 0.12)
                    : _AdminColors.espressoDark.withValues(alpha: 0.05),
                blurRadius: data.isSelected ? 20 : 18,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                height: data.isSelected ? 4 : 3,
                color: data.color.withValues(alpha: data.isSelected ? 1.0 : 0.8),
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
                          color: data.color.withValues(alpha: 0.20),
                        ),
                      ),
                      child: Icon(data.icon, color: data.color, size: 23),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  data.title,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    color: _AdminColors.inkMuted,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              if (data.isSelected && data.onTap != null)
                                Container(
                                  width: 7,
                                  height: 7,
                                  margin: const EdgeInsets.only(left: 4),
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: data.color,
                                  ),
                                ),
                            ],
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
        ),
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

  Future<void> _copyText(String label, String value) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (!mounted) return;
    _showToast('$label copied to clipboard');
  }

  Widget _buildFilterPill({
    required String label,
    required bool selected,
    required VoidCallback onTap,
    int? count,
    Color activeColor = _AdminColors.bronze,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: selected
              ? activeColor.withValues(alpha: 0.12)
              : _AdminColors.surfaceWarm,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: selected
                ? activeColor.withValues(alpha: 0.65)
                : _AdminColors.border,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                color: selected ? activeColor : _AdminColors.inkMuted,
              ),
            ),
            if (count != null) ...[
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                  color: selected
                      ? activeColor
                      : _AdminColors.border.withValues(alpha: 0.7),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '$count',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.bold,
                    color: selected ? Colors.white : _AdminColors.inkMuted,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildAvatarBadge(String name, {double size = 34}) {
    final trimmed = name.trim();
    final initial = trimmed.isNotEmpty ? trimmed[0].toUpperCase() : 'C';
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFF6E8D0), Color(0xFFE7CEAA)],
        ),
        shape: BoxShape.circle,
        border: Border.all(
          color: _AdminColors.gold.withValues(alpha: 0.55),
        ),
      ),
      child: Text(
        initial,
        style: TextStyle(
          fontSize: size * 0.4,
          fontWeight: FontWeight.bold,
          color: _AdminColors.bronzeDeep,
        ),
      ),
    );
  }

  Widget _buildCompactActionButton({
    required String label,
    required IconData icon,
    required Color color,
    required VoidCallback onPressed,
    bool filled = false,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(9),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: filled ? color : color.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(9),
            border: Border.all(
              color: filled ? color : color.withValues(alpha: 0.30),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 14, color: filled ? Colors.white : color),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: filled ? Colors.white : color,
                ),
              ),
            ],
          ),
        ),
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

  // ---------------------------------------------------------------------------
  // Section 3: Mineral Location Access Requests (Exact Lat/Lon Approval)
  // ---------------------------------------------------------------------------

  Future<void> _approveLocationRequest(LocationAccessRequestRecord req) async {
    final mineralsList = req.effectiveMinerals;
    final mineralsSummary = mineralsList.map(_mineralDisplay).join(', ');
    final noteCtrl = TextEditingController(
      text:
          '$mineralsSummary access approved. Enter the emailed passkey once to unlock all approved minerals.',
    );
    int selectedDays = 30;
    bool useCustomExpiry = false;
    DateTime customExpiry = DateTime.now().add(const Duration(days: 30));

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
                    _kvLine('Customer Name', req.userName),
                    if (req.mobileNumber.isNotEmpty)
                      _kvLine('Phone Number', req.mobileNumber),
                    if (req.userEmail.isNotEmpty)
                      _kvLine('Customer Email', req.userEmail),
                    const Padding(
                      padding: EdgeInsets.only(top: 6, bottom: 4),
                      child: Text(
                        'Requested Minerals:',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.bold,
                          color: _AdminColors.ink,
                        ),
                      ),
                    ),
                    _buildMineralChips(mineralsList, maxCompact: 11),
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF6F1E9),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: _AdminColors.border),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.vpn_key_outlined,
                              size: 18, color: _AdminColors.bronze),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Approving generates ONE unique passkey covering all ${mineralsList.length} selected mineral(s) and sends ONE branded approval email to ${req.userEmail}.',
                              style: const TextStyle(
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

    final targetIds = <String>[req.id];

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
          'Approved ${mineralsList.length} mineral(s) for ${req.userName}. One passkey (${res.passkeyHint ?? ''}) emailed to ${req.userEmail}.',
        );
      } else {
        _showToast(
          'Approved (${res.passkeyHint ?? ''}), but email delivery failed: ${res.emailError ?? 'Unknown error'}',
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
    final mineralsSummary = req.effectiveMinerals.map(_mineralDisplay).join(', ');
    final reasonCtrl = TextEditingController(
      text: isRevoke
          ? 'Exact location access revoked by Administrator.'
          : 'Request declined by Administrator.',
    );
    final title =
        isRevoke ? 'Revoke Mineral Access' : 'Reject Mineral Request';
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
                    ? 'Revoking access immediately invalidates the passkey and blocks ${req.userName} from viewing exact Latitude & Longitude for: $mineralsSummary.'
                    : 'Reject this combined coordinate request from ${req.userName} ($mineralsSummary)?',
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

  Future<void> _deleteLocationRequestDialog(
      LocationAccessRequestRecord req) async {
    final mineralLabel = req.effectiveMinerals.map(_mineralDisplay).join(', ');
    final isApproved = req.status == 'Approved';
    final confirmed = await _showLtrDialog<bool>(
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Mineral Access Request'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Permanently delete this access request from ${req.userName} (${req.userEmail}) for $mineralLabel?',
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                isApproved
                    ? 'This request is currently Approved. Deleting it will immediately revoke its linked passkey and end any active coordinate sessions.'
                    : 'This removes the request record from the dashboard without sending an email notification to the customer.',
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.4,
                  color: isApproved
                      ? const Color(0xFFB91C1C)
                      : _AdminColors.inkMuted,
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
            icon: const Icon(Icons.delete_outline_rounded, size: 17),
            label: const Text('Confirm Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    try {
      await _service.deleteLocationAccessRequest(req.id);
      if (!mounted) return;
      _showToast('Access request for $mineralLabel deleted.');
      await _loadDashboardData(silent: true);
    } catch (e) {
      if (!mounted) return;
      _showToast('Failed to delete access request: $e', isError: true);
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
                _kvLine('Customer Name', req.userName),
                if (req.userId.isNotEmpty) _kvLine('Reference ID', req.userId),
                if (req.userEmail.isNotEmpty)
                  _kvLine('Customer Email', req.userEmail),
                if (req.mobileNumber.isNotEmpty)
                  _kvLine('Phone Number', req.mobileNumber),
                _kvLine(
                  'Requested Minerals',
                  '${req.effectiveMinerals.length} mineral(s)',
                ),
                const SizedBox(height: 6),
                _buildMineralChips(req.effectiveMinerals, maxCompact: 11),
                const SizedBox(height: 8),
                _kvLine('Primary Location', req.locationName),
                _kvLine(
                  'Region / District',
                  req.region.isEmpty ? 'Unspecified' : req.region,
                ),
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
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              foregroundColor: const Color(0xFFB91C1C),
              side: const BorderSide(color: Color(0xFFFCA5A5)),
            ),
            onPressed: () {
              Navigator.of(ctx).pop();
              _deleteLocationRequestDialog(req);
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
      final mins = r.effectiveMinerals;
      if (_locReqMineralFilter != 'All' &&
          !mins.contains(_locReqMineralFilter)) {
        return false;
      }
      if (q.isNotEmpty) {
        final mineralMatch = mins.any(
          (k) =>
              k.toLowerCase().contains(q) ||
              _mineralDisplay(k).toLowerCase().contains(q),
        );
        final matches = r.id.toLowerCase().contains(q) ||
            r.userName.toLowerCase().contains(q) ||
            r.userId.toLowerCase().contains(q) ||
            r.userEmail.toLowerCase().contains(q) ||
            r.mobileNumber.toLowerCase().contains(q) ||
            mineralMatch ||
            (r.requestNotes ?? '').toLowerCase().contains(q) ||
            r.locationName.toLowerCase().contains(q) ||
            r.region.toLowerCase().contains(q);
        if (!matches) return false;
      }
      return true;
    }).toList();

    final hasFilters = _locReqSearchQuery.isNotEmpty ||
        _locReqStatusFilter != 'All' ||
        _locReqMineralFilter != 'All';

    final pendingCount = snapshot.pendingLocationRequests;
    final approvedCount = snapshot.approvedLocationRequests;
    final rejectedCount =
        snapshot.locationRequests.where((r) => r.status == 'Rejected').length;
    final revokedCount =
        snapshot.locationRequests.where((r) => r.status == 'Revoked').length;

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
        if (pendingCount > 0)
          Container(
            margin: const EdgeInsets.only(bottom: 16),
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [Color(0xFFFFF9EE), Color(0xFFFFF3DF)],
              ),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFFF3D19E)),
            ),
            child: Wrap(
              spacing: 12,
              runSpacing: 8,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(7),
                      decoration: BoxDecoration(
                        color: const Color(0xFFC2410C).withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(9),
                      ),
                      child: const Icon(
                        Icons.notifications_active_outlined,
                        size: 18,
                        color: Color(0xFFC2410C),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Text(
                      '$pendingCount pending ${pendingCount == 1 ? 'request needs' : 'requests need'} your review to issue a customer passkey',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF7C2D12),
                      ),
                    ),
                  ],
                ),
                TextButton.icon(
                  style: TextButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: const Color(0xFFC2410C),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 8),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                      side: const BorderSide(color: Color(0xFFFDBA74)),
                    ),
                  ),
                  onPressed: () => setState(() {
                    _locReqStatusFilter = _locReqStatusFilter == 'Pending'
                        ? 'All'
                        : 'Pending';
                  }),
                  icon: Icon(
                    _locReqStatusFilter == 'Pending'
                        ? Icons.list_alt_rounded
                        : Icons.filter_alt_outlined,
                    size: 16,
                  ),
                  label: Text(
                    _locReqStatusFilter == 'Pending'
                        ? 'Show All Requests'
                        : 'Filter Pending ($pendingCount)',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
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
                          '11 Minerals Access Requests',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            color: _AdminColors.ink,
                          ),
                        ),
                      ),
                      if (hasFilters)
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: TextButton.icon(
                            onPressed: () {
                              _locReqSearchController.clear();
                              setState(() {
                                _locReqSearchQuery = '';
                                _locReqStatusFilter = 'All';
                                _locReqMineralFilter = 'All';
                              });
                            },
                            icon: const Icon(Icons.filter_alt_off_outlined,
                                size: 15),
                            label: const Text(
                              'Clear Filters',
                              style: TextStyle(fontSize: 12),
                            ),
                          ),
                        ),
                      _buildSectionCountBadge(filtered.length, 'request'),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      _buildFilterPill(
                        label: 'All',
                        count: snapshot.locationRequests.length,
                        selected: _locReqStatusFilter == 'All',
                        onTap: () =>
                            setState(() => _locReqStatusFilter = 'All'),
                      ),
                      _buildFilterPill(
                        label: 'Pending',
                        count: pendingCount,
                        selected: _locReqStatusFilter == 'Pending',
                        activeColor: const Color(0xFFC2410C),
                        onTap: () =>
                            setState(() => _locReqStatusFilter = 'Pending'),
                      ),
                      _buildFilterPill(
                        label: 'Approved',
                        count: approvedCount,
                        selected: _locReqStatusFilter == 'Approved',
                        activeColor: const Color(0xFF15803D),
                        onTap: () =>
                            setState(() => _locReqStatusFilter = 'Approved'),
                      ),
                      _buildFilterPill(
                        label: 'Rejected',
                        count: rejectedCount,
                        selected: _locReqStatusFilter == 'Rejected',
                        activeColor: const Color(0xFFB91C1C),
                        onTap: () =>
                            setState(() => _locReqStatusFilter = 'Rejected'),
                      ),
                      _buildFilterPill(
                        label: 'Revoked',
                        count: revokedCount,
                        selected: _locReqStatusFilter == 'Revoked',
                        activeColor: const Color(0xFF475569),
                        onTap: () =>
                            setState(() => _locReqStatusFilter = 'Revoked'),
                      ),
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
                          controller: _locReqSearchController,
                          onChanged: (v) =>
                              setState(() => _locReqSearchQuery = v),
                          decoration: InputDecoration(
                            hintText:
                                'Search name, email, phone, mineral, or ID...',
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
                          key: ValueKey('loc_status_$_locReqStatusFilter'),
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
                          key: ValueKey('loc_mineral_$_locReqMineralFilter'),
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
                subtitle: hasFilters
                    ? 'Try clearing your search or filter criteria.'
                    : 'Customer requests for exact Latitude & Longitude of the 11 Minerals will appear here automatically.',
                onReset: hasFilters
                    ? () {
                        _locReqSearchController.clear();
                        setState(() {
                          _locReqSearchQuery = '';
                          _locReqStatusFilter = 'All';
                          _locReqMineralFilter = 'All';
                        });
                      }
                    : null,
              )
            else if (isDesktop)
              _buildLocationRequestsDesktopTable(filtered)
            else
              _buildLocationRequestsMobileList(filtered),
          ],
        ),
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
        columnSpacing: 18,
        horizontalMargin: 20,
        headingRowHeight: 46,
        dividerThickness: 0.8,
        headingRowColor: WidgetStateProperty.all(_AdminColors.surfaceWarm),
        dataRowMinHeight: 74,
        dataRowMaxHeight: 118,
        columns: const [
          DataColumn(label: Text('CUSTOMER', style: _thStyle)),
          DataColumn(label: Text('REQUESTED MINERALS', style: _thStyle)),
          DataColumn(label: Text('PURPOSE / NOTE', style: _thStyle)),
          DataColumn(label: Text('REQUESTED', style: _thStyle)),
          DataColumn(label: Text('STATUS & PASSKEY', style: _thStyle)),
          DataColumn(label: Text('ACTIONS', style: _thStyle)),
        ],
        rows: requests.map((req) {
          return DataRow(
            cells: [
              DataCell(
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 245),
                  child: Row(
                    children: [
                      _buildAvatarBadge(req.userName),
                      const SizedBox(width: 11),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              req.userName,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 13.5,
                                color: _AdminColors.ink,
                              ),
                            ),
                            if (req.userEmail.isNotEmpty) ...[
                              const SizedBox(height: 2),
                              InkWell(
                                onTap: () =>
                                    _copyText('Email', req.userEmail),
                                child: Text(
                                  req.userEmail,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    color: _AdminColors.inkMuted,
                                  ),
                                ),
                              ),
                            ],
                            if (req.mobileNumber.isNotEmpty)
                              Text(
                                req.mobileNumber,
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
              ),
              DataCell(
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 255),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _buildMineralChips(req.effectiveMinerals, maxCompact: 2),
                      const SizedBox(height: 4),
                      Text(
                        req.effectiveMinerals.length == 1
                            ? req.locationName
                            : '${req.effectiveMinerals.length} minerals selected',
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontFamily: 'NotoKufi',
                          fontSize: 11,
                          color: _AdminColors.inkMuted,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              DataCell(
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 210),
                  child: (req.requestNotes != null &&
                          req.requestNotes!.trim().isNotEmpty)
                      ? Tooltip(
                          message: req.requestNotes!.trim(),
                          child: Text(
                            req.requestNotes!.trim(),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12,
                              color: _AdminColors.inkMuted,
                              height: 1.35,
                            ),
                          ),
                        )
                      : const Text(
                          '—',
                          style: TextStyle(
                            fontSize: 12,
                            color: _AdminColors.inkSubtle,
                          ),
                        ),
                ),
              ),
              DataCell(
                Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _formatDateTime(req.requestedAt),
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w500,
                        color: _AdminColors.ink,
                      ),
                    ),
                    const SizedBox(height: 3),
                    InkWell(
                      onTap: () => _copyText('Request ID', req.id),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: _AdminColors.surfaceWarm,
                          borderRadius: BorderRadius.circular(5),
                          border: Border.all(color: _AdminColors.border),
                        ),
                        child: Text(
                          'ID: ${_shortUuid(req.id)}',
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 10.5,
                            color: _AdminColors.inkSubtle,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              DataCell(
                Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildStatusPill(req.status),
                    if (req.status == 'Approved' &&
                        req.requiresPasskey &&
                        (req.passkeyHint ?? '').isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        req.passkeyVerifiedAt != null
                            ? 'One Passkey: ${req.passkeyHint} • Verified'
                            : 'One Passkey Issued: ${req.passkeyHint} • Sent',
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
                    if (req.status == 'Pending' ||
                        req.status == 'Rejected' ||
                        req.status == 'Revoked') ...[
                      _buildCompactActionButton(
                        label: req.status == 'Pending' ? 'Approve' : 'Re-Approve',
                        icon: Icons.check_circle_outline,
                        color: const Color(0xFF15803D),
                        filled: req.status == 'Pending',
                        onPressed: () => _approveLocationRequest(req),
                      ),
                      const SizedBox(width: 6),
                    ],
                    if (req.status == 'Pending') ...[
                      _buildCompactActionButton(
                        label: 'Reject',
                        icon: Icons.cancel_outlined,
                        color: const Color(0xFFB91C1C),
                        onPressed: () => _rejectOrRevokeLocationRequestDialog(
                          req,
                          isRevoke: false,
                        ),
                      ),
                      const SizedBox(width: 6),
                    ],
                    if (req.status == 'Approved') ...[
                      _buildCompactActionButton(
                        label: 'Revoke',
                        icon: Icons.block_rounded,
                        color: const Color(0xFF475569),
                        onPressed: () => _rejectOrRevokeLocationRequestDialog(
                          req,
                          isRevoke: true,
                        ),
                      ),
                      const SizedBox(width: 6),
                    ],
                    _buildTableActionIcon(
                      tooltip: 'View Full Details & Coordinates',
                      icon: Icons.visibility_outlined,
                      color: const Color(0xFF334155),
                      onPressed: () => _showLocationRequestDetailsDialog(req),
                    ),
                    const SizedBox(width: 4),
                    _buildTableActionIcon(
                      tooltip: 'Delete Request',
                      icon: Icons.delete_outline_rounded,
                      color: const Color(0xFFB91C1C),
                      onPressed: () => _deleteLocationRequestDialog(req),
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
                          'Req: ${_shortUuid(req.id)}${req.userEmail.isNotEmpty ? '  •  ${req.userEmail}' : ''}',
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: _AdminColors.inkSubtle,
                          ),
                        ),
                        if (req.mobileNumber.isNotEmpty)
                          Text(
                            req.mobileNumber,
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: _AdminColors.inkMuted,
                            ),
                          ),
                      ],
                    ),
                  ),
                  _buildStatusPill(req.status),
                ],
              ),
              const SizedBox(height: 8),
              _buildMineralChips(req.effectiveMinerals, maxCompact: 4),
              const SizedBox(height: 6),
              Text(
                req.effectiveMinerals.length == 1
                    ? 'Location: ${req.locationName}${req.region.isNotEmpty ? ' (${req.region})' : ''}'
                    : '${req.effectiveMinerals.length} minerals included in this request',
                style: const TextStyle(
                  fontFamily: 'NotoKufi',
                  fontSize: 12.5,
                  color: _AdminColors.ink,
                ),
              ),
              if (req.status == 'Approved' &&
                  req.requiresPasskey &&
                  (req.passkeyHint ?? '').isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  req.passkeyVerifiedAt != null
                      ? 'One Passkey Issued (${req.passkeyHint}) • Verified'
                      : 'One Passkey Issued (${req.passkeyHint}) • Sent',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: req.passkeyVerifiedAt != null
                        ? const Color(0xFF15803D)
                        : _AdminColors.bronzeDeep,
                  ),
                ),
              ],
              const SizedBox(height: 4),
              Text(
                'Requested: ${_formatDateTime(req.requestedAt)}',
                style: const TextStyle(
                  fontSize: 12,
                  color: _AdminColors.inkSubtle,
                ),
              ),
              if (req.requestNotes != null &&
                  req.requestNotes!.trim().isNotEmpty) ...[
                const SizedBox(height: 6),
                Container(
                  width: double.infinity,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                  decoration: BoxDecoration(
                    color: _AdminColors.surfaceWarm,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: _AdminColors.border),
                  ),
                  child: Text(
                    'Note: ${req.requestNotes!.trim()}',
                    style: const TextStyle(
                      fontSize: 12,
                      color: _AdminColors.inkMuted,
                    ),
                  ),
                ),
              ],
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
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFFB91C1C),
                      side: const BorderSide(color: Color(0xFFFCA5A5)),
                    ),
                    onPressed: () => _deleteLocationRequestDialog(req),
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

  String _eventToStatusLabel(String action) {
    final normalized = action.toLowerCase();
    if (normalized.contains('denied') ||
        normalized.contains('reject') ||
        normalized.contains('delet') ||
        normalized.contains('blocked') ||
        normalized.contains('invalid') ||
        normalized.contains('rate_limit')) {
      return 'Rejected';
    }
    if (normalized.contains('revok') || normalized.contains('expir')) {
      return 'Revoked';
    }
    if (normalized.contains('approv') ||
        normalized.contains('generated') ||
        normalized.contains('verified') ||
        normalized.contains('view') ||
        normalized.contains('coordinates_accessed')) {
      return 'Approved';
    }
    return 'Pending';
  }

  String _formatAuditActionTitle(String action) {
    switch (action) {
      case 'REQUEST_SUBMITTED':
        return 'Access Request Submitted';
      case 'APPROVED':
        return 'Admin Approved Access';
      case 'PASSKEY_GENERATED':
        return 'Passkey Generated & Emailed';
      case 'PASSKEY_VERIFIED':
        return 'Customer Verified Passkey';
      case 'PASSKEY_INVALID':
        return 'Invalid Passkey Attempt';
      case 'PASSKEY_EXPIRED':
        return 'Expired Passkey Attempt';
      case 'PASSKEY_REUSE_BLOCKED':
        return 'Multi-User Passkey Reuse Blocked';
      case 'RATE_LIMITED':
        return 'Verification Rate Limited';
      case 'REJECTED':
        return 'Request Rejected';
      case 'REVOKED':
        return 'Access Revoked';
      case 'REQUEST_DELETED':
        return 'Request Deleted';
      case 'COORDINATES_ACCESSED':
        return 'Exact Coordinates Viewed';
      case 'ACCESS_DENIED':
        return 'Unauthorized Access Blocked';
      default:
        return action.replaceAll('_', ' ');
    }
  }

  IconData _auditActionIcon(String action) {
    switch (action) {
      case 'REQUEST_SUBMITTED':
        return Icons.assignment_outlined;
      case 'APPROVED':
        return Icons.check_circle_outline_rounded;
      case 'PASSKEY_GENERATED':
        return Icons.vpn_key_outlined;
      case 'PASSKEY_VERIFIED':
        return Icons.verified_user_outlined;
      case 'COORDINATES_ACCESSED':
        return Icons.my_location_rounded;
      case 'PASSKEY_INVALID':
      case 'PASSKEY_REUSE_BLOCKED':
      case 'ACCESS_DENIED':
        return Icons.gpp_bad_outlined;
      case 'PASSKEY_EXPIRED':
        return Icons.timer_off_outlined;
      case 'RATE_LIMITED':
        return Icons.speed_rounded;
      case 'REJECTED':
        return Icons.cancel_outlined;
      case 'REVOKED':
        return Icons.block_rounded;
      case 'REQUEST_DELETED':
        return Icons.delete_outline_rounded;
      default:
        return Icons.history_rounded;
    }
  }

  String _formatEmailEventLabel(String eventType) {
    switch (eventType) {
      case 'guest_mineral_request_admin':
        return 'Admin Alert • New Request';
      case 'mineral_location_approved':
        return 'Customer Passkey Approved';
      case 'mineral_location_rejected':
        return 'Customer Request Rejected';
      case 'mineral_location_revoked':
        return 'Customer Access Revoked';
      case 'customer_account_approved':
        return 'Account Approved';
      case 'customer_account_rejected':
        return 'Account Rejected';
      default:
        return eventType.replaceAll('_', ' ');
    }
  }

  // ---------------------------------------------------------------------------
  // Section 1: Email Notification Status Tab (Resend Delivery Monitoring)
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

    final hasEmailFilters =
        _emailLogSearchQuery.isNotEmpty || _emailLogStatusFilter != 'All';
    final sentCount = snapshot.emailLogs.where((e) => e.status == 'Sent').length;
    final pendingEmailCount =
        snapshot.emailLogs.where((e) => e.status == 'Pending').length;
    final failedEmailCount = snapshot.failedEmailLogsCount;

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
                  if (hasEmailFilters)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: TextButton.icon(
                        onPressed: () {
                          _emailLogSearchController.clear();
                          setState(() {
                            _emailLogSearchQuery = '';
                            _emailLogStatusFilter = 'All';
                          });
                        },
                        icon: const Icon(Icons.filter_alt_off_outlined,
                            size: 15),
                        label: const Text('Clear Filters',
                            style: TextStyle(fontSize: 12)),
                      ),
                    ),
                  _buildSectionCountBadge(filtered.length, 'email'),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _buildFilterPill(
                    label: 'All',
                    count: snapshot.emailLogs.length,
                    selected: _emailLogStatusFilter == 'All',
                    onTap: () => setState(() => _emailLogStatusFilter = 'All'),
                  ),
                  _buildFilterPill(
                    label: 'Sent',
                    count: sentCount,
                    selected: _emailLogStatusFilter == 'Sent',
                    activeColor: const Color(0xFF15803D),
                    onTap: () => setState(() => _emailLogStatusFilter = 'Sent'),
                  ),
                  _buildFilterPill(
                    label: 'Pending',
                    count: pendingEmailCount,
                    selected: _emailLogStatusFilter == 'Pending',
                    activeColor: const Color(0xFFC2410C),
                    onTap: () =>
                        setState(() => _emailLogStatusFilter = 'Pending'),
                  ),
                  _buildFilterPill(
                    label: 'Failed',
                    count: failedEmailCount,
                    selected: _emailLogStatusFilter == 'Failed',
                    activeColor: const Color(0xFFB91C1C),
                    onTap: () =>
                        setState(() => _emailLogStatusFilter = 'Failed'),
                  ),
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
                      key: ValueKey('email_status_$_emailLogStatusFilter'),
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
            subtitle: hasEmailFilters
                ? 'No email records match the selected status or search query.'
                : 'Access request alerts, customer passkey approvals, rejections, and revocations sent via Resend will appear here.',
            onReset: hasEmailFilters
                ? () {
                    _emailLogSearchController.clear();
                    setState(() {
                      _emailLogSearchQuery = '';
                      _emailLogStatusFilter = 'All';
                    });
                  }
                : null,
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
              dataRowMinHeight: 68,
              dataRowMaxHeight: 108,
              columns: const [
                DataColumn(label: Text('NOTIFICATION TYPE', style: _thStyle)),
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
                      Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _formatEmailEventLabel(log.eventType),
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: _AdminColors.ink,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            log.eventType,
                            style: const TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 10.5,
                              color: _AdminColors.inkSubtle,
                            ),
                          ),
                        ],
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

    final hasLogFilters = _logSearchQuery.isNotEmpty || _logActionFilter != 'All';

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
                      'Access & Approval Audit Log',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: _AdminColors.ink,
                      ),
                    ),
                  ),
                  if (hasLogFilters)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: TextButton.icon(
                        onPressed: () {
                          _logSearchController.clear();
                          setState(() {
                            _logSearchQuery = '';
                            _logActionFilter = 'All';
                          });
                        },
                        icon: const Icon(Icons.filter_alt_off_outlined,
                            size: 15),
                        label: const Text('Clear Filters',
                            style: TextStyle(fontSize: 12)),
                      ),
                    ),
                  _buildSectionCountBadge(filtered.length, 'event'),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _buildFilterPill(
                    label: 'All Events',
                    selected: _logActionFilter == 'All',
                    onTap: () => setState(() => _logActionFilter = 'All'),
                  ),
                  _buildFilterPill(
                    label: 'Approved',
                    selected: _logActionFilter == 'APPROVED',
                    activeColor: const Color(0xFF15803D),
                    onTap: () => setState(() => _logActionFilter = 'APPROVED'),
                  ),
                  _buildFilterPill(
                    label: 'Passkeys Issued',
                    selected: _logActionFilter == 'PASSKEY_GENERATED',
                    activeColor: const Color(0xFF15803D),
                    onTap: () => setState(
                        () => _logActionFilter = 'PASSKEY_GENERATED'),
                  ),
                  _buildFilterPill(
                    label: 'Verified',
                    selected: _logActionFilter == 'PASSKEY_VERIFIED',
                    activeColor: const Color(0xFF0369A1),
                    onTap: () =>
                        setState(() => _logActionFilter = 'PASSKEY_VERIFIED'),
                  ),
                  _buildFilterPill(
                    label: 'Coordinates Viewed',
                    selected: _logActionFilter == 'COORDINATES_ACCESSED',
                    activeColor: const Color(0xFF0369A1),
                    onTap: () => setState(
                        () => _logActionFilter = 'COORDINATES_ACCESSED'),
                  ),
                  _buildFilterPill(
                    label: 'Rejected',
                    selected: _logActionFilter == 'REJECTED',
                    activeColor: const Color(0xFFB91C1C),
                    onTap: () => setState(() => _logActionFilter = 'REJECTED'),
                  ),
                  _buildFilterPill(
                    label: 'Revoked',
                    selected: _logActionFilter == 'REVOKED',
                    activeColor: const Color(0xFF475569),
                    onTap: () => setState(() => _logActionFilter = 'REVOKED'),
                  ),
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
                    width: 245,
                    child: DropdownButtonFormField<String>(
                      key: ValueKey('audit_action_$_logActionFilter'),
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
                          value: 'PASSKEY_REUSE_BLOCKED',
                          child: Text('PASSKEY_REUSE_BLOCKED'),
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
                          value: 'REQUEST_DELETED',
                          child: Text('REQUEST_DELETED'),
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
            subtitle: hasLogFilters
                ? 'No audit events match your current search or event filter.'
                : 'Requests, admin approvals, rejections, revocations, and authorized coordinate lookups will appear here automatically.',
            onReset: hasLogFilters
                ? () {
                    _logSearchController.clear();
                    setState(() {
                      _logSearchQuery = '';
                      _logActionFilter = 'All';
                    });
                  }
                : null,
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
              final statusLabel = _eventToStatusLabel(log.action);
              final isPositive = statusLabel == 'Approved';
              final isNegative = statusLabel == 'Rejected';
              final iconColor = isPositive
                  ? const Color(0xFF15803D)
                  : isNegative
                      ? const Color(0xFFB91C1C)
                      : statusLabel == 'Revoked'
                          ? const Color(0xFF475569)
                          : const Color(0xFFC2410C);
              return Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: iconColor.withValues(alpha: 0.10),
                        borderRadius: BorderRadius.circular(11),
                        border: Border.all(
                            color: iconColor.withValues(alpha: 0.22)),
                      ),
                      child: Icon(
                        _auditActionIcon(log.action),
                        size: 19,
                        color: iconColor,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                _formatAuditActionTitle(log.action),
                                style: const TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: _AdminColors.ink,
                                ),
                              ),
                              _buildStatusPill(statusLabel),
                              _buildMineralChips(
                                log.mineralKey
                                    .split(',')
                                    .map((s) => s.trim())
                                    .where((s) => s.isNotEmpty)
                                    .toList(),
                                maxCompact: 3,
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 12,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                '${log.userName.isNotEmpty ? log.userName : 'Customer'}${log.userEmail.isNotEmpty ? ' • ${log.userEmail}' : ''}',
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w500,
                                  color: _AdminColors.inkMuted,
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 7, vertical: 2),
                                decoration: BoxDecoration(
                                  color: _AdminColors.surfaceWarm,
                                  borderRadius: BorderRadius.circular(6),
                                  border:
                                      Border.all(color: _AdminColors.border),
                                ),
                                child: Text(
                                  '${log.locationKey}  •  ${log.action}',
                                  style: const TextStyle(
                                    fontFamily: 'monospace',
                                    fontSize: 11,
                                    color: _AdminColors.inkSubtle,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    Text(
                      _formatDateTime(log.createdAt),
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: _AdminColors.inkSubtle,
                      ),
                    ),
                  ],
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
                      .where((r) => r.effectiveMinerals.contains(mineralKey))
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
    VoidCallback? onReset,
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
          if (onReset != null) ...[
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: onReset,
              icon: const Icon(Icons.filter_alt_off_outlined, size: 16),
              label: const Text('Reset Filters'),
            ),
          ],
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
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.all(18),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        content: Row(
          children: [
            Icon(
              isError ? Icons.error_outline : Icons.check_circle_outline,
              color: Colors.white,
              size: 18,
            ),
            const SizedBox(width: 10),
            Expanded(child: Text(message)),
          ],
        ),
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
  final bool isSelected;
  final VoidCallback? onTap;

  const _StatCardData({
    required this.title,
    required this.subtitle,
    required this.count,
    required this.icon,
    required this.color,
    required this.bgColor,
    this.isSelected = false,
    this.onTap,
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
