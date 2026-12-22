
import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

class AiSummaryService {
  // Android emulator connects to the computer through this address.
  static const String baseUrl = 'http://10.0.2.2:8000';

  static Future<String> summarizePdf({
    required String filePath,
  }) async {
    final uri = Uri.parse('$baseUrl/summarize-pdf');

    // Create a multipart request to upload the PDF.
    final request = http.MultipartRequest('POST', uri);

    request.files.add(
      await http.MultipartFile.fromPath(
        'file',
        filePath,
      ),
    );

    try {
      // Send the PDF to FastAPI.
      final streamedResponse = await request.send().timeout(
        const Duration(minutes: 3),
      );

      final response = await http.Response.fromStream(
        streamedResponse,
      );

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
          responseData['summary'] is String) {
        return responseData['summary'] as String;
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
    }
  }
}
