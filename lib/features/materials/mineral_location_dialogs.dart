import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart' as intl;
import '../../core/services/mineral_access_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/clipboard_helper.dart';
import '../../core/widgets/map_view_platform.dart';

/// Shared button + inline confirmation banner to copy an existing passkey
/// via `navigator.clipboard.writeText()` (Web) with execCommand/Clipboard
/// fallback, guarding against empty or invalid passkeys.
class PasskeyCopyButton extends StatefulWidget {
  final TextEditingController? controller;
  final String? passkey;
  final bool compact;

  const PasskeyCopyButton({
    super.key,
    this.controller,
    this.passkey,
    this.compact = false,
  });

  @override
  State<PasskeyCopyButton> createState() => _PasskeyCopyButtonState();
}

class _PasskeyCopyButtonState extends State<PasskeyCopyButton> {
  bool _copied = false;
  String? _errorMsg;
  Timer? _resetTimer;

  @override
  void initState() {
    super.initState();
    widget.controller?.addListener(_onInputChanged);
  }

  @override
  void didUpdateWidget(covariant PasskeyCopyButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller?.removeListener(_onInputChanged);
      widget.controller?.addListener(_onInputChanged);
    }
  }

  @override
  void dispose() {
    _resetTimer?.cancel();
    widget.controller?.removeListener(_onInputChanged);
    super.dispose();
  }

  void _onInputChanged() {
    if (_errorMsg != null || _copied) {
      _resetTimer?.cancel();
      if (mounted) {
        setState(() {
          _errorMsg = null;
          _copied = false;
        });
      }
    }
  }

  String _currentCandidate() {
    return (widget.controller?.text ?? widget.passkey ?? '').trim();
  }

  Future<void> _handleCopy() async {
    final candidate = _currentCandidate();
    if (!MineralAccessService.isValidPasskeyFormat(candidate)) {
      _resetTimer?.cancel();
      setState(() {
        _copied = false;
        _errorMsg = candidate.isEmpty
            ? 'Please enter a passkey before copying.'
            : 'Invalid passkey format. Expected format: ALM-XXXX-XXXX-XXXX.';
      });
      return;
    }

    final ok = await copyTextToClipboardWithFallback(candidate);
    if (!mounted) return;
    _resetTimer?.cancel();

    if (!ok) {
      setState(() {
        _copied = false;
        _errorMsg = 'Unable to access clipboard. Please select and copy manually.';
      });
      return;
    }

    setState(() {
      _copied = true;
      _errorMsg = null;
    });
    _resetTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) {
        setState(() => _copied = false);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final fg = _copied ? const Color(0xFF15803D) : AppColors.solidBrown;
    final bg = _copied ? const Color(0xFFECFDF5) : const Color(0xFFFAF6EE);
    final border =
        _copied ? const Color(0xFF86EFAC) : const Color(0xFFC59965);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            foregroundColor: fg,
            backgroundColor: bg,
            side: BorderSide(color: border, width: 1.2),
            padding: EdgeInsets.symmetric(
              horizontal: widget.compact ? 12 : 14,
              vertical: widget.compact ? 9 : 10,
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          onPressed: _handleCopy,
          icon: Icon(
            _copied ? Icons.check_rounded : Icons.copy_rounded,
            size: 16,
          ),
          label: Text(
            _copied ? 'Copied!' : 'Copy Passkey',
            style: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
        if (_copied) ...[
          const SizedBox(height: 6),
          const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.check_circle_rounded,
                size: 14,
                color: Color(0xFF15803D),
              ),
              SizedBox(width: 5),
              Flexible(
                child: Text(
                  'Passkey copied successfully!',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF15803D),
                  ),
                ),
              ),
            ],
          ),
        ],
        if (_errorMsg != null) ...[
          const SizedBox(height: 6),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.error_outline_rounded,
                size: 14,
                color: Color(0xFFB91C1C),
              ),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  _errorMsg!,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFFB91C1C),
                  ),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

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
      label = overrideLabel ?? 'Passkey Protected';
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

