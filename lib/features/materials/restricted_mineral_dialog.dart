import 'package:flutter/material.dart';
import '../../core/services/mineral_access_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/map_view_platform.dart';

/// Modal displayed whenever an unauthorized customer clicks one of the 11
/// restricted minerals. Supports:
/// 1) Multi-select checkbox list of all 11 restricted minerals + email submission
/// 2) Unlocking all approved minerals in a request using Email + Passkey
class RestrictedMineralDialog extends StatefulWidget {
  final String mineralKey;
  final String mineralTitleAr;
  final String mineralLabelAr;

  const RestrictedMineralDialog({
    super.key,
    required this.mineralKey,
    required this.mineralTitleAr,
    required this.mineralLabelAr,
  });

  static Future<UnlockedMineralSession?> show(
    BuildContext context, {
    required String mineralKey,
    required String mineralTitleAr,
    required String mineralLabelAr,
  }) async {
    setModalOpenWeb(true);
    try {
      return await showDialog<UnlockedMineralSession>(
        context: context,
        barrierDismissible: true,
        builder: (ctx) => RestrictedMineralDialog(
          mineralKey: mineralKey,
          mineralTitleAr: mineralTitleAr,
          mineralLabelAr: mineralLabelAr,
        ),
      );
    } finally {
      await Future.delayed(const Duration(milliseconds: 350));
      setModalOpenWeb(false);
    }
  }

  @override
  State<RestrictedMineralDialog> createState() =>
      _RestrictedMineralDialogState();
}

class _RestrictedMineralDialogState extends State<RestrictedMineralDialog> {
  final _requestFormKey = GlobalKey<FormState>();
  final _unlockFormKey = GlobalKey<FormState>();

  final _requestEmailController = TextEditingController();
  final _unlockEmailController = TextEditingController();
  final _passkeyController = TextEditingController();
  final _mineralsScrollController = ScrollController();

  // 0 = Request Passkey, 1 = Unlock with Passkey
  int _activeTab = 0;

  late final Set<String> _selectedMineralKeys;
  String? _mineralSelectionError;

  bool _isSubmittingRequest = false;
  bool _isCheckingStatus = false;
  bool _isVerifyingPasskey = false;

  String? _feedbackMessage;
  bool _feedbackIsError = false;
  CustomerRequestStatus? _latestStatus;

  @override
  void initState() {
    super.initState();
    _selectedMineralKeys = {
      if (MineralAccessService.defaultRestrictedMinerals
          .contains(widget.mineralKey))
        widget.mineralKey,
    };
  }

  @override
  void dispose() {
    _requestEmailController.dispose();
    _unlockEmailController.dispose();
    _passkeyController.dispose();
    _mineralsScrollController.dispose();
    super.dispose();
  }

  String? _validateEmail(String? value) {
    final text = (value ?? '').trim();
    if (text.isEmpty) {
      return 'Email address is required.';
    }
    if (!MineralAccessService.emailRegex.hasMatch(text)) {
      return 'Please enter a valid email address (e.g. name@domain.com).';
    }
    return null;
  }

  void _toggleMineral(String key, bool? checked) {
    setState(() {
      if (checked == true) {
        _selectedMineralKeys.add(key);
      } else {
        _selectedMineralKeys.remove(key);
      }
      _mineralSelectionError = null;
    });
  }

  void _toggleSelectAll() {
    setState(() {
      final allKeys = MineralAccessService.restrictedMineralOptions
          .map((m) => m.mineralKey)
          .toSet();
      if (_selectedMineralKeys.length == allKeys.length) {
        _selectedMineralKeys.clear();
      } else {
        _selectedMineralKeys
          ..clear()
          ..addAll(allKeys);
      }
      _mineralSelectionError = null;
    });
  }

