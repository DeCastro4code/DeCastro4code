import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/crypto_service.dart';
import '../services/firestore_service.dart';
import '../services/auth_service.dart';

/// This is the enforcement point for "only encrypted for added friends":
/// entering someone's ID here is what fetches their public prekey bundle
/// and runs the Signal X3DH handshake, creating the session that
/// encryption/decryption depend on. No entry here = no session = the
/// crypto layer will refuse to encrypt or decrypt anything with them.
class AddFriendScreen extends StatefulWidget {
  const AddFriendScreen({super.key});

  @override
  State<AddFriendScreen> createState() => _AddFriendScreenState();
}

class _AddFriendScreenState extends State<AddFriendScreen> {
  final _idController = TextEditingController();
  bool _loading = false;
  String? _error;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Add Friend')),
      body: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Enter your friend\'s user ID (their phone sign-in UID). '
              'We\'ll fetch their public key bundle and set up an encrypted '
              'session — no message content ever touches the server.',
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _idController,
              decoration: const InputDecoration(
                labelText: 'Friend\'s user ID',
                border: OutlineInputBorder(),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!, style: const TextStyle(color: Colors.redAccent)),
            ],
            const SizedBox(height: 20),
            FilledButton(
              onPressed: _loading ? null : _addFriend,
              child: _loading
                  ? const SizedBox(
                      height: 18, width: 18,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : const Text('Add & Establish Secure Session'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _addFriend() async {
    final friendId = _idController.text.trim();
    if (friendId.isEmpty) return;

    final myUserId = context.read<AuthService>().userId;
    if (myUserId == null) return;

    if (friendId == myUserId) {
      setState(() => _error = 'You can\'t add yourself.');
      return;
    }

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final alreadyHasSession = await CryptoService.instance.hasSession(friendId, 1);
      if (!alreadyHasSession) {
        final bundleJson = await FirestoreService.instance.fetchPrekeyBundle(friendId);
        await CryptoService.instance.buildSessionFromBundle(
          friendUserId: friendId,
          friendDeviceId: 1,
          bundleJson: bundleJson,
        );
      }

      await FirestoreService.instance.addContact(myUserId, friendId, friendId);

      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      setState(() => _error = 'Could not add friend: $e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }
}