/// No-login "11 Minerals — Secure Access" & Access Request dialog shown when
/// a visitor opens one of the 11 Restricted Minerals without an active passkey
/// session (or requests access via Name, Phone Number, and Email Address).
/// Returns `true` when passkey verification succeeds for [mineralKey].
class MineralAccessGateDialog extends StatefulWidget {
  final String mineralKey;
  final String mineralDisplayName;
  final MineralAccessGateResult initialGate;
  final bool startOnRequestTab;

  const MineralAccessGateDialog({
    super.key,
    required this.mineralKey,
    required this.mineralDisplayName,
    required this.initialGate,
    this.startOnRequestTab = false,
  });

  static Future<bool> show(
    BuildContext context, {
    required String mineralKey,
    required String mineralDisplayName,
    required MineralAccessGateResult initialGate,
    bool startOnRequestTab = false,
  }) async {
    setModalOpenWeb(true);
    try {
      final unlocked = await showDialog<bool>(
        context: context,
        barrierDismissible: true,
        builder: (_) => MineralAccessGateDialog(
          mineralKey: mineralKey,
          mineralDisplayName: mineralDisplayName,
          initialGate: initialGate,
          startOnRequestTab: startOnRequestTab,
        ),
      );
      return unlocked == true;
    } finally {
      await Future.delayed(const Duration(milliseconds: 350));
      setModalOpenWeb(false);
    }
  }

  @override
  State<MineralAccessGateDialog> createState() =>
      _MineralAccessGateDialogState();
}

class _MineralAccessGateDialogState extends State<MineralAccessGateDialog> {
  final _service = MineralAccessService.instance;
  final _passkeyCtrl = TextEditingController();
  final _requestFormKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();
  final _scrollCtrl = ScrollController();
  final _mineralsScrollCtrl = ScrollController();
  late final Set<String> _selectedMinerals = {widget.mineralKey};

  late MineralAccessGateResult _gate = widget.initialGate;
  late bool _showRequestTab = widget.startOnRequestTab;

  bool _verifyingPasskey = false;
  String? _passkeyError;
  String? _passkeySuccessInfo;

  bool _submittingRequest = false;
  String? _requestError;
  LocationAccessSubmitResult? _submittedResult;

  @override
  void dispose() {
    _passkeyCtrl.dispose();
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    _emailCtrl.dispose();
    _notesCtrl.dispose();
    _scrollCtrl.dispose();
    _mineralsScrollCtrl.dispose();
    super.dispose();
  }

  Future<void> _verifyAndContinue() async {
    final code = _passkeyCtrl.text.trim();
    if (code.length < 4) {
      setState(() {
        _passkeyError = 'Please enter your access passkey.';
        _passkeySuccessInfo = null;
      });
      return;
    }

    setState(() {
      _verifyingPasskey = true;
      _passkeyError = null;
      _passkeySuccessInfo = null;
    });

    final verifyRes = await _service.verifyGuestPasskey(
      code,
      expectedMineralKey: widget.mineralKey,
    );
    if (!mounted) return;

    if (!verifyRes.valid) {
      setState(() {
        _verifyingPasskey = false;
        _passkeyError = verifyRes.message;
        if (verifyRes.code == 'EXPIRED') {
          _gate = MineralAccessGateResult(
            authorized: false,
            status: 'PasskeyExpired',
            mineralKey: widget.mineralKey,
            passkeyRequired: true,
          );
        } else if (verifyRes.code == 'REVOKED') {
          _gate = MineralAccessGateResult(
            authorized: false,
            status: 'Revoked',
            mineralKey: widget.mineralKey,
            passkeyRequired: true,
          );
        }
      });
      return;
    }

    final freshGate = await _service.getMineralAccessGate(widget.mineralKey);
    if (!mounted) return;

    if (freshGate.authorized) {
      Navigator.of(context).pop(true);
      return;
    }

    final unlockedLabels = verifyRes.unlockedMinerals
        .map(MineralAccessService.formatMineralKeyFallback)
        .join(', ');
    setState(() {
      _verifyingPasskey = false;
      _gate = freshGate;
      _passkeySuccessInfo = unlockedLabels.isNotEmpty
          ? 'Passkey verified for: $unlockedLabels.'
          : 'Passkey verified.';
      _passkeyError =
          'This passkey does not cover ${widget.mineralDisplayName}. You can request access for it in the "Request Access" tab.';
    });
  }

