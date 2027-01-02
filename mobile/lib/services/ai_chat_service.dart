import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../core/constants/api_constants.dart';
import '../models/chat_message.dart';
import 'authenticated_api_client.dart';
import 'document_storage_service.dart';
import 'local_storage_scope.dart';
import 'pdf_storage_service.dart';

class RagIndexStatus {
  final String documentId;
  final bool indexed;
  final String? filename;
  final int totalPages;
  final int chunkCount;
  final bool compatible;

  const RagIndexStatus({
    required this.documentId,
    required this.indexed,
    this.filename,
    this.totalPages = 0,
    this.chunkCount = 0,
    this.compatible = false,
  });

  factory RagIndexStatus.fromJson(Map<String, dynamic> json) {
    return RagIndexStatus(
      documentId: json['document_id']?.toString() ?? '',
      indexed: json['indexed'] as bool? ?? false,
      filename: json['filename']?.toString(),
      totalPages: (json['total_pages'] as num?)?.toInt() ?? 0,
      chunkCount: (json['chunk_count'] as num?)?.toInt() ?? 0,
      compatible: json['compatible'] as bool? ?? false,
    );
  }
}

class RagIndexResult {
  final String documentId;
  final String status; // indexed | cached
  final bool alreadyIndexed;
  final int totalPages;
  final int chunkCount;

  const RagIndexResult({
    required this.documentId,
    required this.status,
    required this.alreadyIndexed,
    required this.totalPages,
    required this.chunkCount,
  });

  factory RagIndexResult.fromJson(Map<String, dynamic> json) {
    return RagIndexResult(
      documentId: json['document_id']?.toString() ?? '',
      status: json['status']?.toString() ?? 'indexed',
      alreadyIndexed: json['already_indexed'] as bool? ?? false,
      totalPages: (json['total_pages'] as num?)?.toInt() ?? 0,
      chunkCount: (json['chunk_count'] as num?)?.toInt() ?? 0,
    );
  }
}

class RagAnswerResult {
  final String answer;
  final bool grounded;
  final List<RagSourceReference> sources;

  const RagAnswerResult({
    required this.answer,
    required this.grounded,
    this.sources = const [],
  });
}

class AiChatService {
  static String get _pendingDeletesKey =>
      LocalStorageScope.scopedKey('pending_rag_deletes');

  static Future<RagIndexStatus> getDocumentStatus(
    String documentId, {
    http.Client? client,
    AuthenticatedApiClient? apiClient,
    PdfStorageService? pdfStorage,
  }) async {
    final api = apiClient ?? AuthenticatedApiClient.instance;
    final storage = pdfStorage ?? PdfStorageService.instance;
    final uri = Uri.parse(
      '${ApiConstants.baseUrl}/rag/documents/${Uri.encodeComponent(documentId)}/status',
    );

    try {
      final response = await api.get(
        uri,
        timeout: const Duration(seconds: 20),
        client: client,
      );
      final data = AuthenticatedApiClient.decodeJsonSafely(response.body);
      if (response.statusCode == 200 && data is Map<String, dynamic>) {
        unawaited(flushPendingDeletions(client: client, apiClient: api));
        unawaited(storage.flushPendingStorageDeletions());
        return RagIndexStatus.fromJson(data);
      }
      throw Exception(
        AuthenticatedApiClient.extractErrorMessage(
          response,
          fallback: 'Unable to check document index status',
          decodedBody: data,
        ),
      );
    } on TimeoutException {
      throw Exception('Timed out while checking document index status.');
    }
  }

