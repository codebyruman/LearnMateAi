import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../core/constants/api_constants.dart';
import '../models/chat_message.dart';

class AiChatService {
  static Future<String> askPdfQuestion({
    required String filePath,
    required String question,
    List<ChatMessage> history = const [],
  }) async {
    final uri = Uri.parse('${ApiConstants.baseUrl}/chat-pdf');
    final request = http.MultipartRequest('POST', uri);

    request.fields['question'] = question;
    request.fields['history'] = jsonEncode(
      history
          .map((m) => {'role': m.role, 'text': m.text})
          .toList(),
    );

    request.files.add(
      await http.MultipartFile.fromPath('file', filePath),
    );

    try {
      final streamedResponse = await request.send().timeout(
        const Duration(minutes: 2),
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
          responseData['answer'] is String) {
        return responseData['answer'] as String;
      }

      final errorMessage = responseData is Map
          ? responseData['detail']?.toString()
          : null;

      throw Exception(
        errorMessage ??
            'Unable to answer question (HTTP ${response.statusCode}).',
      );
    } on TimeoutException {
      throw Exception(
        'Request timed out while waiting for AI response. Please try again.',
      );
    }
  }
}
