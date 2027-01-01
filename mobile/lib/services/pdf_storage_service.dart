import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'auth_service.dart';
import 'authenticated_api_client.dart';
import 'local_storage_scope.dart';
import 'supabase_service.dart';

class PdfStorageException implements Exception {
  final String message;

  const PdfStorageException(this.message);

  @override
  String toString() => message;
}

/// Abstract Storage & document metadata gateway so automated tests never need
/// live Supabase credentials.
abstract class SupabaseStorageGateway {
  Future<bool> objectExists(String storagePath);

  Future<void> uploadPdf({
    required String storagePath,
    required File file,
    required Map<String, dynamic> metadata,
    StorageRetryController? retryController,
  });

  Future<void> upsertDocumentMetadata({
    required String documentId,
    required String userId,
    required String title,
    required String storagePath,
    required int fileSizeBytes,
  });

  Future<void> removeObjects(List<String> storagePaths);

  Future<void> deleteDocumentMetadata({
    required String documentId,
    required String userId,
  });
}

/// Live Supabase Storage (`user-pdfs`) + PostgREST (`public.documents`) gateway
/// backed by the authenticated caller's session JWT (`SupabaseService.clientOrNull`).
class SupabaseSdkStorageGateway implements SupabaseStorageGateway {
  const SupabaseSdkStorageGateway();

  SupabaseClient get _client {
    final client = SupabaseService.clientOrNull;
    if (client == null) {
      throw const AuthUserFailure(
        'Cloud storage is not available because Supabase is not initialized.',
      );
    }
    return client;
  }

  @override
  Future<bool> objectExists(String storagePath) {
    return _client.storage.from(PdfStorageService.bucketName).exists(storagePath);
  }

  @override
  Future<void> uploadPdf({
    required String storagePath,
    required File file,
    required Map<String, dynamic> metadata,
    StorageRetryController? retryController,
  }) async {
    await _client.storage.from(PdfStorageService.bucketName).upload(
          storagePath,
          file,
          fileOptions: FileOptions(
            upsert: false,
            contentType: PdfStorageService.pdfMimeType,
            metadata: metadata,
          ),
          retryController: retryController,
        );
  }

  @override
  Future<void> upsertDocumentMetadata({
    required String documentId,
    required String userId,
    required String title,
    required String storagePath,
    required int fileSizeBytes,
  }) async {
    await _client.from('documents').upsert(
      {
        'id': documentId,
        'user_id': userId,
        'title': title,
        'storage_path': storagePath,
        'file_size_bytes': fileSizeBytes,
      },
      onConflict: 'user_id,id',
    );
  }

  @override
  Future<void> removeObjects(List<String> storagePaths) async {
    if (storagePaths.isEmpty) return;
    await _client.storage.from(PdfStorageService.bucketName).remove(storagePaths);
  }

  @override
  Future<void> deleteDocumentMetadata({
    required String documentId,
    required String userId,
  }) async {
    await _client
        .from('documents')
        .delete()
        .match({'id': documentId, 'user_id': userId});
  }
}

/// Manages direct, authenticated user-scoped PDF uploads and cleanup in the
/// private Supabase Storage bucket `user-pdfs`.
class PdfStorageService {
  static const String bucketName = 'user-pdfs';
  static const String pdfMimeType = 'application/pdf';
  static const int maxPdfBytes = 20 * 1024 * 1024;
  static final RegExp _safeIdPattern = RegExp(r'^[A-Za-z0-9_-]{1,128}$');

  static final PdfStorageService instance = PdfStorageService();

  final SupabaseStorageGateway _gateway;
  final AuthService _authService;
  final AuthenticatedApiClient _apiClient;
  final bool Function() _isSupabaseReady;

  PdfStorageService({
    SupabaseStorageGateway? gateway,
    AuthService? authService,
    AuthenticatedApiClient? apiClient,
    bool Function()? isSupabaseReady,
  })  : _gateway = gateway ?? const SupabaseSdkStorageGateway(),
        _authService = authService ?? AuthService.instance,
        _apiClient = apiClient ?? AuthenticatedApiClient.instance,
        _isSupabaseReady = isSupabaseReady ?? (() => SupabaseService.isReady);

  bool get isCloudStorageEnabled => _apiClient.isCloudAuthRequired;
  String? get activeUserId => _authService.currentUser?.id.trim();

  static String get _pendingStorageDeletesKey =>
      LocalStorageScope.scopedKey('pending_storage_deletes');

