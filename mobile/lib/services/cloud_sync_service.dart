import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/chat_message.dart';
import '../models/flashcard.dart';
import '../models/quiz_question.dart';
import '../models/study_activity.dart';
import '../models/study_note.dart';
import '../models/study_task.dart';
import 'ai_chat_service.dart';
import 'auth_service.dart';
import 'chat_storage_service.dart';
import 'document_storage_service.dart';
import 'flashcards_storage_service.dart';
import 'local_storage_scope.dart';
import 'pdf_storage_service.dart';
import 'profile_storage_service.dart';
import 'quiz_storage_service.dart';
import 'study_history_service.dart';
import 'study_notes_storage_service.dart';
import 'study_planner_storage_service.dart';
import 'supabase_service.dart';

enum CloudSyncStatus {
  offline,
  idle,
  syncing,
  synced,
  partialError,
  error,
}

class CloudSyncState {
  final CloudSyncStatus status;
  final DateTime? lastSyncedAt;
  final String? errorMessage;
  final List<String> failedScopes;

  const CloudSyncState({
    required this.status,
    this.lastSyncedAt,
    this.errorMessage,
    this.failedScopes = const [],
  });

  bool get isSyncing => status == CloudSyncStatus.syncing;
}

class PendingSyncOp {
  static int _nextSeq = 0;

  final String opId;
  final String key;
  final String entity;
  final String op; // upsert | replace_doc | delete | delete_by_doc | clear_all
  final String? documentId;
  final Map<String, dynamic> payload;
  final DateTime timestamp;

  PendingSyncOp({
    String? opId,
    required this.key,
    required this.entity,
    required this.op,
    this.documentId,
    this.payload = const {},
    required this.timestamp,
  }) : opId = (opId != null && opId.isNotEmpty)
            ? opId
            : '${++_nextSeq}_${timestamp.microsecondsSinceEpoch}';

  Map<String, dynamic> toJson() => {
        'opId': opId,
        'key': key,
        'entity': entity,
        'op': op,
        if (documentId != null) 'documentId': documentId,
        'payload': payload,
        'timestamp': timestamp.toIso8601String(),
      };

  factory PendingSyncOp.fromJson(Map<String, dynamic> json) {
    return PendingSyncOp(
      opId: json['opId']?.toString(),
      key: json['key']?.toString() ?? '',
      entity: json['entity']?.toString() ?? '',
      op: json['op']?.toString() ?? 'upsert',
      documentId: json['documentId'] as String?,
      payload: json['payload'] is Map
          ? Map<String, dynamic>.from(json['payload'] as Map)
          : const {},
      timestamp: DateTime.tryParse(json['timestamp']?.toString() ?? '') ??
          DateTime.now().toUtc(),
    );
  }
}

/// Abstract PostgREST + Storage download gateway so automated tests run
/// deterministically without live Supabase credentials.
abstract class CloudSyncGateway {
  Future<List<Map<String, dynamic>>> fetchTableRows(
    String table, {
    String? orderBy,
    bool ascending = true,
  });

  Future<void> upsertRow(
    String table,
    Map<String, dynamic> values, {
    String? onConflict,
  });

  Future<void> upsertRows(
    String table,
    List<Map<String, dynamic>> values, {
    String? onConflict,
  });

  Future<void> deleteRowsMatch(String table, Map<String, Object> filters);

  Future<Uint8List> downloadStoragePdf(String storagePath);

  Future<String?> fetchStorageOriginalFilename(String storagePath);
}

class SupabaseCloudSyncGateway implements CloudSyncGateway {
  const SupabaseCloudSyncGateway();

  SupabaseClient get _client {
    final client = SupabaseService.clientOrNull;
    if (client == null) {
      throw const AuthUserFailure(
        'Cloud sync is unavailable because Supabase is not initialized.',
      );
    }
    return client;
  }

  @override
  Future<List<Map<String, dynamic>>> fetchTableRows(
    String table, {
    String? orderBy,
    bool ascending = true,
  }) async {
    final dynamic raw = orderBy != null
        ? await _client.from(table).select().order(orderBy, ascending: ascending)
        : await _client.from(table).select();
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
  }

  @override
  Future<void> upsertRow(
    String table,
    Map<String, dynamic> values, {
    String? onConflict,
  }) async {
    await _client.from(table).upsert(values, onConflict: onConflict);
  }

  @override
  Future<void> upsertRows(
    String table,
    List<Map<String, dynamic>> values, {
    String? onConflict,
  }) async {
    if (values.isEmpty) return;
    await _client.from(table).upsert(values, onConflict: onConflict);
  }

  @override
  Future<void> deleteRowsMatch(String table, Map<String, Object> filters) async {
    await _client.from(table).delete().match(filters);
  }

  @override
  Future<Uint8List> downloadStoragePdf(String storagePath) {
    return _client.storage.from(PdfStorageService.bucketName).download(storagePath);
  }

  @override
  Future<String?> fetchStorageOriginalFilename(String storagePath) async {
    try {
      final info = await _client.storage
          .from(PdfStorageService.bucketName)
          .info(storagePath);
      final raw = info.metadata?['original_filename']?.toString().trim() ?? '';
      if (raw.isEmpty) return null;
      return PdfStorageService.sanitizeFilename(raw);
    } catch (_) {
      return null;
    }
  }
}

/// Centralized bidirectional synchronization & PDF restoration coordinator
/// across all Supabase PostgreSQL study tables and private `user-pdfs` Storage.
class CloudSyncService {
  static const Duration defaultSyncCooldown = Duration(minutes: 5);

  static final CloudSyncService _defaultInstance = CloudSyncService();
  static CloudSyncService? _instanceOverride;
  static CloudSyncService get instance => _instanceOverride ?? _defaultInstance;

  @visibleForTesting
  static set instanceOverride(CloudSyncService? override) {
    _instanceOverride = override;
  }

  final CloudSyncGateway _gateway;
  final AuthService _authService;
  final PdfStorageService _pdfStorage;
  final bool Function() _isSupabaseReady;
  final Duration _syncCooldown;
  final Future<void> Function() _flushRagDeletes;

  final ValueNotifier<CloudSyncState> stateListenable =
      ValueNotifier<CloudSyncState>(
    const CloudSyncState(status: CloudSyncStatus.idle),
  );

  Future<CloudSyncState>? _syncInFlight;
  String? _syncInFlightUserId;
  bool _inFlightIsFullSync = false;
  Future<void> _outboxMutex = Future<void>.value();
  final Map<String, Future<String>> _downloadInFlight = {};
  bool _authBound = false;
  String? _lastBoundUserId;

  CloudSyncService({
    CloudSyncGateway? gateway,
    AuthService? authService,
    PdfStorageService? pdfStorage,
    bool Function()? isSupabaseReady,
    Duration? syncCooldown,
    Future<void> Function()? flushRagDeletes,
  })  : _gateway = gateway ?? const SupabaseCloudSyncGateway(),
        _authService = authService ?? AuthService.instance,
        _pdfStorage = pdfStorage ?? PdfStorageService.instance,
        _isSupabaseReady = isSupabaseReady ?? (() => SupabaseService.isReady),
        _syncCooldown = syncCooldown ?? defaultSyncCooldown,
        _flushRagDeletes = flushRagDeletes ?? AiChatService.flushPendingDeletions;