  Future<void> _submitGuestRequest() async {
    if (!(_requestFormKey.currentState?.validate() ?? false)) return;
    if (_selectedMinerals.isEmpty) {
      setState(() {
        _requestError = 'Please select at least one restricted mineral.';
      });
      return;
    }

    setState(() {
      _submittingRequest = true;
      _requestError = null;
      _submittedResult = null;
    });

    final res = await _service.submitGuestAccessRequest(
      fullName: _nameCtrl.text,
      phoneNumber: _phoneCtrl.text,
      email: _emailCtrl.text,
      mineralKeys: _selectedMinerals.toList(),
      primaryLocationKey:
          _gate.defaultLocationKey ?? '${widget.mineralKey}_0001',
      notes: _notesCtrl.text.trim(),
    );

    if (!mounted) return;

    setState(() {
      _submittingRequest = false;
      if (res.success) {
        _submittedResult = res;
        _requestError = null;
      } else {
        _requestError = res.message;
      }
    });
  }

  String _statusLabel(String status) {
    switch (status) {
      case 'PasskeyExpired':
        return 'Passkey Expired';
      case 'Revoked':
        return 'Access Revoked';
      default:
        return 'Secure Access Required';
    }
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;
    final dialogWidth = size.width < 600 ? size.width - 28 : 540.0;
    final maxBodyHeight = (size.height * 0.72).clamp(300.0, 620.0);

    return Directionality(
      textDirection: TextDirection.ltr,
      child: Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 18),
        child: Container(
          width: dialogWidth,
          decoration: BoxDecoration(
            color: const Color(0xFFFAF6EE),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: const Color(0xFFC59965).withValues(alpha: 0.8),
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
                      colors: [Color(0xFF5D361D), Color(0xFF7F4D2C)],
                    ),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(11),
                          border: Border.all(
                            color: const Color(0xFFFFE0A3).withValues(alpha: 0.4),
                          ),
                        ),
                        child: const Icon(
                          Icons.vpn_key_outlined,
                          color: Color(0xFFFFE0A3),
                          size: 21,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              '11 Minerals — Secure Access',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 16.5,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            Text(
                              widget.mineralDisplayName,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontFamily: 'NotoKufi',
                                color: Color(0xFFFFE0A3),
                                fontSize: 12.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Close',
                        onPressed: () => Navigator.of(context).pop(false),
                        icon: const Icon(Icons.close, color: Colors.white),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 14, 18, 0),
                  child: Row(
                    children: [
                      Expanded(
                        child: _buildModeTabButton(
                          selected: !_showRequestTab,
                          icon: Icons.key_rounded,
                          label: 'Enter Passkey',
                          onTap: () => setState(() => _showRequestTab = false),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _buildModeTabButton(
                          selected: _showRequestTab,
                          icon: Icons.assignment_outlined,
                          label: 'Request Access',
                          onTap: () => setState(() => _showRequestTab = true),
                        ),
                      ),
                    ],
                  ),
                ),
                Flexible(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: maxBodyHeight),
                    child: ScrollbarTheme(
                      data: ScrollbarThemeData(
                        thumbColor: WidgetStatePropertyAll(
                          AppColors.solidBrown.withValues(alpha: 0.45),
                        ),
                        trackColor: const WidgetStatePropertyAll(
                          Color(0xFFEDE2D1),
                        ),
                        radius: const Radius.circular(8),
                        thickness: const WidgetStatePropertyAll(6),
                      ),
                      child: Scrollbar(
                        controller: _scrollCtrl,
                        thumbVisibility: true,
                        interactive: true,
                        child: SingleChildScrollView(
                          controller: _scrollCtrl,
                          padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
                          child: _showRequestTab
                              ? _buildRequestAccessPanel()
                              : _buildVerifyPasskeyPanel(),
                        ),
                      ),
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

  Widget _buildModeTabButton({
    required bool selected,
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 12),
          decoration: BoxDecoration(
            color: selected ? AppColors.solidBrown : Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected ? AppColors.solidBrown : const Color(0xFFDDCBB1),
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 17,
                color: selected ? Colors.white : AppColors.solidBrown,
              ),
              const SizedBox(width: 7),
              Flexible(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                    color: selected ? Colors.white : AppColors.darkBrown,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildVerifyPasskeyPanel() {
    final isExpired = _gate.status == 'PasskeyExpired';
    final isRevoked = _gate.status == 'Revoked';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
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
                  buildLocationStatusPill(
                    _gate.status,
                    overrideLabel: _statusLabel(_gate.status),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                isExpired
                    ? 'Your access passkey has expired. Please submit a new access request.'
                    : isRevoked
                        ? 'Your previous passkey was revoked by an administrator. Submit a new request if you still require access.'
                        : 'Protected map locations and coordinates require an Admin-approved email passkey. Enter the passkey from your approval email below to unlock ${widget.mineralDisplayName}.',
                style: TextStyle(
                  fontSize: 13,
                  height: 1.45,
                  color: (isExpired || isRevoked)
                      ? const Color(0xFF991B1B)
                      : AppColors.darkBrown,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFFC59965), width: 1.4),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Enter Your Access Passkey',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  color: AppColors.darkBrown,
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                'No login or password required — enter the unique passkey emailed to you once to unlock all minerals approved under your request.',
                style: TextStyle(
                  fontSize: 12,
                  color: Color(0xFF6E5A49),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _passkeyCtrl,
                autofocus: true,
                textCapitalization: TextCapitalization.characters,
                onSubmitted: (_) =>
                    _verifyingPasskey ? null : _verifyAndContinue(),
                decoration: InputDecoration(
                  labelText: 'Access Passkey',
                  hintText: 'ALM-XXXX-XXXX-XXXX',
                  prefixIcon: const Icon(Icons.vpn_key_outlined, size: 19),
                  filled: true,
                  fillColor: const Color(0xFFFAF6EE),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerLeft,
                child: PasskeyCopyButton(
                  controller: _passkeyCtrl,
                  compact: true,
                ),
              ),
              if (MineralAccessService.isValidPasskeyFormat(
                  _service.activeVerifiedPasskey ?? '')) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(11),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFAF6EE),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFD4A86A)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'ACTIVE VERIFIED PASSKEY',
                        style: TextStyle(
                          fontSize: 10.5,
                          letterSpacing: 0.8,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFF7F4D2C),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          SelectableText(
                            _service.activeVerifiedPasskey!,
                            style: const TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 14,
                              fontWeight: FontWeight.bold,
                              letterSpacing: 1.2,
                              color: AppColors.darkBrown,
                            ),
                          ),
                          PasskeyCopyButton(
                            passkey: _service.activeVerifiedPasskey!,
                            compact: true,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
              if (_passkeySuccessInfo != null) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFECFDF5),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFFA7F3D0)),
                  ),
                  child: Text(
                    _passkeySuccessInfo!,
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: Color(0xFF15803D),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
              if (_passkeyError != null) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFEF2F2),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFFFECACA)),
                  ),
                  child: Text(
                    _passkeyError!,
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: Color(0xFFB91C1C),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 14),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.solidBrown,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                onPressed: _verifyingPasskey ? null : _verifyAndContinue,
                icon: _verifyingPasskey
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.lock_open_rounded, size: 18),
                label: Text(
                  _verifyingPasskey ? 'Verifying...' : 'Verify & Continue',
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              TextButton.icon(
                onPressed: () => setState(() => _showRequestTab = true),
                icon: const Icon(Icons.mail_outline_rounded, size: 17),
                label: const Text(
                  "Don't have a passkey yet? Request Access",
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildRequestAccessPanel() {
    if (_submittedResult != null) {
      return Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: const Color(0xFFECFDF5),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0xFFA7F3D0), width: 1.3),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Row(
              children: [
                Icon(Icons.check_circle_rounded,
                    color: Color(0xFF15803D), size: 24),
                SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Access Request Submitted',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: Color(0xFF14532D),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              _submittedResult!.message,
              style: const TextStyle(
                fontSize: 13.5,
                height: 1.5,
                color: Color(0xFF166534),
              ),
            ),
            if ((_submittedResult!.requestId ?? '').isNotEmpty) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFBBF7D0)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Request Reference ID: ${_submittedResult!.requestId}',
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: AppColors.darkBrown,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Email: ${_emailCtrl.text.trim()}  •  Status: Pending Approval',
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFF475569),
                      ),
                    ),
                    if (_submittedResult!.requestedMinerals.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        'Requested Minerals (${_submittedResult!.requestedMinerals.length}): ${_submittedResult!.requestedMinerals.map(MineralAccessService.formatMineralKeyFallback).join(', ')}',
                        style: const TextStyle(
                          fontFamily: 'NotoKufi',
                          fontSize: 11.5,
                          color: AppColors.darkBrown,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.solidBrown,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    onPressed: () {
                      setState(() {
                        _showRequestTab = false;
                        _passkeyError = null;
                      });
                    },
                    icon: const Icon(Icons.key_rounded, size: 17),
                    label: const Text('Already Received Passkey?'),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton(
                  onPressed: () => Navigator.of(context).pop(false),
                  child: const Text('Close'),
                ),
              ],
            ),
          ],
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE0D5C3)),
      ),
      child: Form(
        key: _requestFormKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Request 11 Minerals Access',
              style: TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.bold,
                color: AppColors.darkBrown,
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              'No customer account or login is required. After administrator review, your unique access passkey will be sent directly to your email address.',
              style: TextStyle(
                fontSize: 12,
                color: Color(0xFF6E5A49),
                height: 1.4,
              ),
            ),
            const SizedBox(height: 14),
            TextFormField(
              controller: _nameCtrl,
              textCapitalization: TextCapitalization.words,
              decoration: InputDecoration(
                labelText: 'Full Name *',
                hintText: 'Enter your full name',
                prefixIcon: const Icon(Icons.person_outline, size: 18),
                filled: true,
                fillColor: const Color(0xFFFAF6EE),
                isDense: true,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              validator: (v) {
                if ((v ?? '').trim().length < 2) {
                  return 'Full name is required (at least 2 characters).';
                }
                return null;
              },
            ),
            const SizedBox(height: 10),
            TextFormField(
              controller: _phoneCtrl,
              keyboardType: TextInputType.phone,
              decoration: InputDecoration(
                labelText: 'Phone Number *',
                hintText: '+966 5X XXX XXXX',
                prefixIcon: const Icon(Icons.phone_outlined, size: 18),
                filled: true,
                fillColor: const Color(0xFFFAF6EE),
                isDense: true,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              validator: (v) {
                final raw = (v ?? '').trim();
                if (raw.isEmpty) return 'Phone number is required.';
                if (!MineralAccessService.isValidPhoneNumber(raw)) {
                  return 'Enter a valid phone number (8 to 15 digits).';
                }
                return null;
              },
            ),
            const SizedBox(height: 10),
            TextFormField(
              controller: _emailCtrl,
              keyboardType: TextInputType.emailAddress,
              decoration: InputDecoration(
                labelText: 'Email Address *',
                hintText: 'name@company.com',
                prefixIcon: const Icon(Icons.email_outlined, size: 18),
                filled: true,
                fillColor: const Color(0xFFFAF6EE),
                isDense: true,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              validator: (v) {
                final clean = (v ?? '').trim();
                if (clean.isEmpty) return 'Email address is required.';
                if (!MineralAccessService.emailRegex.hasMatch(clean)) {
                  return 'Please enter a valid email address.';
                }
                return null;
              },
            ),
            const SizedBox(height: 12),
            Container(
              decoration: BoxDecoration(
                color: const Color(0xFFFAF6EE),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFE0D5C3)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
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
                          size: 16,
                          color: AppColors.solidBrown,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'Minerals Included (${_selectedMinerals.length}/${MineralAccessService.restrictedMineralOptions.length})',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: AppColors.darkBrown,
                            ),
                          ),
                        ),
                        TextButton(
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 2),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: () {
                            setState(() {
                              _requestError = null;
                              if (_selectedMinerals.length ==
                                  MineralAccessService
                                      .restrictedMineralOptions.length) {
                                _selectedMinerals
                                  ..clear()
                                  ..add(widget.mineralKey);
                              } else {
                                _selectedMinerals.addAll(
                                  MineralAccessService.restrictedMineralOptions
                                      .map((e) => e.mineralKey),
                                );
                              }
                            });
                          },
                          child: Text(
                            _selectedMinerals.length ==
                                    MineralAccessService
                                        .restrictedMineralOptions.length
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
                    constraints: const BoxConstraints(maxHeight: 155),
                    child: Material(
                      color: Colors.transparent,
                      child: Scrollbar(
                        controller: _mineralsScrollCtrl,
                        thumbVisibility: true,
                        child: ListView.separated(
                          controller: _mineralsScrollCtrl,
                          shrinkWrap: true,
                          itemCount: MineralAccessService
                              .restrictedMineralOptions.length,
                          separatorBuilder: (_, __) => const Divider(
                            height: 1,
                            color: Color(0xFFEAE0CF),
                          ),
                          itemBuilder: (_, idx) {
                            final opt = MineralAccessService
                                .restrictedMineralOptions[idx];
                            final checked =
                                _selectedMinerals.contains(opt.mineralKey);
                            return CheckboxListTile(
                              dense: true,
                              controlAffinity: ListTileControlAffinity.leading,
                              activeColor: AppColors.solidBrown,
                              contentPadding:
                                  const EdgeInsets.symmetric(horizontal: 8),
                              value: checked,
                              title: Text(
                                opt.displayLabel,
                                style: TextStyle(
                                  fontFamily: 'NotoKufi',
                                  fontSize: 12,
                                  fontWeight: checked
                                      ? FontWeight.bold
                                      : FontWeight.w500,
                                  color: AppColors.darkBrown,
                                ),
                              ),
                              onChanged: (v) {
                                setState(() {
                                  _requestError = null;
                                  if (v == true) {
                                    _selectedMinerals.add(opt.mineralKey);
                                  } else {
                                    _selectedMinerals.remove(opt.mineralKey);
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
            const SizedBox(height: 10),
            TextFormField(
              controller: _notesCtrl,
              maxLines: 2,
              decoration: InputDecoration(
                labelText: 'Purpose / Note *',
                hintText: 'Project or research reference',
                prefixIcon: const Icon(Icons.notes_outlined, size: 18),
                filled: true,
                fillColor: const Color(0xFFFAF6EE),
                isDense: true,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              validator: (v) {
                if ((v ?? '').trim().isEmpty) {
                  return 'Purpose / request note is required.';
                }
                return null;
              },
            ),
            if (_requestError != null) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0xFFFEF2F2),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFFFECACA)),
                ),
                child: Text(
                  _requestError!,
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: Color(0xFFB91C1C),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 14),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.solidBrown,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 13),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              onPressed: _submittingRequest ? null : _submitGuestRequest,
              icon: _submittingRequest
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.send_rounded, size: 18),
              label: Text(
                _submittingRequest ? 'Submitting...' : 'Request Access',
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Professional popup displayed when clicking any marker of the 11 Minerals.
/// Exact Latitude & Longitude are fetched exclusively from the backend after
/// verifying the visitor's active passkey session (or Admin session).
class MineralLocationPopupDialog extends StatefulWidget {
  final String mineralKey;
  final String mineralDisplayName;
  final String mineralShortDescription;
  final String? photoAsset;
  final String? iconAsset;
  final String locationKey;
  final String locationName;
  final String region;
  final void Function(double lat, double lng)? onCenterExactLocation;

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
    void Function(double lat, double lng)? onCenterExactLocation,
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
  LocationAccessCoordinateResult? _result;
  bool _loading = true;
  bool _verifyingPasskey = false;
  String? _passkeyError;

  @override
  void initState() {
    super.initState();
    _loadStatus();
  }

  @override
  void dispose() {
    _passkeyCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadStatus() async {
    setState(() => _loading = true);
    final res = await _service.getLocationAccessAndCoordinates(
      widget.locationKey,
      mineralKey: widget.mineralKey,
    );
    if (!mounted) return;
    setState(() {
      _result = res;
      _loading = false;
    });
  }

  Future<void> _verifyInlinePasskey() async {
    final code = _passkeyCtrl.text.trim();
    if (code.length < 4) {
      setState(() => _passkeyError = 'Please enter your access passkey.');
      return;
    }
    setState(() {
      _verifyingPasskey = true;
      _passkeyError = null;
    });
    final res = await _service.verifyGuestPasskey(
      code,
      expectedMineralKey: widget.mineralKey,
    );
    if (!mounted) return;
    if (!res.valid) {
      setState(() {
        _verifyingPasskey = false;
        _passkeyError = res.message;
      });
      return;
    }
    _passkeyCtrl.clear();
    setState(() {
      _verifyingPasskey = false;
      _passkeyError = null;
    });
    await _loadStatus();
  }

  Future<void> _openAccessGate({required bool startOnRequestTab}) async {
    final gate = await _service.getMineralAccessGate(widget.mineralKey);
    if (!mounted) return;
    final unlocked = await MineralAccessGateDialog.show(
      context,
      mineralKey: widget.mineralKey,
      mineralDisplayName: widget.mineralDisplayName,
      initialGate: gate,
      startOnRequestTab: startOnRequestTab,
    );
    if (unlocked && mounted) {
      await _loadStatus();
    }
  }

  String _formatDate(DateTime? dt) {
    if (dt == null) return '-';
    return intl.DateFormat('yyyy-MM-dd HH:mm').format(dt.toLocal());
  }

  String _statusLabel(String status) {
    switch (status) {
      case 'Approved':
        return 'Approved';
      case 'PasskeyExpired':
        return 'Passkey Expired';
      case 'Revoked':
        return 'Access Revoked';
      default:
        return 'Passkey Required';
    }
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;
    final dialogWidth = size.width < 660 ? size.width - 28 : 580.0;
    final res = _result;
    final status = res?.status ?? 'PasskeyRequired';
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
                      if (widget.iconAsset != null)
                        Container(
                          width: 44,
                          height: 44,
                          margin: const EdgeInsets.only(right: 12),
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.25),
                            ),
                          ),
                          child: Image.asset(
                            widget.iconAsset!,
                            errorBuilder: (_, __, ___) => const Icon(
                              Icons.terrain_rounded,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              widget.mineralDisplayName,
                              style: const TextStyle(
                                fontFamily: 'NotoKufi',
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                                color: Colors.white,
                              ),
                            ),
                            if (widget.locationName.isNotEmpty ||
                                widget.region.isNotEmpty)
                              Text(
                                [
                                  if (widget.locationName.isNotEmpty)
                                    widget.locationName,
                                  if (widget.region.isNotEmpty) widget.region,
                                ].join(' • '),
                                style: const TextStyle(
                                  fontFamily: 'NotoKufi',
                                  fontSize: 12.5,
                                  color: Color(0xFFFFE7B8),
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
                                  const Expanded(
                                    child: Text(
                                      'بيانات المعدن والموقع',
                                      style: TextStyle(
                                        fontFamily: 'NotoKufi',
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.bold,
                                        color: Color(0xFF4A2E1B),
                                      ),
                                    ),
                                  ),
                                  buildLocationStatusPill(
                                    status,
                                    overrideLabel: _statusLabel(status),
                                  ),
                                ],
                              ),
                              const Divider(height: 18),
                              _infoRow('اسم المعدن', widget.mineralDisplayName),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),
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
                        else
                          _buildLockedCoordinatesCard(status, res),
                        if (_service.sessionTokenForMineral(widget.mineralKey) != null) ...[
                          const SizedBox(height: 12),
                          Align(
                            alignment: Alignment.centerRight,
                            child: TextButton.icon(
                              onPressed: () {
                                _service.clearGuestAccessSession(
                                  mineralKey: widget.mineralKey,
                                );
                                _loadStatus();
                              },
                              icon: const Icon(Icons.lock_reset_rounded,
                                  size: 16, color: Color(0xFFB91C1C)),
                              label: const Text(
                                'Clear Active Passkey Session',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: Color(0xFFB91C1C),
                                ),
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
                  'Exact Geographical Coordinates (Unlocked)',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF14532D),
                  ),
                ),
              ),
            ],
          ),
          if (res.adminResponse == 'Administrator full access') ...[
            const SizedBox(height: 6),
            const Text(
              'Unlocked via active Administrator session in this browser.',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: Color(0xFF166534),
              ),
            ),
          ],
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
                if (MineralAccessService.isValidPasskeyFormat(
                    _service.activeVerifiedPasskey ?? ''))
                  _infoRow('Active Passkey', _service.activeVerifiedPasskey!),
                if (res.passkeyExpiresAt != null)
                  _infoRow('Valid Until', _formatDate(res.passkeyExpiresAt)),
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
              if (MineralAccessService.isValidPasskeyFormat(
                  _service.activeVerifiedPasskey ?? ''))
                PasskeyCopyButton(
                  passkey: _service.activeVerifiedPasskey!,
                  compact: true,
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

  Widget _buildLockedCoordinatesCard(
    String status,
    LocationAccessCoordinateResult? res,
  ) {
    final isExpired = status == 'PasskeyExpired';
    final isRevoked = status == 'Revoked';

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isExpired ? const Color(0xFFFEF2F2) : const Color(0xFFF3ECE0),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isExpired
              ? const Color(0xFFFCA5A5)
              : const Color(0xFFC59965).withValues(alpha: 0.75),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                isExpired ? Icons.timer_off_outlined : Icons.lock_outline_rounded,
                size: 19,
                color: isExpired
                    ? const Color(0xFFB91C1C)
                    : AppColors.solidBrown,
              ),
              const SizedBox(width: 8),
              const Expanded(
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
                  isExpired
                      ? 'Your access passkey has expired. Please submit a new access request.'
                      : isRevoked
                          ? 'Your previous passkey was revoked by an administrator.'
                          : 'Enter your emailed access passkey below to unlock Latitude and Longitude, or request access from an Administrator.',
                  style: TextStyle(
                    fontSize: 12,
                    color: (isExpired || isRevoked)
                        ? const Color(0xFF991B1B)
                        : const Color(0xFF5A4A3A),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _passkeyCtrl,
            textCapitalization: TextCapitalization.characters,
            onSubmitted: (_) =>
                _verifyingPasskey ? null : _verifyInlinePasskey(),
            decoration: InputDecoration(
              labelText: 'Enter Your Access Passkey',
              hintText: 'ALM-XXXX-XXXX-XXXX',
              prefixIcon: const Icon(Icons.vpn_key_outlined, size: 18),
              filled: true,
              fillColor: Colors.white,
              isDense: true,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: PasskeyCopyButton(
              controller: _passkeyCtrl,
              compact: true,
            ),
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
                style: const TextStyle(fontSize: 12, color: Color(0xFF991B1B)),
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
                  backgroundColor: AppColors.solidBrown,
                  foregroundColor: Colors.white,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                onPressed: _verifyingPasskey ? null : _verifyInlinePasskey,
                icon: _verifyingPasskey
                    ? const SizedBox(
                        width: 15,
                        height: 15,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.lock_open_rounded, size: 17),
                label: Text(
                  _verifyingPasskey ? 'Verifying...' : 'Verify & Continue',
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
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                onPressed: () => _openAccessGate(startOnRequestTab: true),
                icon: const Icon(Icons.mail_outline_rounded, size: 17),
                label: const Text('Request Access'),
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
