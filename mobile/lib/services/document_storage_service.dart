import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'ai_chat_service.dart';
import 'auth_service.dart';
import 'authenticated_api_client.dart';
import 'chat_storage_service.dart';
import 'cloud_sync_service.dart';
import 'flashcards_storage_service.dart';
import 'local_storage_scope.dart';
import 'pdf_storage_service.dart';
import 'quiz_storage_service.dart';
import 'study_history_service.dart';
import 'study_notes_storage_service.dart';

/// Represents a PDF saved permanently in LearnMate AI.
class SavedDocument {
  final String id;
  final String name;
  final String path;
  final int size;
  final String? storagePath;

  const SavedDocument({
    required this.id,
    required this.name,
    required this.path,
    required this.size,
    this.storagePath,
  });

  bool get isLocallyCached {
    final file = File(path);
    return file.existsSync() && file.lengthSync() > 0;
  }

  SavedDocument copyWith({
    String? id,
    String? name,
    String? path,
    int? size,
    String? storagePath,
  }) {
    return SavedDocument(
      id: id ?? this.id,
      name: name ?? this.name,
      path: path ?? this.path,
      size: size ?? this.size,
      storagePath: storagePath ?? this.storagePath,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'path': path,
      'size': size,
      if (storagePath != null && storagePath!.isNotEmpty)
        'storagePath': storagePath,
    };
  }

  factory SavedDocument.fromJson(Map<String, dynamic> json) {
    return SavedDocument(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      path: json['path']?.toString() ?? '',
      size: (json['size'] as num?)?.toInt() ?? 0,
      storagePath: json['storagePath'] as String?,
    );
  }
}

class DocumentStorageService {
  static String get _documentsKey =>
      LocalStorageScope.scopedKey('saved_documents');
  static String _bookmarksKey(String documentId) =>
      LocalStorageScope.scopedKey('bookmarks_$documentId');
  /// Returns `true` when [candidate] is blank, a generic placeholder, or the
  /// synthetic storage object filename (`<documentId>.pdf`).
  static bool isSyntheticDocumentFilename(
    String? candidate, {
    required String documentId,
  }) {
    final trimmed = candidate?.trim() ?? '';
    if (trimmed.isEmpty) return true;
    final lower = trimmed.toLowerCase();
    if (lower == 'document.pdf' ||
        lower == 'untitled.pdf' ||
        lower == 'untitled pdf') {
      return true;
    }
    final cleanDocId = documentId.trim().toLowerCase();
    if (cleanDocId.isNotEmpty &&
        (lower == cleanDocId || lower == '$cleanDocId.pdf')) {
      return true;
    }
    return false;
  }

  static final RegExp _numericPdfPattern = RegExp(r'^\d{6,}\.pdf$');

  /// Picks the best display filename from [candidates] without inventing one.
  /// Prefers real user-supplied names over synthetic `<documentId>.pdf` /
  /// timestamp-only filenames, falling back to `<documentId>.pdf` only when
  /// no non-synthetic name exists anywhere.
  static String resolveBestDocumentFilename({
    required String documentId,
    required Iterable<String?> candidates,
  }) {
    String? fallbackCandidate;
    for (final raw in candidates) {
      final cleaned = raw?.trim() ?? '';
      if (cleaned.isEmpty) continue;
      if (isSyntheticDocumentFilename(cleaned, documentId: documentId)) {
        fallbackCandidate ??=
            cleaned.toLowerCase() == '$documentId.pdf'.toLowerCase()
                ? '$documentId.pdf'
                : null;
        continue;
      }
      if (!_numericPdfPattern.hasMatch(cleaned.toLowerCase())) {
        return cleaned;
      }
      fallbackCandidate ??= cleaned;
    }
    return fallbackCandidate ?? '$documentId.pdf';
  }

  static Future<void> upsertLocalDocument(SavedDocument doc) async {
    final preferences = await SharedPreferences.getInstance();
    final rawList = preferences.getStringList(_documentsKey) ?? [];
    final updated = <String>[];
    var replaced = false;
    for (final item in rawList) {
      try {
        final decoded = SavedDocument.fromJson(
          jsonDecode(item) as Map<String, dynamic>,
        );
        if (decoded.id == doc.id) {
          updated.add(jsonEncode(doc.toJson()));
          replaced = true;
        } else {
          updated.add(item);
        }
      } catch (_) {
        updated.add(item);
      }
    }
    if (!replaced) {
      updated.add(jsonEncode(doc.toJson()));
    }
    await preferences.setStringList(_documentsKey, updated);
    documentsVersion.value++;
  }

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

