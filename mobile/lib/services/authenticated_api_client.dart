import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../core/constants/api_constants.dart';
import 'auth_service.dart';
import 'supabase_service.dart';

/// Centralized HTTP client for all LearnMate AI backend calls.
/// - Attaches `Authorization: Bearer <token>` in cloud/authenticated mode.
/// - Never attaches `X-User-Id` or `local_default` to cloud requests.
/// - Attempts at most one session refresh + retry on `HTTP 401`.
/// - Surfaces friendly `Retry-After` guidance on `HTTP 429`.
class AuthenticatedApiClient {
  final AuthService _authService;
  final bool Function() _isSupabaseReady;
  final String Function() _getBaseUrl;
  final bool _isDebugBuild;

  AuthenticatedApiClient({
    AuthService? authService,
    bool Function()? isSupabaseReady,
    String Function()? getBaseUrl,
    bool? isDebugBuild,
  })  : _authService = authService ?? AuthService.instance,
        _isSupabaseReady = isSupabaseReady ?? (() => SupabaseService.isReady),
        _getBaseUrl = getBaseUrl ?? (() => ApiConstants.baseUrl),
        _isDebugBuild = isDebugBuild ?? kDebugMode;

  static final AuthenticatedApiClient instance = AuthenticatedApiClient();

