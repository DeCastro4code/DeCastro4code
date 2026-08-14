class Contact {
  final String userId;
  final String displayName;
  final bool sessionEstablished; // true once Signal session is built

  const Contact({
    required this.userId,
    required this.displayName,
    this.sessionEstablished = false,
  });
}

class ChatMessage {
  final String id;
  final String senderId;
  final String plaintext; // decrypted, in-memory / local DB only
  final DateTime sentAt;
  final bool isMine;

  const ChatMessage({
    required this.id,
    required this.senderId,
    required this.plaintext,
    required this.sentAt,
    required this.isMine,
  });
}
