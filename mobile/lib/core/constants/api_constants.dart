import 'dart:io';

import 'package:http/http.dart' as http;

/// Backend API configuration constants for mobile clients.
class ApiConstants {
  // Android emulator connects to the host machine via 10.0.2.2.
  static const String defaultBaseUrl = 'http://10.0.2.2:8000';

  /// Active backend base URL (configurable in Profile for physical LAN devices).
  static String baseUrl = defaultBaseUrl;

  /// Converts low-level SocketException / ClientException failures into a clear student message.
  static Exception connectionException(Object error) {
    final msg = error.toString();
    if (error is SocketException ||
        error is http.ClientException ||
        msg.contains('SocketException') ||
        msg.contains('Connection refused') ||
        msg.contains('Failed host lookup')) {
      return Exception(
        'Cannot reach the LearnMate AI server ($baseUrl). Start the backend server and tap Retry.',
      );
    }
    return error is Exception ? error : Exception(msg);
  }
}
