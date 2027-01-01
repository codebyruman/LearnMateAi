
import 'dart:async';

import 'package:http/http.dart' as http;

import '../core/constants/api_constants.dart';
import '../models/study_note.dart';
import 'authenticated_api_client.dart';

class StudyCompanionResponseData {
  final String documentName;
  final StudyCompanionSummary summary;
  final List<StudyTopic> topics;
  final int chunksProcessed;
  final int totalChunks;

  const StudyCompanionResponseData({
    required this.documentName,
    required this.summary,
    required this.topics,
    this.chunksProcessed = 1,
    this.totalChunks = 1,
  });
}

class AiSummaryService {
  static Future<dynamic> _postPdf({
    required String path,
    required String filePath,
    Map<String, String> fields = const {},
    http.Client? client,
    AuthenticatedApiClient? apiClient,
  }) async {
    final api = apiClient ?? AuthenticatedApiClient.instance;
    final uri = Uri.parse('${ApiConstants.baseUrl}$path');

    try {
      final response = await api.sendMultipart(
        () async {
          final request = http.MultipartRequest('POST', uri);
          request.fields.addAll(fields);
          request.files.add(
            await http.MultipartFile.fromPath('file', filePath),
          );
          return request;
        },
        timeout: const Duration(minutes: 3),
        client: client,
      );

      final responseData =
          AuthenticatedApiClient.decodeJsonSafely(response.body);

      if (response.statusCode == 200 && responseData is Map) {
        return responseData;
      }

      throw Exception(
        AuthenticatedApiClient.extractErrorMessage(
          response,
          fallback: 'Unable to generate PDF summary',
          decodedBody: responseData,
        ),
      );
    } on TimeoutException {
      throw Exception(
        'Request timed out while generating summary. Please try again.',
      );
    }
  }

  static Future<String> summarizePdf({
    required String filePath,
    http.Client? client,
    AuthenticatedApiClient? apiClient,
  }) async {
    final responseData = await _postPdf(
      path: '/summarize-pdf',
      filePath: filePath,
      client: client,
      apiClient: apiClient,
    );
    if (responseData is Map && responseData['summary'] is String) {
      return responseData['summary'] as String;
    }
    throw Exception('Invalid summary response format from server.');
  }

  static Future<StudyCompanionResponseData> generateStudyCompanion({
    required String filePath,
    String? documentId,
    http.Client? client,
    AuthenticatedApiClient? apiClient,
  }) async {
    final responseData = await _postPdf(
      path: '/study-companion',
      filePath: filePath,
      fields: {
        if (documentId != null && documentId.trim().isNotEmpty)
          'document_id': documentId.trim(),
      },
      client: client,
      apiClient: apiClient,
    );
    if (responseData is! Map || responseData['summary'] is! Map) {
      throw Exception('Invalid Study Companion response from server.');
    }

    final summary = StudyCompanionSummary.fromJson(
      Map<String, dynamic>.from(responseData['summary'] as Map),
    );
    final rawTopics = responseData['topics'];
    final topics = rawTopics is List
        ? rawTopics
            .whereType<Map>()
            .map((t) => StudyTopic.fromJson(Map<String, dynamic>.from(t)))
            .where((t) => t.name.isNotEmpty)
            .toList()
        : const <StudyTopic>[];

    final docMap = responseData['document'];
    final docName = docMap is Map
        ? (docMap['name']?.toString() ?? '')
        : '';
    final meta = responseData['metadata'];
    final chunksProcessed = meta is Map && meta['chunks_processed'] is int
        ? meta['chunks_processed'] as int
        : 1;
    final totalChunks = meta is Map && meta['total_chunks'] is int
        ? meta['total_chunks'] as int
        : 1;

    return StudyCompanionResponseData(
      documentName: docName,
      summary: summary,
      topics: topics,
      chunksProcessed: chunksProcessed,
      totalChunks: totalChunks,
    );
  }
}
