
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../core/constants/api_constants.dart';
import '../models/study_note.dart';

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
  }) async {
    final uri = Uri.parse('${ApiConstants.baseUrl}$path');
    final request = http.MultipartRequest('POST', uri);

    if (kDebugMode) {
      request.headers['X-User-Id'] = 'local_default';
    }
    request.fields.addAll(fields);
    request.files.add(
      await http.MultipartFile.fromPath(
        'file',
        filePath,
      ),
    );

    try {
      final streamedResponse = await request.send().timeout(
        const Duration(minutes: 3),
      );
      final response = await http.Response.fromStream(streamedResponse);

      dynamic responseData;
      if (response.body.isNotEmpty) {
        try {
          responseData = jsonDecode(response.body);
        } on FormatException {
          responseData = null;
        }
      }

      if (response.statusCode == 200 && responseData is Map) {
        return responseData;
      }

      final errorMessage = responseData is Map
          ? responseData['detail']?.toString()
          : null;

      throw Exception(
        errorMessage ??
            'Unable to generate PDF summary (HTTP ${response.statusCode}).',
      );
    } on TimeoutException {
      throw Exception(
        'Request timed out while generating summary. Please try again.',
      );
    } on SocketException catch (error) {
      throw ApiConstants.connectionException(error);
    } on http.ClientException catch (error) {
      throw ApiConstants.connectionException(error);
    }
  }

  static Future<String> summarizePdf({
    required String filePath,
  }) async {
    final responseData = await _postPdf(
      path: '/summarize-pdf',
      filePath: filePath,
    );
    if (responseData is Map && responseData['summary'] is String) {
      return responseData['summary'] as String;
    }
    throw Exception('Invalid summary response format from server.');
  }

  static Future<StudyCompanionResponseData> generateStudyCompanion({
    required String filePath,
    String? documentId,
  }) async {
    final responseData = await _postPdf(
      path: '/study-companion',
      filePath: filePath,
      fields: {
        if (documentId != null && documentId.trim().isNotEmpty)
          'document_id': documentId.trim(),
      },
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
