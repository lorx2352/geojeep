import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'login_screen.dart';
import 'commuter_screen.dart';
import 'driver_screen.dart';
import 'admin_dashboard.dart';
import 'operator_dashboard_screen.dart';

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

enum ConnectionStatus { checking, success, failed }

class _SplashScreenState extends State<SplashScreen>
    with TickerProviderStateMixin {
  late final AnimationController _entranceController;
  late final AnimationController _pulseController;

  late final Animation<double> _traceAnimation;
  late final Animation<double> _logoScaleAnimation;
  late final Animation<double> _logoFadeAnimation;
  late final Animation<double> _contentFadeAnimation;
  late final Animation<double> _pulseAnimation;

  ConnectionStatus _connectionStatus = ConnectionStatus.checking;
  String _statusMessage = 'Connecting to network...';

  @override
  void initState() {
    super.initState();

    _entranceController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    );

    _traceAnimation = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(
        parent: _entranceController,
        curve: const Interval(0.0, 0.55, curve: Curves.easeInOutCubic),
      ),
    );

    _logoScaleAnimation = Tween<double>(begin: 0.85, end: 1.0).animate(
      CurvedAnimation(
        parent: _entranceController,
        curve: const Interval(0.40, 0.85, curve: Curves.easeOutBack),
      ),
    );

    _logoFadeAnimation = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(
        parent: _entranceController,
        curve: const Interval(0.40, 0.75, curve: Curves.easeIn),
      ),
    );

    _contentFadeAnimation = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(
        parent: _entranceController,
        curve: const Interval(0.65, 1.0, curve: Curves.easeOut),
      ),
    );

    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    );

    _pulseAnimation = Tween<double>(begin: 0.35, end: 1.0).animate(
      CurvedAnimation(parent: _pulseController, curve: Curves.easeInOut),
    );

    _pulseController.repeat(reverse: true);

    _initializeSplashFlow();
  }

  Future<void> _initializeSplashFlow() async {
    setState(() {
      _connectionStatus = ConnectionStatus.checking;
      _statusMessage = 'Checking connection...';
    });

    final List<dynamic> results = await Future.wait([
      _entranceController.forward(),
      _verifyInternetAccess(),
    ]);

    if (!mounted) return;

    final bool hasInternet = results[1] as bool;

    if (hasInternet) {
      setState(() {
        _connectionStatus = ConnectionStatus.success;
        _statusMessage = 'Ready';
      });

      await Future.delayed(const Duration(milliseconds: 600));
      if (mounted) {
        await _routeNextScreen();
      }
    } else {
      setState(() {
        _connectionStatus = ConnectionStatus.failed;
        _statusMessage = 'Unable to connect to the internet';
      });
    }
  }

  Future<bool> _verifyInternetAccess() async {
    try {
      final result = await InternetAddress.lookup('google.com')
          .timeout(const Duration(seconds: 4));
      return result.isNotEmpty && result[0].rawAddress.isNotEmpty;
    } on SocketException catch (_) {
      return false;
    } on TimeoutException catch (_) {
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Routes directly to the user's dashboard if an approved session exists,
  /// otherwise navigates straight to LoginScreen.
  Future<void> _routeNextScreen() async {
    final supabase = Supabase.instance.client;
    final currentUser = supabase.auth.currentUser;
    Widget destination = const LoginScreen();

    if (currentUser != null) {
      try {
        final userData = await supabase
            .from('users')
            .select('role, account_status')
            .eq('id', currentUser.id)
            .maybeSingle();

        final String userRole =
            userData?['role']?.toString().toLowerCase() ?? 'commuter';
        final String accountStatus =
            userData?['account_status']?.toString().toLowerCase() ?? 'approved';

        if (accountStatus == 'pending' || accountStatus == 'rejected') {
          await supabase.auth.signOut();
          destination = const LoginScreen();
        } else if (userRole == 'admin' ||
            currentUser.email == 'admin@geojeep.com') {
          destination = const AdminDashboardScreen();
        } else if (userRole == 'operator') {
          destination = const OperatorDashboardScreen();
        } else if (userRole == 'driver') {
          destination = DriverScreen(driverId: currentUser.id);
        } else {
          destination = const CommuterScreen();
        }
      } catch (e) {
        debugPrint('Session check failed: $e');
        destination = const LoginScreen();
      }
    }

    if (!mounted) return;

    Navigator.pushReplacement(
      context,
      PageRouteBuilder(
        transitionDuration: const Duration(milliseconds: 650),
        pageBuilder: (context, animation, secondaryAnimation) => destination,
        transitionsBuilder: (context, animation, secondaryAnimation, child) {
          return FadeTransition(opacity: animation, child: child);
        },
      ),
    );
  }

  @override
  void dispose() {
    _entranceController.dispose();
    _pulseController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0D0E12),
      body: Stack(
        children: [
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: Alignment.center,
                  radius: 0.9,
                  colors: [
                    Colors.orange.withValues(alpha: 0.14),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
              child: Column(
                children: [
                  // HORIZONTAL INSTITUTIONAL BANNER (ENLARGED CCT & SCS LOGOS)
                  AnimatedBuilder(
                    animation: _contentFadeAnimation,
                    builder: (context, child) {
                      return Opacity(
                        opacity: _contentFadeAnimation.value.clamp(0.0, 1.0),
                        child: child,
                      );
                    },
                    child: _buildInstitutionalHeader(),
                  ),

                  // CENTERPIECE GEOJEEP LOGO + TAGLINE
                  Expanded(
                    child: Center(
                      child: SingleChildScrollView(
                        physics: const NeverScrollableScrollPhysics(),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            AnimatedBuilder(
                              animation: _entranceController,
                              builder: (context, child) {
                                return CustomPaint(
                                  painter: LogoTracePainter(
                                    progress: _traceAnimation.value,
                                    color: const Color(0xFFFF9800),
                                  ),
                                  child: Transform.scale(
                                    scale: _logoScaleAnimation.value,
                                    child: Opacity(
                                      opacity: _logoFadeAnimation.value
                                          .clamp(0.0, 1.0),
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 20.0,
                                          vertical: 22.0,
                                        ),
                                        child: _buildBadgeLogo(
                                          'assets/images/geojeep_logo.png',
                                        ),
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                            const SizedBox(height: 22),
                            AnimatedBuilder(
                              animation: _contentFadeAnimation,
                              builder: (context, child) {
                                return Opacity(
                                  opacity: _contentFadeAnimation.value
                                      .clamp(0.0, 1.0),
                                  child: child,
                                );
                              },
                              child: const Text(
                                'Smart Mobility & Transit Solutions',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 16.5,
                                  letterSpacing: 0.8,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),

                  // BOTTOM CONNECTION STATUS
                  AnimatedBuilder(
                    animation: _contentFadeAnimation,
                    builder: (context, child) {
                      return Opacity(
                        opacity: _contentFadeAnimation.value.clamp(0.0, 1.0),
                        child: _buildStatusWidget(),
                      );
                    },
                  ),
                  const SizedBox(height: 12),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInstitutionalHeader() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      decoration: BoxDecoration(
        color: const Color(0xFF161920),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: const Color(0xFFFF9800).withValues(alpha: 0.30),
          width: 1.2,
        ),
      ),
      child: Row(
        children: [
          _buildSchoolLogo('assets/images/cct_logo.png'),
          const SizedBox(width: 8),
          const Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'CITY COLLEGE OF TAGAYTAY',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.5,
                  ),
                ),
                SizedBox(height: 4),
                Text(
                  'SCHOOL OF COMPUTER STUDIES',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Color(0xFFFFB74D),
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.4,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          _buildSchoolLogo('assets/images/scs_logo.png'),
        ],
      ),
    );
  }

  Widget _buildSchoolLogo(String assetPath) {
    return Container(
      width: 64,
      height: 64,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: const Color(0xFFFF9800).withValues(alpha: 0.35),
          width: 1.2,
        ),
      ),
      child: Image.asset(
        assetPath,
        fit: BoxFit.contain,
        errorBuilder: (context, error, stackTrace) {
          return const Icon(
            Icons.school_rounded,
            color: Color(0xFFFF9800),
            size: 32,
          );
        },
      ),
    );
  }

  Widget _buildStatusWidget() {
    if (_connectionStatus == ConnectionStatus.failed) {
      return Column(
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.wifi_off_rounded,
                  color: Colors.redAccent, size: 22),
              const SizedBox(width: 8),
              Text(
                _statusMessage,
                style: const TextStyle(
                  color: Colors.redAccent,
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          ElevatedButton.icon(
            onPressed: _initializeSplashFlow,
            icon: const Icon(Icons.refresh_rounded, size: 20),
            label: const Text(
              'Retry Connection',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
            ),
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.orange.shade700,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(22),
              ),
              elevation: 0,
            ),
          ),
        ],
      );
    }

    return AnimatedBuilder(
      animation: _pulseAnimation,
      builder: (context, child) {
        return Opacity(
          opacity: _pulseAnimation.value,
          child: Column(
            children: [
              SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(
                  strokeWidth: 2.6,
                  valueColor: AlwaysStoppedAnimation(Colors.orange.shade400),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                _statusMessage.toUpperCase(),
                style: TextStyle(
                  color: Colors.orange.shade400,
                  fontSize: 13.5,
                  letterSpacing: 1.8,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildBadgeLogo(String imagePath) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFFFF9800).withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(32),
        border: Border.all(
          color: const Color(0xFFFF9800).withValues(alpha: 0.18),
          width: 1.4,
        ),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: SizedBox(
          width: 235,
          height: 235,
          child: Image.asset(
            imagePath,
            fit: BoxFit.contain,
            errorBuilder: (context, error, stackTrace) {
              return const Center(
                child: Icon(
                  Icons.directions_bus_filled_rounded,
                  size: 88,
                  color: Colors.orange,
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class LogoTracePainter extends CustomPainter {
  final double progress;
  final Color color;

  LogoTracePainter({required this.progress, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    if (progress <= 0.0) return;

    final RRect rrect = RRect.fromRectAndRadius(
      Rect.fromLTWH(0, 0, size.width, size.height),
      const Radius.circular(34),
    );

    final Path path = Path()..addRRect(rrect);
    final Path metricPath = Path();

    for (final pathMetric in path.computeMetrics()) {
      final double extractLength = pathMetric.length * progress;
      metricPath.addPath(
        pathMetric.extractPath(0.0, extractLength),
        Offset.zero,
      );

      if (progress < 1.0) {
        final tangent = pathMetric.getTangentForOffset(extractLength);
        if (tangent != null) {
          final dotPaint = Paint()
            ..color = Colors.white
            ..maskFilter = const MaskFilter.blur(BlurStyle.solid, 4);
          canvas.drawCircle(tangent.position, 4.0, dotPaint);
        }
      }
    }

    final glowPaint = Paint()
      ..color = color.withValues(alpha: 0.35)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5.0
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6);

    final strokePaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 2.2;

    canvas.drawPath(metricPath, glowPaint);
    canvas.drawPath(metricPath, strokePaint);
  }

  @override
  bool shouldRepaint(covariant LogoTracePainter oldDelegate) {
    return oldDelegate.progress != progress || oldDelegate.color != color;
  }
}