  static Future<RagIndexResult> indexDocument({
    required String documentId,
    required String filePath,
    String? storagePath,
    String? filename,
    bool forceReindex = false,
    http.Client? client,
    AuthenticatedApiClient? apiClient,
    PdfStorageService? pdfStorage,
  }) async {
    final api = apiClient ?? AuthenticatedApiClient.instance;
    final storage = pdfStorage ?? PdfStorageService.instance;
    final uri = Uri.parse('${ApiConstants.baseUrl}/rag/documents/index');
    final effectiveFilename = filename?.trim().isNotEmpty == true
        ? filename!.trim()
        : await DocumentStorageService.resolveDocumentFilename(
            documentId: documentId,
            filePath: filePath,
          );

    try {
      final response = await DocumentStorageService.sendPdfAiRequest(
        uri: uri,
        filePath: filePath,
        documentId: documentId,
        storagePath: storagePath,
        fields: {
          'force_reindex': forceReindex.toString(),
          if (api.isCloudAuthRequired) 'filename': effectiveFilename,
        },
        timeout: const Duration(minutes: 3),
        client: client,
        apiClient: api,
        pdfStorage: storage,
      );
      final data = AuthenticatedApiClient.decodeJsonSafely(response.body);

      if (response.statusCode == 200 && data is Map<String, dynamic>) {
        unawaited(flushPendingDeletions(client: client, apiClient: api));
        unawaited(storage.flushPendingStorageDeletions());
        return RagIndexResult.fromJson(data);
      }

      throw Exception(
        AuthenticatedApiClient.extractErrorMessage(
          response,
          fallback: 'Unable to index PDF for RAG search',
          decodedBody: data,
        ),
      );
    } on TimeoutException {
      throw Exception(
        'Timed out while indexing the PDF. Please check your connection and try again.',
      );
    }
  }

  static Future<RagAnswerResult> askWithRag({
    required String documentId,
    required String filePath,
    required String question,
    String? storagePath,
    String? filename,
    List<ChatMessage> history = const [],
    int topK = 5,
    http.Client? client,
    AuthenticatedApiClient? apiClient,
    PdfStorageService? pdfStorage,
  }) async {
    final cleanedQuestion = question.trim();
    if (cleanedQuestion.isEmpty) {
      throw Exception('Please enter a question.');
    }

    final api = apiClient ?? AuthenticatedApiClient.instance;
    final uri = Uri.parse('${ApiConstants.baseUrl}/rag/ask');

    Future<http.Response> sendAsk() {
      final payload = jsonEncode({
        'document_id': documentId,
        'question': cleanedQuestion,
        'history': history
            .where((m) => m.text.trim().isNotEmpty)
            .toList()
            .reversed
            .take(10)
            .toList()
            .reversed
            .map((m) => {'role': m.role, 'text': m.text})
            .toList(),
        'top_k': topK,
      });
      return api.postJson(
        uri,
        body: payload,
        timeout: const Duration(minutes: 2),
        client: client,
      );
    }

    try {
      var response = await sendAsk();
      if (response.statusCode == 404 || response.statusCode == 422) {
        // Document not indexed yet or embedding version mismatch -> index then retry once.
        await indexDocument(
          documentId: documentId,
          filePath: filePath,
          storagePath: storagePath,
          filename: filename,
          forceReindex: response.statusCode == 422,
          client: client,
          apiClient: api,
          pdfStorage: pdfStorage,
        );
        response = await sendAsk();
      }

      final data = AuthenticatedApiClient.decodeJsonSafely(response.body);
      if (response.statusCode == 200 &&
          data is Map<String, dynamic> &&
          data['answer'] is String) {
        final grounded = data['grounded'] as bool? ?? false;
        final rawSources = data['sources'];
        final sources = (grounded && rawSources is List)
            ? rawSources
                .whereType<Map>()
                .map(
                  (s) => RagSourceReference.fromJson(
                    Map<String, dynamic>.from(s),
                    fallbackDocumentId: documentId,
                  ),
                )
                .toList()
            : const <RagSourceReference>[];

        return RagAnswerResult(
          answer: (data['answer'] as String).trim(),
          grounded: grounded,
          sources: sources,
        );
      }

      throw Exception(
        AuthenticatedApiClient.extractErrorMessage(
          response,
          fallback: 'Unable to answer question',
          decodedBody: data,
        ),
      );
    } on TimeoutException {
      throw Exception(
        'Request timed out while waiting for AI response. Please try again.',
      );
    }
  }

