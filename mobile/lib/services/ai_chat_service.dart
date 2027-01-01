import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../core/constants/api_constants.dart';
import '../models/chat_message.dart';
import 'local_storage_scope.dart';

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

  static Map<String, String> _requestHeaders({bool isJson = false}) {
    return {
      if (isJson) 'Content-Type': 'application/json',
      if (kDebugMode) 'X-User-Id': 'local_default',
    };
  }

  static dynamic _decodeJsonSafely(String body) {
    if (body.isEmpty) return null;
    try {
      return jsonDecode(body);
    } on FormatException {
      return null;
    }
  }

  static String _extractErrorMessage(
    dynamic responseData,
    int statusCode,
    String fallback,
  ) {
    if (responseData is Map && responseData['detail'] != null) {
      return responseData['detail'].toString();
    }
    return '$fallback (HTTP $statusCode).';
  }

  static Future<RagIndexStatus> getDocumentStatus(
    String documentId, {
    http.Client? client,
  }) async {
    final ownedClient = client == null;
    final activeClient = client ?? http.Client();
    final uri = Uri.parse(
      '${ApiConstants.baseUrl}/rag/documents/${Uri.encodeComponent(documentId)}/status',
    );

    try {
      final response = await activeClient
          .get(uri, headers: _requestHeaders())
          .timeout(const Duration(seconds: 20));
      final data = _decodeJsonSafely(response.body);
      if (response.statusCode == 200 && data is Map<String, dynamic>) {
        unawaited(flushPendingDeletions(client: activeClient));
        return RagIndexStatus.fromJson(data);
      }
      throw Exception(
        _extractErrorMessage(
          data,
          response.statusCode,
          'Unable to check document index status',
        ),
      );
    } on TimeoutException {
      throw Exception('Timed out while checking document index status.');
    } on SocketException catch (error) {
      throw ApiConstants.connectionException(error);
    } on http.ClientException catch (error) {
      throw ApiConstants.connectionException(error);
    } finally {
      if (ownedClient) activeClient.close();
    }
  }

  static Future<RagIndexResult> indexDocument({
    required String documentId,
    required String filePath,
    bool forceReindex = false,
    http.Client? client,
  }) async {
    final ownedClient = client == null;
    final activeClient = client ?? http.Client();
    final uri = Uri.parse('${ApiConstants.baseUrl}/rag/documents/index');
    final request = http.MultipartRequest('POST', uri);

    request.headers.addAll(_requestHeaders());
    request.fields['document_id'] = documentId;
    request.fields['force_reindex'] = forceReindex.toString();
    request.files.add(await http.MultipartFile.fromPath('file', filePath));

    try {
      final streamedResponse = await activeClient
          .send(request)
          .timeout(const Duration(minutes: 3));
      final response = await http.Response.fromStream(streamedResponse);
      final data = _decodeJsonSafely(response.body);

      if (response.statusCode == 200 && data is Map<String, dynamic>) {
        unawaited(flushPendingDeletions(client: activeClient));
        return RagIndexResult.fromJson(data);
      }

      throw Exception(
        _extractErrorMessage(
          data,
          response.statusCode,
          'Unable to index PDF for RAG search',
        ),
      );
    } on TimeoutException {
      throw Exception(
        'Timed out while indexing the PDF. Please check your connection and try again.',
      );
    } on SocketException catch (error) {
      throw ApiConstants.connectionException(error);
    } on http.ClientException catch (error) {
      throw ApiConstants.connectionException(error);
    } finally {
      if (ownedClient) activeClient.close();
    }
  }

  static Future<RagAnswerResult> askWithRag({
    required String documentId,
    required String filePath,
    required String question,
    List<ChatMessage> history = const [],
    int topK = 5,
    http.Client? client,
  }) async {
    final cleanedQuestion = question.trim();
    if (cleanedQuestion.isEmpty) {
      throw Exception('Please enter a question.');
    }

    final ownedClient = client == null;
    final activeClient = client ?? http.Client();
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
      return activeClient
          .post(uri, headers: _requestHeaders(isJson: true), body: payload)
          .timeout(const Duration(minutes: 2));
    }

    try {
      var response = await sendAsk();
      if (response.statusCode == 404 || response.statusCode == 422) {
        // Document not indexed yet or embedding version mismatch -> index then retry once.
        await indexDocument(
          documentId: documentId,
          filePath: filePath,
          forceReindex: response.statusCode == 422,
          client: activeClient,
        );
        response = await sendAsk();
      }

      final data = _decodeJsonSafely(response.body);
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
        _extractErrorMessage(
          data,
          response.statusCode,
          'Unable to answer question',
        ),
      );
    } on TimeoutException {
      throw Exception(
        'Request timed out while waiting for AI response. Please try again.',
      );
    } on SocketException catch (error) {
      throw ApiConstants.connectionException(error);
    } on http.ClientException catch (error) {
      throw ApiConstants.connectionException(error);
    } finally {
      if (ownedClient) activeClient.close();
    }
  }

  /// Sends `DELETE /rag/documents/{documentId}`. Returns `true` on backend success;
  /// on failure queues [documentId] for recovery and returns `false`.
  static Future<bool> deleteIndexedDocument(
    String documentId, {
    http.Client? client,
  }) async {
    final ownedClient = client == null;
    final activeClient = client ?? http.Client();
    final uri = Uri.parse(
      '${ApiConstants.baseUrl}/rag/documents/${Uri.encodeComponent(documentId)}',
    );

    try {
      final response = await activeClient
          .delete(uri, headers: _requestHeaders())
          .timeout(const Duration(seconds: 12));
      if (response.statusCode == 200) {
        await _removePendingDelete(documentId);
        return true;
      }
    } catch (_) {
      // Queue below so deletion can be retried cleanly later.
    } finally {
      if (ownedClient) activeClient.close();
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

  static Future<void> flushPendingDeletions({http.Client? client}) async {
    final scopeUserAtStart = LocalStorageScope.activeUserId;
    final pending = await getPendingDeletions();
    if (pending.isEmpty) return;

    final ownedClient = client == null;
    final activeClient = client ?? http.Client();
    try {
      for (final docId in List<String>.from(pending)) {
        if (LocalStorageScope.activeUserId != scopeUserAtStart) {
          break; // Active user switched/logged out; never delete under another identity.
        }
        final uri = Uri.parse(
          '${ApiConstants.baseUrl}/rag/documents/${Uri.encodeComponent(docId)}',
        );
        try {
          final resp = await activeClient
              .delete(uri, headers: _requestHeaders())
              .timeout(const Duration(seconds: 8));
          if (resp.statusCode == 200 &&
              LocalStorageScope.activeUserId == scopeUserAtStart) {
            await _removePendingDelete(docId);
          }
        } catch (_) {
          break; // Backend still unreachable; keep remaining queued items.
        }
      }
    } finally {
      if (ownedClient) activeClient.close();
    }
  }

  /// Legacy stateless multipart fallback kept for backward compatibility.
  static Future<String> askPdfQuestion({
    required String filePath,
    required String question,
    List<ChatMessage> history = const [],
  }) async {
    final uri = Uri.parse('${ApiConstants.baseUrl}/chat-pdf');
    final request = http.MultipartRequest('POST', uri);

    request.fields['question'] = question;
    request.fields['history'] = jsonEncode(
      history.map((m) => {'role': m.role, 'text': m.text}).toList(),
    );

    request.files.add(
      await http.MultipartFile.fromPath('file', filePath),
    );

    try {
      final streamedResponse = await request.send().timeout(
            const Duration(minutes: 2),
          );

      final response = await http.Response.fromStream(streamedResponse);
      final responseData = _decodeJsonSafely(response.body);

      if (response.statusCode == 200 &&
          responseData is Map &&
          responseData['answer'] is String) {
        return responseData['answer'] as String;
      }

      final errorMessage = responseData is Map
          ? responseData['detail']?.toString()
          : null;

      throw Exception(
        errorMessage ??
            'Unable to answer question (HTTP ${response.statusCode}).',
      );
    } on TimeoutException {
      throw Exception(
        'Request timed out while waiting for AI response. Please try again.',
      );
    } on SocketException catch (error) {
      throw ApiConstants.connectionException(error);
    } on http.ClientException catch (error) {
      throw ApiConstants.connectionException(error);
    }
  }
}