  static String get _outboxKey =>
      LocalStorageScope.scopedKey('pending_cloud_sync_ops');
  static String get _lastSyncPrefKey =>
      LocalStorageScope.scopedKey('cloud_last_synced_at');
  static String get _profileUpdatedAtKey =>
      LocalStorageScope.scopedKey('profile_updated_at');
  static String _quizUpdatedAtKey(String documentId) =>
      LocalStorageScope.scopedKey('quiz_updated_at_$documentId');

  CloudSyncState get state => stateListenable.value;

  bool get isCloudSyncEnabled =>
      _isSupabaseReady() &&
      _authService.snapshot.status == AuthGateStatus.authenticated &&
      _authService.currentUser != null;

  /// Binds once to [AuthService] state changes so startup session restoration,
  /// login, and account switching trigger scoped synchronization automatically.
  void bindAuthLifecycle() {
    if (_authBound) return;
    _authBound = true;
    _authService.stateListenable.addListener(_onAuthChanged);
    _onAuthChanged();
  }

  void _onAuthChanged() {
    final snap = _authService.snapshot;
    final currentUid = snap.session?.user.id.trim();
    if (currentUid != _lastBoundUserId) {
      _lastBoundUserId = currentUid;
      _downloadInFlight.clear();
      if (snap.status == AuthGateStatus.authenticated && currentUid != null) {
        stateListenable.value = const CloudSyncState(status: CloudSyncStatus.idle);
        _launchBackgroundSync(() => syncIfNeeded());
      } else {
        stateListenable.value = CloudSyncState(
          status: snap.status == AuthGateStatus.offlineUnconfigured
              ? CloudSyncStatus.offline
              : CloudSyncStatus.idle,
        );
      }
      return;
    }

    if (snap.status == AuthGateStatus.authenticated &&
        stateListenable.value.status == CloudSyncStatus.offline) {
      _launchBackgroundSync(() => syncIfNeeded());
    }
  }

  void _launchBackgroundSync(Future<CloudSyncState> Function() task) {
    unawaited(
      task().catchError((Object error) {
        debugPrint('[SYNC] Deferred background sync failed (${error.runtimeType})');
        return state;
      }),
    );
  }

  /// Runs a sync on startup/login only if stale or missing prior completion.
  Future<CloudSyncState> syncIfNeeded() => syncNow(force: false);

  /// Runs a passive sync on app resume only when cooldown elapsed.
  Future<CloudSyncState> syncIfStale() => syncNow(force: false);

  Future<T> _withOutboxLock<T>(Future<T> Function() action) {
    final prev = _outboxMutex;
    final completer = Completer<void>();
    _outboxMutex = completer.future;
    return prev.then((_) => action()).whenComplete(() {
      if (!completer.isCompleted) {
        completer.complete();
      }
    });
  }

  /// Enqueues an offline/online mutation for background push and triggers a
  /// non-blocking outbox flush when authenticated. Safe no-op in offline dev mode.
  Future<void> enqueueMutation(
    PendingSyncOp op, {
    bool flushInBackground = true,
  }) async {
    if (!_isSupabaseReady() || _authService.currentUser == null) return;
    final scopeUid = LocalStorageScope.activeUserId;
    if (scopeUid == null || scopeUid.isEmpty) return;

    await _withOutboxLock(() async {
      final prefs = await SharedPreferences.getInstance();
      final ops = _decodeOutbox(prefs.getStringList(_outboxKey) ?? []);
      ops.removeWhere((existing) => existing.key == op.key);
      ops.add(op);
      await prefs.setStringList(
        _outboxKey,
        ops.map((e) => jsonEncode(e.toJson())).toList(),
      );
    });
    if (flushInBackground && _syncInFlight == null) {
      _launchBackgroundSync(() => flushOutboxOnly());
    }
  }

  /// Pushes queued local mutations without re-downloading all cloud tables.
  Future<CloudSyncState> flushOutboxOnly() =>
      syncNow(force: false, pushOnly: true);

  /// Coalesced singleflight bidirectional sync. Never runs without an active
  /// Supabase user session; respects account switching throughout execution.
  Future<CloudSyncState> syncNow({
    bool force = true,
    bool pushOnly = false,
  }) async {
    final activeUid = _authService.currentUser?.id.trim();
    while (_syncInFlight != null) {
      final accountSwitched =
          _syncInFlightUserId != null && _syncInFlightUserId != activeUid;
      final upgradingToFull = force && !_inFlightIsFullSync;
      if (accountSwitched || upgradingToFull) {
        await _syncInFlight!;
      } else {
        return _syncInFlight!;
      }
    }
    _syncInFlightUserId = activeUid;
    _inFlightIsFullSync = !pushOnly;
    final future = _runSync(force: force, pushOnly: pushOnly);
    _syncInFlight = future;
    future.whenComplete(() {
      if (identical(_syncInFlight, future)) {
        _syncInFlight = null;
        _syncInFlightUserId = null;
        _inFlightIsFullSync = false;
      }
    });
    return future;
  }

