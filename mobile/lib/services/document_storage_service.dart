
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'ai_chat_service.dart';
import 'chat_storage_service.dart';
import 'flashcards_storage_service.dart';
import 'local_storage_scope.dart';
import 'quiz_storage_service.dart';
import 'study_history_service.dart';
import 'study_notes_storage_service.dart';

/// Represents a PDF saved permanently in LearnMate AI.
class SavedDocument {
  final String id;
  final String name;
  final String path;
  final int size;

  const SavedDocument({
    required this.id,
    required this.name,
    required this.path,
    required this.size,
  });

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'path': path,
      'size': size,
    };
  }

  factory SavedDocument.fromJson(Map<String, dynamic> json) {
    return SavedDocument(
      id: json['id'] as String,
      name: json['name'] as String,
      path: json['path'] as String,
      size: json['size'] as int,
    );
  }
}

class DocumentStorageService {
  static String get _documentsKey =>
      LocalStorageScope.scopedKey('saved_documents');
  static String _bookmarksKey(String documentId) =>
      LocalStorageScope.scopedKey('bookmarks_$documentId');
  static final ValueNotifier<int> documentsVersion = ValueNotifier<int>(0);
  static final bool _scopeRegistered = _registerScopeListener();

  static bool _registerScopeListener() {
    LocalStorageScope.addScopeListener(() => documentsVersion.value++);
    return true;
  }

  /// Returns the folder where LearnMate AI stores its PDFs.
  static Future<Directory> _getDocumentsDirectory() async {
    assert(_scopeRegistered);
    final appDirectory = await getApplicationDocumentsDirectory();

    final pdfDirectory = Directory(
      '${appDirectory.path}/${LocalStorageScope.scopedDocumentsFolder()}',
    );

    if (!await pdfDirectory.exists()) {
      await pdfDirectory.create(recursive: true);
    }

    return pdfDirectory;
  }

  /// Copies a selected PDF into permanent app storage.
  static Future<SavedDocument> savePdf({
    required String sourcePath,
    required String originalName,
  }) async {
    final sourceFile = File(sourcePath);

    if (!await sourceFile.exists()) {
      throw Exception('The selected PDF file no longer exists.');
    }

    final directory = await _getDocumentsDirectory();

    final id = DateTime.now().microsecondsSinceEpoch.toString();
    final destinationPath = '${directory.path}/$id.pdf';

    final savedFile = await sourceFile.copy(destinationPath);

    final document = SavedDocument(
      id: id,
      name: originalName,
      path: savedFile.path,
      size: await savedFile.length(),
    );

    final preferences = await SharedPreferences.getInstance();

    final documents = preferences.getStringList(_documentsKey) ?? [];

    documents.add(jsonEncode(document.toJson()));

    await preferences.setStringList(_documentsKey, documents);
    documentsVersion.value++;

    return document;
  }

  /// Retrieves all PDFs saved by the student.
  static Future<List<SavedDocument>> getSavedDocuments() async {
    final preferences = await SharedPreferences.getInstance();

    final documents = preferences.getStringList(_documentsKey) ?? [];

    final savedDocuments = <SavedDocument>[];

    for (final documentJson in documents) {
      try {
        final document = SavedDocument.fromJson(
          jsonDecode(documentJson) as Map<String, dynamic>,
        );

        if (File(document.path).existsSync()) {
          savedDocuments.add(document);
        }
      } catch (_) {
        // Skip invalid saved document records.
      }
    }

    return savedDocuments;
  }

  /// Retrieves bookmarks belonging to one particular PDF.
  static Future<List<int>> getBookmarks(String documentId) async {
    final preferences = await SharedPreferences.getInstance();

    final bookmarks = preferences.getStringList(
          _bookmarksKey(documentId),
        ) ??
        [];

    final pages = bookmarks
        .map((page) => int.tryParse(page))
        .whereType<int>()
        .toList();

    pages.sort();

    return pages;
  }

  /// Adds a bookmark or removes it if it already exists.
  static Future<bool> toggleBookmark({
    required String documentId,
    required int pageNumber,
  }) async {
    final preferences = await SharedPreferences.getInstance();

    final key = _bookmarksKey(documentId);

    final bookmarks = preferences.getStringList(key) ?? [];

    final page = pageNumber.toString();

    if (bookmarks.contains(page)) {
      bookmarks.remove(page);
      await preferences.setStringList(key, bookmarks);
      return false;
    }

    bookmarks.add(page);

    await preferences.setStringList(key, bookmarks);

    return true;
  }

  /// Deletes a PDF and all its associated bookmarks, notes, chats, quizzes, flashcards, and RAG index.
  /// Returns `true` if backend RAG deletion succeeded, or `false` if offline cleanup was queued.
  static Future<bool> deleteDocument(
    String documentId, {
    Future<bool> Function(String documentId)? deleteRemoteIndex,
  }) async {
    final preferences = await SharedPreferences.getInstance();

    final documents = await getSavedDocuments();

    final document = documents.where(
      (item) => item.id == documentId,
    );

    if (document.isNotEmpty) {
      final file = File(document.first.path);

      if (file.existsSync()) {
        file.deleteSync();
      }
    }

    final storedDocuments =
        preferences.getStringList(_documentsKey) ?? [];

    storedDocuments.removeWhere((item) {
      try {
        final data = jsonDecode(item) as Map<String, dynamic>;
        return data['id'] == documentId;
      } catch (_) {
        return false;
      }
    });

    await preferences.setStringList(_documentsKey, storedDocuments);

    await preferences.remove(_bookmarksKey(documentId));

    await StudyNotesStorageService.deleteNoteForDocument(documentId);

    await ChatStorageService.clearChatForDocument(documentId);

    await QuizStorageService.deleteQuizDataForDocument(documentId);

    await FlashcardsStorageService.deleteFlashcardsForDocument(documentId);

    await StudyHistoryService.deleteActivitiesForDocument(documentId);

    final remoteDeleted = await (deleteRemoteIndex ??
        AiChatService.deleteIndexedDocument)(documentId);

    documentsVersion.value++;
    return remoteDeleted;
  }
}
