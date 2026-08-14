import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'services/security_service.dart';
import 'services/auth_service.dart';
import 'services/crypto_service.dart';
import 'screens/login_screen.dart';
import 'screens/contacts_screen.dart';

/// Entry point.
///
/// NOTE: firebase_core's Firebase.initializeApp() is intentionally left
/// commented out here — wire in your own firebase_options.dart
/// (generated via `flutterfire configure`) before running.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);

  // Apply screenshot/recording protection globally, as early as possible,
  // so no screen is ever rendered unprotected.
  await SecurityService.instance.enableGlobalProtection();

  runApp(const SecureChatApp());
}

class SecureChatApp extends StatelessWidget {
  const SecureChatApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => AuthService()),
      ],
      child: MaterialApp(
        title: 'Secure Chat',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          colorSchemeSeed: const Color(0xFF1F6FEB),
          useMaterial3: true,
          brightness: Brightness.dark,
        ),
        home: const AuthGate(),
      ),
    );
  }
}

/// Routes to login or the contact list depending on auth state.
///
/// On a cold start with an already-restored Firebase session, AuthService
/// never runs its interactive sign-in flow — so CryptoService (Signal
/// identity + sessions) needs its own init here, not just after sign-in.
class AuthGate extends StatefulWidget {
  const AuthGate({super.key});

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  Future<void>? _cryptoInit;
  String? _initializedForUserId;

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthService>();

    if (!auth.isSignedIn) return const LoginScreen();

    if (_initializedForUserId != auth.userId) {
      _initializedForUserId = auth.userId;
      _cryptoInit = CryptoService.instance.init();
    }

    return FutureBuilder<void>(
      future: _cryptoInit,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Scaffold(body: Center(child: CircularProgressIndicator()));
        }
        return const ContactsScreen();
      },
    );
  }
}