  Future<CloudSyncState> _runSync({
    required bool force,
    required bool pushOnly,
  }) async {
    final gateStatus = _authService.snapshot.status;
    if (!_isSupabaseReady() || gateStatus == AuthGateStatus.offlineUnconfigured) {
      final offlineState = CloudSyncState(
        status: CloudSyncStatus.offline,
        lastSyncedAt: state.lastSyncedAt,
      );
      stateListenable.value = offlineState;
      return offlineState;
    }

    if (gateStatus != AuthGateStatus.authenticated) {
      final unauthState = CloudSyncState(
        status: CloudSyncStatus.error,
        lastSyncedAt: state.lastSyncedAt,
        errorMessage: 'Please sign in again to synchronize your study data.',
      );
      stateListenable.value = unauthState;
      return unauthState;
    }

    final token = await _authService.getAccessToken();
    final userId = _authService.currentUser?.id.trim();
    if (token == null || token.trim().isEmpty || userId == null || userId.isEmpty) {
      final unauthState = CloudSyncState(
        status: CloudSyncStatus.error,
        lastSyncedAt: state.lastSyncedAt,
        errorMessage: 'Please sign in again to synchronize your study data.',
      );
      stateListenable.value = unauthState;
      return unauthState;
    }

    if (LocalStorageScope.activeUserId != userId) {
      return state;
    }

    final prefs = await SharedPreferences.getInstance();
    final savedLastSync =
        DateTime.tryParse(prefs.getString(_lastSyncPrefKey) ?? '');
    final pendingOps = await getPendingOps();
    final isWithinCooldown = savedLastSync != null &&
        DateTime.now().toUtc().difference(savedLastSync) < _syncCooldown;

    if (!force && pendingOps.isEmpty && (pushOnly || isWithinCooldown)) {
      final freshState = CloudSyncState(
        status: savedLastSync != null ? CloudSyncStatus.synced : state.status,
        lastSyncedAt: savedLastSync ?? state.lastSyncedAt,
      );
      stateListenable.value = freshState;
      return freshState;
    }

    if (pushOnly) {
      final flushFailed = <String>{};
      String? flushError;
      final remaining = <PendingSyncOp>[];
      await _flushOutbox(
        userId: userId,
        ops: pendingOps,
        failedScopes: flushFailed,
        onError: (msg) => flushError ??= msg,
        remainingOut: remaining,
      );
      if (!_isSameActiveUser(userId)) return _abortedState();
      await _reconcileFlushedOutbox(
        attemptedOps: pendingOps,
        failedOps: remaining,
      );
      if (flushFailed.isEmpty) {
        final now = DateTime.now().toUtc();
        await prefs.setString(_lastSyncPrefKey, now.toIso8601String());
        final okState = CloudSyncState(
          status: CloudSyncStatus.synced,
          lastSyncedAt: now,
        );
        stateListenable.value = okState;
        return okState;
      }
      final partialState = CloudSyncState(
        status: CloudSyncStatus.partialError,
        lastSyncedAt: savedLastSync ?? state.lastSyncedAt,
        errorMessage: flushError,
        failedScopes: flushFailed.toList(),
      );
      stateListenable.value = partialState;
      return partialState;
    }

    stateListenable.value = CloudSyncState(
      status: CloudSyncStatus.syncing,
      lastSyncedAt: savedLastSync ?? state.lastSyncedAt,
    );

    final failedScopes = <String>{};
    String? firstErrorMessage;

    void recordFailure(String scope, Object error) {
      failedScopes.add(scope);
      firstErrorMessage ??= _friendlySyncError(error);
    }

    // Phase 0: Flush queued RAG & Storage document deletions cleanly.
    try {
      await _flushRagDeletes();
    } catch (e) {
      recordFailure('rag_deletes', e);
    }
    try {
      await _pdfStorage.flushPendingStorageDeletions();
    } catch (e) {
      recordFailure('storage_deletes', e);
    }

    if (!_isSameActiveUser(userId)) {
      return _abortedState();
    }

    // Phase A: Flush pending local study-data outbox in dependency order.
    final remainingOps = <PendingSyncOp>[];
    final knownDocIds = await _flushOutbox(
      userId: userId,
      ops: pendingOps,
      failedScopes: failedScopes,
      onError: (msg) => firstErrorMessage ??= msg,
      remainingOut: remainingOps,
    );
    if (!_isSameActiveUser(userId)) {
      return _abortedState();
    }
    await _reconcileFlushedOutbox(
      attemptedOps: pendingOps,
      failedOps: remainingOps,
    );

    final latestOutbox = await getPendingOps();
    final dirtyEntities = latestOutbox.map((o) => o.entity).toSet();

    // Phase B: Pull cloud tables & merge cleanly into user-scoped SharedPreferences.
    // B1. Profile
    if (!dirtyEntities.contains('profiles')) {
      try {
        await _pullAndMergeProfile(userId);
      } catch (e) {
        recordFailure('profiles', e);
      }
    }

    // B2. Documents + Missing PDF Download & Validation
    final syncedDocIds = Set<String>.from(knownDocIds);
    try {
      final cloudIds = await _pullAndMergeDocuments(
        userId: userId,
        failedScopes: failedScopes,
        onDownloadError: (msg) => firstErrorMessage ??= msg,
      );
      syncedDocIds.addAll(cloudIds);
    } catch (e) {
      recordFailure('documents', e);
    }

    if (!_isSameActiveUser(userId)) {
      return _abortedState();
    }

    // B3. Bookmarks
    if (!dirtyEntities.contains('bookmarks')) {
      try {
        await _pullAndMergeBookmarks(userId, syncedDocIds);
      } catch (e) {
        recordFailure('bookmarks', e);
      }
    }

    // B4. Study Notes
    if (!dirtyEntities.contains('study_notes')) {
      try {
        await _pullAndMergeStudyNotes(userId, syncedDocIds);
      } catch (e) {
        recordFailure('study_notes', e);
      }
    }

    // B5. Chat Messages
    if (!dirtyEntities.contains('chat_messages')) {
      try {
        await _pullAndMergeChatMessages(userId, syncedDocIds);
      } catch (e) {
        recordFailure('chat_messages', e);
      }
    }

    // B6. Quizzes
    if (!dirtyEntities.contains('quizzes')) {
      try {
        await _pullAndMergeQuizzes(userId, syncedDocIds);
      } catch (e) {
        recordFailure('quizzes', e);
      }
    }

    // B7. Quiz Attempts
    if (!dirtyEntities.contains('quiz_attempts')) {
      try {
        await _pullAndMergeQuizAttempts(userId, syncedDocIds);
      } catch (e) {
        recordFailure('quiz_attempts', e);
      }
    }

    // B8. Flashcards
    if (!dirtyEntities.contains('flashcards')) {
      try {
        await _pullAndMergeFlashcards(userId, syncedDocIds);
      } catch (e) {
        recordFailure('flashcards', e);
      }
    }

    // B9. Study Activities
    if (!dirtyEntities.contains('study_activities')) {
      try {
        await _pullAndMergeStudyActivities(userId);
      } catch (e) {
        recordFailure('study_activities', e);
      }
    }

    // B10. Study Tasks
    if (!dirtyEntities.contains('study_tasks')) {
      try {
        await _pullAndMergeStudyTasks(userId);
      } catch (e) {
        recordFailure('study_tasks', e);
      }
    }

    if (!_isSameActiveUser(userId)) {
      return _abortedState();
    }

    if (failedScopes.isEmpty) {
      final now = DateTime.now().toUtc();
      await prefs.setString(_lastSyncPrefKey, now.toIso8601String());
      final okState = CloudSyncState(
        status: CloudSyncStatus.synced,
        lastSyncedAt: now,
      );
      stateListenable.value = okState;
      return okState;
    }

    final totalScopes = 10;
    final partial = failedScopes.length < totalScopes;
    final failState = CloudSyncState(
      status: partial ? CloudSyncStatus.partialError : CloudSyncStatus.error,
      lastSyncedAt: savedLastSync ?? state.lastSyncedAt,
      errorMessage: firstErrorMessage ??
          'Some study data could not be synced. Tap retry to finish.',
      failedScopes: failedScopes.toList(),
    );
    stateListenable.value = failState;
    return failState;
  }

  bool _isSameActiveUser(String expectedUserId) {
    return LocalStorageScope.activeUserId == expectedUserId &&
        _authService.currentUser?.id.trim() == expectedUserId;
  }

  CloudSyncState _abortedState() {
    final aborted = const CloudSyncState(status: CloudSyncStatus.idle);
    stateListenable.value = aborted;
    return aborted;
  }

  Future<List<PendingSyncOp>> getPendingOps() async {
    final prefs = await SharedPreferences.getInstance();
    return _decodeOutbox(prefs.getStringList(_outboxKey) ?? []);
  }

  Future<void> _setPendingOps(List<PendingSyncOp> ops) async {
    final prefs = await SharedPreferences.getInstance();
    if (ops.isEmpty) {
      await prefs.remove(_outboxKey);
    } else {
      await prefs.setStringList(
        _outboxKey,
        ops.map((e) => jsonEncode(e.toJson())).toList(),
      );
    }
  }

