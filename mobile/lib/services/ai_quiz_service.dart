import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../core/constants/api_constants.dart';
import '../models/quiz_question.dart';

class AiQuizService {
  static Future<List<QuizQuestion>> generateQuiz({
    required String filePath,
    int numQuestions = 5,
    String difficulty = 'medium',
  }) async {
    final uri = Uri.parse('${ApiConstants.baseUrl}/quiz-pdf');
    final request = http.MultipartRequest('POST', uri);

    request.fields['num_questions'] = numQuestions.toString();
    request.fields['difficulty'] = difficulty;

    request.files.add(
      await http.MultipartFile.fromPath('file', filePath),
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

      if (response.statusCode == 200 &&
          responseData is Map &&
          responseData['questions'] is List) {
        return (responseData['questions'] as List)
            .whereType<Map<String, dynamic>>()
            .map(QuizQuestion.fromJson)
            .toList();
      }

      final errorMessage = responseData is Map
          ? responseData['detail']?.toString()
          : null;

      throw Exception(
        errorMessage ??
            'Unable to generate quiz (HTTP ${response.statusCode}).',
      );
    } on TimeoutException {
      throw Exception(
        'Request timed out while generating quiz. Please try again.',
      );
    }
  }
}