  /// Returns true when [url] points to a public/cloud host rather than local loopback/emulator/LAN.
  static bool isCloudBackendUrl(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null || uri.host.isEmpty) return false;
    if (uri.scheme.toLowerCase() == 'https') return true;
    final host = uri.host.toLowerCase();
    if (host == '10.0.2.2' || host == 'localhost' || host == '127.0.0.1') {
      return false;
    }
    final ipv4 = RegExp(r'^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$')
        .firstMatch(host);
    if (ipv4 != null) {
      final a = int.tryParse(ipv4.group(1)!) ?? -1;
      final b = int.tryParse(ipv4.group(2)!) ?? -1;
      if (a == 10 || (a == 192 && b == 168) || (a == 172 && b >= 16 && b <= 31)) {
        return false;
      }
    }
    return true;
  }

  bool get isCloudAuthRequired =>
      _isSupabaseReady() || isCloudBackendUrl(_getBaseUrl());

  Future<Map<String, String>> buildHeaders({
    bool isJson = false,
    String? overrideAccessToken,
  }) async {
    final headers = <String, String>{
      if (isJson) 'Content-Type': 'application/json',
    };

    if (isCloudAuthRequired) {
      if (!_isSupabaseReady()) {
        throw const AuthUserFailure(
          'Cloud authentication is not initialized. Check Supabase configuration and sign in.',
        );
      }
      final token =
          overrideAccessToken ?? await _authService.getAccessToken();
      if (token == null || token.trim().isEmpty) {
        throw const AuthUserFailure(
          'Please sign in to your LearnMate AI account to continue.',
        );
      }
      headers['Authorization'] = 'Bearer ${token.trim()}';
      return headers;
    }

    // Offline local emulator development mode only
    if (_isDebugBuild) {
      headers['X-User-Id'] = 'local_default';
    }
    return headers;
  }

  Future<http.Response> get(
    Uri uri, {
    Duration timeout = const Duration(seconds: 20),
    http.Client? client,
  }) {
    return _executeWithAuthRetry(
      timeout: timeout,
      client: client,
      sendAttempt: (activeClient, headers) =>
          activeClient.get(uri, headers: headers),
    );
  }

  Future<http.Response> postJson(
    Uri uri, {
    required String body,
    Duration timeout = const Duration(minutes: 2),
    http.Client? client,
  }) {
    return _executeWithAuthRetry(
      isJson: true,
      timeout: timeout,
      client: client,
      sendAttempt: (activeClient, headers) =>
          activeClient.post(uri, headers: headers, body: body),
    );
  }

  /// Sends URL-encoded form data (e.g. `storage_path` + request fields) without
  /// uploading raw PDF bytes, retrying once on `HTTP 401` after token refresh.
  Future<http.Response> postForm(
    Uri uri, {
    required Map<String, String> fields,
    Duration timeout = const Duration(minutes: 3),
    http.Client? client,
  }) {
    return _executeWithAuthRetry(
      timeout: timeout,
      client: client,
      sendAttempt: (activeClient, headers) =>
          activeClient.post(uri, headers: headers, body: fields),
    );
  }

  Future<http.Response> delete(
    Uri uri, {
    Duration timeout = const Duration(seconds: 12),
    http.Client? client,
  }) {
    return _executeWithAuthRetry(
      timeout: timeout,
      client: client,
      sendAttempt: (activeClient, headers) =>
          activeClient.delete(uri, headers: headers),
    );
  }

  Future<http.Response> sendMultipart(
    Future<http.MultipartRequest> Function() buildRequest, {
    Duration timeout = const Duration(minutes: 3),
    http.Client? client,
  }) {
    return _executeWithAuthRetry(
      timeout: timeout,
      client: client,
      sendAttempt: (activeClient, headers) async {
        final request = await buildRequest();
        request.headers.addAll(headers);
        final streamed = await activeClient.send(request);
        return http.Response.fromStream(streamed);
      },
    );
  }

  Future<http.Response> _executeWithAuthRetry({
    required Future<http.Response> Function(
      http.Client activeClient,
      Map<String, String> headers,
    ) sendAttempt,
    required Duration timeout,
    bool isJson = false,
    http.Client? client,
  }) async {
    final ownedClient = client == null;
    final activeClient = client ?? http.Client();

    try {
      final firstHeaders = await buildHeaders(isJson: isJson);
      var response = await sendAttempt(activeClient, firstHeaders).timeout(timeout);

      if (response.statusCode == 401 && isCloudAuthRequired) {
        final refreshedToken = await _authService.refreshAccessToken();
        if (refreshedToken == null || refreshedToken.trim().isEmpty) {
          throw const AuthUserFailure(
            'Your session has expired. Please sign in again.',
          );
        }

        final retryHeaders = await buildHeaders(
          isJson: isJson,
          overrideAccessToken: refreshedToken,
        );
        response = await sendAttempt(activeClient, retryHeaders).timeout(timeout);
        if (response.statusCode == 401) {
          await _authService.markSessionExpired();
          throw const AuthUserFailure(
            'Your session has expired. Please sign in again.',
          );
        }
      }

      return response;
    } on SocketException catch (error) {
      throw ApiConstants.connectionException(error);
    } on http.ClientException catch (error) {
      throw ApiConstants.connectionException(error);
    } finally {
      if (ownedClient) {
        activeClient.close();
      }
    }
  }

  static dynamic decodeJsonSafely(String body) {
    if (body.isEmpty) return null;
    try {
      return jsonDecode(body);
    } on FormatException {
      return null;
    }
  }

  /// Consistent, user-safe HTTP error extraction covering 401, 429 (`Retry-After`),
  /// and sanitized 5xx error responses.
  static String extractErrorMessage(
    http.Response response, {
    required String fallback,
    dynamic decodedBody,
  }) {
    final status = response.statusCode;

    if (status == 401) {
      return 'Your session has expired. Please sign in again.';
    }

    if (status == 429) {
      final retryHeader = response.headers['retry-after']?.trim();
      final waitSeconds =
          retryHeader != null ? int.tryParse(retryHeader) : null;
      if (waitSeconds != null && waitSeconds > 0) {
        return 'Temporary request limit reached. Please wait $waitSeconds seconds before trying again.';
      }
      return 'Temporary request limit reached. Please wait a moment and try again.';
    }

    final data = decodedBody ?? decodeJsonSafely(response.body);
    if (data is Map && data['detail'] != null) {
      final detail = data['detail'].toString().trim();
      if (detail.isNotEmpty &&
          detail.length <= 240 &&
          !detail.startsWith('<') &&
          !detail.toLowerCase().contains('traceback')) {
        return detail;
      }
    }

    if (status >= 500) {
      return 'Server error occurred (HTTP $status). Please try again shortly.';
    }
    return '$fallback (HTTP $status).';
  }
}