  static List<PendingSyncOp> _decodeOutbox(List<String> raw) {
    final list = <PendingSyncOp>[];
    for (final item in raw) {
      try {
        final decoded = jsonDecode(item);
        if (decoded is Map<String, dynamic>) {
          final op = PendingSyncOp.fromJson(decoded);
          if (op.key.isNotEmpty && op.entity.isNotEmpty) {
            list.add(op);
          }
        }
      } catch (_) {
        // Ignore malformed queue entries safely.
      }
    }
    return list;
  }

  Future<void> _reconcileFlushedOutbox({
    required List<PendingSyncOp> attemptedOps,
    required List<PendingSyncOp> failedOps,
  }) async {
    if (attemptedOps.isEmpty) return;
    final failedIds = {for (final f in failedOps) f.opId};
    final completedIds = <String>{
      for (final op in attemptedOps)
        if (!failedIds.contains(op.opId)) op.opId,
    };
    if (completedIds.isEmpty) return;

    await _withOutboxLock(() async {
      final current = await getPendingOps();
      final next =
          current.where((op) => !completedIds.contains(op.opId)).toList();
      await _setPendingOps(next);
    });
  }

  Future<Set<String>> _flushOutbox({
    required String userId,
    required List<PendingSyncOp> ops,
    required Set<String> failedScopes,
    required void Function(String) onError,
    required List<PendingSyncOp> remainingOut,
  }) async {
    if (ops.isEmpty) return const {};

    final syncedDocIds = <String>{};
    final localDocs = await DocumentStorageService.getSavedDocuments();
    final localDocsById = {for (final d in localDocs) d.id: d};

    final needsParentCheck = ops.any((op) =>
        op.entity != 'profiles' &&
        op.entity != 'study_tasks' &&
        op.op != 'delete' &&
        op.op != 'delete_by_doc' &&
        op.op != 'clear_all');

    if (needsParentCheck) {
      for (final doc in localDocs) {
        if (doc.storagePath != null && doc.storagePath!.isNotEmpty) {
          syncedDocIds.add(doc.id);
        }
      }
      final missingLocally = ops.any((op) =>
          op.documentId != null && !syncedDocIds.contains(op.documentId));
      if (missingLocally) {
        try {
          final cloudDocs = await _gateway.fetchTableRows('documents');
          for (final row in cloudDocs) {
            final id = row['id']?.toString() ?? '';
            if (id.isNotEmpty) syncedDocIds.add(id);
          }
        } catch (_) {
          // Local check remains fallback; ensureParentDocUploaded uploads if needed.
        }
      }
    }

    Future<bool> ensureParentDocUploaded(String? docId) async {
      if (docId == null || docId.isEmpty) return false;
      if (syncedDocIds.contains(docId)) return true;
      final localDoc = localDocsById[docId];
      if (localDoc == null) {
        // Parent document was already deleted locally & remotely -> drop orphaned child op.
        return false;
      }
      if (!File(localDoc.path).existsSync()) return false;
      final path = await _pdfStorage.uploadDocument(
        documentId: localDoc.id,
        filePath: localDoc.path,
        originalName: localDoc.name,
        existingStoragePath: localDoc.storagePath,
      );
      await DocumentStorageService.upsertLocalDocument(
        localDoc.copyWith(storagePath: path),
      );
      syncedDocIds.add(docId);
      return true;
    }

    // Flush profiles + documents ops first, then document-scoped children.
    final ordered = [...ops]..sort((a, b) {
        int rank(PendingSyncOp o) {
          if (o.entity == 'profiles') return 0;
          if (o.entity == 'documents') return 1;
          return 2;
        }
        final r = rank(a).compareTo(rank(b));
        return r != 0 ? r : a.timestamp.compareTo(b.timestamp);
      });

    for (final op in ordered) {
      if (!_isSameActiveUser(userId)) break;
      try {
        switch (op.entity) {
          case 'profiles':
            await _gateway.upsertRow(
              'profiles',
              {
                'id': userId,
                'display_name': op.payload['display_name'] ?? 'LearnMate Student',
                'email': op.payload['email'],
                'daily_goal_minutes':
                    ((op.payload['daily_goal_minutes'] as num?)?.toInt() ?? 45)
                        .clamp(5, 600),
              },
              onConflict: 'id',
            );
            break;

          case 'bookmarks':
            final docId = op.documentId ?? op.payload['document_id']?.toString();
            final page = (op.payload['page_number'] as num?)?.toInt();
            if (docId == null || page == null) break;
            if (op.op == 'delete') {
              await _gateway.deleteRowsMatch('bookmarks', {
                'user_id': userId,
                'document_id': docId,
                'page_number': page,
              });
            } else {
              if (!await ensureParentDocUploaded(docId)) break;
              await _gateway.upsertRow(
                'bookmarks',
                {
                  'user_id': userId,
                  'document_id': docId,
                  'page_number': page,
                },
                onConflict: 'user_id,document_id,page_number',
              );
            }
            break;

          case 'study_notes':
            final docId = op.documentId ?? op.payload['document_id']?.toString();
            if (docId == null) break;
            if (op.op == 'delete' || op.op == 'delete_by_doc') {
              await _gateway.deleteRowsMatch('study_notes', {
                'user_id': userId,
                'document_id': docId,
              });
            } else {
              if (!await ensureParentDocUploaded(docId)) break;
              await _gateway.upsertRow(
                'study_notes',
                {
                  'id': op.payload['id'] ?? 'note_$docId',
                  'user_id': userId,
                  'document_id': docId,
                  'title': op.payload['title'] ?? 'Study Notes',
                  'content_markdown': op.payload['content_markdown'] ?? '',
                  'structured_summary': op.payload['structured_summary'],
                  'topics': op.payload['topics'] ?? const [],
                  'created_at': op.payload['created_at'] ??
                      DateTime.now().toUtc().toIso8601String(),
                },
                onConflict: 'user_id,document_id',
              );
            }
            break;

          case 'chat_messages':
            final docId = op.documentId ?? op.payload['document_id']?.toString();
            if (docId == null) break;
            if (op.op == 'delete_by_doc') {
              await _gateway.deleteRowsMatch('chat_messages', {
                'user_id': userId,
                'document_id': docId,
              });
            } else {
              if (!await ensureParentDocUploaded(docId)) break;
              final rawMsgs = op.payload['messages'];
              if (rawMsgs is List) {
                final rows = rawMsgs
                    .whereType<Map>()
                    .map((m) => {
                          'id': m['id'].toString(),
                          'user_id': userId,
                          'document_id': docId,
                          'role': m['role'] == 'assistant' ? 'assistant' : 'user',
                          'text': m['text']?.toString() ?? '',
                          'grounded': m['grounded'] as bool? ?? true,
                          'sources': m['sources'] ?? const [],
                          'created_at': m['createdAt'] ??
                              DateTime.now().toUtc().toIso8601String(),
                        })
                    .toList();
                await _gateway.upsertRows(
                  'chat_messages',
                  rows,
                  onConflict: 'user_id,id',
                );
              }
            }
            break;

          case 'quizzes':
            final docId = op.documentId ?? op.payload['document_id']?.toString();
            if (docId == null) break;
            if (op.op == 'delete' || op.op == 'delete_by_doc') {
              await _gateway.deleteRowsMatch('quizzes', {
                'user_id': userId,
                'document_id': docId,
              });
            } else {
              if (!await ensureParentDocUploaded(docId)) break;
              await _gateway.upsertRow(
                'quizzes',
                {
                  'user_id': userId,
                  'document_id': docId,
                  'questions': op.payload['questions'] ?? const [],
                },
                onConflict: 'user_id,document_id',
              );
            }
            break;

          case 'quiz_attempts':
            final docId = op.documentId ?? op.payload['document_id']?.toString();
            if (docId == null) break;
            if (op.op == 'delete_by_doc') {
              await _gateway.deleteRowsMatch('quiz_attempts', {
                'user_id': userId,
                'document_id': docId,
              });
            } else {
              if (!await ensureParentDocUploaded(docId)) break;
              final total =
                  ((op.payload['total_questions'] as num?)?.toInt() ?? 1)
                      .clamp(1, 500);
              final score =
                  ((op.payload['score'] as num?)?.toInt() ?? 0).clamp(0, total);
              final rawDiff =
                  (op.payload['difficulty']?.toString() ?? 'medium')
                      .toLowerCase();
              final diff = (rawDiff == 'easy' || rawDiff == 'hard')
                  ? rawDiff
                  : 'medium';
              await _gateway.upsertRow(
                'quiz_attempts',
                {
                  'id': op.payload['id'].toString(),
                  'user_id': userId,
                  'document_id': docId,
                  'difficulty': diff,
                  'score': score,
                  'total_questions': total,
                  'completed_at': op.payload['completed_at'] ??
                      DateTime.now().toUtc().toIso8601String(),
                },
                onConflict: 'user_id,id',
              );
            }
            break;

          case 'flashcards':
            final docId = op.documentId ?? op.payload['document_id']?.toString();
            if (docId == null) break;
            if (op.op == 'delete_by_doc') {
              await _gateway.deleteRowsMatch('flashcards', {
                'user_id': userId,
                'document_id': docId,
              });
            } else if (op.op == 'replace_doc') {
              if (!await ensureParentDocUploaded(docId)) break;
              await _gateway.deleteRowsMatch('flashcards', {
                'user_id': userId,
                'document_id': docId,
              });
              final rawCards = op.payload['cards'];
              if (rawCards is List && rawCards.isNotEmpty) {
                final rows = rawCards
                    .whereType<Map>()
                    .map((c) => {
                          'id': c['id'].toString(),
                          'user_id': userId,
                          'document_id': docId,
                          'front': c['front']?.toString() ?? '',
                          'back': c['back']?.toString() ?? '',
                          'is_mastered': c['isMastered'] as bool? ?? false,
                          'created_at': c['createdAt'] ??
                              DateTime.now().toUtc().toIso8601String(),
                        })
                    .toList();
                await _gateway.upsertRows(
                  'flashcards',
                  rows,
                  onConflict: 'user_id,document_id,id',
                );
              }
            }
            break;

          case 'study_activities':
            if (op.op == 'clear_all') {
              await _gateway.deleteRowsMatch('study_activities', {
                'user_id': userId,
              });
            } else if (op.op == 'delete_by_doc') {
              final docId = op.documentId;
              if (docId != null && docId.isNotEmpty) {
                await _gateway.deleteRowsMatch('study_activities', {
                  'user_id': userId,
                  'document_id': docId,
                });
              }
            } else {
              final docId =
                  op.documentId ?? op.payload['document_id']?.toString();
              if (docId == null || !await ensureParentDocUploaded(docId)) {
                break;
              }
              const validTypes = {'read', 'summary', 'chat', 'quiz', 'flashcards'};
              final rawType = op.payload['activity_type']?.toString() ?? 'read';
              final safeType = validTypes.contains(rawType) ? rawType : 'read';
              await _gateway.upsertRow(
                'study_activities',
                {
                  'id': op.payload['id'].toString(),
                  'user_id': userId,
                  'document_id': docId,
                  'document_title':
                      op.payload['document_title']?.toString() ?? 'Untitled PDF',
                  'activity_type': safeType,
                  'detail': op.payload['detail']?.toString() ?? '',
                  'created_at': op.payload['created_at'] ??
                      DateTime.now().toUtc().toIso8601String(),
                },
                onConflict: 'user_id,id',
              );
            }
            break;

          case 'study_tasks':
            final taskId = op.payload['id']?.toString() ?? op.key;
            if (op.op == 'delete') {
              await _gateway.deleteRowsMatch('study_tasks', {
                'user_id': userId,
                'id': taskId,
              });
            } else {
              await _gateway.upsertRow(
                'study_tasks',
                {
                  'id': taskId,
                  'user_id': userId,
                  'document_id': op.payload['document_id'],
                  'document_title': op.payload['document_title'],
                  'title': op.payload['title']?.toString() ?? 'Study Task',
                  'due_date': op.payload['due_date'] ??
                      DateTime.now().toUtc().toIso8601String(),
                  'is_completed': op.payload['is_completed'] as bool? ?? false,
                  'created_at': op.payload['created_at'] ??
                      DateTime.now().toUtc().toIso8601String(),
                },
                onConflict: 'user_id,id',
              );
            }
            break;
        }
      } catch (e) {
        failedScopes.add(op.entity);
        onError(_friendlySyncError(e));
        remainingOut.add(op);
      }
    }

    return syncedDocIds;
  }

