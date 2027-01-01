import 'dart:async';

import 'package:http/http.dart' as http;

import '../core/constants/api_constants.dart';
import '../models/flashcard.dart';
import 'authenticated_api_client.dart';
import 'document_storage_service.dart';
import 'pdf_storage_service.dart';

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
    String? storagePath,
    int count = 10,
    http.Client? client,
    AuthenticatedApiClient? apiClient,
    PdfStorageService? pdfStorage,
  }) async {
    final result = await generateFlashcardsWithMeta(
      documentId: documentId,
      filePath: filePath,
      storagePath: storagePath,
      count: count,
      client: client,
      apiClient: apiClient,
      pdfStorage: pdfStorage,
    );
    return result.flashcards;
  }

  static Future<FlashcardGenerationResult> generateFlashcardsWithMeta({
    required String documentId,
    required String filePath,
    String? storagePath,
    int count = 10,
    http.Client? client,
    AuthenticatedApiClient? apiClient,
    PdfStorageService? pdfStorage,
  }) async {
    if (count < minCards || count > maxCards) {
      throw Exception(
        'Please select between $minCards and $maxCards flashcards.',
      );
    }

    final uri = Uri.parse('${ApiConstants.baseUrl}/flashcards-pdf');

    try {
      final response = await DocumentStorageService.sendPdfAiRequest(
        uri: uri,
        filePath: filePath,
        documentId: documentId,
        storagePath: storagePath,
        fields: {'count': count.toString()},
        timeout: const Duration(minutes: 4),
        client: client,
        apiClient: apiClient,
        pdfStorage: pdfStorage,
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
