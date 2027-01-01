import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/chat_message.dart';
import 'local_storage_scope.dart';

/// Persists per-document PDF chat messages in SharedPreferences.
class ChatStorageService {
  static String _chatKey(String documentId) =>
      LocalStorageScope.scopedKey('chat_history_$documentId');

  static Future<List<ChatMessage>> getMessages(String documentId) async {
    final preferences = await SharedPreferences.getInstance();
    final rawItems = preferences.getStringList(_chatKey(documentId)) ?? [];
    final messages = <ChatMessage>[];

    for (final raw in rawItems) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          messages.add(ChatMessage.fromJson(decoded));
        }
      } catch (_) {
        // Skip malformed stored message entries.
      }
    }

    return messages;
  }

  static Future<void> saveMessages(
    String documentId,
    List<ChatMessage> messages,
  ) async {
    final preferences = await SharedPreferences.getInstance();
    final encoded = messages.map((m) => jsonEncode(m.toJson())).toList();
    await preferences.setStringList(_chatKey(documentId), encoded);
  }

  static Future<void> clearChatForDocument(String documentId) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.remove(_chatKey(documentId));
  }
}
