import 'dart:async';

import 'package:http/http.dart' as http;

import '../core/constants/api_constants.dart';
import '../models/flashcard.dart';
import 'authenticated_api_client.dart';

typedef FlashcardGenerationResult = ({
  List<Flashcard> flashcards,
  int requestedCount,
  int generatedCount,
  bool complete,
});

class AiFlashcardsService {
  static const int minCards = 1;
  static const int maxCards = 50;

  static Future<List<Flashcard>> generateFlashcards({
    required String documentId,
    required String filePath,
    int count = 10,
    http.Client? client,
    AuthenticatedApiClient? apiClient,
  }) async {
    final result = await generateFlashcardsWithMeta(
      documentId: documentId,
      filePath: filePath,
      count: count,
      client: client,
      apiClient: apiClient,
    );
    return result.flashcards;
  }

  static Future<FlashcardGenerationResult> generateFlashcardsWithMeta({
    required String documentId,
    required String filePath,
    int count = 10,
    http.Client? client,
    AuthenticatedApiClient? apiClient,
  }) async {
    if (count < minCards || count > maxCards) {
      throw Exception(
        'Please select between $minCards and $maxCards flashcards.',
      );
    }

    final api = apiClient ?? AuthenticatedApiClient.instance;
    final uri = Uri.parse('${ApiConstants.baseUrl}/flashcards-pdf');

    try {
      final response = await api.sendMultipart(
        () async {
          final request = http.MultipartRequest('POST', uri);
          request.fields['count'] = count.toString();
          if (documentId.trim().isNotEmpty) {
            request.fields['document_id'] = documentId.trim();
          }
          request.files.add(
            await http.MultipartFile.fromPath('file', filePath),
          );
          return request;
        },
        timeout: const Duration(minutes: 4),
        client: client,
      );

      final responseData =
          AuthenticatedApiClient.decodeJsonSafely(response.body);

      if (response.statusCode == 200 &&
          responseData is Map &&
          responseData['flashcards'] is List) {
        final now = DateTime.now().toUtc();
        final seen = <String>{};
        final flashcards = <Flashcard>[];

        for (final item in (responseData['flashcards'] as List)) {
          if (item is! Map<String, dynamic>) continue;
          final front = item['front']?.toString().trim() ?? '';
          final back = item['back']?.toString().trim() ?? '';
          final key = front.toLowerCase();
          if (front.isEmpty || back.isEmpty || !seen.add(key)) {
            continue;
          }
          flashcards.add(
            Flashcard(
              id: item['id']?.toString() ?? 'fc${flashcards.length + 1}',
              documentId: documentId,
              front: front,
              back: back,
              createdAt: now,
            ),
          );
        }

        final requestedCount =
            (responseData['requested_count'] as num?)?.toInt() ?? count;
        final generatedCount = flashcards.length;
        final complete = (responseData['complete'] as bool?) ??
            (generatedCount >= requestedCount);

        return (
          flashcards: flashcards,
          requestedCount: requestedCount,
          generatedCount: generatedCount,
          complete: complete && generatedCount >= requestedCount,
        );
      }

      throw Exception(
        AuthenticatedApiClient.extractErrorMessage(
          response,
          fallback: 'Unable to generate flashcards',
          decodedBody: responseData,
        ),
      );
    } on TimeoutException {
      throw Exception(
        'Request timed out while generating flashcards. Please try again.',
      );
    }
  }
}