  Future<void> _pullAndMergeProfile(String userId) async {
    final rows = await _gateway.fetchTableRows('profiles');
    Map<String, dynamic>? row;
    for (final r in rows) {
      if (r['id']?.toString() == userId) {
        row = r;
        break;
      }
    }
    if (row == null || !_isSameActiveUser(userId)) return;

    final prefs = await SharedPreferences.getInstance();
    final localUpdated =
        DateTime.tryParse(prefs.getString(_profileUpdatedAtKey) ?? '');
    final cloudUpdated = DateTime.tryParse(row['updated_at']?.toString() ?? '');
    if (localUpdated != null &&
        cloudUpdated != null &&
        cloudUpdated.isBefore(localUpdated)) {
      return;
    }

    final currentLocal = await ProfileStorageService.getProfile();
    final cloudName = (row['display_name']?.toString() ?? '').trim();
    final cloudEmail = (row['email']?.toString() ?? '').trim();
    final cloudGoal = (row['daily_goal_minutes'] as num?)?.toInt();

    await ProfileStorageService.applyCloudProfile(
      currentLocal.copyWith(
        displayName: cloudName.isNotEmpty ? cloudName : currentLocal.displayName,
        email: cloudEmail.isNotEmpty ? cloudEmail : currentLocal.email,
        dailyGoalMinutes: cloudGoal != null
            ? cloudGoal.clamp(5, 600)
            : currentLocal.dailyGoalMinutes,
      ),
      updatedAt: cloudUpdated ?? DateTime.now().toUtc(),
    );
  }