  Future<void> _handleRequestPasskey() async {
    final emailValid = _requestFormKey.currentState?.validate() ?? false;
    if (_selectedMineralKeys.isEmpty) {
      setState(() {
        _mineralSelectionError =
            'Please select at least one mineral from the list above.';
      });
    }
    if (!emailValid || _selectedMineralKeys.isEmpty) return;

    setState(() {
      _isSubmittingRequest = true;
      _feedbackMessage = null;
      _feedbackIsError = false;
      _latestStatus = null;
      _mineralSelectionError = null;
    });

    final result = await MineralAccessService.instance.submitAccessRequest(
      email: _requestEmailController.text,
      mineralKeys: _selectedMineralKeys.toList(),
    );

    if (!mounted) return;
    setState(() {
      _isSubmittingRequest = false;
      _feedbackIsError = !result.success;
      if (result.success) {
        _feedbackMessage =
            'Access request submitted for ${result.mineralKeys.length} mineral(s) (Status: Pending). Once approved by the administrator and a passkey is issued, enter your email and passkey in "Unlock with Passkey".';
        _unlockEmailController.text = _requestEmailController.text.trim();
      } else {
        _feedbackMessage = result.message;
      }
    });
  }

  Future<void> _handleCheckStatus() async {
    if (!(_requestFormKey.currentState?.validate() ?? false)) return;

    setState(() {
      _isCheckingStatus = true;
      _feedbackMessage = null;
      _feedbackIsError = false;
    });

    final status =
        await MineralAccessService.instance.checkCustomerRequestStatus(
      email: _requestEmailController.text,
    );

    if (!mounted) return;
    setState(() {
      _isCheckingStatus = false;
      _latestStatus = status;
      if (status == null) {
        _feedbackIsError = true;
        _feedbackMessage = 'No previous request found for this email.';
      }
    });
  }

