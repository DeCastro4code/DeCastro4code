import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';
import '../models/models.dart';

/// Encrypted local persistence for chat history, so messages survive app
/// restarts without ever sitting on disk as plaintext SQLite. The database
/// passphrase itself lives in the OS keychain/keystore (via
/// flutter_secure_storage), never in code or a config file.
class LocalStore {
  LocalStore._();
  static final LocalStore instance = LocalStore._();

  static const _secureStorage = FlutterSecureStorage();
  static const _dbPassphraseKey = 'sqlcipher_db_passphrase';

  Database? _db;

  Future<Database> _open() async {
    if (_db != null) return _db!;

    var passphrase = await _secureStorage.read(key: _dbPassphraseKey);
    if (passphrase == null) {
      passphrase = _generatePassphrase();
      await _secureStorage.write(key: _dbPassphraseKey, value: passphrase);
    }

    final dir = await getApplicationDocumentsDirectory();
    final dbPath = p.join(dir.path, 'secure_chat.db');

    _db = await openDatabase(
      dbPath,
      password: passphrase,
      version: 1,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE messages (
            id TEXT PRIMARY KEY,
            chatId TEXT NOT NULL,
            senderId TEXT NOT NULL,
            plaintext TEXT NOT NULL,
            sentAt INTEGER NOT NULL,
            isMine INTEGER NOT NULL
          )
        ''');
        await db.execute('CREATE INDEX idx_messages_chat ON messages(chatId, sentAt)');
      },
    );
    return _db!;
  }

  /// 32 bytes from a CSPRNG — never derived from timestamps or object
  /// identity, which would be guessable.
  String _generatePassphrase() {
    final bytes = Uint8List.fromList(
      List<int>.generate(32, (_) => Random.secure().nextInt(256)),
    );
    return base64UrlEncode(bytes);
  }

  Future<void> saveMessage(String chatId, ChatMessage message) async {
    final db = await _open();
    await db.insert(
      'messages',
      {
        'id': message.id,
        'chatId': chatId,
        'senderId': message.senderId,
        'plaintext': message.plaintext,
        'sentAt': message.sentAt.millisecondsSinceEpoch,
        'isMine': message.isMine ? 1 : 0,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<ChatMessage>> loadMessages(String chatId) async {
    final db = await _open();
    final rows = await db.query(
      'messages',
      where: 'chatId = ?',
      whereArgs: [chatId],
      orderBy: 'sentAt ASC',
    );
    return rows
        .map((r) => ChatMessage(
              id: r['id'] as String,
              senderId: r['senderId'] as String,
              plaintext: r['plaintext'] as String,
              sentAt: DateTime.fromMillisecondsSinceEpoch(r['sentAt'] as int),
              isMine: (r['isMine'] as int) == 1,
            ))
        .toList();
  }
}
