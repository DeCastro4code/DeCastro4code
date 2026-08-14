import 'dart:convert';
import 'dart:typed_data';
import 'package:cloud_firestore/cloud_firestore.dart';

/// Everything that touches the server goes through here, and every payload
/// that leaves this class is either:
///   - public key material (safe by design — that's how public-key crypto
///     works), or
///   - opaque ciphertext bytes the server cannot decrypt.
///
/// This class never sees a plaintext message or a private key. If you're
/// auditing "does the server see plaintext," this file is the one to read.
class FirestoreService {
  FirestoreService._();
  static final FirestoreService instance = FirestoreService._();

  final _db = FirebaseFirestore.instance;

  // ---------------------------------------------------------------------
  // Prekey bundles — published once per device, consumed once per friend
  // that adds you (a one-time prekey should be removed after use in a
  // production system to preserve forward secrecy across many senders).
  // ---------------------------------------------------------------------

  Future<void> publishPrekeyBundle(String userId, Map<String, dynamic> bundle) {
    return _db.collection('prekey_bundles').doc(userId).set(bundle);
  }

  Future<Map<String, dynamic>> fetchPrekeyBundle(String userId) async {
    final doc = await _db.collection('prekey_bundles').doc(userId).get();
    if (!doc.exists) {
      throw StateError('No prekey bundle published for "$userId" yet.');
    }
    return doc.data()!;
  }

  // ---------------------------------------------------------------------
  // Contacts — per-user list of friends you've established a session with.
  // Storing this server-side is just an address book; it carries no key
  // material or message content.
  // ---------------------------------------------------------------------

  /// Adds [friendUserId] to [myUserId]'s contact list, and vice versa, so
  /// both sides see the chat without a separate accept step. This scaffold
  /// treats the Signal session (established via X3DH in add_friend_screen)
  /// as the real trust boundary — the contact list is just UI convenience.
  /// A production app would likely want an explicit friend-request/accept
  /// flow on top of this.
  Future<void> addContact(String myUserId, String friendUserId, String displayName) {
    final batch = _db.batch();
    batch.set(
      _db.collection('users').doc(myUserId).collection('contacts').doc(friendUserId),
      {
        'userId': friendUserId,
        'displayName': displayName,
        'addedAt': FieldValue.serverTimestamp(),
      },
    );
    batch.set(
      _db.collection('users').doc(friendUserId).collection('contacts').doc(myUserId),
      {
        'userId': myUserId,
        'displayName': myUserId,
        'addedAt': FieldValue.serverTimestamp(),
      },
      SetOptions(merge: true),
    );
    return batch.commit();
  }

  Stream<List<Map<String, dynamic>>> contactsStream(String myUserId) {
    return _db
        .collection('users')
        .doc(myUserId)
        .collection('contacts')
        .orderBy('addedAt', descending: true)
        .snapshots()
        .map((snap) => snap.docs.map((d) => d.data()).toList());
  }

  // ---------------------------------------------------------------------
  // Messages — ciphertext only. `chatId` is a deterministic pairing of the
  // two user IDs so both sides read/write the same document stream.
  // ---------------------------------------------------------------------

  static String chatIdFor(String userA, String userB) {
    final ids = [userA, userB]..sort();
    return '${ids[0]}_${ids[1]}';
  }

  Future<void> sendCiphertext({
    required String chatId,
    required String senderId,
    required Uint8List ciphertext,
    required bool isPreKeyMessage,
  }) {
    return _db.collection('chats').doc(chatId).collection('messages').add({
      'senderId': senderId,
      'ciphertext': base64Encode(ciphertext),
      'isPreKeyMessage': isPreKeyMessage,
      'sentAt': FieldValue.serverTimestamp(),
    });
  }

  /// Streams new messages for a chat, oldest-first, starting from when the
  /// listener attaches (callers should keep their own "seen ids" set —
  /// see ChatScreen — to avoid double-processing on stream replay).
  Stream<QuerySnapshot<Map<String, dynamic>>> messagesStream(String chatId) {
    return _db
        .collection('chats')
        .doc(chatId)
        .collection('messages')
        .orderBy('sentAt')
        .snapshots();
  }

  // ---------------------------------------------------------------------
  // Call signaling — SDP offer/answer + ICE candidates. This is connection
  // metadata, not call content (WebRTC media itself is DTLS-SRTP encrypted
  // end-to-end regardless of what happens here).
  // ---------------------------------------------------------------------

  Future<void> sendCallOffer({
    required String calleeId,
    required String callerId,
    required String callId,
    required Map<String, dynamic> offer,
    required bool video,
  }) {
    return _db.collection('calls').doc(callId).set({
      'callerId': callerId,
      'calleeId': calleeId,
      'offer': offer,
      'video': video,
      'status': 'ringing',
      'createdAt': FieldValue.serverTimestamp(),
    });
  }

  Future<void> sendCallAnswer(String callId, Map<String, dynamic> answer) {
    return _db.collection('calls').doc(callId).update({
      'answer': answer,
      'status': 'accepted',
    });
  }

  Future<void> endCall(String callId) {
    return _db.collection('calls').doc(callId).update({'status': 'ended'});
  }

  Stream<DocumentSnapshot<Map<String, dynamic>>> callStream(String callId) {
    return _db.collection('calls').doc(callId).snapshots();
  }

  /// Incoming-call stream for the current user — anything ringing where
  /// they're the callee. Bind this once at app level (e.g. in ContactsScreen)
  /// so calls can be answered even outside an open ChatScreen.
  Stream<QuerySnapshot<Map<String, dynamic>>> incomingCallsStream(String myUserId) {
    return _db
        .collection('calls')
        .where('calleeId', isEqualTo: myUserId)
        .where('status', isEqualTo: 'ringing')
        .snapshots();
  }

  Future<void> addIceCandidate({
    required String callId,
    required String role, // 'caller' or 'callee'
    required Map<String, dynamic> candidate,
  }) {
    return _db
        .collection('calls')
        .doc(callId)
        .collection('candidates_$role')
        .add(candidate);
  }

  Stream<QuerySnapshot<Map<String, dynamic>>> iceCandidatesStream({
    required String callId,
    required String role,
  }) {
    return _db.collection('calls').doc(callId).collection('candidates_$role').snapshots();
  }
}
