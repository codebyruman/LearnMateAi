import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/chat_message.dart';
import 'cloud_sync_service.dart';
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
    await CloudSyncService.instance.enqueueMutation(
      PendingSyncOp(
        key: 'chat_messages:$documentId',
        entity: 'chat_messages',
        op: 'upsert',
        documentId: documentId,
        payload: {
          'document_id': documentId,
          'messages': messages.map((m) => m.toJson()).toList(),
        },
        timestamp: DateTime.now().toUtc(),
      ),
    );
  }

  static Future<void> clearChatForDocument(String documentId) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.remove(_chatKey(documentId));
    await CloudSyncService.instance.enqueueMutation(
      PendingSyncOp(
        key: 'chat_messages:$documentId',
        entity: 'chat_messages',
        op: 'delete_by_doc',
        documentId: documentId,
        timestamp: DateTime.now().toUtc(),
      ),
    );
  }

  static Future<void> applyCloudMessages(
    String documentId,
    List<ChatMessage> messages,
  ) async {
    final preferences = await SharedPreferences.getInstance();
    if (messages.isEmpty) {
      await preferences.remove(_chatKey(documentId));
    } else {
      await preferences.setStringList(
        _chatKey(documentId),
        messages.map((m) => jsonEncode(m.toJson())).toList(),
      );
    }
  }
}
