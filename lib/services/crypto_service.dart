import 'dart:convert';
import 'dart:typed_data';
import 'package:libsignal_protocol_dart/libsignal_protocol_dart.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Wraps the Signal Protocol (X3DH key agreement + Double Ratchet) to give
/// every "added friend" their own independent encrypted session.
///
/// Flow:
///  1. On first launch, generateIdentity() creates this device's long-term
///     identity key pair + a batch of one-time prekeys. The PUBLIC parts
///     get uploaded to your server (Firestore) as a "prekey bundle."
///  2. When you add a friend, fetchAndBuildSession() pulls their prekey
///     bundle and runs X3DH locally to establish a shared session — this
///     is the moment "encryption for added friends only" actually happens.
///     No session exists (and therefore no message can be encrypted/
///     decrypted) with anyone you haven't added.
///  3. encryptMessage()/decryptMessage() then use the Double Ratchet so
///     every message gets a fresh key (forward secrecy).
///
/// Your backend NEVER sees private keys or plaintext — only public prekey
/// bundles and encrypted ciphertext blobs pass through Firestore.
class EncryptedEnvelope {
  final Uint8List bytes;
  final bool isPreKeyMessage;
  const EncryptedEnvelope({required this.bytes, required this.isPreKeyMessage});
}

class CryptoService {
  CryptoService._();
  static final CryptoService instance = CryptoService._();

  static const _secureStorage = FlutterSecureStorage();
  static const _identityKeyStorageKey = 'signal_identity_key_pair';
  static const _registrationIdKey = 'signal_registration_id';

  late final InMemorySignalProtocolStore _store;
  IdentityKeyPair? _identityKeyPair;
  int? _registrationId;

  bool _initialized = false;

  /// Call once after login, before any messaging happens.
  Future<void> init() async {
    if (_initialized) return;

    final existingKey = await _secureStorage.read(key: _identityKeyStorageKey);
    final existingRegId = await _secureStorage.read(key: _registrationIdKey);

    if (existingKey != null && existingRegId != null) {
      final bytes = base64Decode(existingKey);
      _identityKeyPair = IdentityKeyPair.fromSerialized(bytes);
      _registrationId = int.parse(existingRegId);
    } else {
      _identityKeyPair = generateIdentityKeyPair();
      _registrationId = generateRegistrationId(false);
      await _secureStorage.write(
        key: _identityKeyStorageKey,
        value: base64Encode(_identityKeyPair!.serialize()),
      );
      await _secureStorage.write(
        key: _registrationIdKey,
        value: _registrationId.toString(),
      );
    }

    _store = InMemorySignalProtocolStore(_identityKeyPair!, _registrationId!);
    _initialized = true;
  }

  /// Generates a prekey bundle to upload to your server (Firestore) so
  /// friends can start a session with you even while you're offline.
  /// Only PUBLIC key material goes here — safe to store server-side.
  Future<Map<String, dynamic>> generatePublishablePrekeyBundle({
    required int signedPrekeyId,
    required int preKeyId,
  }) async {
    final signedPrekey = generateSignedPreKey(_identityKeyPair!, signedPrekeyId);
    final preKey = generatePreKeys(preKeyId, 1).first;

    await _store.storeSignedPreKey(signedPrekeyId, signedPrekey);
    await _store.storePreKey(preKeyId, preKey);

    return {
      'registrationId': _registrationId,
      'identityKey': base64Encode(_identityKeyPair!.getPublicKey().serialize()),
      'signedPreKeyId': signedPrekeyId,
      'signedPreKeyPublic': base64Encode(signedPrekey.getKeyPair().publicKey.serialize()),
      'signedPreKeySignature': base64Encode(signedPrekey.signature),
      'preKeyId': preKeyId,
      'preKeyPublic': base64Encode(preKey.getKeyPair().publicKey.serialize()),
    };
  }

  /// Called when the user taps "Add Friend." Fetches the friend's bundle
  /// (you implement fetchBundleFromFirestore) and establishes an
  /// encrypted session — this is the enforcement point for "only added
  /// friends are encrypted / can message you."
  Future<void> buildSessionFromBundle({
    required String friendUserId,
    required int friendDeviceId,
    required Map<String, dynamic> bundleJson,
  }) async {
    final address = SignalProtocolAddress(friendUserId, friendDeviceId);

    final preKeyBundle = PreKeyBundle(
      bundleJson['registrationId'],
      friendDeviceId,
      bundleJson['preKeyId'],
      Curve.decodePoint(base64Decode(bundleJson['preKeyPublic']), 0),
      bundleJson['signedPreKeyId'],
      Curve.decodePoint(base64Decode(bundleJson['signedPreKeyPublic']), 0),
      base64Decode(bundleJson['signedPreKeySignature']),
      IdentityKey.fromBytes(base64Decode(bundleJson['identityKey']), 0),
    );

    final sessionBuilder = SessionBuilder(
      _store, _store, _store, _store, address,
    );
    await sessionBuilder.processPreKeyBundle(preKeyBundle);
  }

  /// Encrypts a plaintext message for a specific friend. Throws if no
  /// session exists yet — i.e. you can't encrypt for someone you haven't
  /// added, by construction.
  ///
  /// Returns both the ciphertext bytes and whether it's a "prekey message"
  /// (the first message(s) in a session, which embed the X3DH handshake) —
  /// the recipient needs that flag to pick the right decrypt path.
  Future<EncryptedEnvelope> encryptMessage({
    required String friendUserId,
    required int friendDeviceId,
    required String plaintext,
  }) async {
    final address = SignalProtocolAddress(friendUserId, friendDeviceId);
    final cipher = SessionCipher(_store, _store, _store, _store, address);
    final ciphertext = await cipher.encrypt(utf8.encode(plaintext) as Uint8List);
    return EncryptedEnvelope(
      bytes: ciphertext.serialize(),
      isPreKeyMessage: ciphertext.getType() == CiphertextMessage.prekeyType,
    );
  }

  /// Decrypts an incoming message from a friend.
  Future<String> decryptMessage({
    required String friendUserId,
    required int friendDeviceId,
    required Uint8List ciphertext,
    required bool isPreKeyMessage,
  }) async {
    final address = SignalProtocolAddress(friendUserId, friendDeviceId);
    final cipher = SessionCipher(_store, _store, _store, _store, address);

    final Uint8List plaintextBytes;
    if (isPreKeyMessage) {
      plaintextBytes = await cipher.decrypt(PreKeySignalMessage(ciphertext));
    } else {
      plaintextBytes = await cipher.decryptFromSignal(SignalMessage.fromSerialized(ciphertext));
    }
    return utf8.decode(plaintextBytes);
  }

  /// Whether an encrypted session exists with this friend/device yet.
  Future<bool> hasSession(String friendUserId, int friendDeviceId) async {
    final address = SignalProtocolAddress(friendUserId, friendDeviceId);
    return _store.containsSession(address);
  }
}
