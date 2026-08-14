import 'package:firebase_auth/firebase_auth.dart' as fb;
import 'package:flutter/foundation.dart';
import 'crypto_service.dart';
import 'firestore_service.dart';

/// Wraps firebase_auth phone sign-in and, on first sign-in, bootstraps this
/// device's Signal identity + publishes its public prekey bundle so friends
/// can add this user even while they're offline.
///
/// Firebase here is authentication + directory only. It never sees a
/// private key or a plaintext message — see crypto_service.dart and
/// firestore_service.dart for the enforcement of that boundary.
class AuthService extends ChangeNotifier {
  final _auth = fb.FirebaseAuth.instance;

  String? _verificationId;
  fb.User? get _fbUser => _auth.currentUser;

  bool get isSignedIn => _fbUser != null;
  String? get userId => _fbUser?.uid;
  String? get displayName => _fbUser?.phoneNumber ?? _fbUser?.uid;

  AuthService() {
    _auth.authStateChanges().listen((_) => notifyListeners());
  }

  /// Step 1: triggers an SMS code to [phoneNumber] (E.164 format, e.g.
  /// "+15551234567"). On some Android devices this can auto-resolve
  /// without a code (`verificationCompleted`) — handled below.
  Future<void> sendVerificationCode(
    String phoneNumber, {
    required void Function() onCodeSent,
    required void Function(String message) onError,
  }) async {
    await _auth.verifyPhoneNumber(
      phoneNumber: phoneNumber,
      timeout: const Duration(seconds: 60),
      verificationCompleted: (credential) async {
        await _auth.signInWithCredential(credential);
        await _onSignedIn();
      },
      verificationFailed: (e) => onError(e.message ?? 'Verification failed'),
      codeSent: (verificationId, _) {
        _verificationId = verificationId;
        onCodeSent();
      },
      codeAutoRetrievalTimeout: (verificationId) {
        _verificationId = verificationId;
      },
    );
  }

  /// Step 2: completes sign-in with the SMS code the user typed.
  Future<void> confirmVerificationCode(String smsCode) async {
    final verificationId = _verificationId;
    if (verificationId == null) {
      throw StateError('Call sendVerificationCode() first.');
    }
    final credential = fb.PhoneAuthProvider.credential(
      verificationId: verificationId,
      smsCode: smsCode,
    );
    await _auth.signInWithCredential(credential);
    await _onSignedIn();
  }

  /// Bootstraps the crypto layer and publishes this device's prekey bundle
  /// so friends can start a session with this user.
  Future<void> _onSignedIn() async {
    final uid = _fbUser?.uid;
    if (uid == null) return;

    await CryptoService.instance.init();
    final bundle = await CryptoService.instance.generatePublishablePrekeyBundle(
      signedPrekeyId: 1,
      preKeyId: 1,
    );
    await FirestoreService.instance.publishPrekeyBundle(uid, bundle);
    notifyListeners();
  }

  Future<void> signOut() async {
    await _auth.signOut();
    notifyListeners();
  }
}
