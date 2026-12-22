import 'package:flutter/services.dart';

/// Invokes the native Android share sheet for plain text / Markdown content.
class ShareService {
  static const MethodChannel _channel = MethodChannel('com.learnmate.ai/share');

  static Future<void> shareText({
    required String subject,
    required String text,
  }) async {
    await _channel.invokeMethod<void>('shareText', {
      'subject': subject,
      'text': text,
    });
  }
}
