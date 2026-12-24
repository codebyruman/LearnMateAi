import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../core/constants/api_constants.dart';
import '../models/flashcard.dart';

class AiFlashcardsService {
  static Future<List<Flashcard>> generateFlashcards({
    required String documentId,
    required String filePath,
    int count = 10,
  }) async {
    final uri = Uri.parse('${ApiConstants.baseUrl}/flashcards-pdf');
    final request = http.MultipartRequest('POST', uri);

    request.fields['count'] = count.toString();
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
          responseData['flashcards'] is List) {
        final now = DateTime.now().toUtc();
        return (responseData['flashcards'] as List)
            .whereType<Map<String, dynamic>>()
            .map(
              (item) => Flashcard(
                id: item['id']?.toString() ?? '',
                documentId: documentId,
                front: item['front']?.toString() ?? '',
                back: item['back']?.toString() ?? '',
                createdAt: now,
              ),
            )
            .toList();
      }

      final errorMessage = responseData is Map
          ? responseData['detail']?.toString()
          : null;

      throw Exception(
        errorMessage ??
            'Unable to generate flashcards (HTTP ${response.statusCode}).',
      );
    } on TimeoutException {
      throw Exception(
        'Request timed out while generating flashcards. Please try again.',
      );
    }
  }
}