  Future<Set<String>> _pullAndMergeDocuments({
    required String userId,
    required Set<String> failedScopes,
    required void Function(String) onDownloadError,
  }) async {
    final cloudRows = await _gateway.fetchTableRows(
      'documents',
      orderBy: 'updated_at',
      ascending: false,
    );
    if (!_isSameActiveUser(userId)) return const {};

    final appDir = await getApplicationDocumentsDirectory();
    final docsFolder =
        Directory('${appDir.path}/${LocalStorageScope.scopedDocumentsFolder()}');
    if (!await docsFolder.exists()) {
      await docsFolder.create(recursive: true);
    }

    final localDocs = await DocumentStorageService.getSavedDocuments(
      includeCloudOnly: true,
    );
    final localById = {for (final d in localDocs) d.id: d};
    final merged = <SavedDocument>[];
    final syncedDocIds = <String>{};
    Map<String, String>? secondaryTitlesByDoc;

    Future<String?> findSecondaryDocTitle(String docId) async {
      if (secondaryTitlesByDoc == null) {
        final map = <String, String>{};
        try {
          final activities = await _gateway.fetchTableRows(
            'study_activities',
            orderBy: 'created_at',
            ascending: false,
          );
          for (final a in activities) {
            final aDocId = a['document_id']?.toString() ?? '';
            final title = (a['document_title']?.toString() ?? '').trim();
            if (aDocId.isNotEmpty &&
                title.toLowerCase().endsWith('.pdf') &&
                !DocumentStorageService.isSyntheticDocumentFilename(
                  title,
                  documentId: aDocId,
                )) {
              map.putIfAbsent(aDocId, () => title);
            }
          }
        } catch (_) {}
        try {
          final tasks = await _gateway.fetchTableRows(
            'study_tasks',
            orderBy: 'created_at',
            ascending: false,
          );
          for (final t in tasks) {
            final tDocId = t['document_id']?.toString() ?? '';
            final title = (t['document_title']?.toString() ?? '').trim();
            if (tDocId.isNotEmpty &&
                title.toLowerCase().endsWith('.pdf') &&
                !DocumentStorageService.isSyntheticDocumentFilename(
                  title,
                  documentId: tDocId,
                )) {
              map.putIfAbsent(tDocId, () => title);
            }
          }
        } catch (_) {}
        secondaryTitlesByDoc = map;
      }
      return secondaryTitlesByDoc![docId];
    }

    for (final row in cloudRows) {
      final docId = row['id']?.toString() ?? '';
      final storagePath = row['storage_path']?.toString() ?? '';
      if (!PdfStorageService.isOwnedStoragePath(
        storagePath,
        userId: userId,
        expectedDocumentId: docId,
      )) {
        continue;
      }

      syncedDocIds.add(docId);
      final existingLocal = localById.remove(docId);
      final expectedPath =
          (existingLocal != null && existingLocal.path.isNotEmpty)
              ? existingLocal.path
              : '${docsFolder.path}/$docId.pdf';

      final cloudTitle = (row['title']?.toString() ?? '').trim();
      final cloudTitleIsSuspicious =
          DocumentStorageService.isSyntheticDocumentFilename(
                cloudTitle,
                documentId: docId,
              ) ||
              RegExp(r'^\d{6,}\.pdf$', caseSensitive: false)
                  .hasMatch(cloudTitle);

      String? storageOriginalName;
      String? secondaryTitle;
      if (cloudTitleIsSuspicious) {
        final localLooksGood = existingLocal != null &&
            !DocumentStorageService.isSyntheticDocumentFilename(
              existingLocal.name,
              documentId: docId,
            );
        if (!localLooksGood) {
          storageOriginalName =
              await _gateway.fetchStorageOriginalFilename(storagePath);
          if (storageOriginalName == null ||
              DocumentStorageService.isSyntheticDocumentFilename(
                storageOriginalName,
                documentId: docId,
              )) {
            secondaryTitle = await findSecondaryDocTitle(docId);
          }
        }
      }

      final safeTitle = DocumentStorageService.resolveBestDocumentFilename(
        documentId: docId,
        candidates: [
          cloudTitle,
          existingLocal?.name,
          storageOriginalName,
          secondaryTitle,
        ],
      );
      final cloudSize = (row['file_size_bytes'] as num?)?.toInt() ?? 0;

      var resolvedSize = cloudSize > 0 ? cloudSize : (existingLocal?.size ?? 0);
      final localFile = File(expectedPath);
      final hasLocalValidFile =
          await localFile.exists() && await localFile.length() > 0;

      if (!hasLocalValidFile) {
        try {
          resolvedSize = await _downloadAndValidateToPath(
            storagePath: storagePath,
            destinationPath: expectedPath,
            expectedUserId: userId,
            expectedDocumentId: docId,
          );
        } catch (error) {
          failedScopes.add('documents_download');
          onDownloadError(_friendlySyncError(error));
        }
      } else {
        resolvedSize = await localFile.length();
      }

      // Self-heal polluted `public.documents.title` in cloud when a real
      // original filename was recovered from local/Storage/activity metadata.
      if (cloudTitleIsSuspicious &&
          !DocumentStorageService.isSyntheticDocumentFilename(
            safeTitle,
            documentId: docId,
          ) &&
          safeTitle != cloudTitle) {
        try {
          await _gateway.upsertRow(
            'documents',
            {
              'id': docId,
              'user_id': userId,
              'title': safeTitle,
              'storage_path': storagePath,
              'file_size_bytes': resolvedSize > 0 ? resolvedSize : cloudSize,
            },
            onConflict: 'user_id,id',
          );
        } catch (_) {
          // Best-effort cloud metadata healing; never block local restoration.
        }
      }

      merged.add(
        SavedDocument(
          id: docId,
          name: safeTitle,
          path: expectedPath,
          size: resolvedSize,
          storagePath: storagePath,
        ),
      );
    }

    // Preserve un-uploaded local-only documents; clean up stale cloud-deleted files.
    for (final remaining in localById.values) {
      if (remaining.storagePath == null || remaining.storagePath!.isEmpty) {
        merged.add(remaining);
      } else {
        final f = File(remaining.path);
        if (await f.exists()) {
          await f.delete();
        }
      }
    }

    if (!_isSameActiveUser(userId)) return syncedDocIds;
    await DocumentStorageService.applySyncedDocuments(merged);
    return syncedDocIds;
  }

