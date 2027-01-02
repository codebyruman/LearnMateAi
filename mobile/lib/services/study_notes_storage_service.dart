import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/study_note.dart';
import 'cloud_sync_service.dart';
import 'local_storage_scope.dart';

/// Persists AI-generated study notes per PDF document in SharedPreferences.
class StudyNotesStorageService {
  static String _noteKey(String documentId) =>
      LocalStorageScope.scopedKey('study_note_$documentId');

  /// Returns the saved study note for [documentId], or null if none exists.
  static Future<StudyNote?> getNoteForDocument(String documentId) async {
    final preferences = await SharedPreferences.getInstance();
    final rawJson = preferences.getString(_noteKey(documentId));
    if (rawJson == null || rawJson.isEmpty) return null;

    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map<String, dynamic>) return null;
      return StudyNote.fromJson(decoded);
    } catch (_) {
      return null;
    }
  }

  /// Saves or overwrites the study note for its linked document.
  static Future<void> saveNote(StudyNote note) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(
      _noteKey(note.documentId),
      jsonEncode(note.toJson()),
    );
    await CloudSyncService.instance.enqueueMutation(
      PendingSyncOp(
        key: 'study_notes:${note.documentId}',
        entity: 'study_notes',
        op: 'upsert',
        documentId: note.documentId,
        payload: {
          'id': note.id,
          'document_id': note.documentId,
          'title': note.title,
          'content_markdown': note.contentMarkdown,
          'structured_summary': note.structuredSummary?.toJson(),
          'topics': note.topics.map((t) => t.toJson()).toList(),
          'created_at': note.createdAt.toUtc().toIso8601String(),
        },
        timestamp: note.updatedAt.toUtc(),
      ),
    );
  }

  /// Removes any saved study note associated with [documentId].
  static Future<void> deleteNoteForDocument(String documentId) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.remove(_noteKey(documentId));
    await CloudSyncService.instance.enqueueMutation(
      PendingSyncOp(
        key: 'study_notes:$documentId',
        entity: 'study_notes',
        op: 'delete_by_doc',
        documentId: documentId,
        timestamp: DateTime.now().toUtc(),
      ),
    );
  }

  static Future<void> applyCloudNote(StudyNote note) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(
      _noteKey(note.documentId),
      jsonEncode(note.toJson()),
    );
  }

  static Future<void> applyCloudNoteDeletion(String documentId) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.remove(_noteKey(documentId));
  }
}
