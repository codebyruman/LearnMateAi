import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/study_note.dart';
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
  }

  /// Removes any saved study note associated with [documentId].
  static Future<void> deleteNoteForDocument(String documentId) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.remove(_noteKey(documentId));
  }
}