  /// Copies a validated PDF into permanent app storage and, when running in
  /// cloud mode, uploads it directly to private Supabase Storage (`user-pdfs`).
  static Future<SavedDocument> savePdf({
    required String sourcePath,
    required String originalName,
    PdfStorageService? pdfStorage,
    StorageRetryController? retryController,
  }) async {
    final safeName = PdfStorageService.sanitizeFilename(originalName);
    await PdfStorageService.validateLocalPdfFile(
      sourcePath,
      displayName: safeName,
    );

    final sourceFile = File(sourcePath);
    final directory = await _getDocumentsDirectory();
    final id = DateTime.now().microsecondsSinceEpoch.toString();
    final destinationPath = '${directory.path}/$id.pdf';
    final savedFile = await sourceFile.copy(destinationPath);
    final savedSize = await savedFile.length();

    String? uploadedStoragePath;
    final storage = pdfStorage ?? PdfStorageService.instance;
    if (storage.isCloudStorageEnabled) {
      try {
        uploadedStoragePath = await storage.uploadDocument(
          documentId: id,
          filePath: savedFile.path,
          originalName: safeName,
          retryController: retryController,
        );
      } catch (_) {
        if (await savedFile.exists()) {
          await savedFile.delete();
        }
        rethrow;
      }
    }

    final document = SavedDocument(
      id: id,
      name: safeName,
      path: savedFile.path,
      size: savedSize,
      storagePath: uploadedStoragePath,
    );

    final preferences = await SharedPreferences.getInstance();
    final documents = preferences.getStringList(_documentsKey) ?? [];
    documents.add(jsonEncode(document.toJson()));
    await preferences.setStringList(_documentsKey, documents);
    documentsVersion.value++;

    return document;
  }

  /// Resolves or lazily uploads a document's private Supabase Storage path
  /// when running in cloud mode, persisting the path to avoid repeat uploads.
  /// Returns `null` when operating in local offline development mode.
  static Future<String?> ensureCloudStoragePath({
    String? documentId,
    required String filePath,
    String? originalName,
    PdfStorageService? pdfStorage,
    AuthenticatedApiClient? apiClient,
    AuthService? authService,
  }) async {
    final storage = pdfStorage ?? PdfStorageService.instance;
    final cloudRequired =
        apiClient?.isCloudAuthRequired ?? storage.isCloudStorageEnabled;
    if (!cloudRequired) return null;

    final docs = await getSavedDocuments();
    SavedDocument? matched;
    final trimmedDocId = documentId?.trim();
    if (trimmedDocId != null && trimmedDocId.isNotEmpty) {
      for (final d in docs) {
        if (d.id == trimmedDocId) {
          matched = d;
          break;
        }
      }
    }
    if (matched == null) {
      for (final d in docs) {
        if (d.path == filePath) {
          matched = d;
          break;
        }
      }
    }

    final effectiveDocId = matched?.id ??
        ((trimmedDocId != null && trimmedDocId.isNotEmpty)
            ? trimmedDocId
            : _deterministicDocIdForPath(filePath));

    final rawName = resolveBestDocumentFilename(
      documentId: effectiveDocId,
      candidates: [
        matched?.name,
        originalName,
        File(filePath).uri.pathSegments.lastWhere(
          (s) => s.trim().isNotEmpty,
          orElse: () => 'Document.pdf',
        ),
      ],
    );
    final safeName = rawName.toLowerCase().endsWith('.pdf')
        ? PdfStorageService.sanitizeFilename(rawName)
        : '$effectiveDocId.pdf';

    final activeUid =
        (authService ?? AuthService.instance).currentUser?.id.trim() ??
            storage.activeUserId;
    final existing = matched?.storagePath;
    if (activeUid != null &&
        activeUid.isNotEmpty &&
        PdfStorageService.isOwnedStoragePath(
          existing,
          userId: activeUid,
          expectedDocumentId: effectiveDocId,
        )) {
      return existing!;
    }

    final uploadedPath = await storage.uploadDocument(
      documentId: effectiveDocId,
      filePath: filePath,
      originalName: safeName,
      existingStoragePath: existing,
    );

    if (matched != null) {
      await _updateDocumentStoragePath(matched.id, uploadedPath);
    }
    return uploadedPath;
  }