  static String sanitizeFilename(String rawName) {
    final trimmed = rawName.trim();
    if (trimmed.isEmpty) {
      throw const PdfStorageException('PDF filename cannot be empty.');
    }
    final lower = trimmed.toLowerCase();
    if (trimmed.contains('/') ||
        trimmed.contains('\\') ||
        trimmed.contains('..') ||
        lower.contains('%2e') ||
        lower.contains('%2f') ||
        lower.contains('%5c') ||
        trimmed.codeUnits.any((c) => c < 32)) {
      throw const PdfStorageException(
        'Invalid filename: path separators and traversal characters are not allowed.',
      );
    }
    if (!lower.endsWith('.pdf')) {
      throw const PdfStorageException('Only .pdf files are supported.');
    }
    return trimmed;
  }

  static void validateDocumentId(String documentId) {
    if (!_safeIdPattern.hasMatch(documentId)) {
      throw const PdfStorageException(
        'Invalid document ID format for cloud storage.',
      );
    }
  }

  static String buildUserScopedPath({
    required String userId,
    required String documentId,
  }) {
    final uid = userId.trim();
    if (uid.isEmpty ||
        uid.contains('/') ||
        uid.contains('\\') ||
        uid.contains('..') ||
        uid.contains(RegExp(r'\s'))) {
      throw const PdfStorageException('Invalid authenticated user identity.');
    }
    validateDocumentId(documentId);
    return '$uid/$documentId.pdf';
  }

  static bool isOwnedStoragePath(
    String? storagePath, {
    required String userId,
    String? expectedDocumentId,
  }) {
    if (storagePath == null) return false;
    final raw = storagePath.trim();
    if (raw.isEmpty ||
        raw.startsWith('/') ||
        raw.startsWith('\\') ||
        raw.contains('\\') ||
        raw.contains('%') ||
        raw.contains('..') ||
        raw.contains('?') ||
        raw.contains('#') ||
        raw.codeUnits.any((c) => c < 32)) {
      return false;
    }
    final segments = raw.split('/');
    if (segments.length != 2 || segments[0].isEmpty || segments[1].isEmpty) {
      return false;
    }
    if (segments[0] != userId) return false;
    final filename = segments[1];
    if (!filename.toLowerCase().endsWith('.pdf')) return false;
    final stem = filename.substring(0, filename.length - 4);
    if (!_safeIdPattern.hasMatch(stem)) return false;
    if (expectedDocumentId != null && stem != expectedDocumentId) {
      return false;
    }
    return true;
  }

  /// Validates local PDF existence, `.pdf` extension, non-empty size `<= 20 MB`,
  /// and `%PDF-` magic header. Returns verified byte size.
  static Future<int> validateLocalPdfFile(
    String filePath, {
    String? displayName,
  }) async {
    final nameToCheck = (displayName ?? filePath).trim().toLowerCase();
    if (!nameToCheck.endsWith('.pdf')) {
      throw const PdfStorageException('Only .pdf files are supported.');
    }

    final file = File(filePath);
    if (!await file.exists()) {
      throw const PdfStorageException('The selected PDF file no longer exists.');
    }

    final size = await file.length();
    if (size <= 0) {
      throw const PdfStorageException('The selected PDF file is empty.');
    }
    if (size > maxPdfBytes) {
      const maxMb = maxPdfBytes ~/ (1024 * 1024);
      throw const PdfStorageException(
        'Selected PDF exceeds the $maxMb MB maximum upload limit.',
      );
    }

    RandomAccessFile? raf;
    try {
      raf = await file.open();
      final headerBytes = await raf.read(64);
      final headerText = String.fromCharCodes(headerBytes).trimLeft();
      if (!headerText.startsWith('%PDF-')) {
        throw const PdfStorageException(
          'The selected file does not appear to be a valid PDF document.',
        );
      }
    } finally {
      await raf?.close();
    }

    return size;
  }

  Future<String> _requireAuthenticatedUserId() async {
    if (!_isSupabaseReady()) {
      throw const AuthUserFailure(
        'Cloud authentication is not initialized. Check Supabase configuration and sign in.',
      );
    }
    final token = await _authService.getAccessToken();
    final userId = _authService.currentUser?.id.trim();
    if (token == null || token.trim().isEmpty || userId == null || userId.isEmpty) {
      throw const AuthUserFailure(
        'Please sign in to your LearnMate AI account to continue.',
      );
    }
    return userId;
  }

