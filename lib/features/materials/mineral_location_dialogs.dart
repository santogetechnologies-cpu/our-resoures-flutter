import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart' as intl;
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../core/services/mineral_access_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/map_view_platform.dart';

/// Shared status pill matching exact workflow status colors:
/// Pending -> Orange, Approved -> Green, Rejected -> Red, Revoked -> Grey
Widget buildLocationStatusPill(String status, {String? overrideLabel}) {
  Color fg;
  Color bg;
  Color border;
  String label = overrideLabel ?? status;

  switch (status) {
    case 'Approved':
      fg = const Color(0xFF15803D);
      bg = const Color(0xFFECFDF5);
      border = const Color(0xFFA7F3D0);
      break;
    case 'Pending':
    case 'AccountPending':
      fg = const Color(0xFFC2410C);
      bg = const Color(0xFFFFF7ED);
      border = const Color(0xFFFDBA74);
      break;
    case 'PasskeyRequired':
      fg = const Color(0xFF7F4D2C);
      bg = const Color(0xFFF5E9D6);
      border = const Color(0xFFD4A86A);
      break;
    case 'Rejected':
    case 'AccountRejected':
      fg = const Color(0xFFB91C1C);
      bg = const Color(0xFFFEF2F2);
      border = const Color(0xFFFECACA);
      break;
    case 'Revoked':
    case 'PasskeyExpired':
      fg = const Color(0xFF475569);
      bg = const Color(0xFFF1F5F9);
      border = const Color(0xFFCBD5E1);
      break;
    default:
      fg = AppColors.solidBrown;
      bg = const Color(0xFFF5E9D6);
      border = const Color(0xFFE0C9A6);
      label = overrideLabel ?? 'Restricted';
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
          label,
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

/// Inline Sign-In / Create Account card for authenticated location access requests.
class _CustomerAuthInlineCard extends StatefulWidget {
  final VoidCallback onAuthenticated;

  const _CustomerAuthInlineCard({required this.onAuthenticated});

  @override
  State<_CustomerAuthInlineCard> createState() =>
      _CustomerAuthInlineCardState();
}

class _CustomerAuthInlineCardState extends State<_CustomerAuthInlineCard> {
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _mobileCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();

  bool _isSignUp = false;
  bool _obscurePassword = true;
  bool _submitting = false;
  String? _feedback;
  bool _isError = false;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _mobileCtrl.dispose();
    _emailCtrl.dispose();
    _passwordCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() {
      _submitting = true;
      _feedback = null;
      _isError = false;
    });

    final service = MineralAccessService.instance;
    final res = _isSignUp
        ? await service.signUpCustomer(
            fullName: _nameCtrl.text,
            mobileNumber: _mobileCtrl.text,
            email: _emailCtrl.text,
            password: _passwordCtrl.text,
          )
        : await service.signInCustomer(
            email: _emailCtrl.text,
            password: _passwordCtrl.text,
          );

    if (!mounted) return;
    setState(() {
      _submitting = false;
      _isError = !res.success;
      _feedback = res.message;
    });

    if (res.success && !res.requiresEmailConfirmation) {
      TextInput.finishAutofillContext();
      widget.onAuthenticated();
    } else if (res.success && res.requiresEmailConfirmation) {
      TextInput.finishAutofillContext();
      setState(() => _isSignUp = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE0D5C3)),
      ),
      child: AutofillGroup(
        child: Form(
          key: _formKey,
          child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.verified_user_outlined,
                    size: 18, color: AppColors.solidBrown),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _isSignUp
                        ? 'Create Account to Request Exact Coordinates'
                        : 'Sign In to Request & Track Exact Coordinates',
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                      color: Color(0xFF2D241C),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: ChoiceChip(
                    label: const Center(child: Text('Sign In')),
                    selected: !_isSignUp,
                    onSelected: (_) => setState(() {
                      _isSignUp = false;
                      _feedback = null;
                    }),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: ChoiceChip(
                    label: const Center(child: Text('Create Account')),
                    selected: _isSignUp,
                    onSelected: (_) => setState(() {
                      _isSignUp = true;
                      _feedback = null;
                    }),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (_isSignUp) ...[
              TextFormField(
                controller: _nameCtrl,
                decoration: InputDecoration(
                  labelText: 'Full Name',
                  prefixIcon: const Icon(Icons.person_outline, size: 18),
                  isDense: true,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                validator: (v) {
                  if (!_isSignUp) return null;
                  if ((v ?? '').trim().length < 2) {
                    return 'Full name is required (min 2 characters).';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 10),
              TextFormField(
                controller: _mobileCtrl,
                keyboardType: TextInputType.phone,
                autofillHints: const [AutofillHints.telephoneNumber],
                decoration: InputDecoration(
                  labelText: 'Mobile Number',
                  hintText: '+966 5X XXX XXXX',
                  prefixIcon: const Icon(Icons.phone_outlined, size: 18),
                  isDense: true,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                validator: (v) {
                  if (!_isSignUp) return null;
                  final raw = (v ?? '').trim();
                  if (raw.isEmpty) {
                    return 'Mobile number is required.';
                  }
                  final digitsOnly = raw.replaceAll(RegExp(r'\D'), '');
                  if (!RegExp(r'^\+?[0-9\s\-()]{8,20}$').hasMatch(raw) ||
                      digitsOnly.length < 8 ||
                      digitsOnly.length > 15) {
                    return 'Enter a valid mobile number (8–15 digits).';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 10),
            ],
            TextFormField(
              controller: _emailCtrl,
              keyboardType: TextInputType.emailAddress,
              autofillHints: const [AutofillHints.email],
              decoration: InputDecoration(
                labelText: 'Email Address',
                prefixIcon: const Icon(Icons.email_outlined, size: 18),
                isDense: true,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              validator: (v) {
                final t = (v ?? '').trim();
                if (t.isEmpty || !MineralAccessService.emailRegex.hasMatch(t)) {
                  return 'Enter a valid email address.';
                }
                return null;
              },
            ),
            const SizedBox(height: 10),
            TextFormField(
              controller: _passwordCtrl,
              obscureText: _obscurePassword,
              autofillHints: [
                _isSignUp
                    ? AutofillHints.newPassword
                    : AutofillHints.password,
              ],
              decoration: InputDecoration(
                labelText: 'Password',
                prefixIcon: const Icon(Icons.lock_outline, size: 18),
                isDense: true,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
                suffixIcon: IconButton(
                  icon: Icon(
                    _obscurePassword
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                    size: 18,
                  ),
                  onPressed: () =>
                      setState(() => _obscurePassword = !_obscurePassword),
                ),
              ),
              validator: (v) {
                if ((v ?? '').length < 6) {
                  return 'Password must be at least 6 characters.';
                }
                return null;
              },
            ),
            if (_feedback != null) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: _isError
                      ? const Color(0xFFFEF2F2)
                      : const Color(0xFFECFDF5),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: _isError
                        ? const Color(0xFFFCA5A5)
                        : const Color(0xFF86EFAC),
                  ),
                ),
                child: Text(
                  _feedback!,
                  style: TextStyle(
                    fontSize: 12,
                    color: _isError
                        ? const Color(0xFF991B1B)
                        : const Color(0xFF166534),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 12),
            ElevatedButton(
              onPressed: _submitting ? null : _submit,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.solidBrown,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              child: _submitting
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : Text(_isSignUp ? 'Create Account' : 'Sign In'),
            ),
          ],
          ),
        ),
      ),
    );
  }
}

/// Professional popup displayed when clicking any marker of the 11 Minerals.
/// Shows permitted metadata and protects exact Latitude & Longitude behind
/// Admin approval + server-verified Supabase authorization.
class MineralLocationPopupDialog extends StatefulWidget {
  final String mineralKey;
  final String mineralDisplayName;
  final String mineralShortDescription;
  final String? photoAsset;
  final String? iconAsset;
  final String locationKey;
  final String locationName;
  final String region;
  final void Function(double latitude, double longitude)? onCenterExactLocation;

  const MineralLocationPopupDialog({
    super.key,
    required this.mineralKey,
    required this.mineralDisplayName,
    required this.mineralShortDescription,
    this.photoAsset,
    this.iconAsset,
    required this.locationKey,
    required this.locationName,
    required this.region,
    this.onCenterExactLocation,
  });

  static Future<void> show(
    BuildContext context, {
    required String mineralKey,
    required String mineralDisplayName,
    required String mineralShortDescription,
    String? photoAsset,
    String? iconAsset,
    required String locationKey,
    required String locationName,
    required String region,
    void Function(double latitude, double longitude)? onCenterExactLocation,
  }) async {
    setModalOpenWeb(true);
    try {
      await showDialog<void>(
        context: context,
        barrierDismissible: true,
        builder: (ctx) => MineralLocationPopupDialog(
          mineralKey: mineralKey,
          mineralDisplayName: mineralDisplayName,
          mineralShortDescription: mineralShortDescription,
          photoAsset: photoAsset,
          iconAsset: iconAsset,
          locationKey: locationKey,
          locationName: locationName,
          region: region,
          onCenterExactLocation: onCenterExactLocation,
        ),
      );
    } finally {
      await Future.delayed(const Duration(milliseconds: 350));
      setModalOpenWeb(false);
    }
  }

  @override
  State<MineralLocationPopupDialog> createState() =>
      _MineralLocationPopupDialogState();
}

class _MineralLocationPopupDialogState
    extends State<MineralLocationPopupDialog> {
  final _service = MineralAccessService.instance;
  final _passkeyCtrl = TextEditingController();
  LocationAccessCoordinateResult? _accessResult;
  bool _loading = true;
  bool _verifyingPasskey = false;
  String? _passkeyError;
  RealtimeChannel? _realtimeChannel;
  String? _subscribedUserId;
  StreamSubscription<AuthState>? _authSub;

  @override
  void initState() {
    super.initState();
    _loadStatus();
    _subscribeRealtime();
    _authSub = _service.onAuthStateChanged.listen((state) {
      if (state.event == AuthChangeEvent.initialSession) return;
      if (mounted) {
        _subscribeRealtime();
        _loadStatus();
      }
    });
  }

  @override
  void dispose() {
    _authSub?.cancel();
    _passkeyCtrl.dispose();
    _service.unsubscribeChannel(_realtimeChannel);
    super.dispose();
  }

  void _subscribeRealtime() {
    final uid = _service.currentUser?.id;
    if (uid == _subscribedUserId &&
        (uid == null || _realtimeChannel != null)) {
      return;
    }
    _subscribedUserId = uid;
    _service.unsubscribeChannel(_realtimeChannel);
    _realtimeChannel = _service.subscribeToMyLocationRequests(() {
      if (mounted) {
        _loadStatus(silent: true);
      }
    });
  }

  Future<void> _loadStatus({bool silent = false}) async {
    if (!silent && mounted) {
      setState(() => _loading = true);
    }
    final res = await _service.getLocationAccessAndCoordinates(
      widget.locationKey,
    );
    if (!mounted) return;
    setState(() {
      _accessResult = res;
      _loading = false;
    });
  }

  Future<void> _openRequestConfirmationModal() async {
    final notesCtrl = TextEditingController();
    final nameCtrl = TextEditingController(
      text: _service.currentUserDisplayName,
    );
    final modalScrollCtrl = ScrollController();
    final mineralsScrollCtrl = ScrollController();
    final selectedMinerals = <String>{widget.mineralKey};
    final formKey = GlobalKey<FormState>();
    bool submitting = false;
    String? errorMsg;

    final submitted = await showDialog<LocationAccessSubmitResult>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.ltr,
        child: StatefulBuilder(
          builder: (ctx, setModalState) {
            final currentUser = _service.currentUser;
            final maxDialogH = MediaQuery.of(ctx).size.height * 0.72;
            return AlertDialog(
              backgroundColor: const Color(0xFFFAF6EE),
              insetPadding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
              titlePadding: const EdgeInsets.fromLTRB(22, 20, 22, 6),
              contentPadding: const EdgeInsets.fromLTRB(22, 10, 8, 12),
              actionsPadding: const EdgeInsets.fromLTRB(22, 4, 22, 16),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
                side: BorderSide(
                  color: const Color(0xFFC59965).withValues(alpha: 0.7),
                ),
              ),
              title: const Row(
                children: [
                  Icon(Icons.lock_outline_rounded, color: AppColors.solidBrown),
                  SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Request Exact Location Access',
                      style: TextStyle(
                        fontSize: 16.5,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF2D241C),
                      ),
                    ),
                  ),
                ],
              ),
              content: SizedBox(
                width: 480,
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: maxDialogH),
                  child: ScrollbarTheme(
                    data: ScrollbarThemeData(
                      thumbColor: WidgetStatePropertyAll(
                        AppColors.solidBrown.withValues(alpha: 0.45),
                      ),
                      trackColor: const WidgetStatePropertyAll(
                        Color(0xFFEDE2D1),
                      ),
                      trackBorderColor: const WidgetStatePropertyAll(
                        Colors.transparent,
                      ),
                      radius: const Radius.circular(8),
                      thickness: const WidgetStatePropertyAll(6),
                    ),
                    child: Scrollbar(
                      controller: modalScrollCtrl,
                      thumbVisibility: true,
                      trackVisibility: true,
                      interactive: true,
                      child: SingleChildScrollView(
                        controller: modalScrollCtrl,
                        padding:
                            const EdgeInsets.only(right: 14, top: 2, bottom: 4),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF3ECE0),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: const Color(0xFFE0D5C3)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Exact geographical coordinates (Latitude & Longitude) require Administrator approval. Coordinates remain protected until approved.',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: Color(0xFF4A2E1B),
                                height: 1.4,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'Mineral: ${widget.mineralDisplayName}',
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                                color: Color(0xFF2D241C),
                              ),
                            ),
                            Text(
                              'Location: ${widget.locationName} (${widget.region})',
                              style: const TextStyle(
                                fontSize: 12,
                                color: Color(0xFF5A4A3A),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                      if (currentUser == null)
                        _CustomerAuthInlineCard(
                          onAuthenticated: () {
                            nameCtrl.text = _service.currentUserDisplayName;
                            setModalState(() {});
                          },
                        )
                      else
                        Form(
                          key: formKey,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Container(
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                      color: const Color(0xFFE0D5C3)),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Signed in: ${currentUser.email ?? currentUser.id}',
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: Color(0xFF1F6E43),
                                      ),
                                    ),
                                    Text(
                                      'User ID: ${currentUser.id}',
                                      style: const TextStyle(
                                        fontSize: 11,
                                        color: Color(0xFF64748B),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 12),
                              TextFormField(
                                controller: nameCtrl,
                                decoration: InputDecoration(
                                  labelText: 'Full Name *',
                                  prefixIcon: const Icon(Icons.person_outline,
                                      size: 18),
                                  filled: true,
                                  fillColor: Colors.white,
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                ),
                                validator: (v) {
                                  if ((v ?? '').trim().length < 2) {
                                    return 'Please enter your full name.';
                                  }
                                  return null;
                                },
                              ),
                              const SizedBox(height: 12),
                              // Multi-Mineral Tick Selection
                              Container(
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: const Color(0xFFE0D5C3),
                                  ),
                                ),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.fromLTRB(
                                          12, 8, 8, 8),
                                      decoration: const BoxDecoration(
                                        color: Color(0xFFF3ECE0),
                                        borderRadius: BorderRadius.vertical(
                                          top: Radius.circular(11),
                                        ),
                                      ),
                                      child: Row(
                                        children: [
                                          const Icon(
                                            Icons.checklist_rounded,
                                            size: 17,
                                            color: AppColors.solidBrown,
                                          ),
                                          const SizedBox(width: 6),
                                          Expanded(
                                            child: Text(
                                              'Select Minerals (${selectedMinerals.length}/${MineralAccessService.restrictedMineralOptions.length})',
                                              style: const TextStyle(
                                                fontSize: 12.5,
                                                fontWeight: FontWeight.bold,
                                                color: Color(0xFF3E2723),
                                              ),
                                            ),
                                          ),
                                          TextButton(
                                            style: TextButton.styleFrom(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                      horizontal: 8,
                                                      vertical: 2),
                                              minimumSize: Size.zero,
                                              tapTargetSize:
                                                  MaterialTapTargetSize
                                                      .shrinkWrap,
                                            ),
                                            onPressed: () {
                                              setModalState(() {
                                                errorMsg = null;
                                                if (selectedMinerals.length ==
                                                    MineralAccessService
                                                        .restrictedMineralOptions
                                                        .length) {
                                                  selectedMinerals
                                                    ..clear()
                                                    ..add(widget.mineralKey);
                                                } else {
                                                  selectedMinerals.addAll(
                                                    MineralAccessService
                                                        .restrictedMineralOptions
                                                        .map((m) =>
                                                            m.mineralKey),
                                                  );
                                                }
                                              });
                                            },
                                            child: Text(
                                              selectedMinerals.length ==
                                                      MineralAccessService
                                                          .restrictedMineralOptions
                                                          .length
                                                  ? 'Reset'
                                                  : 'Select All 11',
                                              style: const TextStyle(
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.bold,
                                                color: AppColors.solidBrown,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    ConstrainedBox(
                                      constraints:
                                          const BoxConstraints(maxHeight: 184),
                                      child: Padding(
                                        padding: const EdgeInsets.only(
                                            right: 4, top: 2, bottom: 2),
                                        child: Scrollbar(
                                          controller: mineralsScrollCtrl,
                                          thumbVisibility: true,
                                          trackVisibility: true,
                                          interactive: true,
                                          child: ListView.separated(
                                            controller: mineralsScrollCtrl,
                                            shrinkWrap: true,
                                            padding: const EdgeInsets.only(
                                                right: 10),
                                            itemCount: MineralAccessService
                                                .restrictedMineralOptions
                                                .length,
                                            separatorBuilder: (_, __) =>
                                                const Divider(
                                              height: 1,
                                              color: Color(0xFFF1E8D8),
                                            ),
                                            itemBuilder: (context, idx) {
                                              final opt = MineralAccessService
                                                      .restrictedMineralOptions[
                                                  idx];
                                              final isChecked = selectedMinerals
                                                  .contains(opt.mineralKey);
                                              final isCurrent = opt.mineralKey ==
                                                  widget.mineralKey;
                                              return CheckboxListTile(
                                                dense: true,
                                                controlAffinity:
                                                    ListTileControlAffinity
                                                        .leading,
                                                activeColor:
                                                    AppColors.solidBrown,
                                                contentPadding:
                                                    const EdgeInsets.symmetric(
                                                        horizontal: 8),
                                                value: isChecked,
                                                title: Row(
                                                  children: [
                                                    Expanded(
                                                      child: Text(
                                                        opt.displayLabel,
                                                        style: TextStyle(
                                                          fontFamily: 'NotoKufi',
                                                          fontSize: 12.5,
                                                          fontWeight: isChecked
                                                              ? FontWeight.w700
                                                              : FontWeight.w500,
                                                          color: const Color(
                                                              0xFF2D241C),
                                                        ),
                                                      ),
                                                    ),
                                                    if (isCurrent)
                                                      Container(
                                                        padding:
                                                            const EdgeInsets
                                                                .symmetric(
                                                          horizontal: 6,
                                                          vertical: 2,
                                                        ),
                                                        decoration:
                                                            BoxDecoration(
                                                          color: const Color(
                                                              0xFFF3ECE0),
                                                          borderRadius:
                                                              BorderRadius
                                                                  .circular(8),
                                                        ),
                                                        child: const Text(
                                                          'Current Pin',
                                                          style: TextStyle(
                                                            fontSize: 10,
                                                            fontWeight:
                                                                FontWeight.w600,
                                                            color: AppColors
                                                                .solidBrown,
                                                          ),
                                                        ),
                                                      ),
                                                  ],
                                                ),
                                                onChanged: (checked) {
                                                  setModalState(() {
                                                    errorMsg = null;
                                                    if (checked == true) {
                                                      selectedMinerals
                                                          .add(opt.mineralKey);
                                                    } else {
                                                      selectedMinerals.remove(
                                                          opt.mineralKey);
                                                    }
                                                  });
                                                },
                                              );
                                            },
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 12),
                              TextFormField(
                                controller: notesCtrl,
                                maxLines: 2,
                                decoration: InputDecoration(
                                  labelText: 'Purpose / Request Note *',
                                  hintText:
                                      'Reason for requesting exact coordinates',
                                  prefixIcon: const Icon(Icons.notes_outlined,
                                      size: 18),
                                  filled: true,
                                  fillColor: Colors.white,
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                ),
                                validator: (v) {
                                  final t = (v ?? '').trim();
                                  if (t.length < 3) {
                                    return 'Purpose / request note is required (min 3 characters).';
                                  }
                                  return null;
                                },
                              ),
                            ],
                          ),
                        ),
                      if (errorMsg != null) ...[
                        const SizedBox(height: 10),
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFEF2F2),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: const Color(0xFFFCA5A5)),
                          ),
                          child: Text(
                            errorMsg!,
                            style: const TextStyle(
                              fontSize: 12,
                              color: Color(0xFF991B1B),
                            ),
                          ),
                        ),
                      ],
                        ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: submitting ? null : () => Navigator.pop(ctx),
                  child: const Text('Cancel'),
                ),
                if (currentUser != null)
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.solidBrown,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    onPressed: submitting
                        ? null
                        : () async {
                            if (!(formKey.currentState?.validate() ?? false)) {
                              return;
                            }
                            if (selectedMinerals.isEmpty) {
                              setModalState(() {
                                errorMsg =
                                    'Please tick at least one mineral to submit a request.';
                              });
                              return;
                            }
                            setModalState(() {
                              submitting = true;
                              errorMsg = null;
                            });
                            final isSingleCurrent =
                                selectedMinerals.length == 1 &&
                                    selectedMinerals.first == widget.mineralKey;
                            final res = isSingleCurrent
                                ? await _service.submitLocationAccessRequest(
                                    locationKey: widget.locationKey,
                                    userName: nameCtrl.text,
                                    notes: notesCtrl.text,
                                  )
                                : await _service
                                    .submitMultiMineralLocationRequests(
                                    primaryLocationKey: widget.locationKey,
                                    mineralKeys: selectedMinerals.toList(),
                                    userName: nameCtrl.text,
                                    notes: notesCtrl.text,
                                  );
                            if (!ctx.mounted) return;
                            if (res.success ||
                                res.code == 'DUPLICATE_PENDING' ||
                                res.code == 'ALREADY_APPROVED') {
                              Navigator.pop(ctx, res);
                            } else {
                              setModalState(() {
                                submitting = false;
                                errorMsg = res.message;
                              });
                            }
                          },
                    icon: submitting
                        ? const SizedBox(
                            width: 15,
                            height: 15,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.send_rounded, size: 17),
                    label: Text(submitting
                        ? 'Submitting...'
                        : 'Submit Request (${selectedMinerals.length})'),
                  ),
              ],
            );
          },
        ),
      ),
    );

    notesCtrl.dispose();
    nameCtrl.dispose();
    modalScrollCtrl.dispose();
    mineralsScrollCtrl.dispose();

    if (submitted != null && mounted) {
      await _loadStatus();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(submitted.message),
          backgroundColor:
              submitted.success ? const Color(0xFF1F6E43) : Colors.orange[800],
        ),
      );
    }
  }

  String _formatDate(DateTime? dt) {
    if (dt == null) return '—';
    return intl.DateFormat('yyyy-MM-dd HH:mm').format(dt.toLocal());
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;
    final dialogWidth = size.width < 600 ? size.width - 28 : 540.0;
    final res = _accessResult;
    final status = res?.status ?? 'NotRequested';
    final authorized = res?.authorized == true &&
        res?.exactLatitude != null &&
        res?.exactLongitude != null;

    return Directionality(
      textDirection: TextDirection.ltr,
      child: Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 18),
        child: Container(
          width: dialogWidth,
          constraints: BoxConstraints(maxHeight: size.height * 0.90),
          decoration: BoxDecoration(
            color: const Color(0xFFFAF6EE),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: const Color(0xFFC59965).withValues(alpha: 0.75),
              width: 1.5,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.35),
                blurRadius: 24,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Header
                Container(
                  padding: const EdgeInsets.fromLTRB(20, 16, 14, 16),
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      colors: [Color(0xFF6B3B28), Color(0xFF8B5638)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: const Color(0xFFC59965)),
                        ),
                        child: widget.iconAsset != null
                            ? Image.asset(
                                widget.iconAsset!,
                                fit: BoxFit.contain,
                                errorBuilder: (_, __, ___) => const Icon(
                                  Icons.terrain_rounded,
                                  color: Color(0xFFFFE0A3),
                                ),
                              )
                            : const Icon(
                                Icons.terrain_rounded,
                                color: Color(0xFFFFE0A3),
                              ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              widget.mineralDisplayName,
                              style: const TextStyle(
                                fontSize: 17.5,
                                fontWeight: FontWeight.bold,
                                color: Colors.white,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              widget.locationName.isNotEmpty
                                  ? '${widget.locationName} • ${widget.region}'
                                  : widget.region,
                              style: TextStyle(
                                fontFamily: 'NotoKufi',
                                fontSize: 12.5,
                                color: Colors.white.withValues(alpha: 0.90),
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Close',
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.close, color: Colors.white),
                      ),
                    ],
                  ),
                ),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // General Information Card
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: const Color(0xFFE5DBCA)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  const Text(
                                    'Mineral & Site Overview',
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.bold,
                                      color: Color(0xFF2D241C),
                                    ),
                                  ),
                                  const Spacer(),
                                  buildLocationStatusPill(
                                    authorized ? 'Approved' : status,
                                    overrideLabel: _statusLabelForUser(
                                      authorized ? 'Approved' : status,
                                    ),
                                  ),
                                ],
                              ),
                              const Divider(height: 18),
                              _infoRow('اسم المعدن', widget.mineralDisplayName),
                              _infoRow(
                                'اسم الموقع',
                                widget.locationName.isNotEmpty
                                    ? widget.locationName
                                    : 'غير متوفر',
                              ),
                              _infoRow(
                                'المنطقة الإدارية',
                                widget.region.isNotEmpty
                                    ? widget.region
                                    : 'غير متوفر',
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),

                        // Coordinates / Access Control Section
                        if (_loading)
                          const Center(
                            child: Padding(
                              padding: EdgeInsets.all(20),
                              child: CircularProgressIndicator(
                                color: AppColors.solidBrown,
                              ),
                            ),
                          )
                        else if (authorized)
                          _buildApprovedCoordinatesCard(res!)
                        else if (status == 'PasskeyRequired' ||
                            status == 'PasskeyExpired')
                          _buildPasskeyVerificationCard(
                            res,
                            isExpired: status == 'PasskeyExpired',
                          )
                        else
                          _buildRestrictedCoordinatesCard(status, res),
                        const SizedBox(height: 12),
                        _buildDialogAccountFooter(),
                      ],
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

  Widget _buildDialogAccountFooter() {
    final user = _service.currentUser;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE5DBCA)),
      ),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        runSpacing: 6,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                user != null
                    ? Icons.verified_user_outlined
                    : Icons.person_outline_rounded,
                size: 16,
                color: user != null
                    ? const Color(0xFF15803D)
                    : const Color(0xFF6B5A49),
              ),
              const SizedBox(width: 6),
              Text(
                user != null
                    ? 'Signed in: ${user.email ?? _service.currentUserDisplayName}'
                    : 'Not signed in (sign in when requesting access)',
                style: const TextStyle(
                  fontSize: 12,
                  color: Color(0xFF4B3D30),
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextButton.icon(
                onPressed: () {
                  MyLocationAccessRequestsDialog.show(
                    context,
                    mineralDisplayResolver: (k) =>
                        MineralAccessService.formatMineralKeyFallback(k),
                    onViewLocationRequested: (_) async {},
                  );
                },
                icon: const Icon(Icons.list_alt_rounded, size: 15),
                label: const Text('My Requests'),
              ),
              if (user != null)
                TextButton.icon(
                  onPressed: () async {
                    await _service.signOutCustomer();
                    await _loadStatus();
                  },
                  icon: const Icon(Icons.logout_rounded,
                      size: 15, color: Color(0xFFB91C1C)),
                  label: const Text(
                    'Sign Out',
                    style: TextStyle(color: Color(0xFFB91C1C)),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  String _statusLabelForUser(String status) {
    switch (status) {
      case 'Pending':
        return 'Awaiting Admin Approval';
      case 'Approved':
        return 'Approved';
      case 'PasskeyRequired':
        return 'Passkey Required';
      case 'PasskeyExpired':
        return 'Passkey Expired';
      case 'AccountPending':
        return 'Account Pending Approval';
      case 'AccountRejected':
        return 'Account Rejected';
      case 'Rejected':
        return 'Request Rejected';
      case 'Revoked':
        return 'Access Revoked';
      case 'Unauthenticated':
        return 'Sign In Required';
      default:
        return 'Restricted';
    }
  }

  Future<void> _submitPasskeyVerification(
      LocationAccessCoordinateResult? res) async {
    final code = _passkeyCtrl.text.trim();
    if (code.isEmpty) {
      setState(() {
        _passkeyError = 'Please enter the passkey sent to your registered email.';
      });
      return;
    }
    setState(() {
      _verifyingPasskey = true;
      _passkeyError = null;
    });
    final verifyRes = await _service.verifyCustomerPasskey(
      passkey: code,
      requestId: res?.requestId,
    );
    if (!mounted) return;
    if (verifyRes.valid) {
      _passkeyCtrl.clear();
      setState(() {
        _verifyingPasskey = false;
        _passkeyError = null;
      });
      await _loadStatus();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(verifyRes.message),
          backgroundColor: const Color(0xFF15803D),
        ),
      );
    } else {
      setState(() {
        _verifyingPasskey = false;
        _passkeyError = verifyRes.message;
      });
    }
  }

  Widget _buildPasskeyVerificationCard(
    LocationAccessCoordinateResult? res, {
    required bool isExpired,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isExpired ? const Color(0xFFFEF2F2) : const Color(0xFFF5E9D6),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isExpired
              ? const Color(0xFFFCA5A5)
              : const Color(0xFFC59965),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                isExpired ? Icons.timer_off_outlined : Icons.vpn_key_rounded,
                size: 20,
                color: isExpired
                    ? const Color(0xFFB91C1C)
                    : AppColors.solidBrown,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  isExpired
                      ? 'Passkey Expired — New Approval Required'
                      : 'Passkey Activation Required',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.bold,
                    color: isExpired
                        ? const Color(0xFF991B1B)
                        : const Color(0xFF3E2723),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(11),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFE0D5C3)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'خط العرض: ••••••••   |   خط الطول: ••••••••',
                  textDirection: TextDirection.rtl,
                  style: TextStyle(
                    fontFamily: 'NotoKufi',
                    fontSize: 12.5,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF5A4A3A),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  isExpired
                      ? 'Your previously issued passkey (${res?.passkeyHint ?? ''}) expired${res?.passkeyExpiresAt != null ? ' on ${_formatDate(res!.passkeyExpiresAt)}' : ''}. Please submit a new request for administrator approval.'
                      : 'Your 11 Minerals access request has been approved! Enter the secure passkey sent to your registered email${(res?.passkeyHint ?? '').isNotEmpty ? ' (Hint: ${res!.passkeyHint})' : ''} to unlock exact coordinates.',
                  style: TextStyle(
                    fontSize: 12,
                    color: isExpired
                        ? const Color(0xFF991B1B)
                        : const Color(0xFF4B3D30),
                  ),
                ),
                if (!isExpired && res?.passkeyExpiresAt != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    'Valid until: ${_formatDate(res!.passkeyExpiresAt)}',
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF7F4D2C),
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (!isExpired) ...[
            const SizedBox(height: 12),
            TextField(
              controller: _passkeyCtrl,
              textCapitalization: TextCapitalization.characters,
              decoration: InputDecoration(
                labelText: 'Enter Passkey from Email',
                hintText: 'ALM-XXXX-XXXX-XXXX',
                prefixIcon: const Icon(Icons.key_outlined, size: 18),
                filled: true,
                fillColor: Colors.white,
                isDense: true,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              onSubmitted: (_) => _submitPasskeyVerification(res),
            ),
            if (_passkeyError != null) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  color: const Color(0xFFFEF2F2),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFFFCA5A5)),
                ),
                child: Text(
                  _passkeyError!,
                  style: const TextStyle(
                    fontSize: 12,
                    color: Color(0xFF991B1B),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 10),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF15803D),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 11),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  onPressed: _verifyingPasskey
                      ? null
                      : () => _submitPasskeyVerification(res),
                  icon: _verifyingPasskey
                      ? const SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.verified_outlined, size: 17),
                  label: Text(
                    _verifyingPasskey ? 'Verifying...' : 'Verify Passkey',
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: () => _loadStatus(),
                  icon: const Icon(Icons.refresh_rounded, size: 17),
                  label: const Text('Refresh Status'),
                ),
              ],
            ),
          ] else ...[
            const SizedBox(height: 12),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.solidBrown,
                foregroundColor: Colors.white,
              ),
              onPressed: _openRequestConfirmationModal,
              icon: const Icon(Icons.vpn_key_outlined, size: 17),
              label: const Text('Request New Access'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildApprovedCoordinatesCard(LocationAccessCoordinateResult res) {
    final latStr = res.exactLatitude!.toStringAsFixed(6);
    final lonStr = res.exactLongitude!.toStringAsFixed(6);

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFECFDF5),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFF86EFAC), width: 1.3),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Row(
            children: [
              Icon(Icons.verified_rounded, color: Color(0xFF15803D), size: 20),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Exact Geographical Coordinates (Approved)',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF14532D),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFBBF7D0)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _infoRow('Latitude (خط العرض)', latStr),
                _infoRow('Longitude (خط الطول)', lonStr),
                if (res.reviewedAt != null)
                  _infoRow('Approved At', _formatDate(res.reviewedAt)),
                if ((res.adminResponse ?? '').isNotEmpty)
                  _infoRow('Admin Note', res.adminResponse!),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF15803D),
                  foregroundColor: Colors.white,
                ),
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: '$latStr, $lonStr'));
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Exact coordinates copied to clipboard.'),
                    ),
                  );
                },
                icon: const Icon(Icons.copy_rounded, size: 16),
                label: const Text('Copy Coordinates'),
              ),
              if (widget.onCenterExactLocation != null)
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFF15803D),
                    side: const BorderSide(color: Color(0xFF15803D)),
                  ),
                  onPressed: () {
                    Navigator.of(context).pop();
                    widget.onCenterExactLocation!(
                      res.exactLatitude!,
                      res.exactLongitude!,
                    );
                  },
                  icon: const Icon(Icons.my_location_rounded, size: 16),
                  label: const Text('Focus Map on Exact Location'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildRestrictedCoordinatesCard(
    String status,
    LocationAccessCoordinateResult? res,
  ) {
    final isPending = status == 'Pending';
    final isRejected = status == 'Rejected';
    final isRevoked = status == 'Revoked';
    final isAccountPending = status == 'AccountPending';
    final isAccountRejected = status == 'AccountRejected';

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFF3ECE0),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: const Color(0xFFC59965).withValues(alpha: 0.75),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Row(
            children: [
              Icon(Icons.lock_outline_rounded,
                  size: 19, color: AppColors.solidBrown),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Exact Geographical Coordinates Protected',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF3E2723),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(11),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFE0D5C3)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'خط العرض: ••••••••   |   خط الطول: ••••••••',
                  textDirection: TextDirection.rtl,
                  style: TextStyle(
                    fontFamily: 'NotoKufi',
                    fontSize: 12.5,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF5A4A3A),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  isAccountPending
                      ? 'Your customer registration is Pending Administrator Approval. You will receive an email once your account is approved.'
                      : isAccountRejected
                          ? 'Your customer registration was rejected by the Administrator. Protected features remain disabled.'
                          : isPending
                              ? 'Your access request is Pending Administrator review.'
                              : isRejected
                                  ? 'Your previous request was rejected by the Administrator. Exact coordinates remain hidden.'
                                  : isRevoked
                                      ? 'Your previous access was revoked by the Administrator. Exact coordinates remain hidden.'
                                      : 'Exact Latitude and Longitude require Admin approval and email passkey activation before viewing.',
                  style: TextStyle(
                    fontSize: 12,
                    color: (isRejected || isAccountRejected)
                        ? const Color(0xFFB91C1C)
                        : (isPending || isAccountPending)
                            ? const Color(0xFFC2410C)
                            : const Color(0xFF5A4A3A),
                  ),
                ),
                if ((res?.adminResponse ?? '').isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    'Admin Response: ${res!.adminResponse}',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF475569),
                    ),
                  ),
                ],
                if (res?.schemaMissing == true) ...[
                  const SizedBox(height: 6),
                  const Text(
                    'Note: Execute migration 003_mineral_location_access_system.sql in Supabase SQL Editor to activate exact coordinate requests.',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: Color(0xFFB45309),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              if (!isAccountPending && !isAccountRejected)
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: isPending
                        ? const Color(0xFFD97706)
                        : AppColors.solidBrown,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 11),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  onPressed: isPending ? null : _openRequestConfirmationModal,
                  icon: Icon(
                    isPending
                        ? Icons.hourglass_top_rounded
                        : Icons.vpn_key_outlined,
                    size: 17,
                  ),
                  label: Text(
                    isPending
                        ? 'Awaiting Admin Approval'
                        : 'Request Exact Location Access',
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.solidBrown,
                  side: const BorderSide(color: AppColors.solidBrown),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                onPressed: () => _loadStatus(),
                icon: const Icon(Icons.refresh_rounded, size: 17),
                label: const Text('Refresh Status'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _infoRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 145,
            child: Text(
              '$label:',
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: Color(0xFF64748B),
              ),
            ),
          ),
          Expanded(
            child: SelectableText(
              value,
              style: const TextStyle(
                fontFamily: 'NotoKufi',
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: Color(0xFF1E293B),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Customer Dashboard dialog: "My Location Access Requests"
class MyLocationAccessRequestsDialog extends StatefulWidget {
  final String Function(String mineralKey) mineralDisplayResolver;
  final Future<void> Function(LocationAccessRequestRecord req)
      onViewLocationRequested;

  const MyLocationAccessRequestsDialog({
    super.key,
    required this.mineralDisplayResolver,
    required this.onViewLocationRequested,
  });

  static Future<void> show(
    BuildContext context, {
    required String Function(String mineralKey) mineralDisplayResolver,
    required Future<void> Function(LocationAccessRequestRecord req)
        onViewLocationRequested,
  }) async {
    setModalOpenWeb(true);
    try {
      await showDialog<void>(
        context: context,
        barrierDismissible: true,
        builder: (ctx) => MyLocationAccessRequestsDialog(
          mineralDisplayResolver: mineralDisplayResolver,
          onViewLocationRequested: onViewLocationRequested,
        ),
      );
    } finally {
      await Future.delayed(const Duration(milliseconds: 350));
      setModalOpenWeb(false);
    }
  }

  @override
  State<MyLocationAccessRequestsDialog> createState() =>
      _MyLocationAccessRequestsDialogState();
}

class _MyLocationAccessRequestsDialogState
    extends State<MyLocationAccessRequestsDialog> {
  final _service = MineralAccessService.instance;
  List<LocationAccessRequestRecord> _requests = const [];
  bool _loading = true;
  String? _error;
  RealtimeChannel? _realtimeChannel;
  String? _subscribedUserId;
  StreamSubscription<AuthState>? _authSub;

  @override
  void initState() {
    super.initState();
    _loadRequests();
    _subscribeRealtime();
    _authSub = _service.onAuthStateChanged.listen((state) {
      if (state.event == AuthChangeEvent.initialSession) return;
      if (mounted) {
        _subscribeRealtime();
        _loadRequests();
      }
    });
  }

  @override
  void dispose() {
    _authSub?.cancel();
    _service.unsubscribeChannel(_realtimeChannel);
    super.dispose();
  }

  void _subscribeRealtime() {
    final uid = _service.currentUser?.id;
    if (uid == _subscribedUserId &&
        (uid == null || _realtimeChannel != null)) {
      return;
    }
    _subscribedUserId = uid;
    _service.unsubscribeChannel(_realtimeChannel);
    _realtimeChannel = _service.subscribeToMyLocationRequests(() {
      if (mounted) {
        _loadRequests(silent: true);
      }
    });
  }

  Future<void> _loadRequests({bool silent = false}) async {
    if (_service.currentUser == null) {
      if (mounted) {
        setState(() {
          _requests = const [];
          _loading = false;
          _error = null;
        });
      }
      return;
    }

    if (!silent && mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }

    try {
      final list = await _service.fetchMyLocationAccessRequests();
      if (!mounted) return;
      setState(() {
        _requests = list;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  String _formatDate(DateTime dt) {
    return intl.DateFormat('yyyy-MM-dd HH:mm').format(dt.toLocal());
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;
    final dialogWidth = size.width < 720 ? size.width - 28 : 680.0;
    final user = _service.currentUser;

    return Directionality(
      textDirection: TextDirection.ltr,
      child: Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 18),
        child: Container(
          width: dialogWidth,
          constraints: BoxConstraints(maxHeight: size.height * 0.88),
          decoration: BoxDecoration(
            color: const Color(0xFFFAF6EE),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: const Color(0xFFC59965).withValues(alpha: 0.75),
              width: 1.5,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.35),
                blurRadius: 24,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  padding: const EdgeInsets.fromLTRB(20, 16, 14, 16),
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      colors: [Color(0xFF6B3B28), Color(0xFF8B5638)],
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.track_changes_rounded,
                          color: Color(0xFFFFE0A3), size: 24),
                      const SizedBox(width: 12),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'My Location Access Requests',
                              style: TextStyle(
                                fontSize: 17.5,
                                fontWeight: FontWeight.bold,
                                color: Colors.white,
                              ),
                            ),
                            Text(
                              'طلبات صلاحية الإحداثيات للمعادن الـ 11',
                              style: TextStyle(
                                fontFamily: 'NotoKufi',
                                fontSize: 12,
                                color: Color(0xFFFFE0A3),
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (user != null)
                        IconButton(
                          tooltip: 'Refresh',
                          onPressed: () => _loadRequests(),
                          icon: const Icon(Icons.refresh_rounded,
                              color: Colors.white),
                        ),
                      IconButton(
                        tooltip: 'Close',
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.close, color: Colors.white),
                      ),
                    ],
                  ),
                ),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(18),
                    child: user == null
                        ? _CustomerAuthInlineCard(
                            onAuthenticated: () => _loadRequests(),
                          )
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 12, vertical: 10),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                      color: const Color(0xFFE0D5C3)),
                                ),
                                child: Row(
                                  children: [
                                    const Icon(Icons.person_outline,
                                        size: 18, color: AppColors.solidBrown),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        '${_service.currentUserDisplayName} (${user.email ?? user.id})',
                                        style: const TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w600,
                                          color: Color(0xFF2D241C),
                                        ),
                                      ),
                                    ),
                                    TextButton.icon(
                                      onPressed: () async {
                                        await _service.signOutCustomer();
                                        _loadRequests();
                                      },
                                      icon: const Icon(Icons.logout_rounded,
                                          size: 16),
                                      label: const Text('Sign Out'),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 14),
                              if (_loading)
                                const Center(
                                  child: Padding(
                                    padding: EdgeInsets.all(24),
                                    child: CircularProgressIndicator(
                                      color: AppColors.solidBrown,
                                    ),
                                  ),
                                )
                              else if (_error != null)
                                Container(
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFFEF2F2),
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(
                                        color: const Color(0xFFFCA5A5)),
                                  ),
                                  child: Text(
                                    _error!,
                                    style: const TextStyle(
                                      color: Color(0xFF991B1B),
                                      fontSize: 12.5,
                                    ),
                                  ),
                                )
                              else if (_requests.isEmpty)
                                Container(
                                  padding: const EdgeInsets.all(28),
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(
                                        color: const Color(0xFFE5DBCA)),
                                  ),
                                  child: const Column(
                                    children: [
                                      Icon(Icons.location_searching_rounded,
                                          size: 38, color: Color(0xFF94A3B8)),
                                      SizedBox(height: 10),
                                      Text(
                                        'No Location Access Requests Yet',
                                        style: TextStyle(
                                          fontSize: 15,
                                          fontWeight: FontWeight.bold,
                                          color: Color(0xFF2D241C),
                                        ),
                                      ),
                                      SizedBox(height: 4),
                                      Text(
                                        'Click any mineral marker on the map and press "Request Exact Location Access" to submit a request.',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          fontSize: 12.5,
                                          color: Color(0xFF64748B),
                                        ),
                                      ),
                                    ],
                                  ),
                                )
                              else
                                ListView.separated(
                                  shrinkWrap: true,
                                  physics: const NeverScrollableScrollPhysics(),
                                  itemCount: _requests.length,
                                  separatorBuilder: (_, __) =>
                                      const SizedBox(height: 10),
                                  itemBuilder: (_, idx) {
                                    final req = _requests[idx];
                                    return _buildRequestItemCard(req);
                                  },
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
    );
  }

  Widget _buildRequestItemCard(LocationAccessRequestRecord req) {
    final isApproved = req.status == 'Approved';
    final isPending = req.status == 'Pending';
    final isRejected = req.status == 'Rejected';

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE0D5C3)),
      ),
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
                      widget.mineralDisplayResolver(req.mineralKey),
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF2D241C),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${req.locationName} (${req.region})',
                      style: const TextStyle(
                        fontFamily: 'NotoKufi',
                        fontSize: 12.5,
                        color: Color(0xFF5A4A3A),
                      ),
                    ),
                  ],
                ),
              ),
              buildLocationStatusPill(req.status),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'Requested: ${_formatDate(req.requestedAt)}',
            style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
          ),
          if ((req.adminResponse ?? '').isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              'Admin Response: ${req.adminResponse}',
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: Color(0xFF334155),
              ),
            ),
          ],
          const SizedBox(height: 10),
          if (isPending)
            const Text(
              'Awaiting Admin Approval',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.bold,
                color: Color(0xFFC2410C),
              ),
            )
          else if (isRejected)
            const Text(
              'Request Rejected',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.bold,
                color: Color(0xFFB91C1C),
              ),
            )
          else if (req.status == 'Revoked')
            const Text(
              'Access Revoked by Administrator',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.bold,
                color: Color(0xFF475569),
              ),
            )
          else if (req.needsPasskeyActivation)
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.solidBrown,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              onPressed: () async {
                final unlocked = await showPasskeyVerificationDialog(
                  context,
                  requestId: req.id,
                );
                if (unlocked && mounted) {
                  await _loadRequests();
                }
              },
              icon: const Icon(Icons.vpn_key_rounded, size: 17),
              label: const Text('Verify Passkey from Email'),
            )
          else if (isApproved)
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF15803D),
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              onPressed: () async {
                Navigator.of(context).pop();
                await widget.onViewLocationRequested(req);
              },
              icon: const Icon(Icons.my_location_rounded, size: 17),
              label: const Text('View Exact Location'),
            ),
        ],
      ),
    );
  }
}

