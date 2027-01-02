import 'package:flutter/foundation.dart';

/// Namespaces local SharedPreferences keys and PDF storage directories per
/// authenticated Supabase user ID so multiple accounts on one device remain
/// strictly isolated without deleting or migrating legacy offline data.
class LocalStorageScope {
  static String? _activeUserId;
  static final List<VoidCallback> _listeners = [];

  static String? get activeUserId => _activeUserId;

  static void addScopeListener(VoidCallback listener) {
    if (!_listeners.contains(listener)) {
      _listeners.add(listener);
    }
  }

  static void removeScopeListener(VoidCallback listener) {
    _listeners.remove(listener);
  }

  /// Switches the active storage namespace and notifies registered stores.
  static void setActiveUserId(String? userId) {
    final cleaned = userId?.trim();
    final nextId = (cleaned == null || cleaned.isEmpty) ? null : cleaned;
    if (_activeUserId == nextId) return;
    _activeUserId = nextId;
    for (final listener in List<VoidCallback>.from(_listeners)) {
      listener();
    }
  }

  /// Returns a key namespaced to [activeUserId], or [rawKey] unchanged in
  /// anonymous/offline mode.
  static String scopedKey(String rawKey) {
    final uid = _activeUserId;
    if (uid == null || uid.isEmpty) return rawKey;
    return 'u_${uid}_$rawKey';
  }

  /// Returns the PDF directory subpath relative to app documents directory.
  static String scopedDocumentsFolder() {
    final uid = _activeUserId;
    if (uid == null || uid.isEmpty) return 'learnmate_pdfs';
    return 'learnmate_pdfs/$uid';
  }

  @visibleForTesting
  static void resetForTest() {
    _activeUserId = null;
  }
}
