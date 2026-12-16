import 'dart:async';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'main.dart';
import 'signup_screen.dart';
import 'commuter_screen.dart';
import 'driver_screen.dart';
import 'admin_dashboard.dart';
import 'operator_dashboard_screen.dart';
import 'terms_privacy_screen.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen>
    with TickerProviderStateMixin {
  final TextEditingController _emailController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();

  late AnimationController _loadingPulseController;
  late Animation<double> _loadingPulseAnimation;

  // Double-Back-to-Exit Toast Controllers
  late AnimationController _exitToastController;
  late Animation<double> _exitToastFade;
  late Animation<Offset> _exitToastSlide;
  DateTime? _lastBackPressed;
  Timer? _exitToastTimer;
  bool _showExitPrompt = false;

  bool _isLoading = false;
  bool _isSendingReset = false;
  bool _obscurePassword = true;

  static const Color _bgColor = Color(0xFF0D0E12);
  static const Color _inputFillColor = Color(0xFF1F222A);
  static const Color _accentOrange = Color(0xFFFF9800);
  static const Color _buttonOrange = Color(0xFFB86314);
  static const Duration _exitWindow = Duration(milliseconds: 2200);

  @override
  void initState() {
    super.initState();

    _loadingPulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..repeat(reverse: true);

    _loadingPulseAnimation = Tween<double>(
      begin: 0.88,
      end: 1.08,
    ).animate(
      CurvedAnimation(
        parent: _loadingPulseController,
        curve: Curves.easeInOut,
      ),
    );

    _exitToastController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 280),
    );

    _exitToastFade = CurvedAnimation(
      parent: _exitToastController,
      curve: Curves.easeOutCubic,
    );

    _exitToastSlide = Tween<Offset>(
      begin: const Offset(0, 0.45),
      end: Offset.zero,
    ).animate(
      CurvedAnimation(
        parent: _exitToastController,
        curve: Curves.easeOutBack,
      ),
    );
  }

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    _loadingPulseController.dispose();
    _exitToastController.dispose();
    _exitToastTimer?.cancel();
    super.dispose();
  }

  // ============================================================
  // DOUBLE BACK TO EXIT HANDLER
  // ============================================================

  void _handleBackAttempt() {
    if (_isLoading) return;

    final now = DateTime.now();
    final isSecondPress = _lastBackPressed != null &&
        now.difference(_lastBackPressed!) <= _exitWindow;

    if (isSecondPress) {
      _exitToastTimer?.cancel();
      SystemNavigator.pop();
      return;
    }

    _lastBackPressed = now;
    HapticFeedback.lightImpact();

    setState(() => _showExitPrompt = true);
    _exitToastController.forward(from: 0.0);

    _exitToastTimer?.cancel();
    _exitToastTimer = Timer(_exitWindow, () {
      if (!mounted) return;
      _exitToastController.reverse().then((_) {
        if (mounted) {
          setState(() {
            _showExitPrompt = false;
            _lastBackPressed = null;
          });
        }
      });
    });
  }

  // ============================================================
  // ABOUT GEOJEEP & LEGAL NAVIGATION
  // ============================================================

  void _openAboutGeoJeep() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => const AboutGeoJeepScreen(),
      ),
    );
  }

  void _openLegalScreen(int initialTabIndex) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => TermsPrivacyScreen(
          requireAcceptance: false,
          initialTabIndex: initialTabIndex,
        ),
      ),
    );
  }

  // ============================================================
  // FORGOT PASSWORD (8-DIGIT EMAIL OTP FLOW)
  // ============================================================

  Future<void> _resetPassword() async {
    if (_isSendingReset) return;
    FocusScope.of(context).unfocus();

    final email = _emailController.text.trim().toLowerCase();

    if (email.isEmpty || !email.contains('@')) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Please enter a valid email address first.',
            style: TextStyle(fontSize: 15),
          ),
        ),
      );
      return;
    }

    setState(() => _isSendingReset = true);

    try {
      await Supabase.instance.client.auth.resetPasswordForEmail(email);

      if (!mounted) return;
      _showOtpResetDialog(email);
    } on AuthException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.message, style: const TextStyle(fontSize: 15)),
          backgroundColor: Colors.red,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Failed to send reset code. Check your connection.',
            style: TextStyle(fontSize: 15),
          ),
          backgroundColor: Colors.red,
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _isSendingReset = false);
      }
    }
  }

  void _showOtpResetDialog(String email) {
    final otpCtrl = TextEditingController();
    final newPassCtrl = TextEditingController();
    final confirmPassCtrl = TextEditingController();

    bool isSubmitting = false;
    bool isResending = false;
    bool obscureNew = true;
    bool obscureConfirm = true;
    String? inlineError;
    int resendCooldown = 60;

    Timer? cooldownTimer;
    bool timerStarted = false;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            if (!timerStarted) {
              timerStarted = true;
              cooldownTimer = Timer.periodic(const Duration(seconds: 1), (t) {
                if (!ctx.mounted) {
                  t.cancel();
                  return;
                }
                if (resendCooldown > 0) {
                  setDialogState(() => resendCooldown--);
                } else {
                  t.cancel();
                }
              });
            }

            return PopScope(
              canPop: !isSubmitting,
              onPopInvokedWithResult: (didPop, _) {
                if (didPop) {
                  cooldownTimer?.cancel();
                }
              },
              child: AlertDialog(
                backgroundColor: const Color(0xFF16181F),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(22),
                  side: BorderSide(
                    color: _accentOrange.withValues(alpha: 0.45),
                    width: 1.2,
                  ),
                ),
                title: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: _accentOrange.withValues(alpha: 0.14),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.lock_reset_rounded,
                        color: _accentOrange,
                        size: 24,
                      ),
                    ),
                    const SizedBox(width: 10),
                    const Expanded(
                      child: Text(
                        'Reset Password',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                ),
                content: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'Enter the 8-digit verification code sent to:\n$email',
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.78),
                          fontSize: 14,
                          height: 1.45,
                        ),
                      ),
                      const SizedBox(height: 16),

                      // 8-DIGIT OTP CODE
                      TextField(
                        controller: otpCtrl,
                        keyboardType: TextInputType.number,
                        maxLength: 8,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                        ],
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 5,
                        ),
                        cursorColor: _accentOrange,
                        decoration: InputDecoration(
                          labelText: '8-Digit Code',
                          labelStyle: TextStyle(
                            color: Colors.white.withValues(alpha: 0.6),
                            letterSpacing: 0,
                            fontSize: 15,
                          ),
                          floatingLabelStyle: const TextStyle(
                            color: _accentOrange,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 0,
                          ),
                          counterText: '',
                          filled: true,
                          fillColor: _inputFillColor,
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide(
                              color: Colors.white.withValues(alpha: 0.16),
                            ),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: const BorderSide(
                              color: _accentOrange,
                              width: 1.6,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),

                      // NEW PASSWORD
                      TextField(
                        controller: newPassCtrl,
                        obscureText: obscureNew,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                        ),
                        cursorColor: _accentOrange,
                        decoration: InputDecoration(
                          labelText: 'New Password (min 6 chars)',
                          labelStyle: TextStyle(
                            color: Colors.white.withValues(alpha: 0.6),
                            fontSize: 14.5,
                          ),
                          floatingLabelStyle: const TextStyle(
                            color: _accentOrange,
                            fontWeight: FontWeight.w600,
                          ),
                          filled: true,
                          fillColor: _inputFillColor,
                          prefixIcon: const Icon(
                            Icons.lock_outline_rounded,
                            color: _accentOrange,
                            size: 22,
                          ),
                          suffixIcon: IconButton(
                            icon: Icon(
                              obscureNew
                                  ? Icons.visibility_off_outlined
                                  : Icons.visibility_outlined,
                              color: Colors.white.withValues(alpha: 0.6),
                              size: 22,
                            ),
                            onPressed: () =>
                                setDialogState(() => obscureNew = !obscureNew),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide(
                              color: Colors.white.withValues(alpha: 0.16),
                            ),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: const BorderSide(
                              color: _accentOrange,
                              width: 1.6,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),

                      // CONFIRM NEW PASSWORD
                      TextField(
                        controller: confirmPassCtrl,
                        obscureText: obscureConfirm,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                        ),
                        cursorColor: _accentOrange,
                        decoration: InputDecoration(
                          labelText: 'Confirm New Password',
                          labelStyle: TextStyle(
                            color: Colors.white.withValues(alpha: 0.6),
                            fontSize: 14.5,
                          ),
                          floatingLabelStyle: const TextStyle(
                            color: _accentOrange,
                            fontWeight: FontWeight.w600,
                          ),
                          filled: true,
                          fillColor: _inputFillColor,
                          prefixIcon: const Icon(
                            Icons.verified_user_outlined,
                            color: _accentOrange,
                            size: 22,
                          ),
                          suffixIcon: IconButton(
                            icon: Icon(
                              obscureConfirm
                                  ? Icons.visibility_off_outlined
                                  : Icons.visibility_outlined,
                              color: Colors.white.withValues(alpha: 0.6),
                              size: 22,
                            ),
                            onPressed: () => setDialogState(
                                () => obscureConfirm = !obscureConfirm),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide(
                              color: Colors.white.withValues(alpha: 0.16),
                            ),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: const BorderSide(
                              color: _accentOrange,
                              width: 1.6,
                            ),
                          ),
                        ),
                      ),

                      if (inlineError != null) ...[
                        const SizedBox(height: 10),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.redAccent.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: Colors.redAccent.withValues(alpha: 0.5),
                            ),
                          ),
                          child: Text(
                            inlineError!,
                            style: const TextStyle(
                              color: Colors.redAccent,
                              fontSize: 13.5,
                            ),
                          ),
                        ),
                      ],

                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton(
                          onPressed: (resendCooldown > 0 || isResending)
                              ? null
                              : () async {
                                  setDialogState(() {
                                    isResending = true;
                                    inlineError = null;
                                  });
                                  try {
                                    await Supabase.instance.client.auth
                                        .resetPasswordForEmail(email);
                                    if (!ctx.mounted) return;
                                    setDialogState(() {
                                      isResending = false;
                                      resendCooldown = 60;
                                    });
                                    cooldownTimer?.cancel();
                                    cooldownTimer = Timer.periodic(
                                      const Duration(seconds: 1),
                                      (t) {
                                        if (!ctx.mounted) {
                                          t.cancel();
                                          return;
                                        }
                                        if (resendCooldown > 0) {
                                          setDialogState(
                                              () => resendCooldown--);
                                        } else {
                                          t.cancel();
                                        }
                                      },
                                    );
                                  } on AuthException catch (e) {
                                    if (!ctx.mounted) return;
                                    setDialogState(() {
                                      isResending = false;
                                      inlineError = e.message;
                                    });
                                  } catch (_) {
                                    if (!ctx.mounted) return;
                                    setDialogState(() {
                                      isResending = false;
                                      inlineError =
                                          'Could not resend code right now.';
                                    });
                                  }
                                },
                          child: Text(
                            isResending
                                ? 'Sending...'
                                : (resendCooldown > 0
                                    ? 'Resend code in ${resendCooldown}s'
                                    : 'Resend 8-digit code'),
                            style: TextStyle(
                              color: resendCooldown > 0
                                  ? Colors.white38
                                  : _accentOrange,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: isSubmitting
                        ? null
                        : () {
                            cooldownTimer?.cancel();
                            Navigator.pop(ctx);
                          },
                    child: Text(
                      'Cancel',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.7),
                        fontSize: 14.5,
                      ),
                    ),
                  ),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _buttonOrange,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 10,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onPressed: isSubmitting
                        ? null
                        : () async {
                            final token = otpCtrl.text.trim();
                            final newPassword = newPassCtrl.text;
                            final confirmPassword = confirmPassCtrl.text;

                            if (token.length != 8) {
                              setDialogState(() => inlineError =
                                  'Please enter the 8-digit code from your email.');
                              return;
                            }
                            if (newPassword.length < 6) {
                              setDialogState(() => inlineError =
                                  'New password must be at least 6 characters.');
                              return;
                            }
                            if (newPassword != confirmPassword) {
                              setDialogState(() =>
                                  inlineError = 'Passwords do not match.');
                              return;
                            }

                            setDialogState(() {
                              isSubmitting = true;
                              inlineError = null;
                            });

                            MyApp.isOtpPasswordReset = true;
                            try {
                              final supabase = Supabase.instance.client;

                              await supabase.auth.verifyOTP(
                                email: email,
                                token: token,
                                type: OtpType.recovery,
                              );

                              await supabase.auth.updateUser(
                                UserAttributes(password: newPassword),
                              );

                              await supabase.auth.signOut();

                              cooldownTimer?.cancel();
                              if (ctx.mounted) Navigator.pop(ctx);

                              if (mounted) {
                                _passwordController.clear();
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    backgroundColor: Colors.green,
                                    content: Text(
                                      'Password updated! Please sign in with your new password.',
                                      style: TextStyle(fontSize: 15),
                                    ),
                                  ),
                                );
                              }
                            } on AuthException catch (e) {
                              if (!ctx.mounted) return;
                              setDialogState(() {
                                isSubmitting = false;
                                inlineError = e.message;
                              });
                            } catch (e) {
                              if (!ctx.mounted) return;
                              setDialogState(() {
                                isSubmitting = false;
                                inlineError =
                                    'Failed to reset password. Try again.';
                              });
                            } finally {
                              MyApp.isOtpPasswordReset = false;
                            }
                          },
                    child: isSubmitting
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Text(
                            'UPDATE PASSWORD',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 13.5,
                              letterSpacing: 0.6,
                            ),
                          ),
                  ),
                ],
              ),
            );
          },
        );
      },
    ).whenComplete(() {
      cooldownTimer?.cancel();
      Future.delayed(const Duration(milliseconds: 350), () {
        otpCtrl.dispose();
        newPassCtrl.dispose();
        confirmPassCtrl.dispose();
      });
    });
  }

  // ============================================================
  // LOGIN FUNCTION
  // ============================================================

  Future<void> _loginUser() async {
    FocusScope.of(context).unfocus();

    final email = _emailController.text.trim().toLowerCase();
    final password = _passwordController.text;

    if (email.isEmpty || password.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Please enter both email and password.',
            style: TextStyle(fontSize: 15),
          ),
        ),
      );
      return;
    }

    setState(() => _isLoading = true);

    try {
      final supabase = Supabase.instance.client;

      final AuthResponse res = await supabase.auth.signInWithPassword(
        email: email,
        password: password,
      );

      final user = res.user;

      if (user == null) {
        throw const AuthException(
          'Invalid account credentials.',
        );
      }

      final userData = await supabase
          .from('users')
          .select('role, account_status')
          .eq('id', user.id)
          .maybeSingle();

      if (!mounted) return;

      final String userRole =
          userData?['role']?.toString().toLowerCase() ?? 'commuter';

      final String accountStatus =
          userData?['account_status']?.toString().toLowerCase() ?? 'approved';

      if (accountStatus == 'pending') {
        await supabase.auth.signOut();

        if (!mounted) return;

        _showAccountDialog(
          title: 'Verification Pending',
          message: 'Your operator account and cooperative documents '
              'are currently awaiting Administrator audit.\n\n'
              'Please check back later or contact your system administrator.',
          icon: Icons.hourglass_top,
          iconColor: _accentOrange,
        );
        return;
      }

      if (accountStatus == 'rejected') {
        await supabase.auth.signOut();

        if (!mounted) return;

        _showAccountDialog(
          title: 'Application Rejected',
          message: 'Your registration documents could not be verified '
              'by the administrator. Please reapply with valid credentials.',
          icon: Icons.cancel_outlined,
          iconColor: Colors.redAccent,
        );
        return;
      }

      Widget destination;
      String loginMessage;

      if (userRole == 'admin' || user.email == 'admin@geojeep.com') {
        destination = const AdminDashboardScreen();
        loginMessage = 'Admin Command Center Access Granted';
      } else if (userRole == 'operator') {
        destination = const OperatorDashboardScreen();
        loginMessage = 'Operator Dashboard Access Granted';
      } else if (userRole == 'driver') {
        destination = DriverScreen(driverId: user.id);
        loginMessage = 'Driver Console Access Granted';
      } else {
        destination = const CommuterScreen();
        loginMessage = 'Welcome to GeoJeep!';
      }

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(loginMessage, style: const TextStyle(fontSize: 15)),
          backgroundColor: Colors.green,
        ),
      );

      Navigator.pushAndRemoveUntil(
        context,
        MaterialPageRoute(
          builder: (context) => destination,
        ),
        (route) => false,
      );
    } catch (e) {
      debugPrint('Login Error: $e');

      if (!mounted) return;

      String errorMessage = 'An error occurred during login.';

      if (e is AuthException) {
        errorMessage = e.message;
      } else if (e is PostgrestException) {
        errorMessage = 'Database sync error: ${e.message}';
      }

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(errorMessage, style: const TextStyle(fontSize: 15)),
          backgroundColor: Colors.red,
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  void _showAccountDialog({
    required String title,
    required String message,
    required IconData icon,
    required Color iconColor,
  }) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF16181F),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(
            color: Colors.white.withValues(alpha: 0.12),
          ),
        ),
        title: Row(
          children: [
            Icon(icon, color: iconColor, size: 26),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                title,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 19,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
        content: Text(
          message,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.85),
            fontSize: 15,
            height: 1.5,
          ),
        ),
        actions: [
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: _buttonOrange,
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
            ),
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text(
              'OK',
              style: TextStyle(
                color: Colors.white,
                fontSize: 15,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ============================================================
  // SIDE-BY-SIDE INSTITUTIONAL & GEOJEEP LOGO ROW
  // ============================================================

  Widget _buildLoginLogosRow() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        _buildSideInstitutionalLogo(
          assetPath: 'assets/images/cct_logo.png',
          label: 'CCT',
        ),
        const SizedBox(width: 16),
        Container(
          width: 136,
          height: 136,
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: _accentOrange.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(28),
            border: Border.all(
              color: _accentOrange.withValues(alpha: 0.35),
              width: 1.4,
            ),
          ),
          child: Image.asset(
            'assets/images/geojeep_logo.png',
            fit: BoxFit.contain,
            errorBuilder: (context, error, stackTrace) {
              return const Icon(
                Icons.directions_bus_filled_rounded,
                size: 76,
                color: _accentOrange,
              );
            },
          ),
        ),
        const SizedBox(width: 16),
        _buildSideInstitutionalLogo(
          assetPath: 'assets/images/scs_logo.png',
          label: 'SCS',
        ),
      ],
    );
  }

  Widget _buildSideInstitutionalLogo({
    required String assetPath,
    required String label,
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 72,
          height: 72,
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: const Color(0xFF181B23).withValues(alpha: 0.88),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: _accentOrange.withValues(alpha: 0.40),
              width: 1.2,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.35),
                blurRadius: 10,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Image.asset(
            assetPath,
            fit: BoxFit.contain,
            errorBuilder: (context, error, stackTrace) {
              return const Icon(
                Icons.school_rounded,
                color: _accentOrange,
                size: 34,
              );
            },
          ),
        ),
        const SizedBox(height: 6),
        Text(
          label,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.78),
            fontSize: 12,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.2,
          ),
        ),
      ],
    );
  }

  // ============================================================
  // INPUT DECORATION & LEGAL FOOTER
  // ============================================================

  InputDecoration _buildInputDecoration({
    required String labelText,
    required IconData prefixIcon,
    Widget? suffixIcon,
  }) {
    return InputDecoration(
      labelText: labelText,
      labelStyle: TextStyle(
        color: Colors.white.withValues(alpha: 0.6),
        fontSize: 15.5,
      ),
      floatingLabelStyle: const TextStyle(
        color: _accentOrange,
        fontSize: 15.5,
        fontWeight: FontWeight.w600,
      ),
      filled: true,
      fillColor: _inputFillColor.withValues(alpha: 0.88),
      prefixIcon: const Icon(
        Icons.circle,
        color: Colors.transparent,
        size: 0,
      ),
      prefix: Padding(
        padding: const EdgeInsets.only(right: 12),
        child: Icon(
          prefixIcon,
          color: _accentOrange,
          size: 22,
        ),
      ),
      suffixIcon: suffixIcon,
      contentPadding: const EdgeInsets.symmetric(
        horizontal: 18,
        vertical: 18,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(
          color: Colors.white.withValues(alpha: 0.16),
        ),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: const BorderSide(
          color: _accentOrange,
          width: 1.6,
        ),
      ),
    );
  }

  Widget _buildLoginLegalFooter() {
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Wrap(
        alignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 6,
        runSpacing: 2,
        children: [
          GestureDetector(
            onTap: () => _openLegalScreen(0),
            child: Text(
              'Terms & Conditions',
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.65),
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                decoration: TextDecoration.underline,
                decorationColor: _accentOrange.withValues(alpha: 0.65),
              ),
            ),
          ),
          Text(
            '•',
            style: TextStyle(
              color: _accentOrange.withValues(alpha: 0.8),
              fontSize: 12.5,
            ),
          ),
          GestureDetector(
            onTap: () => _openLegalScreen(1),
            child: Text(
              'Privacy Policy',
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.65),
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                decoration: TextDecoration.underline,
                decorationColor: _accentOrange.withValues(alpha: 0.65),
              ),
            ),
          ),
          Text(
            '•',
            style: TextStyle(
              color: _accentOrange.withValues(alpha: 0.8),
              fontSize: 12.5,
            ),
          ),
          GestureDetector(
            onTap: () => _openLegalScreen(2),
            child: Text(
              'Data & Compliance',
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.65),
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                decoration: TextDecoration.underline,
                decorationColor: _accentOrange.withValues(alpha: 0.65),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ============================================================
  // FROSTED DOUBLE-BACK EXIT PILL WIDGET
  // ============================================================

  Widget _buildBeautifulExitToast() {
    return Positioned(
      left: 24,
      right: 24,
      bottom: 26,
      child: SafeArea(
        top: false,
        child: IgnorePointer(
          ignoring: !_showExitPrompt,
          child: FadeTransition(
            opacity: _exitToastFade,
            child: SlideTransition(
              position: _exitToastSlide,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(24),
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                  child: Container(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          const Color(0xFF232732).withValues(alpha: 0.92),
                          const Color(0xFF14171F).withValues(alpha: 0.96),
                        ],
                      ),
                      borderRadius: BorderRadius.circular(24),
                      border: Border.all(
                        color: _accentOrange.withValues(alpha: 0.65),
                        width: 1.3,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: _accentOrange.withValues(alpha: 0.22),
                          blurRadius: 20,
                          spreadRadius: 1,
                          offset: const Offset(0, 6),
                        ),
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.55),
                          blurRadius: 16,
                          offset: const Offset(0, 8),
                        ),
                      ],
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 12,
                          ),
                          child: Row(
                            children: [
                              Container(
                                width: 38,
                                height: 38,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: _accentOrange.withValues(alpha: 0.16),
                                  border: Border.all(
                                    color:
                                        _accentOrange.withValues(alpha: 0.55),
                                  ),
                                ),
                                child: const Icon(
                                  Icons.directions_bus_filled_rounded,
                                  color: _accentOrange,
                                  size: 20,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text(
                                      'Press back again to exit',
                                      style: TextStyle(
                                        color: Colors.white,
                                        fontSize: 15,
                                        fontWeight: FontWeight.bold,
                                        letterSpacing: 0.2,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      'Closing GeoJeep Transit Tracker',
                                      style: TextStyle(
                                        color: Colors.white
                                            .withValues(alpha: 0.65),
                                        fontSize: 12.5,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 5,
                                ),
                                decoration: BoxDecoration(
                                  color: _accentOrange.withValues(alpha: 0.15),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color:
                                        _accentOrange.withValues(alpha: 0.45),
                                  ),
                                ),
                                child: const Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.keyboard_return_rounded,
                                      color: _accentOrange,
                                      size: 15,
                                    ),
                                    SizedBox(width: 4),
                                    Text(
                                      'EXIT',
                                      style: TextStyle(
                                        color: _accentOrange,
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.bold,
                                        letterSpacing: 0.8,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        TweenAnimationBuilder<double>(
                          key: ValueKey(_lastBackPressed),
                          tween: Tween<double>(begin: 1.0, end: 0.0),
                          duration: _exitWindow,
                          builder: (context, value, _) {
                            return Align(
                              alignment: Alignment.centerLeft,
                              child: FractionallySizedBox(
                                widthFactor: value,
                                child: Container(
                                  height: 3,
                                  decoration: const BoxDecoration(
                                    gradient: LinearGradient(
                                      colors: [
                                        _buttonOrange,
                                        _accentOrange,
                                        Color(0xFFFFCC80),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            );
                          },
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
    );
  }

  // ============================================================
  // LOGIN SCREEN UI
  // ============================================================

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (bool didPop, dynamic result) {
        if (didPop) return;
        _handleBackAttempt();
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: Scaffold(
          backgroundColor: _bgColor,
          body: Stack(
            children: [
              Positioned.fill(
                child: CustomPaint(
                  painter: _TransitMapBackgroundPainter(),
                ),
              ),

              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      center: const Alignment(0.05, -0.18),
                      radius: 0.88,
                      colors: [
                        _accentOrange.withValues(alpha: 0.14),
                        Colors.transparent,
                        _bgColor.withValues(alpha: 0.45),
                      ],
                      stops: const [0.0, 0.52, 1.0],
                    ),
                  ),
                ),
              ),

              SafeArea(
                child: Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(24, 42, 24, 20),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        // CCT + GEOJEEP + SCS LOGOS SIDE BY SIDE
                        _buildLoginLogosRow(),

                        const SizedBox(height: 22),

                        ClipRRect(
                          borderRadius: BorderRadius.circular(28),
                          child: BackdropFilter(
                            filter: ImageFilter.blur(
                              sigmaX: 7,
                              sigmaY: 7,
                            ),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 22,
                                vertical: 30,
                              ),
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [
                                    const Color(0xFF282B34)
                                        .withValues(alpha: 0.36),
                                    const Color(0xFF151820)
                                        .withValues(alpha: 0.52),
                                  ],
                                ),
                                borderRadius: BorderRadius.circular(28),
                                border: Border.all(
                                  color: _accentOrange.withValues(alpha: 0.42),
                                  width: 1.2,
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withValues(alpha: 0.30),
                                    blurRadius: 24,
                                    offset: const Offset(0, 10),
                                  ),
                                ],
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  const Text(
                                    'Welcome Back',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      fontSize: 30,
                                      fontWeight: FontWeight.bold,
                                      color: Colors.white,
                                    ),
                                  ),

                                  const SizedBox(height: 6),

                                  Text(
                                    'Sign in to track your GeoJeep',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      fontSize: 15.5,
                                      color:
                                          Colors.white.withValues(alpha: 0.78),
                                    ),
                                  ),

                                  const SizedBox(height: 28),

                                  // EMAIL
                                  TextFormField(
                                    controller: _emailController,
                                    keyboardType: TextInputType.emailAddress,
                                    textInputAction: TextInputAction.next,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 16.5,
                                    ),
                                    cursorColor: _accentOrange,
                                    decoration: _buildInputDecoration(
                                      labelText: 'Email Address',
                                      prefixIcon: Icons.mail_outline_rounded,
                                    ),
                                  ),

                                  const SizedBox(height: 16),

                                  // PASSWORD
                                  TextFormField(
                                    controller: _passwordController,
                                    obscureText: _obscurePassword,
                                    textInputAction: TextInputAction.done,
                                    onFieldSubmitted: (_) {
                                      if (!_isLoading) {
                                        _loginUser();
                                      }
                                    },
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 16.5,
                                    ),
                                    cursorColor: _accentOrange,
                                    decoration: _buildInputDecoration(
                                      labelText: 'Password',
                                      prefixIcon: Icons.lock_outline_rounded,
                                      suffixIcon: IconButton(
                                        icon: Icon(
                                          _obscurePassword
                                              ? Icons.visibility_off_outlined
                                              : Icons.visibility_outlined,
                                          color: Colors.white
                                              .withValues(alpha: 0.6),
                                          size: 22,
                                        ),
                                        onPressed: () {
                                          setState(() {
                                            _obscurePassword =
                                                !_obscurePassword;
                                          });
                                        },
                                      ),
                                    ),
                                  ),

                                  const SizedBox(height: 8),

                                  Align(
                                    alignment: Alignment.centerRight,
                                    child: TextButton(
                                      onPressed: _isSendingReset
                                          ? null
                                          : _resetPassword,
                                      child: _isSendingReset
                                          ? const SizedBox(
                                              width: 16,
                                              height: 16,
                                              child: CircularProgressIndicator(
                                                strokeWidth: 2,
                                                color: _accentOrange,
                                              ),
                                            )
                                          : const Text(
                                              'Forgot Password?',
                                              style: TextStyle(
                                                color: _accentOrange,
                                                fontSize: 14.5,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                    ),
                                  ),

                                  const SizedBox(height: 14),

                                  ElevatedButton(
                                    onPressed: _isLoading ? null : _loginUser,
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: _buttonOrange,
                                      disabledBackgroundColor:
                                          _buttonOrange.withValues(
                                        alpha: 0.45,
                                      ),
                                      foregroundColor: Colors.white,
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 17,
                                      ),
                                      shape: const StadiumBorder(),
                                      elevation: 4,
                                    ),
                                    child: const Text(
                                      'LOGIN',
                                      style: TextStyle(
                                        fontSize: 17.5,
                                        fontWeight: FontWeight.bold,
                                        letterSpacing: 1.2,
                                      ),
                                    ),
                                  ),

                                  const SizedBox(height: 22),

                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Text(
                                        "Don't have an account?",
                                        style: TextStyle(
                                          color: Colors.white
                                              .withValues(alpha: 0.78),
                                          fontSize: 15,
                                        ),
                                      ),
                                      TextButton(
                                        onPressed: () {
                                          Navigator.push(
                                            context,
                                            MaterialPageRoute(
                                              builder: (context) =>
                                                  const SignupScreen(),
                                            ),
                                          );
                                        },
                                        child: const Text(
                                          'Sign Up',
                                          style: TextStyle(
                                            fontSize: 15.5,
                                            fontWeight: FontWeight.bold,
                                            color: _accentOrange,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),

                                  _buildLoginLegalFooter(),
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

              // ====================================================
              // ABOUT BUTTON - CLICK TO OPEN ABOUT PAGE
              // ====================================================

              Positioned(
                top: 5,
                right: 14,
                child: SafeArea(
                  child: Tooltip(
                    message: 'About GeoJeep',
                    child: Material(
                      color: Colors.transparent,
                      child: InkWell(
                        onTap: _openAboutGeoJeep,
                        borderRadius: BorderRadius.circular(30),
                        child: Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: const Color(0xFF171A21)
                                .withValues(alpha: 0.88),
                            border: Border.all(
                              color: _accentOrange.withValues(alpha: 0.75),
                              width: 1.3,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: _accentOrange.withValues(alpha: 0.16),
                                blurRadius: 12,
                              ),
                            ],
                          ),
                          child: const Icon(
                            Icons.info_outline_rounded,
                            color: _accentOrange,
                            size: 24,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),

              // ====================================================
              // BEAUTIFUL FROSTED GLASS EXIT PROMPT
              // ====================================================

              if (_showExitPrompt) _buildBeautifulExitToast(),

              // ====================================================
              // LOADING OVERLAY
              // ====================================================

              if (_isLoading)
                Positioned.fill(
                  child: BackdropFilter(
                    filter: ImageFilter.blur(
                      sigmaX: 8,
                      sigmaY: 8,
                    ),
                    child: Container(
                      color: _bgColor.withValues(alpha: 0.65),
                      alignment: Alignment.center,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 32,
                          vertical: 26,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFF181A22)
                              .withValues(alpha: 0.92),
                          borderRadius: BorderRadius.circular(24),
                          border: Border.all(
                            color: _accentOrange.withValues(alpha: 0.40),
                          ),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            ScaleTransition(
                              scale: _loadingPulseAnimation,
                              child: Stack(
                                alignment: Alignment.center,
                                children: [
                                  const SizedBox(
                                    width: 68,
                                    height: 68,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2.5,
                                      valueColor: AlwaysStoppedAnimation<Color>(
                                        _accentOrange,
                                      ),
                                    ),
                                  ),
                                  const Icon(
                                    Icons.directions_bus_filled_rounded,
                                    color: _accentOrange,
                                    size: 28,
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 18),
                            const Text(
                              'Signing you in...',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 16.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Connecting to GeoJeep',
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.62),
                                fontSize: 13.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

// ================================================================
// ABOUT GEOJEEP SCREEN - SAME DARK LOGIN THEME
// ================================================================

class AboutGeoJeepScreen extends StatelessWidget {
  const AboutGeoJeepScreen({super.key});

  static const Color _background = Color(0xFF0D0E12);
  static const Color _cardColor = Color(0xFF1F222A);
  static const Color _orange = Color(0xFFFF9800);

  Widget _sectionTitle(String title) {
    return Row(
      children: [
        Container(
          width: 4,
          height: 20,
          decoration: BoxDecoration(
            color: _orange,
            borderRadius: BorderRadius.circular(5),
          ),
        ),
        const SizedBox(width: 10),
        Text(
          title,
          style: const TextStyle(
            color: _orange,
            fontSize: 14.5,
            fontWeight: FontWeight.bold,
            letterSpacing: 1.5,
          ),
        ),
      ],
    );
  }

  Widget _glassCard({required Widget child}) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: BackdropFilter(
        filter: ImageFilter.blur(
          sigmaX: 8,
          sigmaY: 8,
        ),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: _cardColor.withValues(alpha: 0.85),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.10),
            ),
          ),
          child: child,
        ),
      ),
    );
  }

  Widget _developerCard({
    required String name,
    required String role,
    required IconData fallbackIcon,
    String? assetPath,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _cardColor.withValues(alpha: 0.88),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: _orange.withValues(alpha: 0.32),
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 80,
            height: 80,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              color: const Color(0xFF14171F),
              border: Border.all(
                color: _orange.withValues(alpha: 0.65),
                width: 1.6,
              ),
              boxShadow: [
                BoxShadow(
                  color: _orange.withValues(alpha: 0.14),
                  blurRadius: 12,
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16.5),
              child: assetPath != null
                  ? Image.asset(
                      assetPath,
                      fit: BoxFit.cover,
                      alignment: Alignment.topCenter,
                      errorBuilder: (_, _, _) => Icon(
                        fallbackIcon,
                        color: Colors.white,
                        size: 36,
                      ),
                    )
                  : Icon(
                      fallbackIcon,
                      color: Colors.white,
                      size: 36,
                    ),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 17.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 5),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: _orange.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: _orange.withValues(alpha: 0.35),
                    ),
                  ),
                  child: Text(
                    role,
                    style: const TextStyle(
                      color: _orange,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const Icon(
            Icons.verified_user_outlined,
            size: 20,
            color: _orange,
          ),
        ],
      ),
    );
  }

  Widget _legalTile(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String subtitle,
    required int tabIndex,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () {
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => TermsPrivacyScreen(
              requireAcceptance: false,
              initialTabIndex: tabIndex,
            ),
          ),
        );
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(9),
              decoration: BoxDecoration(
                color: _orange.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, color: _orange, size: 20),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.65),
                      fontSize: 12.5,
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.chevron_right_rounded,
              color: Colors.white.withValues(alpha: 0.6),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: _background,
        appBar: AppBar(
          backgroundColor: _background,
          elevation: 0,
          leading: IconButton(
            icon: const Icon(
              Icons.arrow_back,
              color: Colors.white,
              size: 26,
            ),
            onPressed: () => Navigator.pop(context),
          ),
          title: const Text(
            'About GeoJeep',
            style: TextStyle(
              color: Colors.white,
              fontSize: 20,
              fontWeight: FontWeight.w700,
            ),
          ),
          centerTitle: true,
        ),
        body: Stack(
          children: [
            Positioned(
              top: 50,
              right: -100,
              child: Container(
                width: 250,
                height: 250,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: _orange.withValues(alpha: 0.07),
                ),
              ),
            ),
            SafeArea(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(
                  22,
                  15,
                  22,
                  35,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _sectionTitle('OUR PROJECT'),
                    const SizedBox(height: 14),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(22),
                      child: Container(
                        height: 220,
                        width: double.infinity,
                        decoration: BoxDecoration(
                          color: _cardColor,
                          borderRadius: BorderRadius.circular(22),
                          border: Border.all(
                            color: _orange.withValues(alpha: 0.45),
                          ),
                        ),
                        child: Stack(
                          children: [
                            Positioned.fill(
                              child: CustomPaint(
                                painter: _JeepPlaceholderPainter(),
                              ),
                            ),
                            Positioned.fill(
                              child: Image.asset(
                                'assets/images/jeepney_banner.jpg',
                                fit: BoxFit.cover,
                                errorBuilder: (_, _, _) {
                                  return Center(
                                    child: Padding(
                                      padding:
                                          const EdgeInsets.only(bottom: 24),
                                      child: Image.asset(
                                        'assets/images/geojeep_logo.png',
                                        width: 135,
                                        height: 135,
                                        fit: BoxFit.contain,
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ),
                            Positioned(
                              left: 0,
                              right: 0,
                              bottom: 0,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 12,
                                ),
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    begin: Alignment.topCenter,
                                    end: Alignment.bottomCenter,
                                    colors: [
                                      Colors.transparent,
                                      Colors.black.withValues(
                                        alpha: 0.80,
                                      ),
                                    ],
                                  ),
                                ),
                                child: const Text(
                                  'GEOJEEP • TAGAYTAY TRANSIT',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.bold,
                                    letterSpacing: 1.6,
                                    fontSize: 13.5,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 30),
                    _sectionTitle('ABOUT US'),
                    const SizedBox(height: 14),
                    _glassCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Connecting Tagaytay, One Ride at a Time.',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 22,
                              fontWeight: FontWeight.bold,
                              height: 1.3,
                            ),
                          ),
                          const SizedBox(height: 14),
                          Text(
                            'GeoJeep is a near real-time GPS tracking '
                            'solution designed specifically for the '
                            'commuters and drivers of Tagaytay. It aims '
                            'to modernize the local transport system '
                            'by providing accurate ETAs, live route '
                            'monitoring, and a seamless digital '
                            'experience for the community.',
                            style: TextStyle(
                              color: Colors.white.withValues(
                                alpha: 0.78,
                              ),
                              fontSize: 15.5,
                              height: 1.75,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 30),
                    _sectionTitle('OUR MISSION'),
                    const SizedBox(height: 14),
                    _glassCard(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            padding: const EdgeInsets.all(13),
                            decoration: BoxDecoration(
                              color: _orange.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: const Icon(
                              Icons.route_rounded,
                              color: _orange,
                              size: 30,
                            ),
                          ),
                          const SizedBox(width: 15),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'Smarter Public Transportation',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 17,
                                  ),
                                ),
                                const SizedBox(height: 7),
                                Text(
                                  'To make commuting more convenient, '
                                  'accessible, and efficient through '
                                  'GPS-powered transportation technology.',
                                  style: TextStyle(
                                    color: Colors.white.withValues(
                                      alpha: 0.75,
                                    ),
                                    height: 1.6,
                                    fontSize: 14.5,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 32),
                    _sectionTitle('MEET THE DEVELOPERS'),
                    const SizedBox(height: 6),
                    Text(
                      'The people behind GeoJeep.',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.65),
                        fontSize: 14.5,
                      ),
                    ),
                    const SizedBox(height: 17),
                    _developerCard(
                      name: 'Hill Jhon Dajac',
                      role: 'Lead Developer',
                      fallbackIcon: Icons.person,
                      assetPath: 'assets/images/dev_hill.jpeg',
                    ),
                    _developerCard(
                      name: 'Jude Vista',
                      role: 'UI/UX Designer',
                      fallbackIcon: Icons.person_outline,
                      assetPath: 'assets/images/dev_jude.jpeg',
                    ),
                    _developerCard(
                      name: 'Jerome Buendia',
                      role: 'QA & Testing',
                      fallbackIcon: Icons.person,
                      assetPath: 'assets/images/dev_jerome.jpeg',
                    ),
                    _developerCard(
                      name: 'Ian Andrew Lara',
                      role: 'Backend Developer',
                      fallbackIcon: Icons.person_outline,
                      assetPath: 'assets/images/dev_ian.jpeg',
                    ),
                    const SizedBox(height: 22),
                    _sectionTitle('LEGAL & COMPLIANCE'),
                    const SizedBox(height: 14),
                    _glassCard(
                      child: Column(
                        children: [
                          _legalTile(
                            context,
                            icon: Icons.description_rounded,
                            title: 'Terms & Conditions',
                            subtitle: 'User roles, GPS disclaimer & rules',
                            tabIndex: 0,
                          ),
                          Divider(color: Colors.white.withValues(alpha: 0.10)),
                          _legalTile(
                            context,
                            icon: Icons.privacy_tip_rounded,
                            title: 'Privacy Policy',
                            subtitle: 'RA 10173 data collection & processors',
                            tabIndex: 1,
                          ),
                          Divider(color: Colors.white.withValues(alpha: 0.10)),
                          _legalTile(
                            context,
                            icon: Icons.policy_rounded,
                            title: 'Data & Compliance',
                            subtitle: 'Retention, account deletion & DPO',
                            tabIndex: 2,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 25),
                    Center(
                      child: Column(
                        children: [
                          const Icon(
                            Icons.location_on_rounded,
                            color: _orange,
                            size: 28,
                          ),
                          const SizedBox(height: 8),
                          const Text(
                            'GEOJEEP',
                            style: TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.bold,
                              fontSize: 19,
                              letterSpacing: 3,
                            ),
                          ),
                          const SizedBox(height: 5),
                          Text(
                            'Making every journey smarter.',
                            style: TextStyle(
                              color: Colors.white.withValues(
                                alpha: 0.55,
                              ),
                              fontSize: 13.5,
                            ),
                          ),
                          const SizedBox(height: 15),
                          Text(
                            '© 2026 GeoJeep. All Rights Reserved.',
                            style: TextStyle(
                              color: Colors.white.withValues(
                                alpha: 0.4,
                              ),
                              fontSize: 11.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ================================================================
// JEEP IMAGE PLACEHOLDER BACKGROUND
// ================================================================

class _JeepPlaceholderPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final backgroundPaint = Paint()..color = const Color(0xFF191D25);

    canvas.drawRect(
      Offset.zero & size,
      backgroundPaint,
    );

    final linePaint = Paint()
      ..color = const Color(0xFFFF9800).withValues(alpha: 0.08)
      ..strokeWidth = 1;

    for (double x = 0; x < size.width; x += 35) {
      canvas.drawLine(
        Offset(x, 0),
        Offset(x - 60, size.height),
        linePaint,
      );
    }

    for (double y = 0; y < size.height; y += 35) {
      canvas.drawLine(
        Offset(0, y),
        Offset(size.width, y),
        linePaint,
      );
    }

    final glowPaint = Paint()
      ..color = const Color(0xFFFF9800).withValues(alpha: 0.08)
      ..maskFilter = const MaskFilter.blur(
        BlurStyle.normal,
        35,
      );

    canvas.drawCircle(
      Offset(size.width / 2, size.height / 2),
      75,
      glowPaint,
    );
  }

  @override
  bool shouldRepaint(
    covariant CustomPainter oldDelegate,
  ) =>
      false;
}

// ================================================================
// CUSTOM GPS TRANSIT MAP BACKGROUND
// ================================================================

class _TransitMapBackgroundPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    canvas.drawRect(
      Rect.fromLTWH(0, 0, w, h),
      Paint()..color = const Color(0xFF131720),
    );

    final waterPaint = Paint()..color = const Color(0xFF0C0F15);

    // LEFT COASTLINE
    final leftBay = Path()
      ..moveTo(0, 0)
      ..lineTo(w * 0.24, 0)
      ..quadraticBezierTo(w * 0.14, h * 0.08, w * 0.22, h * 0.15)
      ..quadraticBezierTo(w * 0.28, h * 0.21, w * 0.14, h * 0.27)
      ..quadraticBezierTo(w * 0.04, h * 0.33, w * 0.18, h * 0.41)
      ..quadraticBezierTo(w * 0.26, h * 0.48, w * 0.10, h * 0.57)
      ..quadraticBezierTo(w * 0.03, h * 0.65, w * 0.15, h * 0.74)
      ..quadraticBezierTo(w * 0.22, h * 0.83, w * 0.12, h * 0.93)
      ..lineTo(w * 0.16, h)
      ..lineTo(0, h)
      ..close();

    canvas.drawPath(leftBay, waterPaint);

    // BOTTOM-RIGHT LAKE
    final bottomRightBay = Path()
      ..moveTo(w * 0.55, h)
      ..quadraticBezierTo(w * 0.60, h * 0.88, w * 0.74, h * 0.84)
      ..quadraticBezierTo(w * 0.86, h * 0.80, w * 0.84, h * 0.66)
      ..quadraticBezierTo(w * 0.82, h * 0.54, w, h * 0.48)
      ..lineTo(w, h)
      ..close();

    canvas.drawPath(bottomRightBay, waterPaint);

    // TOP-RIGHT BAY
    final topRightBay = Path()
      ..moveTo(w * 0.72, 0)
      ..lineTo(w, 0)
      ..lineTo(w, h * 0.22)
      ..quadraticBezierTo(w * 0.84, h * 0.19, w * 0.78, h * 0.11)
      ..close();

    canvas.drawPath(topRightBay, waterPaint);

    // STREET GRIDS
    _drawTiltedStreetGrid(
      canvas,
      center: Offset(w * 0.32, h * 0.06),
      width: w * 0.44,
      height: h * 0.14,
      angle: -0.18,
      cols: 6,
      rows: 4,
    );

    _drawTiltedStreetGrid(
      canvas,
      center: Offset(w * 0.78, h * 0.34),
      width: w * 0.46,
      height: h * 0.22,
      angle: 0.26,
      cols: 7,
      rows: 5,
    );

    _drawTiltedStreetGrid(
      canvas,
      center: Offset(w * 0.20, h * 0.52),
      width: w * 0.38,
      height: h * 0.24,
      angle: -0.24,
      cols: 6,
      rows: 6,
    );

    _drawTiltedStreetGrid(
      canvas,
      center: Offset(w * 0.52, h * 0.64),
      width: w * 0.42,
      height: h * 0.22,
      angle: 0.22,
      cols: 6,
      rows: 5,
    );

    _drawTiltedStreetGrid(
      canvas,
      center: Offset(w * 0.28, h * 0.84),
      width: w * 0.44,
      height: h * 0.20,
      angle: -0.20,
      cols: 7,
      rows: 5,
    );

    // MAJOR ROADS
    final roadCasing = Paint()
      ..color = const Color(0xFF0A0C10)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final roadSurface = Paint()
      ..color = const Color(0xFF2B313E)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.4
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final arteries = [
      Path()
        ..moveTo(w * 0.42, 0)
        ..quadraticBezierTo(w * 0.36, h * 0.18, w * 0.46, h * 0.34)
        ..quadraticBezierTo(w * 0.54, h * 0.48, w * 0.38, h * 0.72)
        ..lineTo(w * 0.26, h),
      Path()
        ..moveTo(w * 0.78, 0)
        ..quadraticBezierTo(w * 0.64, h * 0.22, w * 0.54, h * 0.40)
        ..quadraticBezierTo(w * 0.45, h * 0.58, w * 0.62, h * 0.82)
        ..lineTo(w * 0.56, h),
      Path()
        ..moveTo(0, h * 0.24)
        ..quadraticBezierTo(w * 0.35, h * 0.20, w * 0.68, h * 0.28)
        ..lineTo(w, h * 0.34),
      Path()
        ..moveTo(0, h * 0.46)
        ..quadraticBezierTo(w * 0.48, h * 0.42, w, h * 0.52),
      Path()
        ..moveTo(0, h * 0.70)
        ..quadraticBezierTo(w * 0.46, h * 0.66, w * 0.88, h * 0.76),
    ];

    for (final path in arteries) {
      canvas.drawPath(path, roadCasing);
      canvas.drawPath(path, roadSurface);
    }

    // ORANGE GPS ROUTE
    final routePath = Path()
      ..moveTo(w * 0.85, h * 0.27)
      ..lineTo(w * 0.75, h * 0.24)
      ..lineTo(w * 0.69, h * 0.32)
      ..lineTo(w * 0.49, h * 0.44)
      ..lineTo(w * 0.25, h * 0.43)
      ..lineTo(w * 0.35, h * 0.61)
      ..lineTo(w * 0.22, h * 0.66)
      ..lineTo(w * 0.32, h * 0.71)
      ..lineTo(w * 0.43, h * 0.67);

    final routeGlow = Paint()
      ..color = const Color(0xFFFF9800).withValues(alpha: 0.38)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 10
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8);

    final routeCore = Paint()
      ..color = const Color(0xFFFFA726).withValues(alpha: 0.92)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.8
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    canvas.drawPath(routePath, routeGlow);
    canvas.drawPath(routePath, routeCore);

    // WAYPOINTS
    final waypoints = [
      Offset(w * 0.85, h * 0.27),
      Offset(w * 0.69, h * 0.32),
      Offset(w * 0.49, h * 0.44),
      Offset(w * 0.25, h * 0.43),
      Offset(w * 0.35, h * 0.61),
      Offset(w * 0.32, h * 0.71),
      Offset(w * 0.43, h * 0.67),
    ];

    final dotGlow = Paint()
      ..color = const Color(0xFFFF9800).withValues(alpha: 0.50)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6);

    final dotCore = Paint()..color = const Color(0xFFFFCC80);

    for (final point in waypoints) {
      canvas.drawCircle(point, 7.5, dotGlow);
      canvas.drawCircle(point, 3.3, dotCore);
    }

    // LOCATION PINS
    _drawPinMarker(canvas, Offset(w * 0.75, h * 0.24));
    _drawPinMarker(canvas, Offset(w * 0.48, h * 0.37));
    _drawPinMarker(canvas, Offset(w * 0.25, h * 0.43));
  }

  void _drawTiltedStreetGrid(
    Canvas canvas, {
    required Offset center,
    required double width,
    required double height,
    required double angle,
    required int cols,
    required int rows,
  }) {
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(angle);

    final blockFill = Paint()..color = const Color(0xFF1A1F2B);

    final streetStroke = Paint()
      ..color = const Color(0xFF272D3B)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6;

    final cellW = width / cols;
    final cellH = height / rows;

    final startX = -width / 2;
    final startY = -height / 2;

    for (int r = 0; r < rows; r++) {
      for (int c = 0; c < cols; c++) {
        if ((r + c) % 4 == 3) continue;

        final rect = Rect.fromLTWH(
          startX + c * cellW + 2.5,
          startY + r * cellH + 2.5,
          cellW - 5,
          cellH - 5,
        );

        final roundedRect = RRect.fromRectAndRadius(
          rect,
          const Radius.circular(2.5),
        );

        canvas.drawRRect(roundedRect, blockFill);
        canvas.drawRRect(roundedRect, streetStroke);
      }
    }

    canvas.restore();
  }

  void _drawPinMarker(Canvas canvas, Offset tip) {
    final pinGlow = Paint()
      ..color = const Color(0xFFFF9800).withValues(alpha: 0.40)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 7);

    final pinPaint = Paint()..color = const Color(0xFFFF9800);

    final holePaint = Paint()..color = const Color(0xFF0D0E12);

    final center = Offset(tip.dx, tip.dy - 12);

    final path = Path()
      ..moveTo(tip.dx, tip.dy)
      ..quadraticBezierTo(
        tip.dx - 7.5,
        tip.dy - 7.5,
        tip.dx - 7.5,
        tip.dy - 12,
      )
      ..arcToPoint(
        Offset(tip.dx + 7.5, tip.dy - 12),
        radius: const Radius.circular(7.5),
        clockwise: true,
      )
      ..quadraticBezierTo(
        tip.dx + 7.5,
        tip.dy - 7.5,
        tip.dx,
        tip.dy,
      )
      ..close();

    canvas.drawCircle(center, 10, pinGlow);
    canvas.drawPath(path, pinPaint);
    canvas.drawCircle(center, 2.8, holePaint);
  }

  @override
  bool shouldRepaint(
    covariant CustomPainter oldDelegate,
  ) {
    return false;
  }
}