/// Modal dialog prompting customer to verify a passkey received by email.
Future<bool> showPasskeyVerificationDialog(
  BuildContext context, {
  String? requestId,
}) async {
  final ctrl = TextEditingController();
  bool submitting = false;
  String? errMsg;
  final result = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => Directionality(
      textDirection: TextDirection.ltr,
      child: StatefulBuilder(
        builder: (ctx, setModalState) {
          return AlertDialog(
            backgroundColor: const Color(0xFFFAF6EE),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
              side: BorderSide(
                color: const Color(0xFFC59965).withValues(alpha: 0.75),
              ),
            ),
            title: const Row(
              children: [
                Icon(Icons.vpn_key_rounded, color: AppColors.solidBrown),
                SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Activate 11 Minerals Passkey',
                    style: TextStyle(
                      fontSize: 16.5,
                      fontWeight: FontWeight.bold,
                      color: Color(0xFF2D241C),
                    ),
                  ),
                ),
              ],
            ),
            content: SizedBox(
              width: 420,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Enter the secure access passkey sent to your registered email address after Administrator approval.',
                    style: TextStyle(
                      fontSize: 13,
                      color: Color(0xFF4B3D30),
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: ctrl,
                    textCapitalization: TextCapitalization.characters,
                    decoration: InputDecoration(
                      labelText: 'Access Passkey',
                      hintText: 'ALM-XXXX-XXXX-XXXX',
                      prefixIcon: const Icon(Icons.key_outlined, size: 18),
                      filled: true,
                      fillColor: Colors.white,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                  ),
                  if (errMsg != null) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFEF2F2),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFFFCA5A5)),
                      ),
                      child: Text(
                        errMsg!,
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFF991B1B),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: submitting ? null : () => Navigator.pop(ctx, false),
                child: const Text('Cancel'),
              ),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF15803D),
                  foregroundColor: Colors.white,
                ),
                onPressed: submitting
                    ? null
                    : () async {
                        setModalState(() {
                          submitting = true;
                          errMsg = null;
                        });
                        final res = await MineralAccessService.instance
                            .verifyCustomerPasskey(
                          passkey: ctrl.text,
                          requestId: requestId,
                        );
                        if (!ctx.mounted) return;
                        if (res.valid) {
                          Navigator.pop(ctx, true);
                          ScaffoldMessenger.of(ctx).showSnackBar(
                            SnackBar(
                              content: Text(res.message),
                              backgroundColor: const Color(0xFF15803D),
                            ),
                          );
                        } else {
                          setModalState(() {
                            submitting = false;
                            errMsg = res.message;
                          });
                        }
                      },
                icon: submitting
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.verified_outlined, size: 17),
                label: Text(submitting ? 'Verifying...' : 'Verify Passkey'),
              ),
            ],
          );
        },
      ),
    ),
  );
  ctrl.dispose();
  return result == true;
}

