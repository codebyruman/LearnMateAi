import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:mobile/core/app_theme.dart';
import 'package:mobile/models/chat_message.dart';
import 'package:mobile/models/flashcard.dart';
import 'package:mobile/models/quiz_question.dart';
import 'package:mobile/models/study_note.dart';
import 'package:mobile/screens/profile/profile_screen.dart';
import 'package:mobile/services/auth_service.dart';
import 'package:mobile/services/authenticated_api_client.dart';
import 'package:mobile/services/chat_storage_service.dart';
import 'package:mobile/services/cloud_sync_service.dart';
import 'package:mobile/services/document_storage_service.dart';
import 'package:mobile/services/flashcards_storage_service.dart';
import 'package:mobile/services/local_storage_scope.dart';
import 'package:mobile/services/pdf_storage_service.dart';
import 'package:mobile/services/profile_storage_service.dart';
import 'package:mobile/services/quiz_storage_service.dart';
import 'package:mobile/services/study_history_service.dart';
import 'package:mobile/services/study_notes_storage_service.dart';
import 'package:mobile/services/study_planner_storage_service.dart';
import 'package:mobile/services/supabase_service.dart';

class _FakeAuthGateway implements AuthGateway {
  _FakeAuthGateway({AuthSessionInfo? initialSession})
      : _currentSession = initialSession;

  AuthSessionInfo? _currentSession;
  final StreamController<AuthSessionInfo?> _controller =
      StreamController<AuthSessionInfo?>.broadcast();

  bool failRefresh = false;

  void setSession(AuthSessionInfo? session) {
    _currentSession = session;
    _controller.add(session);
  }

  @override
  AuthSessionInfo? get currentSession => _currentSession;

  @override
  Stream<AuthSessionInfo?> get sessionChanges => _controller.stream;

  @override
  Future<AuthSessionInfo?> refreshSession() async {
    if (failRefresh) {
      _currentSession = null;
      _controller.add(null);
      return null;
    }
    return _currentSession;
  }

  @override
  Future<AuthSignUpResult> signUp({
    required String email,
    required String password,
    String? fullName,
  }) async =>
      AuthSignUpResult(
        requiresEmailConfirmation: false,
        session: _currentSession,
        email: email,
        message: 'OK',
      );

  @override
  Future<AuthSessionInfo> signInWithPassword({
    required String email,
    required String password,
  }) async =>
      _currentSession!;

  @override
  Future<void> signOut() async {
    _currentSession = null;
    _controller.add(null);
  }

  @override
  Future<void> resetPasswordForEmail(String email) async {}

  Future<void> dispose() async {
    await _controller.close();
  }
}

class _InMemoryCloudGateway implements CloudSyncGateway, SupabaseStorageGateway {
  final AuthService Function() _readAuth;

  _InMemoryCloudGateway(this._readAuth);

  // Per-table in-memory Postgres tables enforcing RLS on caller uid!
  final Map<String, List<Map<String, dynamic>>> tables = {
    'profiles': [],
    'documents': [],
    'bookmarks': [],
    'study_notes': [],
    'chat_messages': [],
    'quizzes': [],
    'quiz_attempts': [],
    'flashcards': [],
    'study_activities': [],
    'study_tasks': [],
  };
  final Map<String, Uint8List> storageBucket = {};
  final Map<String, Map<String, dynamic>> storageMetadata = {};

  final Set<String> failingTables = {};
  final List<String> downloadCalls = [];
  final List<String> fetchCalls = [];
  Completer<void>? pauseFetch;
  bool failNextDownload = false;

  String get _uid => _readAuth().currentUser?.id ?? '';

  String _ownerCol(String table) => table == 'profiles' ? 'id' : 'user_id';

  @override
  Future<List<Map<String, dynamic>>> fetchTableRows(
    String table, {
    String? orderBy,
    bool ascending = true,
  }) async {
    fetchCalls.add(table);
    if (pauseFetch != null && table == 'documents') {
      await pauseFetch!.future;
    }
    if (failingTables.contains(table)) {
      throw const PostgrestException(
        message: 'Simulated table sync error',
        code: '500',
      );
    }
    final uid = _uid;
    final ownerCol = _ownerCol(table);
    final rows = tables[table]!
        .where((r) => r[ownerCol] == uid)
        .map((r) => Map<String, dynamic>.from(r))
        .toList();
    if (orderBy != null) {
      rows.sort((a, b) {
        final av = (a[orderBy] ?? '').toString();
        final bv = (b[orderBy] ?? '').toString();
        return ascending ? av.compareTo(bv) : bv.compareTo(av);
      });
    }
    return rows;
  }

