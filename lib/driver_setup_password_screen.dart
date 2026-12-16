import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'login_screen.dart'; // Make sure this path points to your login screen file

class DriverSetupPasswordScreen extends StatefulWidget {
  const DriverSetupPasswordScreen({super.key});

  @override
  State<DriverSetupPasswordScreen> createState() => _DriverSetupPasswordScreenState();
}

class _DriverSetupPasswordScreenState extends State<DriverSetupPasswordScreen> {
  final _supabase = Supabase.instance.client;
  final _formKey = GlobalKey<FormState>();
  final TextEditingController _passwordController = TextEditingController();
  bool _isSaving = false;

  Future<void> _updatePassword() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() => _isSaving = true);

    try {
      // Updates the user password in Supabase Auth backend system
      // This actions hits our database trigger to sync public.users automatically!
      await _supabase.auth.updateUser(
        UserAttributes(password: _passwordController.text.trim()),
      );

      // Sign them out immediately so they have a fresh login state
      await _supabase.auth.signOut();

      if (mounted) {
        showDialog(
          context: context,
          barrierDismissible: false,
          builder: (context) => AlertDialog(
            title: const Text('Account Activated!'),
            content: const Text('Your driver account has been initialized cleanly. Please log in with your credentials.'),
            actions: [
              TextButton(
                onPressed: () {
                  Navigator.pushAndRemoveUntil(
                    context, 
                    MaterialPageRoute(builder: (context) => const LoginScreen()), 
                    (route) => false,
                  );
                },
                child: const Text('GO TO LOGIN'),
              )
            ],
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(backgroundColor: Colors.redAccent, content: Text('Error saving password: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  void dispose() {
    _passwordController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(30.0),
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.verified_user, size: 80, color: Color(0xFF134E5E)),
                const SizedBox(height: 20),
                const Text('Activate GeoJeep Account', style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
                const SizedBox(height: 10),
                const Text('Set up your personal password below to finalize your driver tracking profile.', textAlign: TextAlign.center, style: TextStyle(color: Colors.grey)),
                const SizedBox(height: 30),
                TextFormField(
                  controller: _passwordController,
                  obscureText: true,
                  decoration: const InputDecoration(labelText: 'Create Password', prefixIcon: Icon(Icons.lock)),
                  validator: (val) => val == null || val.length < 6 ? 'Password must be at least 6 characters long' : null,
                ),
                const SizedBox(height: 30),
                SizedBox(
                  width: double.infinity,
                  height: 50,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF134E5E), foregroundColor: Colors.white),
                    onPressed: _isSaving ? null : _updatePassword,
                    child: _isSaving ? const CircularProgressIndicator(color: Colors.white) : const Text('ACTIVATE ACCOUNT'),
                  ),
                )
              ],
            ),
          ),
        ),
      ),
    );
  }
}