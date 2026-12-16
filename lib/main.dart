import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'splash_screen.dart';
import 'driver_setup_password_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await dotenv.load(fileName: '.env');

  final supabaseUrl = dotenv.env['SUPABASE_URL']?.trim() ?? '';
  final supabasePublishableKey =
      dotenv.env['SUPABASE_PUBLISHABLE_KEY']?.trim() ?? '';

  assert(
    supabaseUrl.isNotEmpty && supabasePublishableKey.isNotEmpty,
    'Missing SUPABASE_URL or SUPABASE_PUBLISHABLE_KEY in .env file.',
  );

  await Supabase.initialize(
    url: supabaseUrl,
    publishableKey: supabasePublishableKey,
  );

  runApp(const MyApp());
}

class MyApp extends StatefulWidget {
  const MyApp({super.key});

  // Flag para hindi ma-intercept ng Driver Setup ang Forgot Password OTP dialog
  static bool isOtpPasswordReset = false;

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  StreamSubscription<AuthState>? _authSubscription;

  @override
  void initState() {
    super.initState();
    _initializeAuthListener();
  }

  void _initializeAuthListener() {
    _authSubscription =
        Supabase.instance.client.auth.onAuthStateChange.listen((AuthState data) {
      if (data.event == AuthChangeEvent.passwordRecovery) {
        // Kung galing sa Forgot Password dialog sa LoginScreen, huwag i-push ang DriverSetupPasswordScreen
        if (MyApp.isOtpPasswordReset) {
          debugPrint("🔑 In-app OTP password recovery handled by LoginScreen.");
          return;
        }

        debugPrint("🎯 Driver email invite link intercepted successfully!");
        _navigatorKey.currentState?.pushAndRemoveUntil(
          MaterialPageRoute(
              builder: (context) => const DriverSetupPasswordScreen()),
          (route) => false,
        );
      }
    });
  }

  @override
  void dispose() {
    _authSubscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'GeoJeep',
      navigatorKey: _navigatorKey,
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.orange),
        useMaterial3: true,
      ),
      home: const SplashScreen(),
    );
  }
}