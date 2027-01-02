
import 'dart:async';

import 'package:http/http.dart' as http;

import '../core/constants/api_constants.dart';
import '../models/study_note.dart';
import 'authenticated_api_client.dart';
import 'document_storage_service.dart';
import 'pdf_storage_service.dart';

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
    String? documentId,
    String? storagePath,
    Map<String, String> fields = const {},
    http.Client? client,
    AuthenticatedApiClient? apiClient,
    PdfStorageService? pdfStorage,
  }) async {
    final uri = Uri.parse('${ApiConstants.baseUrl}$path');

    try {
      final response = await DocumentStorageService.sendPdfAiRequest(
        uri: uri,
        filePath: filePath,
        documentId: documentId,
        storagePath: storagePath,
        fields: fields,
        timeout: const Duration(minutes: 3),
        client: client,
        apiClient: apiClient,
        pdfStorage: pdfStorage,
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
    String? documentId,
    String? storagePath,
    http.Client? client,
    AuthenticatedApiClient? apiClient,
    PdfStorageService? pdfStorage,
  }) async {
    final responseData = await _postPdf(
      path: '/summarize-pdf',
      filePath: filePath,
      documentId: documentId,
      storagePath: storagePath,
      client: client,
      apiClient: apiClient,
      pdfStorage: pdfStorage,
    );
    if (responseData is Map && responseData['summary'] is String) {
      return responseData['summary'] as String;
    }
    throw Exception('Invalid summary response format from server.');
  }

  static Future<StudyCompanionResponseData> generateStudyCompanion({
    required String filePath,
    String? documentId,
    String? storagePath,
    http.Client? client,
    AuthenticatedApiClient? apiClient,
    PdfStorageService? pdfStorage,
  }) async {
    final responseData = await _postPdf(
      path: '/study-companion',
      filePath: filePath,
      documentId: documentId,
      storagePath: storagePath,
      client: client,
      apiClient: apiClient,
      pdfStorage: pdfStorage,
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