  @override
  Future<void> upsertRow(
    String table,
    Map<String, dynamic> values, {
    String? onConflict,
  }) async {
    if (failingTables.contains(table)) {
      throw const PostgrestException(
        message: 'Simulated table upsert error',
        code: '500',
      );
    }
    final uid = _uid;
    final row = Map<String, dynamic>.from(values);
    row[_ownerCol(table)] = uid;
    final nowIso = DateTime.now().toUtc().toIso8601String();
    row['updated_at'] ??= nowIso;
    row['created_at'] ??= nowIso;

    final list = tables[table]!;
    final conflictCols = (onConflict ?? '').split(',').where((c) => c.isNotEmpty).toList();
    list.removeWhere((existing) {
      if (conflictCols.isEmpty) return false;
      return conflictCols.every((c) => existing[c]?.toString() == row[c]?.toString());
    });
    list.add(row);
  }

  @override
  Future<void> upsertRows(
    String table,
    List<Map<String, dynamic>> values, {
    String? onConflict,
  }) async {
    for (final v in values) {
      await upsertRow(table, v, onConflict: onConflict);
    }
  }

  @override
  Future<void> deleteRowsMatch(String table, Map<String, Object> filters) async {
    if (failingTables.contains(table)) {
      throw const PostgrestException(
        message: 'Simulated delete error',
        code: '500',
      );
    }
    final uid = _uid;
    final ownerCol = _ownerCol(table);
    tables[table]!.removeWhere((row) {
      if (row[ownerCol] != uid) return false;
      return filters.entries.every((e) => row[e.key]?.toString() == e.value.toString());
    });
  }

  @override
  Future<Uint8List> downloadStoragePdf(String storagePath) async {
    downloadCalls.add(storagePath);
    if (failNextDownload) {
      failNextDownload = false;
      throw const StorageException('Simulated download interruption', statusCode: '502');
    }
    final bytes = storageBucket[storagePath];
    if (bytes == null) {
      throw const StorageException('Object not found', statusCode: '404');
    }
    return bytes;
  }

  @override
  Future<String?> fetchStorageOriginalFilename(String storagePath) async {
    final raw = storageMetadata[storagePath]?['original_filename']?.toString().trim();
    return (raw != null && raw.isNotEmpty) ? raw : null;
  }

  @override
  Future<bool> objectExists(String storagePath) async =>
      storageBucket.containsKey(storagePath);

  @override
  Future<void> uploadPdf({
    required String storagePath,
    required File file,
    required Map<String, dynamic> metadata,
    StorageRetryController? retryController,
  }) async {
    storageBucket[storagePath] = await file.readAsBytes();
    storageMetadata[storagePath] = Map<String, dynamic>.from(metadata);
  }

  @override
  Future<void> upsertDocumentMetadata({
    required String documentId,
    required String userId,
    required String title,
    required String storagePath,
    required int fileSizeBytes,
  }) async {
    await upsertRow(
      'documents',
      {
        'id': documentId,
        'user_id': userId,
        'title': title,
        'storage_path': storagePath,
        'file_size_bytes': fileSizeBytes,
      },
      onConflict: 'user_id,id',
    );
  }

  @override
  Future<void> removeObjects(List<String> storagePaths) async {
    for (final p in storagePaths) {
      storageBucket.remove(p);
    }
  }

  @override
  Future<void> deleteDocumentMetadata({
    required String documentId,
    required String userId,
  }) async {
    await deleteRowsMatch('documents', {'user_id': userId, 'id': documentId});
  }
}

const _initializedState = SupabaseInitState(
  status: SupabaseInitStatus.initialized,
  message: 'Initialized',
);

const _unconfiguredState = SupabaseInitState(
  status: SupabaseInitStatus.unconfigured,
  message: 'Unconfigured',
);

AuthSessionInfo _sessionFor(
  String uid, {
  String token = 'jwt-token',
  bool expired = false,
}) {
  return AuthSessionInfo(
    accessToken: token,
    user: AuthUserInfo(id: uid, email: '$uid@learnmate.ai'),
    expiresAt: expired
        ? DateTime.now().subtract(const Duration(minutes: 5))
        : DateTime.now().add(const Duration(hours: 1)),
  );
}

