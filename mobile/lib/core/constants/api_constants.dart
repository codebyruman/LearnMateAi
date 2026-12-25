/// Backend API configuration constants for mobile clients.
class ApiConstants {
  // Android emulator connects to the host machine via 10.0.2.2.
  static const String defaultBaseUrl = 'http://10.0.2.2:8000';

  /// Active backend base URL (configurable in Profile for physical LAN devices).
  static String baseUrl = defaultBaseUrl;
}
