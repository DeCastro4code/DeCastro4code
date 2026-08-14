import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/auth_service.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _phoneController = TextEditingController();
  final _codeController = TextEditingController();
  bool _codeSent = false;
  bool _loading = false;
  String? _error;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Icon(Icons.lock_outline, size: 64),
              const SizedBox(height: 16),
              Text('Secure Chat', style: Theme.of(context).textTheme.headlineMedium,
                  textAlign: TextAlign.center),
              const SizedBox(height: 8),
              const Text(
                'End-to-end encrypted messages and calls, only with people you add.',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 32),
              TextField(
                controller: _phoneController,
                enabled: !_codeSent,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(
                  labelText: 'Phone number (e.g. +15551234567)',
                  border: OutlineInputBorder(),
                ),
              ),
              if (_codeSent) ...[
                const SizedBox(height: 12),
                TextField(
                  controller: _codeController,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'SMS code',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(_error!, style: const TextStyle(color: Colors.redAccent)),
              ],
              const SizedBox(height: 20),
              FilledButton(
                onPressed: _loading ? null : _handleSubmit,
                child: Text(_codeSent ? 'Verify & Sign In' : 'Send Code'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _handleSubmit() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    final auth = context.read<AuthService>();

    if (!_codeSent) {
      await auth.sendVerificationCode(
        _phoneController.text.trim(),
        onCodeSent: () {
          if (!mounted) return;
          setState(() {
            _codeSent = true;
            _loading = false;
          });
        },
        onError: (message) {
          if (!mounted) return;
          setState(() {
            _error = message;
            _loading = false;
          });
        },
      );
      return;
    }

    try {
      await auth.confirmVerificationCode(_codeController.text.trim());
    } catch (e) {
      setState(() => _error = 'Invalid code: $e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }
}