  Future<void> _handleUnlockPasskey() async {
    if (!(_unlockFormKey.currentState?.validate() ?? false)) return;

    setState(() {
      _isVerifyingPasskey = true;
      _feedbackMessage = null;
      _feedbackIsError = false;
    });

    final result =
        await MineralAccessService.instance.verifyAndUnlockMinerals(
      email: _unlockEmailController.text,
      passkey: _passkeyController.text,
    );

    if (!mounted) return;
    setState(() => _isVerifyingPasskey = false);

    if (!result.valid) {
      setState(() {
        _feedbackIsError = true;
        _feedbackMessage = result.message;
      });
      return;
    }

    UnlockedMineralSession? matchingSession;
    for (final s in result.unlockedMinerals) {
      if (s.mineralKey == widget.mineralKey) {
        matchingSession = s;
        break;
      }
    }

    if (matchingSession != null) {
      Navigator.of(context).pop(matchingSession);
    } else {
      final unlockedNames =
          result.unlockedMinerals.map((m) => m.nameEn).join(', ');
      setState(() {
        _feedbackIsError = false;
        _feedbackMessage =
            'Passkey verified! Unlocked mineral(s): $unlockedNames. Note: ${widget.mineralKey} was not included in this passkey and remains locked.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;
    final dialogWidth = size.width < 640 ? size.width - 28 : 590.0;

    return Directionality(
      textDirection: TextDirection.ltr,
      child: Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
        ),
        child: Container(
          width: dialogWidth,
          constraints: BoxConstraints(maxHeight: size.height * 0.92),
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
                // Header Banner
                Container(
                  padding: const EdgeInsets.fromLTRB(22, 16, 16, 16),
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      colors: [Color(0xFF6B3B28), Color(0xFF8B5638)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: const Color(0xFFC59965)),
                        ),
                        child: const Icon(
                          Icons.lock_outline_rounded,
                          color: Color(0xFFFFE0A3),
                          size: 24,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Restricted Mineral Information',
                              style: TextStyle(
                                fontFamily: 'NotoKufi',
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                                color: Colors.white,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '${widget.mineralTitleAr}  •  معلومات مقيدة',
                              style: TextStyle(
                                fontFamily: 'NotoKufi',
                                fontSize: 13,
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
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF3ECE0),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: const Color(0xFFD7C2A3)),
                          ),
                          child: const Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(
                                Icons.verified_user_outlined,
                                color: AppColors.solidBrown,
                                size: 20,
                              ),
                              SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  'Access to these 11 restricted minerals requires authorization. Select one or more minerals below and enter your email to request a passkey, or unlock already-approved minerals with your email and passkey.',
                                  style: TextStyle(
                                    fontFamily: 'NotoKufi',
                                    fontSize: 12,
                                    height: 1.45,
                                    color: Color(0xFF3E2D20),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),

                        // Tab Switcher
                        Container(
                          padding: const EdgeInsets.all(4),
                          decoration: BoxDecoration(
                            color: const Color(0xFFEAE1D3),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: _buildTabButton(
                                  index: 0,
                                  icon: Icons.mail_outline_rounded,
                                  label: 'Request Passkey',
                                ),
                              ),
                              Expanded(
                                child: _buildTabButton(
                                  index: 1,
                                  icon: Icons.vpn_key_outlined,
                                  label: 'Unlock with Passkey',
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),

                        if (_activeTab == 0)
                          _buildRequestForm()
                        else
                          _buildUnlockForm(),

                        if (_feedbackMessage != null) ...[
                          const SizedBox(height: 14),
                          _buildFeedbackBanner(
                            message: _feedbackMessage!,
                            isError: _feedbackIsError,
                          ),
                        ],

                        if (_latestStatus != null) ...[
                          const SizedBox(height: 12),
                          _buildStatusCard(_latestStatus!),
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

  Widget _buildTabButton({
    required int index,
    required IconData icon,
    required String label,
  }) {
    final selected = _activeTab == index;
    return GestureDetector(
      onTap: () {
        setState(() {
          _activeTab = index;
          _feedbackMessage = null;
        });
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
        decoration: BoxDecoration(
          color: selected ? Colors.white : Colors.transparent,
          borderRadius: BorderRadius.circular(9),
          boxShadow: selected
              ? [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.08),
                    blurRadius: 6,
                    offset: const Offset(0, 2),
                  ),
                ]
              : null,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 17,
              color: selected ? AppColors.solidBrown : const Color(0xFF6B5B4D),
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: 'NotoKufi',
                  fontSize: 12.5,
                  fontWeight: selected ? FontWeight.bold : FontWeight.w500,
                  color:
                      selected ? AppColors.solidBrown : const Color(0xFF6B5B4D),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRequestForm() {
    final options = MineralAccessService.restrictedMineralOptions;
    final allSelected = _selectedMineralKeys.length == options.length;

    return Form(
      key: _requestFormKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Email Address',
            style: TextStyle(
              fontFamily: 'NotoKufi',
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: Color(0xFF2D241C),
            ),
          ),
          const SizedBox(height: 6),
          TextFormField(
            controller: _requestEmailController,
            keyboardType: TextInputType.emailAddress,
            autofillHints: const [AutofillHints.email],
            validator: _validateEmail,
            decoration: _inputDecoration(
              hint: 'Enter your email address',
              prefixIcon: Icons.alternate_email_rounded,
            ),
          ),
          const SizedBox(height: 14),

          // Multi-Mineral Selection Header + Count + Select All
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Select Restricted Minerals',
                  style: TextStyle(
                    fontFamily: 'NotoKufi',
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF2D241C),
                  ),
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                decoration: BoxDecoration(
                  color: AppColors.solidBrown.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(
                  '${_selectedMineralKeys.length} / ${options.length} selected',
                  style: const TextStyle(
                    fontFamily: 'NotoKufi',
                    fontSize: 11.5,
                    fontWeight: FontWeight.bold,
                    color: AppColors.solidBrown,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              TextButton(
                onPressed: _toggleSelectAll,
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.solidBrown,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: const Size(0, 30),
                ),
                child: Text(
                  allSelected ? 'Clear All' : 'Select All',
                  style: const TextStyle(
                    fontFamily: 'NotoKufi',
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),

          // Scrollable 11-mineral checkbox container
          Container(
            height: 220,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: _mineralSelectionError != null
                    ? const Color(0xFFC62828)
                    : const Color(0xFFD6C7B2),
              ),
            ),
            child: Scrollbar(
              controller: _mineralsScrollController,
              thumbVisibility: true,
              child: ListView.separated(
                controller: _mineralsScrollController,
                padding: const EdgeInsets.symmetric(vertical: 4),
                itemCount: options.length,
                separatorBuilder: (_, __) => const Divider(
                  height: 1,
                  color: Color(0xFFF1E9DA),
                ),
                itemBuilder: (ctx, index) {
                  final item = options[index];
                  final checked =
                      _selectedMineralKeys.contains(item.mineralKey);
                  final alreadyUnlocked = MineralAccessService.instance
                      .isSessionUnlockedLocally(item.mineralKey);

                  return CheckboxListTile(
                    dense: true,
                    visualDensity: const VisualDensity(vertical: -2),
                    controlAffinity: ListTileControlAffinity.leading,
                    activeColor: AppColors.solidBrown,
                    value: checked,
                    onChanged: (v) => _toggleMineral(item.mineralKey, v),
                    title: Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${index + 1}. ${item.nameEn}',
                            style: TextStyle(
                              fontFamily: 'NotoKufi',
                              fontSize: 13,
                              fontWeight:
                                  checked ? FontWeight.bold : FontWeight.w500,
                              color: const Color(0xFF2D241C),
                            ),
                          ),
                        ),
                        if (alreadyUnlocked)
                          Container(
                            margin: const EdgeInsets.only(right: 8),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: const Color(0xFFEAF7EE),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: const Text(
                              'Unlocked',
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.bold,
                                color: Color(0xFF1F6E43),
                              ),
                            ),
                          ),
                        Text(
                          item.nameAr,
                          style: const TextStyle(
                            fontFamily: 'NotoKufi',
                            fontSize: 13,
                            color: Color(0xFF5A4A3A),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),

          if (_mineralSelectionError != null) ...[
            const SizedBox(height: 6),
            Text(
              _mineralSelectionError!,
              style: const TextStyle(
                fontFamily: 'NotoKufi',
                fontSize: 12,
                color: Color(0xFFC62828),
              ),
            ),
          ],

          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                flex: 3,
                child: ElevatedButton.icon(
                  onPressed: _isSubmittingRequest || _isCheckingStatus
                      ? null
                      : _handleRequestPasskey,
                  icon: _isSubmittingRequest
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.send_rounded, size: 18),
                  label: Text(
                    _isSubmittingRequest ? 'Submitting...' : 'Request Passkey',
                    style: const TextStyle(
                      fontFamily: 'NotoKufi',
                      fontSize: 14,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.solidBrown,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: OutlinedButton.icon(
                  onPressed: _isSubmittingRequest || _isCheckingStatus
                      ? null
                      : _handleCheckStatus,
                  icon: _isCheckingStatus
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.manage_search_rounded, size: 18),
                  label: const Text(
                    'Check Status',
                    style: TextStyle(
                      fontFamily: 'NotoKufi',
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.solidBrown,
                    side: const BorderSide(color: AppColors.solidBrown),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildUnlockForm() {
    return Form(
      key: _unlockFormKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Email Address',
            style: TextStyle(
              fontFamily: 'NotoKufi',
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: Color(0xFF2D241C),
            ),
          ),
          const SizedBox(height: 6),
          TextFormField(
            controller: _unlockEmailController,
            keyboardType: TextInputType.emailAddress,
            autofillHints: const [AutofillHints.email],
            validator: _validateEmail,
            decoration: _inputDecoration(
              hint: 'Enter email used in your request',
              prefixIcon: Icons.alternate_email_rounded,
            ),
          ),
          const SizedBox(height: 12),
          const Text(
            'Passkey Code',
            style: TextStyle(
              fontFamily: 'NotoKufi',
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: Color(0xFF2D241C),
            ),
          ),
          const SizedBox(height: 6),
          TextFormField(
            controller: _passkeyController,
            textCapitalization: TextCapitalization.characters,
            validator: (value) {
              if ((value ?? '').trim().isEmpty) {
                return 'Please enter your passkey.';
              }
              return null;
            },
            decoration: _inputDecoration(
              hint: 'e.g. ALM-XXXX-XXXX-XXXX',
              prefixIcon: Icons.key_rounded,
            ),
          ),
          const SizedBox(height: 16),
          ElevatedButton.icon(
            onPressed: _isVerifyingPasskey ? null : _handleUnlockPasskey,
            icon: _isVerifyingPasskey
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.lock_open_rounded, size: 18),
            label: Text(
              _isVerifyingPasskey ? 'Verifying Passkey...' : 'Unlock',
              style: const TextStyle(
                fontFamily: 'NotoKufi',
                fontSize: 14,
                fontWeight: FontWeight.bold,
              ),
            ),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF1F6E43),
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),
        ],
      ),
    );
  }

  InputDecoration _inputDecoration({
    required String hint,
    required IconData prefixIcon,
  }) {
    return InputDecoration(
      hintText: hint,
      filled: true,
      fillColor: Colors.white,
      prefixIcon: Icon(prefixIcon, color: AppColors.solidBrown, size: 20),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: Color(0xFFD6C7B2)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: Color(0xFFD6C7B2)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: AppColors.solidBrown, width: 1.6),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: Color(0xFFC62828)),
      ),
    );
  }

  Widget _buildFeedbackBanner({
    required String message,
    required bool isError,
  }) {
    final bgColor =
        isError ? const Color(0xFFFDECEC) : const Color(0xFFEAF7EE);
    final borderColor =
        isError ? const Color(0xFFE57373) : const Color(0xFF66BB6A);
    final textColor =
        isError ? const Color(0xFF9E1F1F) : const Color(0xFF1B5E20);

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: borderColor),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            isError ? Icons.error_outline_rounded : Icons.check_circle_outline,
            color: textColor,
            size: 20,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                fontFamily: 'NotoKufi',
                fontSize: 12.5,
                height: 1.45,
                color: textColor,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStatusCard(CustomerRequestStatus status) {
    Color badgeColor;
    switch (status.status) {
      case 'Approved':
        badgeColor = const Color(0xFF1F6E43);
        break;
      case 'Rejected':
        badgeColor = const Color(0xFFB3261E);
        break;
      default:
        badgeColor = const Color(0xFFB26A00);
    }

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFE0D5C3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text(
                'Latest Request Status:',
                style: TextStyle(
                  fontFamily: 'NotoKufi',
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                decoration: BoxDecoration(
                  color: badgeColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  status.status,
                  style: TextStyle(
                    fontFamily: 'NotoKufi',
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: badgeColor,
                  ),
                ),
              ),
            ],
          ),
          if (status.mineralKeys.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              'Minerals (${status.mineralKeys.length}): ${status.mineralKeys.join(', ')}',
              style: const TextStyle(
                fontFamily: 'NotoKufi',
                fontSize: 12,
                color: Color(0xFF475569),
              ),
            ),
          ],
          if (status.hasActivePasskey) ...[
            const SizedBox(height: 6),
            const Text(
              'An active passkey has been issued for this request. Switch to "Unlock with Passkey" to unlock these minerals.',
              style: TextStyle(
                fontFamily: 'NotoKufi',
                fontSize: 12,
                color: Color(0xFF1F6E43),
              ),
            ),
          ] else if (status.status == 'Rejected' &&
              (status.rejectionReason ?? '').isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              'Reason: ${status.rejectionReason}',
              style: const TextStyle(
                fontFamily: 'NotoKufi',
                fontSize: 12,
                color: Color(0xFF9E1F1F),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
