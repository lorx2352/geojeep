import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:geojeep/login_screen.dart';
import 'package:geojeep/admin_dashboard.dart';
import 'package:geojeep/driver_screen.dart';
import 'package:geojeep/commuter_screen.dart';
import 'package:geojeep/operator_dashboard_screen.dart';

class AuthGate extends StatefulWidget {
  const AuthGate({super.key});

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  static const Color _bgObsidian = Color(0xFF0F1216);
  static const Color _cardSurface = Color(0xFF161A22);
  static const Color _accentAmber = Color(0xFFD97724);
  static const Color _glowGold = Color(0xFFFBBF24);
  static const Color _textPrimary = Color(0xFFF8FAFC);
  static const Color _textSecondary = Color(0xFFE2E8F0);

  final _supabase = Supabase.instance.client;

  @override
  void initState() {
    super.initState();
    _checkSavedSession();
  }

  void _goToLogin() {
    if (!mounted) return;
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(builder: (context) => const LoginScreen()),
    );
  }

  Future<void> _checkSavedSession() async {
    await Future.delayed(const Duration(milliseconds: 450));
    if (!mounted) return;

    final session = _supabase.auth.currentSession;
    final user = _supabase.auth.currentUser;

    if (session == null || user == null) {
      _goToLogin();
      return;
    }

    try {
      final userData = await _supabase
          .from('users')
          .select('role, account_status')
          .eq('id', user.id)
          .maybeSingle();

      if (!mounted) return;

      if (userData == null) {
        // Profile deleted (e.g., driver removed by operator) — clear stale session
        await _supabase.auth.signOut();
        _goToLogin();
        return;
      }

      final String userRole =
          userData['role']?.toString().trim().toLowerCase() ?? 'commuter';
      final String accountStatus =
          userData['account_status']?.toString().trim().toLowerCase() ??
              'approved';

      // Block pending, suspended, or inactive accounts
      if (accountStatus == 'pending') {
        _showStatusHoldScreen(
          icon: Icons.pending_actions_rounded,
          title: 'Account Under Review',
          message:
              'Your registration and compliance documents are awaiting Administrator verification.',
        );
        return;
      }

      if (accountStatus == 'suspended' || accountStatus == 'inactive') {
        _showStatusHoldScreen(
          icon: Icons.block_rounded,
          title: 'Account ${accountStatus[0].toUpperCase()}${accountStatus.substring(1)}',
          message:
              'Your account is currently $accountStatus. Please contact your fleet operator or administrator.',
        );
        return;
      }

      Widget targetScreen;
      if (userRole == 'admin' ||
          user.email?.trim().toLowerCase() == 'admin@geojeep.com') {
        targetScreen = const AdminDashboardScreen();
      } else if (userRole == 'operator') {
        targetScreen = const OperatorDashboardScreen();
      } else if (userRole == 'driver') {
        targetScreen = DriverScreen(driverId: user.id);
      } else {
        targetScreen = const CommuterScreen();
      }

      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (context) => targetScreen),
      );
    } catch (e) {
      debugPrint('AuthGate Error: $e');
      _goToLogin();
    }
  }

  void _showStatusHoldScreen({
    required IconData icon,
    required String title,
    required String message,
  }) {
    if (!mounted) return;
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
        builder: (ctx) => Scaffold(
          backgroundColor: _bgObsidian,
          body: Center(
            child: Padding(
              padding: const EdgeInsets.all(28.0),
              child: Container(
                padding: const EdgeInsets.all(28),
                decoration: BoxDecoration(
                  color: _cardSurface,
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(
                    color: _accentAmber.withValues(alpha: 0.65),
                    width: 1.5,
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 76, color: _glowGold),
                    const SizedBox(height: 18),
                    Text(
                      title,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        color: _textPrimary,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      message,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 15,
                        color: _textSecondary,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 28),
                    SizedBox(
                      width: double.infinity,
                      height: 50,
                      child: ElevatedButton(
                        onPressed: () async {
                          await _supabase.auth.signOut();
                          if (ctx.mounted) {
                            Navigator.pushReplacement(
                              ctx,
                              MaterialPageRoute(
                                  builder: (_) => const LoginScreen()),
                            );
                          }
                        },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: _accentAmber,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        child: const Text(
                          'Back to Login',
                          style: TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w800,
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
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      backgroundColor: _bgObsidian,
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.directions_bus_filled_rounded,
                size: 80, color: _glowGold),
            SizedBox(height: 20),
            CircularProgressIndicator(color: _accentAmber, strokeWidth: 3.5),
          ],
        ),
      ),
    );
  }
}