/// Customer portal dialog for 11 Minerals Access Request, Passkey Activation,
/// and Account Status inspection right from the Minerals screen.
class ElevenMineralsAccessHubDialog extends StatefulWidget {
  const ElevenMineralsAccessHubDialog({super.key});

  static Future<void> show(BuildContext context) async {
    setModalOpenWeb(true);
    try {
      await showDialog<void>(
        context: context,
        barrierDismissible: true,
        builder: (_) => const ElevenMineralsAccessHubDialog(),
      );
    } finally {
      await Future.delayed(const Duration(milliseconds: 350));
      setModalOpenWeb(false);
    }
  }

  @override
  State<ElevenMineralsAccessHubDialog> createState() =>
      _ElevenMineralsAccessHubDialogState();
}

class _ElevenMineralsAccessHubDialogState
    extends State<ElevenMineralsAccessHubDialog> {
  final _service = MineralAccessService.instance;
  final _notesCtrl = TextEditingController();
  final _passkeyCtrl = TextEditingController();
  final _formKey = GlobalKey<FormState>();
  final Set<String> _selectedMinerals = {'Gold', 'Copper', 'Uranium'};

  bool _loading = true;
  bool _submittingRequest = false;
  bool _verifyingPasskey = false;
  CustomerAccountStatus? _accountStatus;
  List<LocationAccessRequestRecord> _requests = const [];
  String? _feedback;
  bool _isError = false;

  @override
  void initState() {
    super.initState();
    _loadState();
  }

  @override
  void dispose() {
    _notesCtrl.dispose();
    _passkeyCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadState() async {
    setState(() => _loading = true);
    final acc = await _service.getMyAccountStatus();
    final reqs = acc.authenticated
        ? await _service.fetchMyLocationAccessRequests()
        : const <LocationAccessRequestRecord>[];
    if (!mounted) return;
    setState(() {
      _accountStatus = acc;
      _requests = reqs;
      _loading = false;
    });
  }

  Future<void> _submitBatchRequest() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    if (_selectedMinerals.isEmpty) {
      setState(() {
        _isError = true;
        _feedback = 'Please select at least one restricted mineral.';
      });
      return;
    }
    setState(() {
      _submittingRequest = true;
      _feedback = null;
    });
    final res = await _service.submitMultiMineralLocationRequests(
      primaryLocationKey: '',
      mineralKeys: _selectedMinerals.toList(),
      userName: _accountStatus?.fullName,
      notes: _notesCtrl.text,
    );
    if (!mounted) return;
    setState(() {
      _submittingRequest = false;
      _isError = !res.success;
      _feedback = res.message;
    });
    if (res.success) {
      _notesCtrl.clear();
      await _loadState();
    }
  }

  Future<void> _verifyPasskey() async {
    setState(() {
      _verifyingPasskey = true;
      _feedback = null;
    });
    final res = await _service.verifyCustomerPasskey(passkey: _passkeyCtrl.text);
    if (!mounted) return;
    setState(() {
      _verifyingPasskey = false;
      _isError = !res.valid;
      _feedback = res.message;
    });
    if (res.valid) {
      _passkeyCtrl.clear();
      await _loadState();
    }
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;
    final acc = _accountStatus;
    final user = _service.currentUser;
    final needsPasskeyCount =
        _requests.where((r) => r.needsPasskeyActivation).length;
    final activeUnlockedCount = _requests
        .where((r) => r.status == 'Approved' && !r.needsPasskeyActivation)
        .length;
    final pendingCount = _requests.where((r) => r.status == 'Pending').length;

    return Directionality(
      textDirection: TextDirection.ltr,
      child: Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 18),
        child: Container(
          width: size.width < 680 ? size.width - 28 : 620,
          constraints: BoxConstraints(maxHeight: size.height * 0.9),
          decoration: BoxDecoration(
            color: const Color(0xFFFAF6EE),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: const Color(0xFFC59965).withValues(alpha: 0.75),
              width: 1.5,
            ),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  padding: const EdgeInsets.fromLTRB(20, 16, 14, 16),
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      colors: [Color(0xFF6B3B28), Color(0xFF8B5638)],
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.shield_outlined,
                          color: Color(0xFFFFE0A3), size: 24),
                      const SizedBox(width: 12),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '11 Minerals Access & Passkey Portal',
                              style: TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.bold,
                                color: Colors.white,
                              ),
                            ),
                            Text(
                              'طلب صلاحية الوصول للمعادن الاستراتيجية الـ 11 وتفعيل رمز المرور',
                              style: TextStyle(
                                fontFamily: 'NotoKufi',
                                fontSize: 11.5,
                                color: Color(0xFFFFE0A3),
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.close, color: Colors.white),
                      ),
                    ],
                  ),
                ),
                Flexible(
                  child: _loading
                      ? const Padding(
                          padding: EdgeInsets.all(36),
                          child: Center(
                            child: CircularProgressIndicator(
                              color: AppColors.solidBrown,
                            ),
                          ),
                        )
                      : SingleChildScrollView(
                          padding: const EdgeInsets.all(18),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (user == null || acc == null || !acc.authenticated)
                                _CustomerAuthInlineCard(
                                  onAuthenticated: _loadState,
                                )
                              else ...[
                                Container(
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                        color: const Color(0xFFE0D5C3)),
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              acc.fullName.isNotEmpty
                                                  ? acc.fullName
                                                  : acc.email,
                                              style: const TextStyle(
                                                fontWeight: FontWeight.bold,
                                                fontSize: 13.5,
                                              ),
                                            ),
                                            Text(
                                              acc.email,
                                              style: const TextStyle(
                                                fontSize: 12,
                                                color: Color(0xFF64748B),
                                              ),
                                            ),
                                            const SizedBox(height: 6),
                                            Wrap(
                                              spacing: 8,
                                              runSpacing: 4,
                                              children: [
                                                buildLocationStatusPill(
                                                  acc.isAdmin
                                                      ? 'Approved'
                                                      : acc.approvalStatus,
                                                  overrideLabel: acc.isAdmin
                                                      ? 'Admin Access'
                                                      : 'Account: ${acc.approvalStatus}',
                                                ),
                                                if (activeUnlockedCount > 0)
                                                  buildLocationStatusPill(
                                                    'Approved',
                                                    overrideLabel:
                                                        '$activeUnlockedCount Unlocked',
                                                  ),
                                                if (pendingCount > 0)
                                                  buildLocationStatusPill(
                                                    'Pending',
                                                    overrideLabel:
                                                        '$pendingCount Pending',
                                                  ),
                                              ],
                                            ),
                                          ],
                                        ),
                                      ),
                                      TextButton.icon(
                                        onPressed: () async {
                                          await _service.signOutCustomer();
                                          await _loadState();
                                        },
                                        icon: const Icon(Icons.logout_rounded,
                                            size: 16,
                                            color: Color(0xFFB91C1C)),
                                        label: const Text(
                                          'Sign Out',
                                          style: TextStyle(
                                              color: Color(0xFFB91C1C)),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                if (_feedback != null) ...[
                                  const SizedBox(height: 12),
                                  Container(
                                    padding: const EdgeInsets.all(11),
                                    decoration: BoxDecoration(
                                      color: _isError
                                          ? const Color(0xFFFEF2F2)
                                          : const Color(0xFFECFDF5),
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(
                                        color: _isError
                                            ? const Color(0xFFFCA5A5)
                                            : const Color(0xFF86EFAC),
                                      ),
                                    ),
                                    child: Text(
                                      _feedback!,
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        color: _isError
                                            ? const Color(0xFF991B1B)
                                            : const Color(0xFF166534),
                                      ),
                                    ),
                                  ),
                                ],
                                const SizedBox(height: 14),
                                Container(
                                  padding: const EdgeInsets.all(14),
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(
                                        color: const Color(0xFFE0D5C3)),
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      Text(
                                        needsPasskeyCount > 0
                                            ? 'Verify Passkey ($needsPasskeyCount Approved Request(s) Ready)'
                                            : 'Activate 11 Minerals Passkey',
                                        style: const TextStyle(
                                          fontSize: 14,
                                          fontWeight: FontWeight.bold,
                                          color: Color(0xFF2D241C),
                                        ),
                                      ),
                                      const SizedBox(height: 6),
                                      const Text(
                                        'Enter the passkey sent to your registered email address after Administrator approval.',
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: Color(0xFF63584F),
                                        ),
                                      ),
                                      const SizedBox(height: 10),
                                      Row(
                                        children: [
                                          Expanded(
                                            child: TextField(
                                              controller: _passkeyCtrl,
                                              textCapitalization:
                                                  TextCapitalization.characters,
                                              decoration: InputDecoration(
                                                hintText: 'ALM-XXXX-XXXX-XXXX',
                                                prefixIcon: const Icon(
                                                    Icons.vpn_key_outlined,
                                                    size: 18),
                                                isDense: true,
                                                border: OutlineInputBorder(
                                                  borderRadius:
                                                      BorderRadius.circular(10),
                                                ),
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 10),
                                          ElevatedButton(
                                            style: ElevatedButton.styleFrom(
                                              backgroundColor:
                                                  const Color(0xFF15803D),
                                              foregroundColor: Colors.white,
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                      horizontal: 16,
                                                      vertical: 14),
                                            ),
                                            onPressed: _verifyingPasskey
                                                ? null
                                                : _verifyPasskey,
                                            child: Text(_verifyingPasskey
                                                ? 'Verifying...'
                                                : 'Verify'),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 14),
                                Form(
                                  key: _formKey,
                                  child: Container(
                                    padding: const EdgeInsets.all(14),
                                    decoration: BoxDecoration(
                                      color: Colors.white,
                                      borderRadius: BorderRadius.circular(14),
                                      border: Border.all(
                                          color: const Color(0xFFE0D5C3)),
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        Row(
                                          children: [
                                            Expanded(
                                              child: Text(
                                                'Request Access to 11 Minerals (${_selectedMinerals.length}/11)',
                                                style: const TextStyle(
                                                  fontSize: 14,
                                                  fontWeight: FontWeight.bold,
                                                  color: Color(0xFF2D241C),
                                                ),
                                              ),
                                            ),
                                            TextButton(
                                              onPressed: () {
                                                setState(() {
                                                  if (_selectedMinerals.length ==
                                                      MineralAccessService
                                                          .restrictedMineralOptions
                                                          .length) {
                                                    _selectedMinerals.clear();
                                                  } else {
                                                    _selectedMinerals.addAll(
                                                      MineralAccessService
                                                          .restrictedMineralOptions
                                                          .map((e) =>
                                                              e.mineralKey),
                                                    );
                                                  }
                                                });
                                              },
                                              child: Text(
                                                _selectedMinerals.length == 11
                                                    ? 'Clear All'
                                                    : 'Select All 11',
                                              ),
                                            ),
                                          ],
                                        ),
                                        Wrap(
                                          spacing: 6,
                                          runSpacing: 6,
                                          children: MineralAccessService
                                              .restrictedMineralOptions
                                              .map((opt) {
                                            final selected = _selectedMinerals
                                                .contains(opt.mineralKey);
                                            return FilterChip(
                                              label: Text(
                                                opt.displayLabel,
                                                style: const TextStyle(
                                                    fontSize: 12),
                                              ),
                                              selected: selected,
                                              selectedColor:
                                                  const Color(0xFFF5E9D6),
                                              checkmarkColor:
                                                  AppColors.solidBrown,
                                              onSelected: (v) {
                                                setState(() {
                                                  if (v) {
                                                    _selectedMinerals
                                                        .add(opt.mineralKey);
                                                  } else {
                                                    _selectedMinerals
                                                        .remove(opt.mineralKey);
                                                  }
                                                });
                                              },
                                            );
                                          }).toList(),
                                        ),
                                        const SizedBox(height: 12),
                                        TextFormField(
                                          controller: _notesCtrl,
                                          maxLines: 2,
                                          decoration: InputDecoration(
                                            labelText:
                                                'Purpose / Request Note *',
                                            hintText:
                                                'Reason for requesting 11 Minerals access',
                                            isDense: true,
                                            border: OutlineInputBorder(
                                              borderRadius:
                                                  BorderRadius.circular(10),
                                            ),
                                          ),
                                          validator: (v) {
                                            if ((v ?? '').trim().length < 3) {
                                              return 'Purpose / request note is required (min 3 characters).';
                                            }
                                            return null;
                                          },
                                        ),
                                        const SizedBox(height: 12),
                                        ElevatedButton.icon(
                                          style: ElevatedButton.styleFrom(
                                            backgroundColor:
                                                AppColors.solidBrown,
                                            foregroundColor: Colors.white,
                                            padding: const EdgeInsets.symmetric(
                                                vertical: 13),
                                          ),
                                          onPressed: _submittingRequest
                                              ? null
                                              : _submitBatchRequest,
                                          icon: const Icon(Icons.send_rounded,
                                              size: 17),
                                          label: Text(
                                            _submittingRequest
                                                ? 'Submitting Request...'
                                                : 'Request Access (${_selectedMinerals.length})',
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ],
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
}
