import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/models.dart';
import '../services/auth_service.dart';
import '../services/firestore_service.dart';
import 'chat_screen.dart';
import 'add_friend_screen.dart';
import 'call_screen.dart';

class ContactsScreen extends StatefulWidget {
  const ContactsScreen({super.key});

  @override
  State<ContactsScreen> createState() => _ContactsScreenState();
}

class _ContactsScreenState extends State<ContactsScreen> {
  final Set<String> _handledCallIds = {};
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _incomingCallsSub;
  String? _subscribedUserId;

  void _ensureIncomingCallListener(String myUserId) {
    if (_subscribedUserId == myUserId) return;
    _subscribedUserId = myUserId;
    _incomingCallsSub?.cancel();
    // Listen for incoming calls app-wide (not just while a chat is open) so
    // a call rings even if the callee is sitting on the contact list.
    _incomingCallsSub =
        FirestoreService.instance.incomingCallsStream(myUserId).listen((snap) {
      for (final doc in snap.docs) {
        if (_handledCallIds.contains(doc.id)) continue;
        _handledCallIds.add(doc.id);
        final data = doc.data();
        _showIncomingCallDialog(
          callId: doc.id,
          callerId: data['callerId'] as String,
          video: data['video'] as bool? ?? false,
        );
      }
    });
  }

  @override
  void dispose() {
    _incomingCallsSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthService>();
    final myUserId = auth.userId!;
    _ensureIncomingCallListener(myUserId);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Chats'),
        actions: [
          IconButton(
            icon: const Icon(Icons.person_add_alt),
            tooltip: 'Add friend',
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const AddFriendScreen()),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.logout),
            tooltip: 'Sign out',
            onPressed: () => auth.signOut(),
          ),
        ],
      ),
      body: StreamBuilder<List<Map<String, dynamic>>>(
        stream: FirestoreService.instance.contactsStream(myUserId),
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          final contacts = (snapshot.data ?? [])
              .map((c) => Contact(
                    userId: c['userId'] as String,
                    displayName: c['displayName'] as String? ?? c['userId'] as String,
                    sessionEstablished: true,
                  ))
              .toList();

          if (contacts.isEmpty) return const _EmptyState();

          return ListView.builder(
            itemCount: contacts.length,
            itemBuilder: (context, i) {
              final contact = contacts[i];
              return ListTile(
                leading: CircleAvatar(child: Text(contact.displayName[0].toUpperCase())),
                title: Text(contact.displayName),
                subtitle: const Text('Encrypted'),
                trailing: const Icon(Icons.lock, size: 16),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => ChatScreen(contact: contact)),
                ),
              );
            },
          );
        },
      ),
    );
  }

  void _showIncomingCallDialog({
    required String callId,
    required String callerId,
    required bool video,
  }) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: Text(video ? 'Incoming video call' : 'Incoming call'),
        content: Text('$callerId is calling…'),
        actions: [
          TextButton(
            onPressed: () {
              FirestoreService.instance.endCall(callId);
              Navigator.of(dialogContext).pop();
            },
            child: const Text('Decline'),
          ),
          FilledButton(
            onPressed: () {
              Navigator.of(dialogContext).pop();
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => CallScreen(
                    contact: Contact(userId: callerId, displayName: callerId, sessionEstablished: true),
                    video: video,
                    incomingCallId: callId,
                  ),
                ),
              );
            },
            child: const Text('Answer'),
          ),
        ],
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: Padding(
        padding: EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.chat_bubble_outline, size: 48, color: Colors.grey),
            SizedBox(height: 12),
            Text(
              'No chats yet. Add a friend to start an encrypted conversation.',
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}