  /// Downloads and validates a private PDF into [destinationPath] atomically.
  /// Concurrent calls for the same [storagePath] share one download future.
  Future<int> downloadDocumentPdf({
    required String storagePath,
    required String destinationPath,
    required String documentId,
  }) async {
    final userId = _authService.currentUser?.id.trim();
    if (!_isSupabaseReady() || userId == null || userId.isEmpty) {
      throw const AuthUserFailure(
        'Please sign in to download cloud PDFs.',
      );
    }
    if (!PdfStorageService.isOwnedStoragePath(
      storagePath,
      userId: userId,
      expectedDocumentId: documentId,
    )) {
      throw const PdfStorageException(
        'Access denied: cannot download a PDF outside your account folder.',
      );
    }

    final existingFile = File(destinationPath);
    if (await existingFile.exists() && await existingFile.length() > 0) {
      return existingFile.length();
    }

    final inflightKey = '$userId::$storagePath::$destinationPath';
    final inflight = _downloadInFlight[inflightKey];
    if (inflight != null) {
      await inflight;
      return existingFile.length();
    }

    final future = () async {
      await _downloadAndValidateToPath(
        storagePath: storagePath,
        destinationPath: destinationPath,
        expectedUserId: userId,
        expectedDocumentId: documentId,
      );
      return destinationPath;
    }();
    _downloadInFlight[inflightKey] = future;
    try {
      await future;
      return File(destinationPath).length();
    } finally {
      _downloadInFlight.remove(inflightKey);
    }
  }

  Future<int> _downloadAndValidateToPath({
    required String storagePath,
    required String destinationPath,
    required String expectedUserId,
    required String expectedDocumentId,
  }) async {
    if (!PdfStorageService.isOwnedStoragePath(
      storagePath,
      userId: expectedUserId,
      expectedDocumentId: expectedDocumentId,
    )) {
      throw const PdfStorageException(
        'Refused to download PDF from unowned storage path.',
      );
    }

    final bytes = await _gateway.downloadStoragePdf(storagePath);
    if (bytes.isEmpty) {
      throw const PdfStorageException('Downloaded PDF file is empty.');
    }
    if (bytes.length > PdfStorageService.maxPdfBytes) {
      throw const PdfStorageException(
        'Downloaded PDF exceeds the 20 MB maximum limit.',
      );
    }
    final prefixLen = bytes.length < 64 ? bytes.length : 64;
    final headerText =
        String.fromCharCodes(bytes.sublist(0, prefixLen)).trimLeft();
    if (!headerText.startsWith('%PDF-')) {
      throw const PdfStorageException(
        'Downloaded file is not a valid PDF document.',
      );
    }

    final destFile = File(destinationPath);
    await destFile.parent.create(recursive: true);
    final partFile = File('$destinationPath.part');
    try {
      await partFile.writeAsBytes(bytes, flush: true);
      if (await destFile.exists()) {
        await destFile.delete();
      }
      await partFile.rename(destinationPath);
      return bytes.length;
    } catch (_) {
      if (await partFile.exists()) {
        await partFile.delete();
      }
      rethrow;
    }
  }

  Future<void> _pullAndMergeBookmarks(
    String userId,
    Set<String> syncedDocIds,
  ) async {
    final rows = await _gateway.fetchTableRows('bookmarks');
    if (!_isSameActiveUser(userId)) return;

    final byDoc = <String, Set<int>>{for (final id in syncedDocIds) id: <int>{}};
    for (final r in rows) {
      final docId = r['document_id']?.toString() ?? '';
      final page = (r['page_number'] as num?)?.toInt();
      if (docId.isNotEmpty && page != null && page >= 1) {
        (byDoc[docId] ??= <int>{}).add(page);
      }
    }

    for (final entry in byDoc.entries) {
      final sorted = entry.value.toList()..sort();
      await DocumentStorageService.applySyncedBookmarks(entry.key, sorted);
    }
  }

  Future<void> _pullAndMergeStudyNotes(
    String userId,
    Set<String> syncedDocIds,
  ) async {
    final rows = await _gateway.fetchTableRows('study_notes');
    if (!_isSameActiveUser(userId)) return;

    final cloudByDoc = <String, StudyNote>{};
    for (final r in rows) {
      final docId = r['document_id']?.toString() ?? '';
      if (docId.isEmpty) continue;
      final createdAt =
          DateTime.tryParse(r['created_at']?.toString() ?? '') ??
              DateTime.now().toUtc();
      final updatedAt =
          DateTime.tryParse(r['updated_at']?.toString() ?? '') ?? createdAt;

      final rawSummary = r['structured_summary'];
      final summary = rawSummary is Map
          ? StudyCompanionSummary.fromJson(
              Map<String, dynamic>.from(rawSummary),
            )
          : null;
      final rawTopics = r['topics'];
      final topics = rawTopics is List
          ? rawTopics
              .whereType<Map>()
              .map((t) => StudyTopic.fromJson(Map<String, dynamic>.from(t)))
              .where((t) => t.name.isNotEmpty)
              .toList()
          : const <StudyTopic>[];

      cloudByDoc[docId] = StudyNote(
        id: r['id']?.toString() ?? 'note_$docId',
        documentId: docId,
        userId: r['user_id']?.toString(),
        title: r['title']?.toString() ?? 'Study Notes',
        contentMarkdown: r['content_markdown']?.toString() ?? '',
        structuredSummary: summary,
        topics: topics,
        createdAt: createdAt,
        updatedAt: updatedAt,
      );
    }

    for (final entry in cloudByDoc.entries) {
      final local = await StudyNotesStorageService.getNoteForDocument(entry.key);
      if (local == null || !entry.value.updatedAt.isBefore(local.updatedAt)) {
        await StudyNotesStorageService.applyCloudNote(entry.value);
      }
    }

    for (final docId in syncedDocIds) {
      if (!cloudByDoc.containsKey(docId)) {
        await StudyNotesStorageService.applyCloudNoteDeletion(docId);
      }
    }
  }

  Future<void> _pullAndMergeChatMessages(
    String userId,
    Set<String> syncedDocIds,
  ) async {
    final rows = await _gateway.fetchTableRows(
      'chat_messages',
      orderBy: 'created_at',
      ascending: true,
    );
    if (!_isSameActiveUser(userId)) return;

    final byDoc = <String, List<ChatMessage>>{
      for (final id in syncedDocIds) id: <ChatMessage>[],
    };
    for (final r in rows) {
      final docId = r['document_id']?.toString() ?? '';
      final id = r['id']?.toString() ?? '';
      if (docId.isEmpty || id.isEmpty) continue;
      final rawSources = r['sources'];
      final sources = rawSources is List
          ? rawSources
              .whereType<Map>()
              .map(
                (s) => RagSourceReference.fromJson(
                  Map<String, dynamic>.from(s),
                  fallbackDocumentId: docId,
                ),
              )
              .toList()
          : const <RagSourceReference>[];

      (byDoc[docId] ??= <ChatMessage>[]).add(
        ChatMessage(
          id: id,
          documentId: docId,
          role: r['role']?.toString() ?? 'user',
          text: r['text']?.toString() ?? '',
          grounded: r['grounded'] as bool? ?? true,
          sources: sources,
          createdAt: DateTime.tryParse(r['created_at']?.toString() ?? '') ??
              DateTime.now().toUtc(),
        ),
      );
    }

    for (final entry in byDoc.entries) {
      entry.value.sort((a, b) => a.createdAt.compareTo(b.createdAt));
      await ChatStorageService.applyCloudMessages(entry.key, entry.value);
    }
  }

