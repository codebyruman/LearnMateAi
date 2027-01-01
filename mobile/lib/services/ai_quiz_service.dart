import 'dart:async';

import 'package:http/http.dart' as http;

import '../core/constants/api_constants.dart';
import '../models/quiz_question.dart';
import 'authenticated_api_client.dart';
import 'document_storage_service.dart';
import 'pdf_storage_service.dart';

typedef QuizGenerationResult = ({
  List<QuizQuestion> questions,
  int requestedCount,
  int generatedCount,
  bool complete,
});

class AiQuizService {
  static const int minQuestions = 1;
  static const int maxQuestions = 50;

  static Future<List<QuizQuestion>> generateQuiz({
    required String filePath,
    String? documentId,
    String? storagePath,
    int numQuestions = 5,
    String difficulty = 'medium',
    http.Client? client,
    AuthenticatedApiClient? apiClient,
    PdfStorageService? pdfStorage,
  }) async {
    final result = await generateQuizWithMeta(
      filePath: filePath,
      documentId: documentId,
      storagePath: storagePath,
      numQuestions: numQuestions,
      difficulty: difficulty,
      client: client,
      apiClient: apiClient,
      pdfStorage: pdfStorage,
    );
    return result.questions;
  }

  static Future<QuizGenerationResult> generateQuizWithMeta({
    required String filePath,
    String? documentId,
    String? storagePath,
    int numQuestions = 5,
    String difficulty = 'medium',
    http.Client? client,
    AuthenticatedApiClient? apiClient,
    PdfStorageService? pdfStorage,
  }) async {
    if (numQuestions < minQuestions || numQuestions > maxQuestions) {
      throw Exception(
        'Please select between $minQuestions and $maxQuestions quiz questions.',
      );
    }

    final uri = Uri.parse('${ApiConstants.baseUrl}/quiz-pdf');

    try {
      final response = await DocumentStorageService.sendPdfAiRequest(
        uri: uri,
        filePath: filePath,
        documentId: documentId,
        storagePath: storagePath,
        fields: {
          'num_questions': numQuestions.toString(),
          'difficulty': difficulty,
        },
        timeout: const Duration(minutes: 4),
        client: client,
        apiClient: apiClient,
        pdfStorage: pdfStorage,
      );

      final responseData =
          AuthenticatedApiClient.decodeJsonSafely(response.body);

      if (response.statusCode == 200 &&
          responseData is Map &&
          responseData['questions'] is List) {
        final seen = <String>{};
        final questions = <QuizQuestion>[];
        for (final raw in (responseData['questions'] as List)) {
          if (raw is! Map<String, dynamic>) continue;
          final parsed = QuizQuestion.fromJson(raw);
          final key = parsed.question.trim().toLowerCase();
          if (parsed.question.trim().isEmpty ||
              parsed.options.length != 4 ||
              !seen.add(key)) {
            continue;
          }
          questions.add(parsed);
        }

        final requestedCount =
            (responseData['requested_count'] as num?)?.toInt() ?? numQuestions;
        final generatedCount = questions.length;
        final complete = (responseData['complete'] as bool?) ??
            (generatedCount >= requestedCount);

        return (
          questions: questions,
          requestedCount: requestedCount,
          generatedCount: generatedCount,
          complete: complete && generatedCount >= requestedCount,
        );
      }

      throw Exception(
        AuthenticatedApiClient.extractErrorMessage(
          response,
          fallback: 'Unable to generate quiz',
          decodedBody: responseData,
        ),
      );
    } on TimeoutException {
      throw Exception(
        'Request timed out while generating quiz. Please try again.',
      );
    }
  }
}
