import 'dart:async';
import 'dart:io';
import 'dart:ui';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'login_screen.dart';
import 'commuter_screen.dart';
import 'driver_screen.dart';
import 'terms_privacy_screen.dart';

class SignupScreen extends StatefulWidget {
  const SignupScreen({super.key});

  @override
  State<SignupScreen> createState() => _SignupScreenState();
}

class _SignupScreenState extends State<SignupScreen>
    with SingleTickerProviderStateMixin {
  // Selected role index: 0 = Commuter, 1 = Driver, 2 = Operator
  int _selectedRoleIndex = 0;
  bool _isLoading = false;
  bool _obscurePassword = true;
  bool _acceptedLegalAndPrivacy = false;

  // Pattern A Invite Lookup State
  bool _isCheckingInvite = false;
  Map<String, dynamic>? _foundInvite;
  String? _inviteCheckError;

  // Common Controllers
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _emailController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();

  // Operator-Specific Controller & Images
  final TextEditingController _businessNameController = TextEditingController();
  File? _businessPermitImage;
  File? _operatorIdImage;
  final ImagePicker _picker = ImagePicker();

  late final AnimationController _loadingPulseController;
  late final Animation<double> _loadingPulseAnimation;

  // GeoJeep Dark Transit Theme Palette
  static const Color _bgColor = Color(0xFF0A0B0F);
  static const Color _inputFillColor = Color(0xFF1E2129);
  static const Color _accentOrange = Color(0xFFFF9800);
  static const Color _buttonOrange = Color(0xFFF3921F);

  @override
  void initState() {
    super.initState();
    _emailController.addListener(_onEmailChanged);

    _loadingPulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..repeat(reverse: true);

    _loadingPulseAnimation = Tween<double>(begin: 0.88, end: 1.08).animate(
      CurvedAnimation(
        parent: _loadingPulseController,
        curve: Curves.easeInOut,
      ),
    );
  }

  @override
  void dispose() {
    _emailController.removeListener(_onEmailChanged);
    _nameController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    _businessNameController.dispose();
    _loadingPulseController.dispose();
    super.dispose();
  }

  void _onEmailChanged() {
    if (_selectedRoleIndex == 1) {
      final email = _emailController.text.trim().toLowerCase();
      if (email.contains('@') && email.contains('.')) {
        _lookupDriverInvite(email);
      } else {
        if (_foundInvite != null || _inviteCheckError != null) {
          setState(() {
            _foundInvite = null;
            _inviteCheckError = null;
          });
        }
      }
    }
  }

  Future<void> _openLegalScreen(int tabIndex) async {
    final bool? agreed = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => TermsPrivacyScreen(
          requireAcceptance: true,
          initialTabIndex: tabIndex,
        ),
      ),
    );

    if (agreed == true && mounted) {
      setState(() => _acceptedLegalAndPrivacy = true);
    }
  }

  // Pattern A: Auto-fetch assigned vehicle & license from operator's invite
  Future<void> _lookupDriverInvite(String email) async {
    setState(() {
      _isCheckingInvite = true;
      _inviteCheckError = null;
    });

    try {
      final supabase = Supabase.instance.client;
      final invite = await supabase
          .from('driver_invites')
          .select('*, users!operator_id(business_name, full_name)')
          .ilike('driver_email', email)
          .maybeSingle();

      if (mounted) {
        setState(() {
          _foundInvite = invite;
          if (invite == null) {
            _inviteCheckError = "No operator assignment found for this email.";
          } else {
            if (_nameController.text.trim().isEmpty &&
                invite['driver_name'] != null) {
              _nameController.text = invite['driver_name'];
            }
          }
        });
      }
    } catch (e) {
      debugPrint("Invite lookup error: $e");
    } finally {
      if (mounted) setState(() => _isCheckingInvite = false);
    }
  }

  Future<void> _pickImage(bool isPermit) async {
    final XFile? pickedFile =
        await _picker.pickImage(source: ImageSource.gallery);
    if (pickedFile != null) {
      setState(() {
        if (isPermit) {
          _businessPermitImage = File(pickedFile.path);
        } else {
          _operatorIdImage = File(pickedFile.path);
        }
      });
    }
  }

  // ============================================================
  // STEP 1: VALIDATE, SIGN UP & TRIGGER 8-DIGIT EMAIL OTP
  // ============================================================

  Future<void> _registerUser() async {
    FocusScope.of(context).unfocus();
    final name = _nameController.text.trim();
    final email = _emailController.text.trim().toLowerCase();
    final password = _passwordController.text;

    if (!_acceptedLegalAndPrivacy) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Please agree to the Terms & Conditions, Privacy Policy, and Data & Compliance (RA 10173) to continue.',
            style: TextStyle(fontSize: 14.5),
          ),
          backgroundColor: Colors.redAccent,
        ),
      );
      return;
    }

    if (name.isEmpty || email.isEmpty || password.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Please fill in all required account fields.',
            style: TextStyle(fontSize: 15),
          ),
        ),
      );
      return;
    }

    if (password.length < 6) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Password must be at least 6 characters.',
            style: TextStyle(fontSize: 15),
          ),
        ),
      );
      return;
    }

    if (_selectedRoleIndex == 2 &&
        (_businessNameController.text.trim().isEmpty ||
            _businessPermitImage == null ||
            _operatorIdImage == null)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            "Operators must submit business name, LTFRB permit, and Operator ID Card / Driver's License.",
            style: TextStyle(fontSize: 15),
          ),
        ),
      );
      return;
    }

    setState(() => _isLoading = true);
    final supabase = Supabase.instance.client;

    try {
      bool shouldDowngradeToCommuter = false;

      // 1. DRIVER VERIFICATION GATE (Pattern A)
      if (_selectedRoleIndex == 1) {
        if (_foundInvite == null) {
          shouldDowngradeToCommuter = true;
        } else {
          final String status =
              _foundInvite?['status']?.toString().toLowerCase() ?? 'pending';

          if (status == 'pending') {
            if (mounted) {
              _showDarkNoticeDialog(
                icon: Icons.hourglass_top_rounded,
                iconColor: _accentOrange,
                title: "Invite Awaiting Confirmation",
                message:
                    "Your fleet operator assignment is still pending confirmation. Please check your email or contact your fleet operator.",
                buttonText: "OK",
              );
            }
            setState(() => _isLoading = false);
            return;
          } else if (status == 'rejected') {
            if (mounted) {
              _showDarkNoticeDialog(
                icon: Icons.cancel_outlined,
                iconColor: Colors.redAccent,
                title: "Invite Rejected",
                message:
                    "This driver registration invitation was rejected by administrator or fleet review.",
                buttonText: "OK",
              );
            }
            setState(() => _isLoading = false);
            return;
          }
        }
      }

      // 2. REGISTER AUTH USER (Sends 8-digit Confirm Signup OTP if Confirm Email is ON)
      final AuthResponse res = await supabase.auth.signUp(
        email: email,
        password: password,
      );

      final User? user = res.user;
      if (user == null) {
        throw const AuthException(
          'Failed to create authentication credentials.',
        );
      }

      // Supabase returns empty identities if the email is already registered & confirmed
      if (user.identities != null && user.identities!.isEmpty) {
        throw const AuthException(
          'An account with this email already exists. Please sign in instead.',
        );
      }

      if (!mounted) return;
      setState(() => _isLoading = false);

      // 3. IF EMAIL CONFIRMATION IS ENABLED (session == null), SHOW 8-DIGIT OTP DIALOG
      if (res.session == null) {
        _showSignupOtpDialog(
          email: email,
          name: name,
          shouldDowngradeToCommuter: shouldDowngradeToCommuter,
        );
      } else {
        // Fallback if Confirm Email is disabled in Supabase
        setState(() => _isLoading = true);
        await _completeProfileSetup(
          user: user,
          email: email,
          name: name,
          shouldDowngradeToCommuter: shouldDowngradeToCommuter,
        );
      }
    } on AuthException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Auth Error: ${e.message}',
            style: const TextStyle(fontSize: 15),
          ),
          backgroundColor: Colors.red,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Error: $e', style: const TextStyle(fontSize: 15)),
          backgroundColor: Colors.red,
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  // ============================================================
  // STEP 2: 8-DIGIT EMAIL OTP VERIFICATION MODAL
  // ============================================================

  void _showSignupOtpDialog({
    required String email,
    required String name,
    required bool shouldDowngradeToCommuter,
  }) {
    final otpCtrl = TextEditingController();
    bool isSubmitting = false;
    bool isResending = false;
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
                        Icons.mark_email_read_rounded,
                        color: _accentOrange,
                        size: 24,
                      ),
                    ),
                    const SizedBox(width: 10),
                    const Expanded(
                      child: Text(
                        'Verify Your Email',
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
                        'We sent an 8-digit verification code to:\n$email',
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.78),
                          fontSize: 14,
                          height: 1.45,
                        ),
                      ),
                      const SizedBox(height: 16),

                      // 8-DIGIT OTP INPUT
                      TextField(
                        controller: otpCtrl,
                        keyboardType: TextInputType.number,
                        maxLength: 8,
                        autofocus: true,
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
                                    await Supabase.instance.client.auth.resend(
                                      type: OtpType.signup,
                                      email: email,
                                    );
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
                      foregroundColor: const Color(0xFF141210),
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
                            if (token.length != 8) {
                              setDialogState(() => inlineError =
                                  'Please enter the 8-digit code from your email.');
                              return;
                            }

                            setDialogState(() {
                              isSubmitting = true;
                              inlineError = null;
                            });

                            try {
                              final supabase = Supabase.instance.client;

                              // Verify 8-digit Signup OTP
                              final AuthResponse verifyRes =
                                  await supabase.auth.verifyOTP(
                                email: email,
                                token: token,
                                type: OtpType.signup,
                              );

                              final verifiedUser = verifyRes.user ??
                                  supabase.auth.currentUser;

                              if (verifiedUser == null) {
                                throw const AuthException(
                                  'Verification failed. Please try again.',
                                );
                              }

                              cooldownTimer?.cancel();
                              if (ctx.mounted) Navigator.pop(ctx);

                              if (mounted) {
                                setState(() => _isLoading = true);
                              }

                              await _completeProfileSetup(
                                user: verifiedUser,
                                email: email,
                                name: name,
                                shouldDowngradeToCommuter:
                                    shouldDowngradeToCommuter,
                              );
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
                                inlineError = 'Verification failed: $e';
                              });
                            } finally {
                              if (mounted) {
                                setState(() => _isLoading = false);
                              }
                            }
                          },
                    child: isSubmitting
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.black87,
                            ),
                          )
                        : const Text(
                            'VERIFY & COMPLETE',
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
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
      });
    });
  }

  // ============================================================
  // STEP 3: POPULATE public.users, UPLOAD DOCS & ROUTE
  // ============================================================

  Future<void> _completeProfileSetup({
    required User user,
    required String email,
    required String name,
    required bool shouldDowngradeToCommuter,
  }) async {
    final supabase = Supabase.instance.client;
    final String consentTimestamp = DateTime.now().toIso8601String();

    if (_selectedRoleIndex == 2) {
      // --- OPERATOR REGISTRATION ---
      try {
        final permitPath = 'permits/${user.id}_permit.jpg';
        await supabase.storage.from('operator_documents').upload(
              permitPath,
              _businessPermitImage!,
              fileOptions: const FileOptions(upsert: true),
            );

        final idPath = 'operator_ids/${user.id}_auth_id.jpg';
        await supabase.storage.from('operator_documents').upload(
              idPath,
              _operatorIdImage!,
              fileOptions: const FileOptions(upsert: true),
            );
      } catch (storageErr) {
        debugPrint("Storage upload warning: $storageErr");
      }

      final operatorPayload = <String, dynamic>{
        'id': user.id,
        'full_name': name,
        'email': email,
        'role': 'operator',
        'account_status': 'pending',
        'business_name': _businessNameController.text.trim(),
        'agreed_legal_at': consentTimestamp,
        'created_at': consentTimestamp,
      };

      try {
        await supabase.from('users').upsert(operatorPayload);
      } catch (_) {
        operatorPayload.remove('agreed_legal_at');
        await supabase.from('users').upsert(operatorPayload);
      }

      await supabase.auth.signOut();

      if (!mounted) return;

      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => AlertDialog(
          backgroundColor: const Color(0xFF16181F),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: BorderSide(color: Colors.white.withValues(alpha: 0.12)),
          ),
          title: const Row(
            children: [
              Icon(Icons.hourglass_top_rounded, color: _accentOrange),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  "Verification Pending",
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                    fontSize: 19,
                  ),
                ),
              ),
            ],
          ),
          content: Text(
            "Your email is verified, and your operator registration and cooperative franchise documents have been submitted to the GeoJeep Admin Command Center.\n\n"
            "Please wait for an administrator to audit and approve your credentials before logging in.",
            style: TextStyle(
              fontSize: 15,
              height: 1.45,
              color: Colors.white.withValues(alpha: 0.85),
            ),
          ),
          actions: [
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: _buttonOrange,
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 10,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              onPressed: () {
                Navigator.pop(dialogContext);
                Navigator.pushAndRemoveUntil(
                  context,
                  MaterialPageRoute(
                    builder: (context) => const LoginScreen(),
                  ),
                  (route) => false,
                );
              },
              child: const Text(
                "RETURN TO LOGIN",
                style: TextStyle(
                  color: Colors.black87,
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
      );
      return;
    } else if (_selectedRoleIndex == 1 && !shouldDowngradeToCommuter) {
      // --- VERIFIED DRIVER REGISTRATION ---
      final operatorId = _foundInvite?['operator_id'];
      final license = _foundInvite?['license_number'] ?? '';
      final plate = _foundInvite?['jeep_plate_number'] ?? '';

      final driverPayload = <String, dynamic>{
        'id': user.id,
        'full_name': name,
        'email': email,
        'role': 'driver',
        'account_status': 'approved',
        'operator_id': operatorId,
        'license_number': license,
        'jeep_plate_number': plate,
        'agreed_legal_at': consentTimestamp,
        'created_at': consentTimestamp,
      };

      try {
        await supabase.from('users').upsert(driverPayload);
      } catch (_) {
        driverPayload.remove('agreed_legal_at');
        await supabase.from('users').upsert(driverPayload);
      }

      try {
        await supabase.from('active_driver_sessions').upsert({
          'driver_id': user.id,
          'duty_status': 'off_duty',
          'occupied_seats': 0,
          'max_capacity': 16,
          'route_code': 'alfonso_dasmarinas',
          'last_updated': consentTimestamp,
        });
      } catch (e) {
        debugPrint("active_driver_sessions seed warning: $e");
      }

      try {
        await supabase.from('driver_locations').upsert({
          'driver_id': user.id,
          'latitude': 14.1481,
          'longitude': 120.8528,
          'is_active': false,
          'route_code': 'alfonso_dasmarinas',
          'last_updated': consentTimestamp,
        });
      } catch (e) {
        debugPrint("driver_locations seed warning: $e");
      }

      if (_foundInvite != null) {
        await supabase
            .from('driver_invites')
            .update({'status': 'completed'})
            .eq('id', _foundInvite!['id']);
      }
    } else {
      // --- COMMUTER (OR UNCONFIRMED DRIVER FALLBACK) ---
      final commuterPayload = <String, dynamic>{
        'id': user.id,
        'full_name': name,
        'email': email,
        'role': 'commuter',
        'account_status': 'approved',
        'agreed_legal_at': consentTimestamp,
        'created_at': consentTimestamp,
      };

      try {
        await supabase.from('users').upsert(commuterPayload);
      } catch (_) {
        commuterPayload.remove('agreed_legal_at');
        await supabase.from('users').upsert(commuterPayload);
      }
    }

    if (!mounted) return;

    // 4. NAVIGATION ROUTING
    if (_selectedRoleIndex == 1 && shouldDowngradeToCommuter) {
      await showDialog(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => AlertDialog(
          backgroundColor: const Color(0xFF16181F),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: BorderSide(color: Colors.white.withValues(alpha: 0.12)),
          ),
          title: const Row(
            children: [
              Icon(Icons.info_outline_rounded, color: _accentOrange),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  "Not an Invited Driver",
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                    fontSize: 19,
                  ),
                ),
              ),
            ],
          ),
          content: Text(
            "Your email address was not found in any fleet operator invitation list.\n\n"
            "Your account has been registered as a Commuter. To access the Driver Console, please request an invitation from your transport operator.",
            style: TextStyle(
              fontSize: 15,
              height: 1.45,
              color: Colors.white.withValues(alpha: 0.85),
            ),
          ),
          actions: [
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: _buttonOrange,
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 10,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text(
                "PROCEED AS COMMUTER",
                style: TextStyle(
                  color: Colors.black87,
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
      );

      if (!mounted) return;
      Navigator.pushAndRemoveUntil(
        context,
        MaterialPageRoute(builder: (context) => const CommuterScreen()),
        (route) => false,
      );
      return;
    }

    Widget destination;
    if (_selectedRoleIndex == 1) {
      destination = DriverScreen(driverId: user.id);
    } else {
      destination = const CommuterScreen();
    }

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Email verified & Registration Successful!',
          style: TextStyle(fontSize: 15),
        ),
        backgroundColor: Colors.green,
      ),
    );

    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(builder: (context) => destination),
      (route) => false,
    );
  }

  void _showDarkNoticeDialog({
    required IconData icon,
    required Color iconColor,
    required String title,
    required String message,
    required String buttonText,
  }) {
    showDialog(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF16181F),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: Colors.white.withValues(alpha: 0.12)),
        ),
        title: Row(
          children: [
            Icon(icon, color: iconColor),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                title,
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  color: Colors.white,
                  fontSize: 19,
                ),
              ),
            ),
          ],
        ),
        content: Text(
          message,
          style: TextStyle(
            fontSize: 15,
            height: 1.45,
            color: Colors.white.withValues(alpha: 0.85),
          ),
        ),
        actions: [
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: _buttonOrange,
              padding: const EdgeInsets.symmetric(
                horizontal: 20,
                vertical: 10,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(
              buttonText,
              style: const TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 14.5,
                color: Colors.black87,
              ),
            ),
          ),
        ],
      ),
    );
  }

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
      fillColor: _inputFillColor.withValues(alpha: 0.82),
      prefixIcon: Icon(prefixIcon, color: _accentOrange, size: 22),
      suffixIcon: suffixIcon,
      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 18),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(15),
        borderSide: BorderSide(
          color: Colors.white.withValues(alpha: 0.16),
          width: 1.1,
        ),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(15),
        borderSide: BorderSide(
          color: _accentOrange.withValues(alpha: 0.85),
          width: 1.6,
        ),
      ),
    );
  }

  Widget _buildLegalAgreementBox() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: _inputFillColor.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: _acceptedLegalAndPrivacy
              ? _accentOrange.withValues(alpha: 0.65)
              : Colors.white.withValues(alpha: 0.14),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 24,
            height: 24,
            child: Checkbox(
              value: _acceptedLegalAndPrivacy,
              activeColor: _accentOrange,
              checkColor: const Color(0xFF141210),
              side: BorderSide(
                color: _acceptedLegalAndPrivacy
                    ? _accentOrange
                    : Colors.white.withValues(alpha: 0.5),
                width: 1.5,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(5),
              ),
              onChanged: (val) =>
                  setState(() => _acceptedLegalAndPrivacy = val ?? false),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: RichText(
              text: TextSpan(
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.78),
                  fontSize: 13,
                  height: 1.4,
                ),
                children: [
                  const TextSpan(text: 'I agree to the '),
                  TextSpan(
                    text: 'Terms & Conditions',
                    style: const TextStyle(
                      color: _accentOrange,
                      fontWeight: FontWeight.w700,
                      decoration: TextDecoration.underline,
                    ),
                    recognizer: TapGestureRecognizer()
                      ..onTap = () => _openLegalScreen(0),
                  ),
                  const TextSpan(text: ', '),
                  TextSpan(
                    text: 'Privacy Policy',
                    style: const TextStyle(
                      color: _accentOrange,
                      fontWeight: FontWeight.w700,
                      decoration: TextDecoration.underline,
                    ),
                    recognizer: TapGestureRecognizer()
                      ..onTap = () => _openLegalScreen(1),
                  ),
                  const TextSpan(text: ', and '),
                  TextSpan(
                    text: 'Data & Compliance (RA 10173)',
                    style: const TextStyle(
                      color: _accentOrange,
                      fontWeight: FontWeight.w700,
                      decoration: TextDecoration.underline,
                    ),
                    recognizer: TapGestureRecognizer()
                      ..onTap = () => _openLegalScreen(2),
                  ),
                  const TextSpan(text: '.'),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRoleCard({
    required int index,
    required String title,
    required IconData icon,
  }) {
    final bool isSelected = _selectedRoleIndex == index;

    return Expanded(
      child: GestureDetector(
        onTap: () {
          setState(() {
            _selectedRoleIndex = index;
            if (index == 1) {
              final email = _emailController.text.trim().toLowerCase();
              if (email.contains('@') && email.contains('.')) {
                _lookupDriverInvite(email);
              }
            }
          });
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
          padding: const EdgeInsets.symmetric(vertical: 13, horizontal: 6),
          decoration: BoxDecoration(
            color: isSelected
                ? const Color(0xFF282018).withValues(alpha: 0.85)
                : _inputFillColor.withValues(alpha: 0.72),
            borderRadius: BorderRadius.circular(13),
            border: Border.all(
              color: isSelected
                  ? _accentOrange
                  : Colors.white.withValues(alpha: 0.14),
              width: isSelected ? 1.5 : 1.0,
            ),
            boxShadow: isSelected
                ? [
                    BoxShadow(
                      color: _accentOrange.withValues(alpha: 0.25),
                      blurRadius: 12,
                      spreadRadius: 1,
                    ),
                  ]
                : [],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 25,
                color: isSelected
                    ? _accentOrange
                    : Colors.white.withValues(alpha: 0.55),
              ),
              const SizedBox(height: 6),
              Text(
                title,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                  color: isSelected
                      ? Colors.white
                      : Colors.white.withValues(alpha: 0.65),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _getButtonLabel() {
    switch (_selectedRoleIndex) {
      case 1:
        return 'REGISTER AS DRIVER';
      case 2:
        return 'REGISTER AS OPERATOR';
      default:
        return 'REGISTER AS COMMUTER';
    }
  }

  // Pattern A: Dark-Styled Read-Only Fleet Assignment Card
  Widget _buildLockedDriverCard() {
    final operatorData = _foundInvite?['users'] as Map<String, dynamic>?;
    final coopName = operatorData?['business_name'] ??
        operatorData?['full_name'] ??
        'Authorized Operator';
    final plate = _foundInvite?['jeep_plate_number'] ?? 'Not Assigned';
    final license = _foundInvite?['license_number'] ?? 'Not Assigned';

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _inputFillColor.withValues(alpha: 0.90),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.greenAccent.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.verified_rounded, color: Colors.greenAccent, size: 20),
              SizedBox(width: 8),
              Text(
                "Fleet Assignment Verified",
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: Colors.white,
                  fontSize: 14.5,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            "Assigned Cooperative: $coopName",
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              color: Colors.white.withValues(alpha: 0.82),
            ),
          ),
          Divider(height: 18, color: Colors.white.withValues(alpha: 0.12)),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      "Jeepney Plate",
                      style: TextStyle(
                        fontSize: 12,
                        color: Colors.white.withValues(alpha: 0.55),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      plate,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                        color: _accentOrange,
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      "Driver License",
                      style: TextStyle(
                        fontSize: 12,
                        color: Colors.white.withValues(alpha: 0.55),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      license,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                        color: _accentOrange,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildImageUploadBox({
    required String label,
    required File? imageFile,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 118,
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: _inputFillColor.withValues(alpha: 0.86),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: imageFile != null
                ? _accentOrange.withValues(alpha: 0.70)
                : Colors.white.withValues(alpha: 0.16),
            width: 1.2,
          ),
        ),
        child: imageFile != null
            ? ClipRRect(
                borderRadius: BorderRadius.circular(15),
                child: Image.file(imageFile, fit: BoxFit.cover),
              )
            : Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(
                    Icons.add_a_photo_outlined,
                    color: _accentOrange,
                    size: 26,
                  ),
                  const SizedBox(height: 7),
                  Text(
                    label,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.75),
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                    ),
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
        backgroundColor: _bgColor,
        body: Stack(
          children: [
            // 1. Vivid Carbon-Fiber & Multi-Beam Amber Speed Trails Background
            Positioned.fill(
              child: CustomPaint(
                painter: _MotionStreaksBackgroundPainter(),
              ),
            ),

            // 2. Top-Left Back Button + Centered Frosted Glass Card (No Logo)
            SafeArea(
              child: Column(
                children: [
                  // Top-Left Back Arrow Row
                  Padding(
                    padding: const EdgeInsets.only(left: 18, top: 10),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: InkWell(
                        onTap: () => Navigator.pop(context),
                        borderRadius: BorderRadius.circular(12),
                        child: Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: const Color(0xFF1D2028)
                                .withValues(alpha: 0.85),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.14),
                            ),
                          ),
                          child: Icon(
                            Icons.arrow_back_rounded,
                            color: Colors.white.withValues(alpha: 0.88),
                            size: 22,
                          ),
                        ),
                      ),
                    ),
                  ),

                  // Centered Scrollable Translucent Glass Card
                  Expanded(
                    child: Center(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 24.0,
                          vertical: 14.0,
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(26),
                          child: BackdropFilter(
                            filter: ImageFilter.blur(sigmaX: 7, sigmaY: 7),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 20.0,
                                vertical: 28.0,
                              ),
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topRight,
                                  end: Alignment.bottomLeft,
                                  colors: [
                                    const Color(0xFF2B2828)
                                        .withValues(alpha: 0.42),
                                    const Color(0xFF14161D)
                                        .withValues(alpha: 0.65),
                                  ],
                                ),
                                borderRadius: BorderRadius.circular(26),
                                border: Border.all(
                                  color: _accentOrange.withValues(alpha: 0.48),
                                  width: 1.2,
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withValues(alpha: 0.40),
                                    blurRadius: 24,
                                    offset: const Offset(0, 10),
                                  ),
                                ],
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  const Text(
                                    'Create Account',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      fontSize: 30,
                                      fontWeight: FontWeight.w800,
                                      color: Colors.white,
                                      letterSpacing: 0.2,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    'Join the GeoJeep Tagaytay transit network',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      fontSize: 15,
                                      color:
                                          Colors.white.withValues(alpha: 0.78),
                                    ),
                                  ),
                                  const SizedBox(height: 22),

                                  // 3-WAY ICON ROLE CARDS
                                  Row(
                                    children: [
                                      _buildRoleCard(
                                        index: 0,
                                        title: 'Commuter',
                                        icon: Icons.directions_walk_rounded,
                                      ),
                                      const SizedBox(width: 10),
                                      _buildRoleCard(
                                        index: 1,
                                        title: 'Driver',
                                        icon: Icons.drive_eta_rounded,
                                      ),
                                      const SizedBox(width: 10),
                                      _buildRoleCard(
                                        index: 2,
                                        title: 'Operator',
                                        icon: Icons
                                            .directions_bus_filled_outlined,
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 22),

                                  // EMAIL FIELD FIRST (for Pattern A invite auto-lookup)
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
                                  const SizedBox(height: 15),

                                  // PATTERN A: DRIVER READ-ONLY ASSIGNMENT CARD
                                  if (_selectedRoleIndex == 1) ...[
                                    if (_isCheckingInvite)
                                      Padding(
                                        padding: const EdgeInsets.symmetric(
                                          vertical: 8.0,
                                        ),
                                        child: Row(
                                          mainAxisAlignment:
                                              MainAxisAlignment.center,
                                          children: [
                                            const SizedBox(
                                              width: 18,
                                              height: 18,
                                              child: CircularProgressIndicator(
                                                strokeWidth: 2,
                                                color: _accentOrange,
                                              ),
                                            ),
                                            const SizedBox(width: 10),
                                            Text(
                                              "Verifying fleet assignment...",
                                              style: TextStyle(
                                                fontSize: 13.5,
                                                color: Colors.white
                                                    .withValues(alpha: 0.75),
                                              ),
                                            ),
                                          ],
                                        ),
                                      )
                                    else if (_foundInvite != null) ...[
                                      _buildLockedDriverCard(),
                                      const SizedBox(height: 15),
                                    ] else if (_inviteCheckError != null) ...[
                                      Container(
                                        padding: const EdgeInsets.all(13),
                                        decoration: BoxDecoration(
                                          color: _accentOrange
                                              .withValues(alpha: 0.14),
                                          borderRadius:
                                              BorderRadius.circular(14),
                                          border: Border.all(
                                            color: _accentOrange
                                                .withValues(alpha: 0.40),
                                          ),
                                        ),
                                        child: Row(
                                          children: [
                                            const Icon(
                                              Icons.warning_amber_rounded,
                                              color: _accentOrange,
                                              size: 22,
                                            ),
                                            const SizedBox(width: 10),
                                            Expanded(
                                              child: Text(
                                                _inviteCheckError!,
                                                style: TextStyle(
                                                  color: Colors.white
                                                      .withValues(alpha: 0.90),
                                                  fontSize: 13.5,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(height: 15),
                                    ],
                                  ],

                                  // FULL NAME
                                  TextFormField(
                                    controller: _nameController,
                                    textCapitalization:
                                        TextCapitalization.words,
                                    textInputAction: TextInputAction.next,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 16.5,
                                    ),
                                    cursorColor: _accentOrange,
                                    decoration: _buildInputDecoration(
                                      labelText: 'Full Name',
                                      prefixIcon: Icons.person_outline_rounded,
                                    ),
                                  ),
                                  const SizedBox(height: 15),

                                  // PASSWORD FIELD WITH VISIBILITY TOGGLE
                                  TextFormField(
                                    controller: _passwordController,
                                    obscureText: _obscurePassword,
                                    textInputAction: _selectedRoleIndex == 2
                                        ? TextInputAction.next
                                        : TextInputAction.done,
                                    onFieldSubmitted: (_) =>
                                        (_isLoading || _selectedRoleIndex == 2)
                                            ? null
                                            : _registerUser(),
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

                                  // OPERATOR FIELDS
                                  if (_selectedRoleIndex == 2) ...[
                                    const SizedBox(height: 22),
                                    Divider(
                                      color:
                                          Colors.white.withValues(alpha: 0.14),
                                    ),
                                    const SizedBox(height: 8),
                                    const Text(
                                      'Transport Cooperative Verification',
                                      style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                        color: _accentOrange,
                                        fontSize: 15,
                                      ),
                                    ),
                                    const SizedBox(height: 14),
                                    TextFormField(
                                      controller: _businessNameController,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 16.5,
                                      ),
                                      cursorColor: _accentOrange,
                                      decoration: _buildInputDecoration(
                                        labelText:
                                            'Cooperative / Company Name',
                                        prefixIcon: Icons.business_outlined,
                                      ),
                                    ),
                                    const SizedBox(height: 14),
                                    _buildImageUploadBox(
                                      label: "Upload LTFRB Franchise / Permit",
                                      imageFile: _businessPermitImage,
                                      onTap: () => _pickImage(true),
                                    ),
                                    const SizedBox(height: 14),
                                    _buildImageUploadBox(
                                      label:
                                          "Upload Operator ID Card / Driver's License",
                                      imageFile: _operatorIdImage,
                                      onTap: () => _pickImage(false),
                                    ),
                                  ],

                                  const SizedBox(height: 18),

                                  // TERMS, PRIVACY & DATA COMPLIANCE CONSENT
                                  _buildLegalAgreementBox(),

                                  const SizedBox(height: 20),

                                  // REGISTER BUTTON
                                  ElevatedButton(
                                    onPressed:
                                        _isLoading ? null : _registerUser,
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: _buttonOrange,
                                      disabledBackgroundColor:
                                          _buttonOrange.withValues(alpha: 0.45),
                                      foregroundColor: const Color(0xFF141210),
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 17,
                                      ),
                                      shape: const StadiumBorder(),
                                      elevation: 4,
                                      shadowColor:
                                          _accentOrange.withValues(alpha: 0.35),
                                    ),
                                    child: Text(
                                      _getButtonLabel(),
                                      style: const TextStyle(
                                        fontSize: 16.5,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: 0.8,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 18),

                                  // Sign In Link
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Text(
                                        'Already have an account?',
                                        style: TextStyle(
                                          color: Colors.white
                                              .withValues(alpha: 0.78),
                                          fontSize: 15,
                                        ),
                                      ),
                                      TextButton(
                                        onPressed: () => Navigator.pop(context),
                                        style: TextButton.styleFrom(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                          ),
                                        ),
                                        child: const Text(
                                          'Sign In',
                                          style: TextStyle(
                                            fontWeight: FontWeight.bold,
                                            color: _accentOrange,
                                            fontSize: 15.5,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // 4. Frosted "Creating your account..." Overlay
            if (_isLoading)
              Positioned.fill(
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 8, sigmaY: 8),
                  child: Container(
                    color: _bgColor.withValues(alpha: 0.65),
                    alignment: Alignment.center,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 32,
                        vertical: 26,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFF181A22).withValues(alpha: 0.92),
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(
                          color: _accentOrange.withValues(alpha: 0.40),
                          width: 1.3,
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
                                Container(
                                  width: 52,
                                  height: 52,
                                  decoration: BoxDecoration(
                                    color:
                                        _accentOrange.withValues(alpha: 0.14),
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Icon(
                                    Icons.directions_bus_filled_rounded,
                                    color: _accentOrange,
                                    size: 28,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 18),
                          const Text(
                            'Creating your account...',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 16.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Setting up GeoJeep profile',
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
    );
  }
}

/// High-contrast diagonal carbon-fiber architecture & multi-beam amber speed trails
class _MotionStreaksBackgroundPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    // 1. Deep Obsidian Canvas
    canvas.drawRect(
      Rect.fromLTWH(0, 0, w, h),
      Paint()..color = const Color(0xFF0A0B0F),
    );

    // 2. Layered Diagonal Architectural Panels
    final upperDarkPanel = Path()
      ..moveTo(0, 0)
      ..lineTo(w * 0.68, 0)
      ..lineTo(0, h * 0.30)
      ..close();
    canvas.drawPath(upperDarkPanel, Paint()..color = const Color(0xFF13151D));

    final midDarkPanel = Path()
      ..moveTo(w * 0.72, 0)
      ..lineTo(w, 0)
      ..lineTo(w, h * 0.42)
      ..lineTo(0, h * 0.86)
      ..lineTo(0, h * 0.34)
      ..close();
    canvas.drawPath(midDarkPanel, Paint()..color = const Color(0xFF101219));

    final lowerDarkPanel = Path()
      ..moveTo(w, h * 0.46)
      ..lineTo(w, h)
      ..lineTo(0, h)
      ..lineTo(0, h * 0.90)
      ..close();
    canvas.drawPath(lowerDarkPanel, Paint()..color = const Color(0xFF0D0F14));

    // 3. Tight Carbon-Fiber Cross-Weave Texture
    final weaveLight = Paint()
      ..color = Colors.white.withValues(alpha: 0.04)
      ..strokeWidth = 1.0;

    final weaveDark = Paint()
      ..color = Colors.black.withValues(alpha: 0.45)
      ..strokeWidth = 1.2;

    for (double i = -h; i < w + h; i += 8) {
      canvas.drawLine(
        Offset(i, 0),
        Offset(i - h * 0.62, h),
        weaveLight,
      );
      canvas.drawLine(
        Offset(i + 4, 0),
        Offset(i + 4 - h * 0.62, h),
        weaveDark,
      );
    }

    // 4. Crisp Architectural Seam Lines
    final seamGlow = Paint()
      ..color = Colors.white.withValues(alpha: 0.14)
      ..strokeWidth = 1.5;
    canvas.drawLine(Offset(w * 0.68, 0), Offset(0, h * 0.30), seamGlow);
    canvas.drawLine(Offset(w * 0.72, 0), Offset(0, h * 0.34), seamGlow);
    canvas.drawLine(Offset(w, h * 0.42), Offset(0, h * 0.86), seamGlow);

    // 5. Vivid Multi-Parallel Glowing Amber & Gold Speed Trails
    final speedTrails = [
      (
        Offset(w * 1.05, h * 0.04),
        Offset(w * 0.18, h * 0.44),
        70.0,
        const Color(0xFFFF9800),
        0.26,
        26.0
      ),
      (
        Offset(w * 1.04, h * 0.09),
        Offset(w * 0.32, h * 0.41),
        14.0,
        const Color(0xFFFFA726),
        0.48,
        7.0
      ),
      (
        Offset(w * 1.02, h * 0.14),
        Offset(w * 0.38, h * 0.42),
        6.0,
        const Color(0xFFFFCC80),
        0.72,
        3.0
      ),
      (
        Offset(w * 1.00, h * 0.19),
        Offset(w * 0.44, h * 0.44),
        10.0,
        const Color(0xFFFF9800),
        0.45,
        5.0
      ),
      (
        Offset(w * 1.04, h * 0.25),
        Offset(w * 0.50, h * 0.48),
        5.0,
        const Color(0xFFFFB74D),
        0.65,
        2.5
      ),
      (
        Offset(w * 1.02, h * 0.31),
        Offset(w * 0.56, h * 0.51),
        12.0,
        const Color(0xFFE67E22),
        0.40,
        6.0
      ),
      (
        Offset(w * 0.78, h * 0.50),
        Offset(-w * 0.06, h * 0.92),
        72.0,
        const Color(0xFFFF9800),
        0.26,
        26.0
      ),
      (
        Offset(w * 0.68, h * 0.56),
        Offset(-w * 0.02, h * 0.89),
        13.0,
        const Color(0xFFFFA726),
        0.50,
        6.5
      ),
      (
        Offset(w * 0.62, h * 0.61),
        Offset(w * 0.04, h * 0.88),
        5.5,
        const Color(0xFFFFCC80),
        0.75,
        2.5
      ),
      (
        Offset(w * 0.56, h * 0.66),
        Offset(w * 0.10, h * 0.89),
        9.0,
        const Color(0xFFFF9800),
        0.45,
        5.0
      ),
      (
        Offset(w * 0.50, h * 0.71),
        Offset(w * 0.14, h * 0.91),
        4.5,
        const Color(0xFFFFB74D),
        0.62,
        2.0
      ),
    ];

    for (final (start, end, strokeW, color, alpha, blurSigma) in speedTrails) {
      final trailPaint = Paint()
        ..shader = LinearGradient(
          begin: Alignment.topRight,
          end: Alignment.bottomLeft,
          colors: [
            color.withValues(alpha: 0.0),
            color.withValues(alpha: alpha),
            color.withValues(alpha: alpha * 0.9),
            color.withValues(alpha: 0.0),
          ],
          stops: const [0.0, 0.30, 0.72, 1.0],
        ).createShader(Rect.fromPoints(start, end))
        ..strokeWidth = strokeW
        ..strokeCap = StrokeCap.round
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, blurSigma);

      canvas.drawLine(start, end, trailPaint);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}