Uint8List _samplePdfBytes(String label) =>
    Uint8List.fromList(utf8.encode('%PDF-1.4\n% $label\n%%EOF\n'));

Future<String> _writeTempPdf(String name, [String label = 'content']) async {
  final dir = await Directory.systemTemp.createTemp('learnmate_sync_src_');
  final file = File('${dir.path}${Platform.pathSeparator}$name');
  await file.writeAsBytes(_samplePdfBytes(label));
  addTearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });
  return file.path;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory testDocsDir;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    LocalStorageScope.resetForTest();
    CloudSyncService.instanceOverride = null;
    testDocsDir =
        await Directory.systemTemp.createTemp('learnmate_sync_docs_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, (call) async {
      if (call.method == 'getApplicationDocumentsDirectory') {
        return testDocsDir.path;
      }
      return null;
    });
  });

  tearDown(() async {
    CloudSyncService.instanceOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, null);
    if (await testDocsDir.exists()) {
      await testDocsDir.delete(recursive: true);
    }
    LocalStorageScope.resetForTest();
  });

  group('Phase 3 Step 3.5: Cloud Study Data Sync & Document Restore', () {
    test(
      'pulls and restores all 10 tables and downloads missing private PDFs cleanly',
      () async {
        const uid = '11111111-1111-4111-8111-111111111111';
        const otherUid = '22222222-2222-4222-8222-222222222222';
        final authGw = _FakeAuthGateway(initialSession: _sessionFor(uid));
        final auth = AuthService(
          gateway: authGw,
          readInitState: () => _initializedState,
        );
        await auth.restoreSession();

        final gw = _InMemoryCloudGateway(() => auth);
        final apiClient = AuthenticatedApiClient(
          authService: auth,
          isSupabaseReady: () => true,
          getBaseUrl: () => 'https://learnmate-ai-backend-three.vercel.app',
          isDebugBuild: false,
        );
        final pdfStorage = PdfStorageService(
          gateway: gw,
          authService: auth,
          apiClient: apiClient,
          isSupabaseReady: () => true,
        );
        final syncService = CloudSyncService(
          gateway: gw,
          authService: auth,
          pdfStorage: pdfStorage,
          isSupabaseReady: () => true,
          flushRagDeletes: () async {},
        );
        CloudSyncService.instanceOverride = syncService;

        // Seed remote cloud records for User A AND User B (verifies isolation).
        final nowIso = DateTime.now().toUtc().toIso8601String();
        final docStoragePath = '$uid/doc_cloud_1.pdf';
        final otherStoragePath = '$otherUid/doc_other.pdf';
        final pdfBytes = _samplePdfBytes('Distributed Systems');

        gw.storageBucket[docStoragePath] = pdfBytes;
        gw.storageBucket[otherStoragePath] = _samplePdfBytes('User B Secret');

        gw.tables['profiles']!.add({
          'id': uid,
          'display_name': 'Alice Cloud',
          'email': 'alice@learnmate.ai',
          'daily_goal_minutes': 90,
          'updated_at': nowIso,
        });
        gw.tables['documents']!.addAll([
          {
            'id': 'doc_cloud_1',
            'user_id': uid,
            'title': 'Distributed_Systems.pdf',
            'storage_path': docStoragePath,
            'file_size_bytes': pdfBytes.length,
            'updated_at': nowIso,
          },
          {
            'id': 'doc_other',
            'user_id': otherUid,
            'title': 'Secret_B.pdf',
            'storage_path': otherStoragePath,
            'file_size_bytes': 123,
            'updated_at': nowIso,
          },
        ]);
        gw.tables['bookmarks']!.add({
          'user_id': uid,
          'document_id': 'doc_cloud_1',
          'page_number': 4,
          'created_at': nowIso,
        });
        gw.tables['study_notes']!.add({
          'id': 'note_doc_cloud_1',
          'user_id': uid,
          'document_id': 'doc_cloud_1',
          'title': 'Raft Consensus',
          'content_markdown': '## Raft Notes',
          'structured_summary': {'overview': 'Overview', 'key_points': ['Leader']},
          'topics': [
            {'name': 'Raft', 'search_query': 'raft consensus explained'}
          ],
          'created_at': nowIso,
          'updated_at': nowIso,
        });
        gw.tables['chat_messages']!.add({
          'id': 'msg_1',
          'user_id': uid,
          'document_id': 'doc_cloud_1',
          'role': 'assistant',
          'text': 'Leader election uses randomized timeouts.',
          'grounded': true,
          'sources': [
            {
              'document_id': 'doc_cloud_1',
              'page_number': 4,
              'chunk_index': 0,
              'excerpt': 'Randomized election timers',
              'similarity': 0.91,
            }
          ],
          'created_at': nowIso,
        });
        gw.tables['quizzes']!.add({
          'user_id': uid,
          'document_id': 'doc_cloud_1',
          'questions': [
            {
              'id': 'q1',
              'question': 'What prevents split votes?',
              'options': ['Randomized timeouts', 'Static IDs', 'FIFO', 'DNS'],
              'correct_index': 0,
              'explanation': 'Raft uses randomized election timers.',
            }
          ],
          'updated_at': nowIso,
        });
        gw.tables['quiz_attempts']!.add({
          'id': 'att_1',
          'user_id': uid,
          'document_id': 'doc_cloud_1',
          'difficulty': 'hard',
          'score': 1,
          'total_questions': 1,
          'completed_at': nowIso,
        });
        gw.tables['flashcards']!.add({
          'id': 'fc_1',
          'user_id': uid,
          'document_id': 'doc_cloud_1',
          'front': 'Term',
          'back': 'AppendEntries RPC',
          'is_mastered': true,
          'created_at': nowIso,
        });
        gw.tables['study_activities']!.add({
          'id': 'act_1',
          'user_id': uid,
          'document_id': 'doc_cloud_1',
          'document_title': 'Distributed_Systems.pdf',
          'activity_type': 'quiz',
          'detail': 'Scored 1/1 (100%)',
          'created_at': nowIso,
        });
        gw.tables['study_tasks']!.add({
          'id': 'task_1',
          'user_id': uid,
          'document_id': 'doc_cloud_1',
          'document_title': 'Distributed_Systems.pdf',
          'title': 'Revise Raft',
          'due_date': nowIso,
          'is_completed': false,
          'created_at': nowIso,
        });

        final res = await syncService.syncNow(force: true);
        expect(res.status, CloudSyncStatus.synced);
        expect(res.lastSyncedAt, isNotNull);

        // Verify all 10 entities restored locally without leaking User B!
        final profile = await ProfileStorageService.getProfile();
        expect(profile.displayName, 'Alice Cloud');
        expect(profile.dailyGoalMinutes, 90);

        final docs = await DocumentStorageService.getSavedDocuments();
        expect(docs.length, 1);
        expect(docs.single.id, 'doc_cloud_1');
        expect(docs.single.name, 'Distributed_Systems.pdf');
        expect(docs.single.isLocallyCached, isTrue);
        expect(File(docs.single.path).readAsBytesSync(), pdfBytes);

        expect(await DocumentStorageService.getBookmarks('doc_cloud_1'), [4]);
        final note = await StudyNotesStorageService.getNoteForDocument('doc_cloud_1');
        expect(note?.title, 'Raft Consensus');
        expect(note?.topics.single.name, 'Raft');

        final msgs = await ChatStorageService.getMessages('doc_cloud_1');
        expect(msgs.single.sources.single.pageNumber, 4);

        final quiz = await QuizStorageService.getSavedQuiz('doc_cloud_1');
        expect(quiz.single.question, 'What prevents split votes?');
        final attempts = await QuizStorageService.getAttempts('doc_cloud_1');
        expect(attempts.single.score, 1);

        final cards = await FlashcardsStorageService.getFlashcards('doc_cloud_1');
        expect(cards.single.isMastered, isTrue);

        final history = await StudyHistoryService.getActivities();
        expect(history.single.activityType, 'quiz');

        final tasks = await StudyPlannerStorageService.getTasks();
        expect(tasks.single.title, 'Revise Raft');

        // Re-running sync does NOT re-download already cached PDF or duplicate rows!
        expect(gw.downloadCalls, [docStoragePath]);
        await syncService.syncNow(force: true);
        expect(gw.downloadCalls.length, 1);

        await auth.dispose();
        await authGw.dispose();
      },
    );

    test(
      'pushes all local mutations, preserves deletes & updates, and prevents duplicates',
      () async {
        const uid = '11111111-1111-4111-8111-111111111111';
        final authGw = _FakeAuthGateway(initialSession: _sessionFor(uid));
        final auth = AuthService(
          gateway: authGw,
          readInitState: () => _initializedState,
        );
        await auth.restoreSession();

        final gw = _InMemoryCloudGateway(() => auth);
        final apiClient = AuthenticatedApiClient(
          authService: auth,
          isSupabaseReady: () => true,
          getBaseUrl: () => 'https://learnmate-ai-backend-three.vercel.app',
          isDebugBuild: false,
        );
        final pdfStorage = PdfStorageService(
          gateway: gw,
          authService: auth,
          apiClient: apiClient,
          isSupabaseReady: () => true,
        );
        final syncService = CloudSyncService(
          gateway: gw,
          authService: auth,
          pdfStorage: pdfStorage,
          isSupabaseReady: () => true,
          flushRagDeletes: () async {},
        );
        CloudSyncService.instanceOverride = syncService;

        // Import document locally -> uploaded cleanly
        final src = await _writeTempPdf('SyncPush.pdf', 'OS Concepts');
        final doc = await DocumentStorageService.savePdf(
          sourcePath: src,
          originalName: 'SyncPush.pdf',
          pdfStorage: pdfStorage,
        );

        // Mutate every entity via real app storage services
        await ProfileStorageService.saveProfile(
          const UserProfile(
            displayName: 'Bob Sync',
            email: 'bob@learnmate.ai',
            dailyGoalMinutes: 60,
            backendUrl: 'http://10.0.2.2:8000',
          ),
        );
        await DocumentStorageService.toggleBookmark(
          documentId: doc.id,
          pageNumber: 2,
        );
        await DocumentStorageService.toggleBookmark(
          documentId: doc.id,
          pageNumber: 5,
        );
        await DocumentStorageService.toggleBookmark(
          documentId: doc.id,
          pageNumber: 2, // removed!
        );

        final note = StudyNote(
          id: 'note_${doc.id}',
          documentId: doc.id,
          title: 'OS Notes',
          contentMarkdown: 'Paging notes',
          createdAt: DateTime.utc(2027, 1, 1),
          updatedAt: DateTime.utc(2027, 1, 2),
        );
        await StudyNotesStorageService.saveNote(note);

        await ChatStorageService.saveMessages(doc.id, [
          ChatMessage(
            id: 'c1',
            documentId: doc.id,
            role: 'user',
            text: 'What is TLB?',
            createdAt: DateTime.utc(2027, 1, 2),
          ),
        ]);

        await QuizStorageService.saveQuiz(doc.id, const [
          QuizQuestion(
            id: 'q1',
            question: 'TLB caches?',
            options: ['PTEs', 'Disk', 'DNS', 'TCP'],
            correctIndex: 0,
            explanation: 'Page table entries.',
          ),
        ]);
        await QuizStorageService.addAttempt(
          QuizAttempt(
            id: 'qa1',
            documentId: doc.id,
            difficulty: 'easy',
            score: 1,
            totalQuestions: 1,
            completedAt: DateTime.utc(2027, 1, 2),
          ),
        );

        await FlashcardsStorageService.saveFlashcards(doc.id, [
          Flashcard(
            id: 'fc1',
            documentId: doc.id,
            front: 'F1',
            back: 'B1',
            isMastered: false,
            createdAt: DateTime.utc(2027, 1, 2),
          ),
        ]);
        await FlashcardsStorageService.saveFlashcards(doc.id, [
          Flashcard(
            id: 'fc1',
            documentId: doc.id,
            front: 'F1',
            back: 'B1',
            isMastered: true,
            createdAt: DateTime.utc(2027, 1, 2),
          ),
        ]);

        await StudyHistoryService.logActivity(
          documentId: doc.id,
          documentTitle: doc.name,
          activityType: 'summary',
          detail: 'Generated notes',
        );

        final t = await StudyPlannerStorageService.addTask(
          title: 'Finish Chapter 3',
          dueDate: DateTime.utc(2027, 1, 5),
          documentId: doc.id,
          documentTitle: doc.name,
        );
        await StudyPlannerStorageService.toggleTask(t.id);

        final syncRes = await syncService.syncNow(force: true);
        expect(syncRes.status, CloudSyncStatus.synced);

        // Confirm cloud table contents & no duplicate rows!
        expect(gw.tables['profiles']!.single['display_name'], 'Bob Sync');
        expect(gw.tables['bookmarks']!.length, 1);
        expect(gw.tables['bookmarks']!.single['page_number'], 5);
        expect(gw.tables['study_notes']!.single['title'], 'OS Notes');
        expect(gw.tables['chat_messages']!.single['id'], 'c1');
        expect(gw.tables['quizzes']!.length, 1);
        expect(gw.tables['quiz_attempts']!.single['id'], 'qa1');
        expect(gw.tables['flashcards']!.single['is_mastered'], isTrue);
        expect(gw.tables['study_activities']!.length, 1);
        expect(gw.tables['study_tasks']!.single['is_completed'], isTrue);

        // Deleting task & clearing chat propagates to cloud cleanly
        await StudyPlannerStorageService.deleteTask(t.id);
        await ChatStorageService.clearChatForDocument(doc.id);
        await syncService.syncNow(force: true);
        expect(gw.tables['study_tasks'], isEmpty);
        expect(gw.tables['chat_messages'], isEmpty);

        await auth.dispose();
        await authGw.dispose();
      },
    );

    test(
      'preserves newer local timestamps, coalesces concurrent sync, and skips redundant pulls within cooldown',
      () async {
        const uid = '11111111-1111-4111-8111-111111111111';
        final authGw = _FakeAuthGateway(initialSession: _sessionFor(uid));
        final auth = AuthService(
          gateway: authGw,
          readInitState: () => _initializedState,
        );
        await auth.restoreSession();

        final gw = _InMemoryCloudGateway(() => auth);
        final apiClient = AuthenticatedApiClient(
          authService: auth,
          isSupabaseReady: () => true,
          getBaseUrl: () => 'https://learnmate-ai-backend-three.vercel.app',
          isDebugBuild: false,
        );
        final pdfStorage = PdfStorageService(
          gateway: gw,
          authService: auth,
          apiClient: apiClient,
          isSupabaseReady: () => true,
        );
        final syncService = CloudSyncService(
          gateway: gw,
          authService: auth,
          pdfStorage: pdfStorage,
          isSupabaseReady: () => true,
          syncCooldown: const Duration(minutes: 5),
          flushRagDeletes: () async {},
        );
        CloudSyncService.instanceOverride = syncService;

        final newerLocal = DateTime.now().toUtc();
        final olderCloud = newerLocal.subtract(const Duration(hours: 2));

        gw.tables['documents']!.add({
          'id': 'doc_lww',
          'user_id': uid,
          'title': 'LWW.pdf',
          'storage_path': '$uid/doc_lww.pdf',
          'file_size_bytes': 25,
          'updated_at': olderCloud.toIso8601String(),
        });
        gw.storageBucket['$uid/doc_lww.pdf'] = _samplePdfBytes('LWW');
        gw.tables['study_notes']!.add({
          'id': 'note_doc_lww',
          'user_id': uid,
          'document_id': 'doc_lww',
          'title': 'Older Cloud Title',
          'content_markdown': 'Old content',
          'topics': const [],
          'created_at': olderCloud.toIso8601String(),
          'updated_at': olderCloud.toIso8601String(),
        });

        await StudyNotesStorageService.applyCloudNote(
          StudyNote(
            id: 'note_doc_lww',
            documentId: 'doc_lww',
            title: 'Newer Local Title',
            contentMarkdown: 'Fresh local edits',
            createdAt: olderCloud,
            updatedAt: newerLocal,
          ),
        );

        // Concurrent sync calls coalesce onto one singleflight run
        gw.pauseFetch = Completer<void>();
        final f1 = syncService.syncNow(force: true);
        final f2 = syncService.syncNow(force: true);
        gw.pauseFetch!.complete();
        final results = await Future.wait([f1, f2]);
        expect(results[0].status, CloudSyncStatus.synced);
        expect(results[1].status, CloudSyncStatus.synced);
        expect(gw.fetchCalls.where((t) => t == 'documents').length, 1);

        // Newer local note must NOT be overwritten by older cloud row!
        final afterNote =
            await StudyNotesStorageService.getNoteForDocument('doc_lww');
        expect(afterNote?.title, 'Newer Local Title');

        // Passive syncIfStale skips redundant downloads within cooldown
        final countBefore = gw.fetchCalls.length;
        final skipped = await syncService.syncIfStale();
        expect(skipped.status, CloudSyncStatus.synced);
        expect(gw.fetchCalls.length, countBefore);

        await auth.dispose();
        await authGw.dispose();
      },
    );

    test(
      'handles partial failure safely without claiming synced, recovers on retry, and supports offline mode',
      () async {
        const uid = '11111111-1111-4111-8111-111111111111';
        final authGw = _FakeAuthGateway(initialSession: null);
        final offlineAuth = AuthService(
          gateway: authGw,
          readInitState: () => _unconfiguredState,
        );
        await offlineAuth.restoreSession();

        final gw = _InMemoryCloudGateway(() => offlineAuth);
        final offlineSync = CloudSyncService(
          gateway: gw,
          authService: offlineAuth,
          isSupabaseReady: () => false,
          flushRagDeletes: () async {},
        );
        expect(
          (await offlineSync.syncNow(force: true)).status,
          CloudSyncStatus.offline,
        );
        expect(gw.fetchCalls, isEmpty);

        // Now go online with failing study_tasks table -> partialError, NOT synced!
        authGw.setSession(_sessionFor(uid));
        final auth = AuthService(
          gateway: authGw,
          readInitState: () => _initializedState,
        );
        await auth.restoreSession();

        final gwOnline = _InMemoryCloudGateway(() => auth);
        gwOnline.failingTables.add('study_tasks');
        gwOnline.tables['profiles']!.add({
          'id': uid,
          'display_name': 'Partial User',
          'daily_goal_minutes': 45,
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        });

        final apiClient = AuthenticatedApiClient(
          authService: auth,
          isSupabaseReady: () => true,
          getBaseUrl: () => 'https://learnmate-ai-backend-three.vercel.app',
          isDebugBuild: false,
        );
        final pdfStorage = PdfStorageService(
          gateway: gwOnline,
          authService: auth,
          apiClient: apiClient,
          isSupabaseReady: () => true,
        );
        final syncService = CloudSyncService(
          gateway: gwOnline,
          authService: auth,
          pdfStorage: pdfStorage,
          isSupabaseReady: () => true,
          flushRagDeletes: () async {},
        );
        CloudSyncService.instanceOverride = syncService;

        await StudyPlannerStorageService.addTask(
          title: 'Queued Offline Task',
          dueDate: DateTime.utc(2027, 1, 8),
        );

        final partial = await syncService.syncNow(force: true);
        expect(partial.status, CloudSyncStatus.partialError);
        expect(partial.failedScopes, contains('study_tasks'));
        expect((await ProfileStorageService.getProfile()).displayName, 'Partial User');
        expect((await syncService.getPendingOps()).length, 1);

        // Recover & retry -> queued task flushes and reaches synced!
        gwOnline.failingTables.remove('study_tasks');
        final recovered = await syncService.syncNow(force: true);
        expect(recovered.status, CloudSyncStatus.synced);
        expect(await syncService.getPendingOps(), isEmpty);
        expect(gwOnline.tables['study_tasks']!.single['title'], 'Queued Offline Task');

        await offlineAuth.dispose();
        await auth.dispose();
        await authGw.dispose();
      },
    );

    test(
      'rejects corrupted/empty PDFs, recovers interrupted downloads, isolates User A/B, and handles session expiry + queue flush',
      () async {
        const userA = '11111111-1111-4111-8111-111111111111';
        const userB = '22222222-2222-4222-8222-222222222222';
        final authGw = _FakeAuthGateway(initialSession: _sessionFor(userA));
        final auth = AuthService(
          gateway: authGw,
          readInitState: () => _initializedState,
        );
        await auth.restoreSession();

        final gw = _InMemoryCloudGateway(() => auth);
        final apiClient = AuthenticatedApiClient(
          authService: auth,
          isSupabaseReady: () => true,
          getBaseUrl: () => 'https://learnmate-ai-backend-three.vercel.app',
          isDebugBuild: false,
        );
        final pdfStorage = PdfStorageService(
          gateway: gw,
          authService: auth,
          apiClient: apiClient,
          isSupabaseReady: () => true,
        );
        var flushedRag = 0;
        final syncService = CloudSyncService(
          gateway: gw,
          authService: auth,
          pdfStorage: pdfStorage,
          isSupabaseReady: () => true,
          flushRagDeletes: () async {
            flushedRag += 1;
          },
        );
        CloudSyncService.instanceOverride = syncService;

        // Seed User A doc with interrupted first download + invalid PDF check
        final pathA = '$userA/doc_dl.pdf';
        gw.tables['documents']!.add({
          'id': 'doc_dl',
          'user_id': userA,
          'title': 'RetryDownload.pdf',
          'storage_path': pathA,
          'file_size_bytes': 24,
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        });
        gw.storageBucket[pathA] = _samplePdfBytes('Recovered');
        gw.failNextDownload = true;

        final resPartial = await syncService.syncNow(force: true);
        expect(resPartial.status, CloudSyncStatus.partialError);
        expect(resPartial.failedScopes, contains('documents_download'));
        expect(flushedRag, 1);

        // Restored metadata exists in Library even after download error, and retry recovers!
        final docsAfterErr = await DocumentStorageService.getSavedDocuments();
        expect(docsAfterErr.single.isLocallyCached, isFalse);

        final recoveredPath = await DocumentStorageService.ensureLocalPdfAvailable(
          docsAfterErr.single,
          cloudSync: syncService,
        );
        expect(File(recoveredPath).existsSync(), isTrue);
        expect(File('$recoveredPath.part').existsSync(), isFalse);

        // Corrupted/non-PDF payload is rejected without creating valid file
        gw.storageBucket['$userA/doc_bad.pdf'] = Uint8List.fromList(
          utf8.encode('<html>not a pdf</html>'),
        );
        await expectLater(
          () => syncService.downloadDocumentPdf(
            storagePath: '$userA/doc_bad.pdf',
            destinationPath: '${testDocsDir.path}/bad.pdf',
            documentId: 'doc_bad',
          ),
          throwsA(isA<PdfStorageException>()),
        );
        expect(File('${testDocsDir.path}/bad.pdf').existsSync(), isFalse);
        expect(File('${testDocsDir.path}/bad.pdf.part').existsSync(), isFalse);

        // Switch to User B -> User A docs/notes never visible
        authGw.setSession(_sessionFor(userB));
        await auth.restoreSession();
        expect(await DocumentStorageService.getSavedDocuments(), isEmpty);

        // Expired session fails cleanly without throwing uncaught exceptions
        authGw.failRefresh = true;
        authGw.setSession(_sessionFor(userB, expired: true));
        await auth.restoreSession();
        expect(
          (await syncService.syncNow(force: true)).status,
          CloudSyncStatus.error,
        );

        await auth.dispose();
        await authGw.dispose();
      },
    );

    testWidgets(
      'ProfileScreen renders accurate Cloud Sync state and never shows Synced on partialError',
      (WidgetTester tester) async {
        const uid = '11111111-1111-4111-8111-111111111111';
        final authGw = _FakeAuthGateway(initialSession: _sessionFor(uid));
        final auth = AuthService(
          gateway: authGw,
          readInitState: () => _initializedState,
        );
        await auth.restoreSession();

        final gw = _InMemoryCloudGateway(() => auth)..failingTables.add('bookmarks');
        final apiClient = AuthenticatedApiClient(
          authService: auth,
          isSupabaseReady: () => true,
          getBaseUrl: () => 'https://learnmate-ai-backend-three.vercel.app',
          isDebugBuild: false,
        );
        final pdfStorage = PdfStorageService(
          gateway: gw,
          authService: auth,
          apiClient: apiClient,
          isSupabaseReady: () => true,
        );
        final syncService = CloudSyncService(
          gateway: gw,
          authService: auth,
          pdfStorage: pdfStorage,
          isSupabaseReady: () => true,
          flushRagDeletes: () async {},
        );
        CloudSyncService.instanceOverride = syncService;

        await tester.runAsync(() => syncService.syncNow(force: true));

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme,
            home: ProfileScreen(authService: auth),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Retry Cloud Sync'), findsOneWidget);
        expect(find.textContaining('Last synced'), findsNothing);

        // Clear failure and tap Retry Cloud Sync
        gw.failingTables.clear();
        await tester.ensureVisible(find.text('Retry Cloud Sync'));
        await tester.tap(find.text('Retry Cloud Sync'));
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();

        expect(find.text('Cloud Sync'), findsOneWidget);
        expect(find.textContaining('Last synced '), findsOneWidget);

        // Unmount ProfileScreen cleanly.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );
  });
}