  Future<void> _pullAndMergeQuizzes(
    String userId,
    Set<String> syncedDocIds,
  ) async {
    final rows = await _gateway.fetchTableRows('quizzes');
    if (!_isSameActiveUser(userId)) return;

    final prefs = await SharedPreferences.getInstance();
    final seenDocs = <String>{};

    for (final r in rows) {
      final docId = r['document_id']?.toString() ?? '';
      if (docId.isEmpty) continue;
      seenDocs.add(docId);

      final cloudUpdated =
          DateTime.tryParse(r['updated_at']?.toString() ?? '');
      final localUpdated = DateTime.tryParse(
        prefs.getString(_quizUpdatedAtKey(docId)) ?? '',
      );
      if (localUpdated != null &&
          cloudUpdated != null &&
          cloudUpdated.isBefore(localUpdated)) {
        continue;
      }

      final rawQ = r['questions'];
      final questions = rawQ is List
          ? rawQ
              .whereType<Map>()
              .map(
                (item) => QuizQuestion.fromJson(
                  Map<String, dynamic>.from(item),
                ),
              )
              .toList()
          : const <QuizQuestion>[];

      await QuizStorageService.applyCloudQuiz(
        docId,
        questions,
        updatedAt: cloudUpdated,
      );
    }

    for (final docId in syncedDocIds) {
      if (!seenDocs.contains(docId)) {
        await QuizStorageService.applyCloudQuizDeletion(docId);
      }
    }
  }

  Future<void> _pullAndMergeQuizAttempts(
    String userId,
    Set<String> syncedDocIds,
  ) async {
    final rows = await _gateway.fetchTableRows(
      'quiz_attempts',
      orderBy: 'completed_at',
      ascending: false,
    );
    if (!_isSameActiveUser(userId)) return;

    final byDoc = <String, List<QuizAttempt>>{
      for (final id in syncedDocIds) id: <QuizAttempt>[],
    };
    for (final r in rows) {
      final docId = r['document_id']?.toString() ?? '';
      final id = r['id']?.toString() ?? '';
      if (docId.isEmpty || id.isEmpty) continue;
      (byDoc[docId] ??= <QuizAttempt>[]).add(
        QuizAttempt(
          id: id,
          documentId: docId,
          difficulty: r['difficulty']?.toString() ?? 'medium',
          score: (r['score'] as num?)?.toInt() ?? 0,
          totalQuestions: (r['total_questions'] as num?)?.toInt() ?? 1,
          completedAt:
              DateTime.tryParse(r['completed_at']?.toString() ?? '') ??
                  DateTime.now().toUtc(),
        ),
      );
    }

    for (final entry in byDoc.entries) {
      entry.value.sort((a, b) => b.completedAt.compareTo(a.completedAt));
      await QuizStorageService.applyCloudAttempts(entry.key, entry.value);
    }
  }

  Future<void> _pullAndMergeFlashcards(
    String userId,
    Set<String> syncedDocIds,
  ) async {
    final rows = await _gateway.fetchTableRows(
      'flashcards',
      orderBy: 'created_at',
      ascending: true,
    );
    if (!_isSameActiveUser(userId)) return;

    final byDoc = <String, List<Flashcard>>{
      for (final id in syncedDocIds) id: <Flashcard>[],
    };
    for (final r in rows) {
      final docId = r['document_id']?.toString() ?? '';
      final id = r['id']?.toString() ?? '';
      if (docId.isEmpty || id.isEmpty) continue;
      (byDoc[docId] ??= <Flashcard>[]).add(
        Flashcard(
          id: id,
          documentId: docId,
          front: r['front']?.toString() ?? '',
          back: r['back']?.toString() ?? '',
          isMastered: r['is_mastered'] as bool? ?? false,
          createdAt: DateTime.tryParse(r['created_at']?.toString() ?? '') ??
              DateTime.now().toUtc(),
        ),
      );
    }

    for (final entry in byDoc.entries) {
      await FlashcardsStorageService.applyCloudFlashcards(
        entry.key,
        entry.value,
      );
    }
  }

  Future<void> _pullAndMergeStudyActivities(String userId) async {
    final rows = await _gateway.fetchTableRows(
      'study_activities',
      orderBy: 'created_at',
      ascending: false,
    );
    if (!_isSameActiveUser(userId)) return;

    final byId = <String, StudyActivity>{};
    for (final r in rows) {
      final id = r['id']?.toString() ?? '';
      final docId = r['document_id']?.toString() ?? '';
      if (id.isEmpty || docId.isEmpty) continue;
      byId[id] = StudyActivity(
        id: id,
        documentId: docId,
        documentTitle: r['document_title']?.toString() ?? 'Untitled PDF',
        activityType: r['activity_type']?.toString() ?? 'read',
        detail: r['detail']?.toString() ?? '',
        createdAt: DateTime.tryParse(r['created_at']?.toString() ?? '') ??
            DateTime.now().toUtc(),
      );
    }

    final merged = byId.values.toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    await StudyHistoryService.applyCloudActivities(merged);
  }

  Future<void> _pullAndMergeStudyTasks(String userId) async {
    final rows = await _gateway.fetchTableRows(
      'study_tasks',
      orderBy: 'due_date',
      ascending: true,
    );
    if (!_isSameActiveUser(userId)) return;

    final tasks = <StudyTask>[];
    for (final r in rows) {
      final id = r['id']?.toString() ?? '';
      if (id.isEmpty) continue;
      tasks.add(
        StudyTask(
          id: id,
          title: r['title']?.toString() ?? '',
          documentId: r['document_id'] as String?,
          documentTitle: r['document_title'] as String?,
          dueDate: DateTime.tryParse(r['due_date']?.toString() ?? '') ??
              DateTime.now().toUtc(),
          isCompleted: r['is_completed'] as bool? ?? false,
          createdAt: DateTime.tryParse(r['created_at']?.toString() ?? '') ??
              DateTime.now().toUtc(),
        ),
      );
    }

    await StudyPlannerStorageService.applyCloudTasks(tasks);
  }

  static String _friendlySyncError(Object error) {
    if (error is AuthUserFailure) return error.message;
    if (error is PdfStorageException) return error.message;
    if (error is PostgrestException) {
      final code = error.code?.trim();
      if (code == '42501') {
        return 'Cloud sync permission denied. Please sign in again.';
      }
      if (error.message.trim().isNotEmpty && error.message.length <= 140) {
        return 'Sync error: ${error.message.trim()}';
      }
    }
    if (error is StorageException) {
      return 'Could not download cloud PDF (${error.statusCode ?? 'storage error'}).';
    }
    final raw = error.toString().toLowerCase();
    if (raw.contains('socketexception') ||
        raw.contains('clientexception') ||
        raw.contains('failed host lookup') ||
        raw.contains('connection refused')) {
      return 'Offline: changes saved locally and will sync when back online.';
    }
    return 'Cloud sync incomplete. Tap retry to synchronize again.';
  }

  @visibleForTesting
  void resetForTest() {
    _syncInFlight = null;
    _syncInFlightUserId = null;
    _inFlightIsFullSync = false;
    _downloadInFlight.clear();
    _lastBoundUserId = null;
    stateListenable.value = const CloudSyncState(status: CloudSyncStatus.idle);
  }
}