  /// Dispatches a PDF-backed AI request using `storage_path` form fields in
  /// cloud mode (reusing or uploading the private Storage PDF once) or multipart
  /// file upload in local development mode.
  static Future<http.Response> sendPdfAiRequest({
    required Uri uri,
    required String filePath,
    String? documentId,
    String? storagePath,
    Map<String, String> fields = const {},
    Duration timeout = const Duration(minutes: 3),
    http.Client? client,
    AuthenticatedApiClient? apiClient,
    PdfStorageService? pdfStorage,
  }) async {
    final api = apiClient ?? AuthenticatedApiClient.instance;
    final cleanDocId = documentId?.trim();
    final hasDocId = cleanDocId != null && cleanDocId.isNotEmpty;

    if (api.isCloudAuthRequired) {
      final explicitPath = storagePath?.trim();
      final resolvedPath = (explicitPath != null && explicitPath.isNotEmpty)
          ? explicitPath
          : await ensureCloudStoragePath(
              documentId: cleanDocId,
              filePath: filePath,
              pdfStorage: pdfStorage,
              apiClient: api,
            );
      if (resolvedPath == null || resolvedPath.isEmpty) {
        throw const PdfStorageException(
          'Unable to resolve cloud storage path for this PDF.',
        );
      }
      return api.postForm(
        uri,
        fields: {
          ...fields,
          if (hasDocId) 'document_id': cleanDocId,
          'storage_path': resolvedPath,
        },
        timeout: timeout,
        client: client,
      );
    }

    return api.sendMultipart(
      () async {
        final request = http.MultipartRequest('POST', uri);
        request.fields.addAll({
          ...fields,
          if (hasDocId) 'document_id': cleanDocId,
        });
        request.files.add(await http.MultipartFile.fromPath('file', filePath));
        return request;
      },
      timeout: timeout,
      client: client,
    );
  }

  /// Resolves the friendly PDF display filename for [documentId] or [filePath].
  static Future<String> resolveDocumentFilename({
    String? documentId,
    required String filePath,
  }) async {
    final docs = await getSavedDocuments();
    final trimmedId = documentId?.trim();
    for (final d in docs) {
      if ((trimmedId != null && trimmedId.isNotEmpty && d.id == trimmedId) ||
          d.path == filePath) {
        return d.name;
      }
    }
    final fallback = File(filePath).uri.pathSegments.lastWhere(
      (s) => s.trim().isNotEmpty,
      orElse: () => 'Document.pdf',
    );
    return fallback;
  }

  static Future<void> _updateDocumentStoragePath(
    String documentId,
    String storagePath,
  ) async {
    final preferences = await SharedPreferences.getInstance();
    final rawList = preferences.getStringList(_documentsKey) ?? [];
    var changed = false;
    final updated = <String>[];
    for (final item in rawList) {
      try {
        final decoded = SavedDocument.fromJson(
          jsonDecode(item) as Map<String, dynamic>,
        );
        if (decoded.id == documentId && decoded.storagePath != storagePath) {
          updated.add(jsonEncode(decoded.copyWith(storagePath: storagePath).toJson()));
          changed = true;
        } else {
          updated.add(item);
        }
      } catch (_) {
        updated.add(item);
      }
    }
    if (changed) {
      await preferences.setStringList(_documentsKey, updated);
      documentsVersion.value++;
    }
  }

  static String _deterministicDocIdForPath(String filePath) {
    var hash = 2166136261;
    for (final unit in filePath.codeUnits) {
      hash ^= unit;
      hash = (hash * 16777619) & 0x7fffffff;
    }
    return 'doc_$hash';
  }

  /// Retrieves all PDFs saved by the student (including cloud-restored docs
  /// whose local file cache needs download or retry).
  static Future<List<SavedDocument>> getSavedDocuments({
    bool includeCloudOnly = true,
  }) async {
    final preferences = await SharedPreferences.getInstance();

    final documents = preferences.getStringList(_documentsKey) ?? [];

    final savedDocuments = <SavedDocument>[];

    for (final documentJson in documents) {
      try {
        final document = SavedDocument.fromJson(
          jsonDecode(documentJson) as Map<String, dynamic>,
        );

        final hasCloud =
            document.storagePath != null && document.storagePath!.isNotEmpty;
        if (File(document.path).existsSync() || (includeCloudOnly && hasCloud)) {
          savedDocuments.add(document);
        }
      } catch (_) {
        // Skip invalid saved document records.
      }
    }

    return savedDocuments;
  }

