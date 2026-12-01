import 'dart:async';

import 'package:flutter/material.dart';
import 'package:gap/gap.dart';

import '../services/api_service.dart';
import '../theme/app_color.dart';
import 'LoginPage.dart';
import 'home_screen.dart';

/// Shown after registration and after login with an unverified email.
///
/// When [onVerified] / [onLoggedOut] are provided the screen stays inside the
/// current navigation stack (used as a gate inside Home); otherwise it
/// navigates with pushReplacement.
class EmailVerificationScreen extends StatefulWidget {
  final VoidCallback? onVerified;
  final VoidCallback? onLoggedOut;

  const EmailVerificationScreen({super.key, this.onVerified, this.onLoggedOut});

  @override
  State<EmailVerificationScreen> createState() =>
      _EmailVerificationScreenState();
}

class _EmailVerificationScreenState extends State<EmailVerificationScreen>
    with WidgetsBindingObserver {
  final ApiService _api = ApiService();

  bool _checking = false;
  bool _resending = false;
  int _cooldown = 0;
  Timer? _cooldownTimer;

  String? _errorMessage;
  String? _successMessage;

  bool get _busy => _checking || _resending;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _cooldownTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The user may confirm the link in their mailbox and come back.
    if (state == AppLifecycleState.resumed && !_busy) {
      _checkVerified(silent: true);
    }
  }

  void _startCooldown() {
    setState(() => _cooldown = 60);
    _cooldownTimer?.cancel();
    _cooldownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      setState(() {
        _cooldown--;
        if (_cooldown <= 0) timer.cancel();
      });
    });
  }

  Future<void> _checkVerified({bool silent = false}) async {
    if (_busy) return;
    if (!silent) {
      setState(() {
        _checking = true;
        _errorMessage = null;
        _successMessage = null;
      });
    }

    final res = await _api.checkEmailVerified();
    if (!mounted) return;

    if (res['success'] != true) {
      if (!silent) {
        setState(() {
          _checking = false;
          _errorMessage = res['message'] as String? ??
              'Could not check verification. Try again.';
        });
      }
      return;
    }

    if (res['verified'] == true) {
      _cooldownTimer?.cancel();
      setState(() {
        _checking = false;
        _successMessage = 'Email verified! Taking you to your dashboard...';
        _errorMessage = null;
      });
      await Future.delayed(const Duration(milliseconds: 600));
      if (!mounted) return;
      _continueToHome();
    } else {
      if (!silent) {
        setState(() {
          _checking = false;
          _errorMessage =
              'Your email is not verified yet. Open the link we sent to '
              '${_api.currentEmail ?? 'your inbox'} and try again.';
        });
      }
    }
  }

  Future<void> _resend() async {
    if (_busy || _cooldown > 0) return;
    setState(() {
      _resending = true;
      _errorMessage = null;
      _successMessage = null;
    });

    final res = await _api.sendVerificationEmail();
    if (!mounted) return;

    setState(() {
      _resending = false;
      if (res['success'] == true) {
        _successMessage = 'Verification email sent. Check your inbox.';
      } else {
        _errorMessage = res['message'] as String? ??
            'Could not send the verification email. Try again.';
      }
    });

    if (res['success'] == true) _startCooldown();
  }

  void _continueToHome() {
    final onVerified = widget.onVerified;
    if (onVerified != null) {
      onVerified();
      return;
    }
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => const HomeScreen()),
    );
  }

  Future<void> _logout() async {
    await _api.logout();
    if (!mounted) return;

    final onLoggedOut = widget.onLoggedOut;
    if (onLoggedOut != null) {
      onLoggedOut();
      return;
    }
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const MainScreen()),
      (route) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    final email = _api.currentEmail ?? '';

    return Scaffold(
      backgroundColor: AppColors.bg,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: MediaQuery.of(context).size.height -
                  MediaQuery.of(context).padding.top -
                  MediaQuery.of(context).padding.bottom,
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Gap(40),

                // ── Icon ──
                Container(
                  width: 96,
                  height: 96,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: AppColors.primary.withOpacity(0.12),
                    border: Border.all(
                      color: AppColors.primary.withOpacity(0.35),
                      width: 1.5,
                    ),
                  ),
                  child: const Icon(
                    Icons.mark_email_unread_outlined,
                    color: AppColors.primary,
                    size: 44,
                  ),
                ),

                const Gap(28),

                const Text(
                  'VERIFY YOUR EMAIL',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                    letterSpacing: 2,
                  ),
                ),

                const Gap(14),

                const Text(
                  'We sent a verification link to',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: AppColors.subtitle, fontSize: 13),
                ),

                const Gap(8),

                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.fieldBg,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppColors.borderDefault),
                  ),
                  child: Text(
                    email.isEmpty ? 'your email address' : email,
                    style: const TextStyle(
                      color: AppColors.text,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),

                const Gap(14),

                const Text(
                  'Open the link in that email to activate your account, '
                  'then come back here.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: AppColors.subtitle,
                    fontSize: 13,
                    height: 1.5,
                  ),
                ),

                const Gap(28),

                // ── Status ──
                if (_successMessage != null) ...[
                  _banner(_successMessage!, AppColors.success),
                  const Gap(12),
                ],
                if (_errorMessage != null) ...[
                  _banner(_errorMessage!, AppColors.error),
                  const Gap(12),
                ],

                // ── I Have Verified ──
                SizedBox(
                  width: double.infinity,
                  height: 52,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      disabledBackgroundColor: AppColors.primary.withOpacity(0.5),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      elevation: 4,
                      shadowColor: AppColors.primary,
                    ),
                    onPressed: _busy ? null : () => _checkVerified(),
                    child: _checking
                        ? const SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(
                              color: Colors.white,
                              strokeWidth: 2.5,
                            ),
                          )
                        : const Text(
                            'I HAVE VERIFIED MY EMAIL',
                            style: TextStyle(
                              fontSize: 14,
                              color: Colors.white,
                              fontWeight: FontWeight.w600,
                              letterSpacing: 1.2,
                            ),
                          ),
                  ),
                ),

                const Gap(14),

                // ── Resend ──
                SizedBox(
                  width: double.infinity,
                  height: 52,
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      side: BorderSide(
                        color: _cooldown > 0
                            ? AppColors.borderDefault
                            : AppColors.primary,
                        width: 1.5,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onPressed: (_busy || _cooldown > 0) ? null : _resend,
                    child: _resending
                        ? const SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(
                              color: Colors.white,
                              strokeWidth: 2.5,
                            ),
                          )
                        : Text(
                            _cooldown > 0
                                ? 'RESEND IN ${_cooldown}s'
                                : 'RESEND VERIFICATION EMAIL',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              letterSpacing: 1.2,
                              color: _cooldown > 0
                                  ? AppColors.hint
                                  : AppColors.primary,
                            ),
                          ),
                  ),
                ),

                const Gap(22),

                // ── Logout ──
                GestureDetector(
                  onTap: _busy ? null : _logout,
                  child: const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      'Logout',
                      style: TextStyle(
                        color: AppColors.subtitle,
                        fontSize: 13,
                        decoration: TextDecoration.underline,
                        decorationColor: AppColors.subtitle,
                      ),
                    ),
                  ),
                ),

                const Gap(24),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _banner(String message, Color color) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: color.withOpacity(0.1),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withOpacity(0.4), width: 1),
      ),
      child: Row(
        children: [
          Icon(
            color == AppColors.success
                ? Icons.check_circle_outline
                : Icons.error_outline,
            color: color,
            size: 16,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(color: color, fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }
}