  /// Sends `DELETE /rag/documents/{documentId}`. Returns `true` on backend success;
  /// on failure queues [documentId] for recovery and returns `false`.
  static Future<bool> deleteIndexedDocument(
    String documentId, {
    http.Client? client,
    AuthenticatedApiClient? apiClient,
  }) async {
    final api = apiClient ?? AuthenticatedApiClient.instance;
    final uri = Uri.parse(
      '${ApiConstants.baseUrl}/rag/documents/${Uri.encodeComponent(documentId)}',
    );

    try {
      final response = await api.delete(
        uri,
        timeout: const Duration(seconds: 12),
        client: client,
      );
      if (response.statusCode == 200) {
        await _removePendingDelete(documentId);
        return true;
      }
    } catch (_) {
      // Queue below so deletion can be retried cleanly later.
    }

    await _queuePendingDelete(documentId);
    return false;
  }

  static Future<List<String>> getPendingDeletions() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getStringList(_pendingDeletesKey) ?? [];
  }

  static Future<void> _queuePendingDelete(String documentId) async {
    final prefs = await SharedPreferences.getInstance();
    final pending = prefs.getStringList(_pendingDeletesKey) ?? [];
    if (!pending.contains(documentId)) {
      pending.add(documentId);
      await prefs.setStringList(_pendingDeletesKey, pending);
    }
  }

  static Future<void> _removePendingDelete(String documentId) async {
    final prefs = await SharedPreferences.getInstance();
    final pending = prefs.getStringList(_pendingDeletesKey);
    if (pending == null || !pending.contains(documentId)) return;
    pending.removeWhere((id) => id == documentId);
    await prefs.setStringList(_pendingDeletesKey, pending);
  }

  static Future<void> flushPendingDeletions({
    http.Client? client,
    AuthenticatedApiClient? apiClient,
  }) async {
    final scopeUserAtStart = LocalStorageScope.activeUserId;
    final pending = await getPendingDeletions();
    if (pending.isEmpty) return;

    final api = apiClient ?? AuthenticatedApiClient.instance;
    for (final docId in List<String>.from(pending)) {
      if (LocalStorageScope.activeUserId != scopeUserAtStart) {
        break; // Active user switched/logged out; never delete under another identity.
      }
      final uri = Uri.parse(
        '${ApiConstants.baseUrl}/rag/documents/${Uri.encodeComponent(docId)}',
      );
      try {
        final resp = await api.delete(
          uri,
          timeout: const Duration(seconds: 8),
          client: client,
        );
        if (resp.statusCode == 200 &&
            LocalStorageScope.activeUserId == scopeUserAtStart) {
          await _removePendingDelete(docId);
        }
      } catch (_) {
        break; // Backend/auth unavailable; keep remaining queued items.
      }
    }
  }

  /// Sends a stateless `/chat-pdf` query using `storage_path` in cloud mode or
  /// multipart file upload in local development mode.
  static Future<String> askPdfQuestion({
    required String filePath,
    required String question,
    String? documentId,
    String? storagePath,
    List<ChatMessage> history = const [],
    http.Client? client,
    AuthenticatedApiClient? apiClient,
    PdfStorageService? pdfStorage,
  }) async {
    final uri = Uri.parse('${ApiConstants.baseUrl}/chat-pdf');

    try {
      final response = await DocumentStorageService.sendPdfAiRequest(
        uri: uri,
        filePath: filePath,
        documentId: documentId,
        storagePath: storagePath,
        fields: {
          'question': question,
          'history': jsonEncode(
            history.map((m) => {'role': m.role, 'text': m.text}).toList(),
          ),
        },
        timeout: const Duration(minutes: 2),
        client: client,
        apiClient: apiClient,
        pdfStorage: pdfStorage,
      );
      final responseData =
          AuthenticatedApiClient.decodeJsonSafely(response.body);

      if (response.statusCode == 200 &&
          responseData is Map &&
          responseData['answer'] is String) {
        return responseData['answer'] as String;
      }

      throw Exception(
        AuthenticatedApiClient.extractErrorMessage(
          response,
          fallback: 'Unable to answer question',
          decodedBody: responseData,
        ),
      );
    } on TimeoutException {
      throw Exception(
        'Request timed out while waiting for AI response. Please try again.',
      );
    }
  }
}