  /// Uploads a validated PDF to `user-pdfs/<user_id>/<document_id>.pdf` and
  /// records its row in `public.documents`. Reuses existing owned storage paths
  /// without re-uploading, and rolls back newly uploaded objects if metadata fails.
  Future<String> uploadDocument({
    required String documentId,
    required String filePath,
    required String originalName,
    String? existingStoragePath,
    StorageRetryController? retryController,
    void Function(String stage)? onStage,
  }) async {
    onStage?.call('Checking account session...');
    final userId = await _requireAuthenticatedUserId();

    onStage?.call('Validating PDF...');
    validateDocumentId(documentId);
    final safeName = sanitizeFilename(originalName);
    final fileSize = await validateLocalPdfFile(
      filePath,
      displayName: safeName,
    );

    final targetPath = buildUserScopedPath(
      userId: userId,
      documentId: documentId,
    );

    if (isOwnedStoragePath(
      existingStoragePath,
      userId: userId,
      expectedDocumentId: documentId,
    )) {
      await _gateway.upsertDocumentMetadata(
        documentId: documentId,
        userId: userId,
        title: safeName,
        storagePath: targetPath,
        fileSizeBytes: fileSize,
      );
      onStage?.call('Ready');
      return targetPath;
    }

    var alreadyUploaded = false;
    try {
      alreadyUploaded = await _gateway.objectExists(targetPath);
    } on StorageException catch (error) {
      if (error.statusCode != '404' && error.statusCode != '400') {
        throw PdfStorageException(_friendlyStorageError(error));
      }
    }

    if (!alreadyUploaded) {
      onStage?.call('Uploading PDF to private storage...');
      try {
        await _gateway.uploadPdf(
          storagePath: targetPath,
          file: File(filePath),
          metadata: {
            'original_filename': safeName,
            'document_id': documentId,
          },
          retryController: retryController,
        );
      } on StorageException catch (error) {
        if (_isDuplicateStorageError(error) &&
            retryController?.cancelled != true) {
          alreadyUploaded = true;
        } else {
          throw PdfStorageException(_friendlyStorageError(error));
        }
      }
    }

    onStage?.call('Saving document metadata...');
    try {
      await _gateway.upsertDocumentMetadata(
        documentId: documentId,
        userId: userId,
        title: safeName,
        storagePath: targetPath,
        fileSizeBytes: fileSize,
      );
      onStage?.call('Uploaded');
      return targetPath;
    } catch (error) {
      // Never leave an inaccessible orphan file in user-pdfs on metadata failure.
      if (!alreadyUploaded) {
        try {
          await _gateway.removeObjects([targetPath]);
        } catch (rollbackError) {
          debugPrint(
            '[STORAGE] Rollback cleanup deferred after metadata error: ${rollbackError.runtimeType}',
          );
        }
      }
      if (error is AuthUserFailure || error is PdfStorageException) {
        rethrow;
      }
      throw const PdfStorageException(
        'Could not save cloud document metadata. Please retry shortly.',
      );
    }
  }

  /// Deletes the user's own object from `user-pdfs` and its `public.documents`
  /// row. Returns `true` if deleted (or nothing cloud-bound), `false` if queued
  /// for later retry due to network/auth unavailability.
  Future<bool> deleteDocumentRemoteWithQueue({
    required String documentId,
    String? storagePath,
  }) async {
    validateDocumentId(documentId);

    String? userId;
    try {
      userId = await _requireAuthenticatedUserId();
    } catch (_) {
      userId = _authService.currentUser?.id.trim();
      final fallbackPath = storagePath;
      if (userId != null && userId.isNotEmpty) {
        final owned = (fallbackPath != null &&
                isOwnedStoragePath(
                  fallbackPath,
                  userId: userId,
                  expectedDocumentId: documentId,
                ))
            ? fallbackPath
            : buildUserScopedPath(userId: userId, documentId: documentId);
        await _queuePendingStorageDelete(
          documentId: documentId,
          storagePath: owned,
          userId: userId,
        );
      }
      return false;
    }

    if (storagePath != null &&
        !isOwnedStoragePath(
          storagePath,
          userId: userId,
          expectedDocumentId: documentId,
        )) {
      throw const PdfStorageException(
        'Access denied: cannot delete a storage object owned by another user.',
      );
    }

    final targetPath = storagePath ??
        buildUserScopedPath(userId: userId, documentId: documentId);

    try {
      await _deleteRemoteOwned(
        documentId: documentId,
        userId: userId,
        storagePath: targetPath,
      );
      await _removePendingStorageDelete(documentId);
      unawaited(flushPendingStorageDeletions());
      return true;
    } catch (error) {
      debugPrint(
        '[STORAGE] Remote delete deferred (${error.runtimeType}); queueing retry.',
      );
      await _queuePendingStorageDelete(
        documentId: documentId,
        storagePath: targetPath,
        userId: userId,
      );
      return false;
    }
  }

