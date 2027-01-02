import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/flashcard.dart';
import 'cloud_sync_service.dart';
import 'local_storage_scope.dart';

/// Persists generated flashcards and mastery progress per PDF document.
class FlashcardsStorageService {
  static String _cardsKey(String documentId) =>
      LocalStorageScope.scopedKey('flashcards_$documentId');

  static Future<List<Flashcard>> getFlashcards(String documentId) async {
    final preferences = await SharedPreferences.getInstance();
    final raw = preferences.getString(_cardsKey(documentId));
    if (raw == null || raw.isEmpty) return [];

    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(
            (item) => Flashcard.fromJson(
              item,
              fallbackDocumentId: documentId,
            ),
          )
          .toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> saveFlashcards(
    String documentId,
    List<Flashcard> flashcards,
  ) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(
      _cardsKey(documentId),
      jsonEncode(flashcards.map((c) => c.toJson()).toList()),
    );
    await CloudSyncService.instance.enqueueMutation(
      PendingSyncOp(
        key: 'flashcards:$documentId',
        entity: 'flashcards',
        op: 'replace_doc',
        documentId: documentId,
        payload: {
          'document_id': documentId,
          'cards': flashcards.map((c) => c.toJson()).toList(),
        },
        timestamp: DateTime.now().toUtc(),
      ),
    );
  }

  static Future<void> deleteFlashcardsForDocument(String documentId) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.remove(_cardsKey(documentId));
    await CloudSyncService.instance.enqueueMutation(
      PendingSyncOp(
        key: 'flashcards:$documentId',
        entity: 'flashcards',
        op: 'delete_by_doc',
        documentId: documentId,
        timestamp: DateTime.now().toUtc(),
      ),
    );
  }

  static Future<void> applyCloudFlashcards(
    String documentId,
    List<Flashcard> flashcards,
  ) async {
    final preferences = await SharedPreferences.getInstance();
    if (flashcards.isEmpty) {
      await preferences.remove(_cardsKey(documentId));
    } else {
      await preferences.setString(
        _cardsKey(documentId),
        jsonEncode(flashcards.map((c) => c.toJson()).toList()),
      );
    }
  }
}
