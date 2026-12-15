
import 'dart:convert';
import 'dart:io';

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

    // Send the PDF to FastAPI.
    final streamedResponse = await request.send().timeout(
      const Duration(minutes: 3),
    );

    final response = await http.Response.fromStream(
      streamedResponse,
    );

    final responseData = jsonDecode(response.body);

    if (response.statusCode == 200) {
      return responseData['summary'] as String;
    }

    final errorMessage = responseData is Map
        ? responseData['detail']?.toString()
        : null;

    throw Exception(
      errorMessage ?? 'Unable to generate PDF summary.',
    );
  }
}