  Future<void> _deleteRemoteOwned({
    required String documentId,
    required String userId,
    required String storagePath,
  }) async {
    try {
      await _gateway.removeObjects([storagePath]);
    } on StorageException catch (error) {
      if (error.statusCode != '404' && error.statusCode != '400') {
        rethrow;
      }
    }
    await _gateway.deleteDocumentMetadata(documentId: documentId, userId: userId);
  }

  Future<List<Map<String, String>>> getPendingStorageDeletions() async {
    final prefs = await SharedPreferences.getInstance();
    final rawList = prefs.getStringList(_pendingStorageDeletesKey) ?? [];
    final items = <Map<String, String>>[];
    for (final raw in rawList) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          final docId = decoded['documentId']?.toString() ?? '';
          final path = decoded['storagePath']?.toString() ?? '';
          final uid = decoded['userId']?.toString() ?? '';
          if (docId.isNotEmpty && path.isNotEmpty && uid.isNotEmpty) {
            items.add({
              'documentId': docId,
              'storagePath': path,
              'userId': uid,
            });
          }
        }
      } catch (_) {
        // Ignore malformed legacy queue entries.
      }
    }
    return items;
  }

  Future<void> _queuePendingStorageDelete({
    required String documentId,
    required String storagePath,
    required String userId,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final current = await getPendingStorageDeletions();
    if (current.any((item) => item['documentId'] == documentId)) return;
    current.add({
      'documentId': documentId,
      'storagePath': storagePath,
      'userId': userId,
    });
    await prefs.setStringList(
      _pendingStorageDeletesKey,
      current.map((e) => jsonEncode(e)).toList(),
    );
  }

  Future<void> _removePendingStorageDelete(String documentId) async {
    final prefs = await SharedPreferences.getInstance();
    final current = await getPendingStorageDeletions();
    final remaining =
        current.where((item) => item['documentId'] != documentId).toList();
    if (remaining.length == current.length) return;
    await prefs.setStringList(
      _pendingStorageDeletesKey,
      remaining.map((e) => jsonEncode(e)).toList(),
    );
  }

  Future<void> flushPendingStorageDeletions() async {
    if (!isCloudStorageEnabled || !_isSupabaseReady()) return;

    final scopeUserAtStart = LocalStorageScope.activeUserId;
    final pending = await getPendingStorageDeletions();
    if (pending.isEmpty) return;

    final String activeUserId;
    try {
      activeUserId = await _requireAuthenticatedUserId();
    } catch (_) {
      return;
    }

    for (final entry in List<Map<String, String>>.from(pending)) {
      if (LocalStorageScope.activeUserId != scopeUserAtStart) break;
      final docId = entry['documentId']!;
      final path = entry['storagePath']!;
      final expectedUid = entry['userId']!;
      if (expectedUid != activeUserId ||
          !isOwnedStoragePath(
            path,
            userId: activeUserId,
            expectedDocumentId: docId,
          )) {
        continue;
      }
      try {
        await _deleteRemoteOwned(
          documentId: docId,
          userId: activeUserId,
          storagePath: path,
        );
        if (LocalStorageScope.activeUserId == scopeUserAtStart) {
          await _removePendingStorageDelete(docId);
        }
      } catch (_) {
        break;
      }
    }
  }

  static bool _isDuplicateStorageError(StorageException error) {
    final code = error.statusCode?.trim();
    final lower = '${error.message} ${error.error ?? ''}'.toLowerCase();
    return code == '409' ||
        lower.contains('already exists') ||
        lower.contains('duplicate');
  }

  static String _friendlyStorageError(StorageException error) {
    final code = error.statusCode?.trim();
    if (code == '401') {
      return 'Your session has expired. Please sign in again.';
    }
    if (code == '403') {
      return 'Access denied for private cloud PDF storage.';
    }
    if (code == '413') {
      return 'Selected PDF exceeds the 20 MB cloud storage limit.';
    }
    final clean = error.message.trim();
    if (clean.isNotEmpty && clean.length <= 200) {
      return 'Cloud PDF upload failed: $clean';
    }
    return 'Unable to upload PDF to cloud storage. Please try again.';
  }
}
