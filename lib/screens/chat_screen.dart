import 'dart:async';
import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/models.dart';
import '../services/auth_service.dart';
import '../services/crypto_service.dart';
import '../services/firestore_service.dart';
import '../services/local_store.dart';
import '../services/security_service.dart';
import 'call_screen.dart';

class ChatScreen extends StatefulWidget {
  final Contact contact;
  const ChatScreen({super.key, required this.contact});

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _messageController = TextEditingController();
  final List<ChatMessage> _messages = [];
  final Set<String> _seenRemoteIds = {};
  StreamSubscription? _screenshotSub;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _messagesSub;

  late final String _myUserId;
  late final String _chatId;

  @override
  void initState() {
    super.initState();
    _myUserId = context.read<AuthService>().userId!;
    _chatId = FirestoreService.chatIdFor(_myUserId, widget.contact.userId);

    _loadHistory();
    _listenForIncoming();

    // Notify the user (and optionally the peer, via a system message) if
    // someone manages to capture the screen — mainly relevant on iOS
    // where blocking isn't possible, only detection.
    _screenshotSub = SecurityService.instance.onScreenshotDetected.listen((_) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('⚠️ A screenshot was just taken in this chat')),
      );
      // TODO: optionally send an encrypted "screenshot taken" notice to
      // the peer, the way Snapchat/Signal-style apps do.
    });
  }

  Future<void> _loadHistory() async {
    final history = await LocalStore.instance.loadMessages(_chatId);
    if (!mounted) return;
    setState(() => _messages.addAll(history));
  }

  void _listenForIncoming() {
    _messagesSub = FirestoreService.instance.messagesStream(_chatId).listen((snap) async {
      for (final change in snap.docChanges) {
        if (change.type != DocumentChangeType.added) continue;
        final doc = change.doc;
        final data = doc.data();
        if (data == null) continue;
        if (_seenRemoteIds.contains(doc.id)) continue;

        final senderId = data['senderId'] as String;
        if (senderId == _myUserId) {
          _seenRemoteIds.add(doc.id);
          continue; // that's our own message, already shown optimistically
        }

        _seenRemoteIds.add(doc.id);
        final ciphertext = base64Decode(data['ciphertext'] as String);
        final isPreKeyMessage = data['isPreKeyMessage'] as bool? ?? false;

        try {
          final plaintext = await CryptoService.instance.decryptMessage(
            friendUserId: senderId,
            friendDeviceId: 1,
            ciphertext: ciphertext,
            isPreKeyMessage: isPreKeyMessage,
          );
          final message = ChatMessage(
            id: doc.id,
            senderId: senderId,
            plaintext: plaintext,
            sentAt: (data['sentAt'] as Timestamp?)?.toDate() ?? DateTime.now(),
            isMine: false,
          );
          await LocalStore.instance.saveMessage(_chatId, message);
          if (!mounted) return;
          setState(() => _messages.add(message));
        } catch (e) {
          debugPrint('Failed to decrypt incoming message: $e');
        }
      }
    });
  }

  @override
  void dispose() {
    _screenshotSub?.cancel();
    _messagesSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.contact.displayName),
        actions: [
          IconButton(
            icon: const Icon(Icons.call),
            onPressed: () => _startCall(video: false),
          ),
          IconButton(
            icon: const Icon(Icons.videocam),
            onPressed: () => _startCall(video: true),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView.builder(
              reverse: true,
              padding: const EdgeInsets.all(12),
              itemCount: _messages.length,
              itemBuilder: (context, i) {
                final msg = _messages[_messages.length - 1 - i];
                return Align(
                  alignment: msg.isMine
                      ? Alignment.centerRight
                      : Alignment.centerLeft,
                  child: Container(
                    margin: const EdgeInsets.symmetric(vertical: 4),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                      color: msg.isMine
                          ? Theme.of(context).colorScheme.primary
                          : Theme.of(context).colorScheme.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Text(msg.plaintext),
                  ),
                );
              },
            ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _messageController,
                      decoration: const InputDecoration(
                        hintText: 'Message',
                        border: OutlineInputBorder(),
                        contentPadding: EdgeInsets.symmetric(horizontal: 12),
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.send),
                    onPressed: _sendMessage,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _sendMessage() async {
    final text = _messageController.text.trim();
    if (text.isEmpty) return;
    _messageController.clear();

    final hasSession = await CryptoService.instance.hasSession(
      widget.contact.userId,
      1,
    );
    if (!hasSession) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No secure session yet — add this contact first')),
      );
      return;
    }

    final envelope = await CryptoService.instance.encryptMessage(
      friendUserId: widget.contact.userId,
      friendDeviceId: 1,
      plaintext: text,
    );

    await FirestoreService.instance.sendCiphertext(
      chatId: _chatId,
      senderId: _myUserId,
      ciphertext: envelope.bytes,
      isPreKeyMessage: envelope.isPreKeyMessage,
    );

    final message = ChatMessage(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      senderId: _myUserId,
      plaintext: text,
      sentAt: DateTime.now(),
      isMine: true,
    );
    await LocalStore.instance.saveMessage(_chatId, message);
    if (!mounted) return;
    setState(() => _messages.add(message));
  }

  void _startCall({required bool video}) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => CallScreen(contact: widget.contact, video: video),
      ),
    );
  }
}