  /// Replaces the local document metadata list from cloud sync without
  /// re-enqueueing outbox writes.
  static Future<void> applySyncedDocuments(List<SavedDocument> synced) async {
    final preferences = await SharedPreferences.getInstance();
    if (synced.isEmpty) {
      await preferences.remove(_documentsKey);
    } else {
      await preferences.setStringList(
        _documentsKey,
        synced.map((d) => jsonEncode(d.toJson())).toList(),
      );
    }
    documentsVersion.value++;
  }

  /// Replaces bookmarks for [documentId] from cloud sync without queueing.
  static Future<void> applySyncedBookmarks(
    String documentId,
    List<int> pages,
  ) async {
    final preferences = await SharedPreferences.getInstance();
    final key = _bookmarksKey(documentId);
    if (pages.isEmpty) {
      await preferences.remove(key);
    } else {
      await preferences.setStringList(
        key,
        pages.map((p) => p.toString()).toList(),
      );
    }
  }

  /// Ensures a locally cached PDF exists for [document], downloading &
  /// validating it from private Supabase Storage (`user-pdfs`) if missing.
  static Future<String> ensureLocalPdfAvailable(
    SavedDocument document, {
    CloudSyncService? cloudSync,
  }) async {
    final localFile = File(document.path);
    if (await localFile.exists() && await localFile.length() > 0) {
      return document.path;
    }

    final storagePath = document.storagePath?.trim();
    if (storagePath == null || storagePath.isEmpty) {
      throw const PdfStorageException(
        'The PDF file is no longer cached on this device.',
      );
    }

    final downloadedBytes =
        await (cloudSync ?? CloudSyncService.instance).downloadDocumentPdf(
      storagePath: storagePath,
      destinationPath: document.path,
      documentId: document.id,
    );

    if (downloadedBytes > 0 && downloadedBytes != document.size) {
      final docs = await getSavedDocuments(includeCloudOnly: true);
      final updated = docs
          .map((d) => d.id == document.id ? d.copyWith(size: downloadedBytes) : d)
          .toList();
      await applySyncedDocuments(updated);
    }

    return document.path;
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
      await CloudSyncService.instance.enqueueMutation(
        PendingSyncOp(
          key: 'bookmarks:$documentId:$pageNumber',
          entity: 'bookmarks',
          op: 'delete',
          documentId: documentId,
          payload: {'document_id': documentId, 'page_number': pageNumber},
          timestamp: DateTime.now().toUtc(),
        ),
      );
      return false;
    }

    bookmarks.add(page);

    await preferences.setStringList(key, bookmarks);
    await CloudSyncService.instance.enqueueMutation(
      PendingSyncOp(
        key: 'bookmarks:$documentId:$pageNumber',
        entity: 'bookmarks',
        op: 'upsert',
        documentId: documentId,
        payload: {'document_id': documentId, 'page_number': pageNumber},
        timestamp: DateTime.now().toUtc(),
      ),
    );

    return true;
  }

  /// Deletes a PDF and all its associated bookmarks, notes, chats, quizzes,
  /// flashcards, RAG index, and cloud Storage object + metadata.
  /// Returns `true` if all remote cleanups succeeded, or `false` if offline
  /// cleanup was queued.
  static Future<bool> deleteDocument(
    String documentId, {
    Future<bool> Function(String documentId)? deleteRemoteIndex,
    PdfStorageService? pdfStorage,
  }) async {
    final preferences = await SharedPreferences.getInstance();
    final documents = await getSavedDocuments();

    SavedDocument? targetDoc;
    for (final item in documents) {
      if (item.id == documentId) {
        targetDoc = item;
        break;
      }
    }

    if (targetDoc != null) {
      final file = File(targetDoc.path);
      if (file.existsSync()) {
        file.deleteSync();
      }
    }

    final storedDocuments = preferences.getStringList(_documentsKey) ?? [];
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

    final ragDeleted = await (deleteRemoteIndex ??
        AiChatService.deleteIndexedDocument)(documentId);

    var storageDeleted = true;
    final storage = pdfStorage ?? PdfStorageService.instance;
    if (storage.isCloudStorageEnabled) {
      storageDeleted = await storage.deleteDocumentRemoteWithQueue(
        documentId: documentId,
        storagePath: targetDoc?.storagePath,
      );
    }

    documentsVersion.value++;
    return ragDeleted && storageDeleted;
  }
}
