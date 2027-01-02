import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/core/app_theme.dart';
import 'package:mobile/models/flashcard.dart';
import 'package:mobile/models/study_note.dart';
import 'package:mobile/services/auth_service.dart';
import 'package:mobile/services/authenticated_api_client.dart';
import 'package:mobile/services/cloud_sync_service.dart';
import 'package:mobile/services/document_storage_service.dart';
import 'package:mobile/services/flashcards_storage_service.dart';
import 'package:mobile/services/local_storage_scope.dart';
import 'package:mobile/services/pdf_storage_service.dart';
import 'package:mobile/services/quiz_storage_service.dart';
import 'package:mobile/services/study_history_service.dart';
import 'package:mobile/services/study_notes_storage_service.dart';
import 'package:mobile/services/study_planner_storage_service.dart';
import 'package:mobile/services/supabase_service.dart';
import 'package:mobile/widgets/main_navigation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _FakeAuthGateway implements AuthGateway {
  AuthSessionInfo? _session;
  final _controller = StreamController<AuthSessionInfo?>.broadcast();

  _FakeAuthGateway(this._session);

  void setSession(AuthSessionInfo? next) {
    _session = next;
    _controller.add(next);
  }

  @override
  AuthSessionInfo? get currentSession => _session;

  @override
  Stream<AuthSessionInfo?> get sessionChanges => _controller.stream;

  @override
  Future<AuthSessionInfo?> refreshSession() async => _session;

  @override
  Future<AuthSignUpResult> signUp({
    required String email,
    required String password,
    String? fullName,
  }) async =>
      AuthSignUpResult(
        requiresEmailConfirmation: false,
        session: _session,
        email: email,
        message: 'OK',
      );

  @override
  Future<AuthSessionInfo> signInWithPassword({
    required String email,
    required String password,
  }) async =>
      _session!;

  @override
  Future<void> signOut() async {
    _session = null;
    _controller.add(null);
  }

  @override
  Future<void> resetPasswordForEmail(String email) async {}

  Future<void> dispose() async => _controller.close();
}

class _Step37InMemoryGateway
    implements CloudSyncGateway, SupabaseStorageGateway {
  final AuthService Function() _readAuth;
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
  final List<String> fetchedTables = [];
  Completer<void>? pauseDocumentFetch;
  bool failAllWrites = false;

  _Step37InMemoryGateway(this._readAuth);

  String get _uid => _readAuth().currentUser?.id.trim() ?? '';

  String _ownerCol(String table) => table == 'profiles' ? 'id' : 'user_id';

  @override
  Future<List<Map<String, dynamic>>> fetchTableRows(
    String table, {
    String? orderBy,
    bool ascending = true,
  }) async {
    fetchedTables.add(table);
    if (pauseDocumentFetch != null &&
        table == 'documents' &&
        !pauseDocumentFetch!.isCompleted) {
      await pauseDocumentFetch!.future;
    }
    if (failAllWrites) {
      throw const PostgrestException(message: 'Simulated offline fetch');
    }
    final uid = _uid;
    final ownerCol = _ownerCol(table);
    return tables[table]!
        .where((r) => r[ownerCol] == uid)
        .map((r) => Map<String, dynamic>.from(r))
        .toList();
  }

  @override
  Future<void> upsertRow(
    String table,
    Map<String, dynamic> values, {
    String? onConflict,
  }) async {
    if (failAllWrites) {
      throw const PostgrestException(message: 'Simulated offline upsert');
    }
    final uid = _uid;
    final row = Map<String, dynamic>.from(values);
    row[_ownerCol(table)] = uid;
    row['updated_at'] ??= DateTime.now().toUtc().toIso8601String();
    row['created_at'] ??= DateTime.now().toUtc().toIso8601String();
    final list = tables[table]!;
    final cols =
        (onConflict ?? '').split(',').where((c) => c.isNotEmpty).toList();
    list.removeWhere(
      (e) =>
          cols.isNotEmpty &&
          cols.every((c) => e[c]?.toString() == row[c]?.toString()),
    );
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
    if (failAllWrites) {
      throw const PostgrestException(message: 'Simulated offline delete');
    }
    final uid = _uid;
    final ownerCol = _ownerCol(table);
    tables[table]!.removeWhere(
      (r) =>
          r[ownerCol] == uid &&
          filters.entries.every((e) => r[e.key]?.toString() == e.value.toString()),
    );
  }

  @override
  Future<Uint8List> downloadStoragePdf(String storagePath) async {
    final bytes = storageBucket[storagePath];
    if (bytes == null) {
      throw const StorageException('Not found', statusCode: '404');
    }
    return bytes;
  }

  @override
  Future<String?> fetchStorageOriginalFilename(String storagePath) async =>
      storageMetadata[storagePath]?['original_filename']?.toString();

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
      storageMetadata.remove(p);
    }
  }

  @override
  Future<void> deleteDocumentMetadata({
    required String documentId,
    required String userId,
  }) async {
    await deleteRowsMatch('documents', {'id': documentId, 'user_id': userId});
  }
}

AuthSessionInfo _sessionFor(String uid, {String token = 'jwt-token'}) =>
    AuthSessionInfo(
      accessToken: token,
      user: AuthUserInfo(id: uid, email: '$uid@learnmate.ai'),
      expiresAt: DateTime.now().toUtc().add(const Duration(hours: 1)),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const userA = '11111111-1111-4111-8111-111111111111';
  const userB = '22222222-2222-4222-8222-222222222222';
  const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');

  late Directory testDocsDir;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    LocalStorageScope.resetForTest();
    CloudSyncService.instanceOverride = null;
    testDocsDir = Directory.systemTemp.createTempSync('lm_step37_docs_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, (call) async {
      if (call.method == 'getApplicationDocumentsDirectory') {
        return testDocsDir.path;
      }
      return null;
    });
  });

  tearDown(() {
    CloudSyncService.instanceOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, null);
    if (testDocsDir.existsSync()) {
      testDocsDir.deleteSync(recursive: true);
    }
    LocalStorageScope.resetForTest();
  });

  test(
      'account switch during in-flight sync aborts User A cleanly and still runs User B sync',
      () async {
    final authGw = _FakeAuthGateway(_sessionFor(userA, token: 'jwt-a'));
    final auth = AuthService(
      gateway: authGw,
      readInitState: () => const SupabaseInitState(
        status: SupabaseInitStatus.initialized,
        message: 'Initialized',
      ),
    );
    await auth.restoreSession();

    final gw = _Step37InMemoryGateway(() => auth);
    gw.tables['documents']!.addAll([
      {
        'id': 'doc_a',
        'user_id': userA,
        'title': 'user_a_notes.pdf',
        'storage_path': '$userA/doc_a.pdf',
        'file_size_bytes': 12,
        'updated_at': '2027-01-01T10:00:00Z',
      },
      {
        'id': 'doc_b',
        'user_id': userB,
        'title': 'user_b_notes.pdf',
        'storage_path': '$userB/doc_b.pdf',
        'file_size_bytes': 12,
        'updated_at': '2027-01-01T10:00:00Z',
      },
    ]);
    gw.storageBucket['$userA/doc_a.pdf'] =
        Uint8List.fromList('%PDF-1.4\nA'.codeUnits);
    gw.storageBucket['$userB/doc_b.pdf'] =
        Uint8List.fromList('%PDF-1.4\nB'.codeUnits);

    final apiClient = AuthenticatedApiClient(
      authService: auth,
      getBaseUrl: () => 'https://learnmate-ai-backend-three.vercel.app',
      isSupabaseReady: () => true,
      isDebugBuild: false,
    );
    final pdfStorage = PdfStorageService(
      gateway: gw,
      authService: auth,
      apiClient: apiClient,
      isSupabaseReady: () => true,
    );
    final sync = CloudSyncService(
      gateway: gw,
      authService: auth,
      pdfStorage: pdfStorage,
      isSupabaseReady: () => true,
      syncCooldown: Duration.zero,
      flushRagDeletes: () async {},
    );

    gw.pauseDocumentFetch = Completer<void>();
    final syncAFuture = sync.syncNow(force: true);
    await Future<void>.delayed(const Duration(milliseconds: 20));

    // Switch account while User A's sync is paused mid-flight.
    authGw.setSession(_sessionFor(userB, token: 'jwt-b'));
    await auth.restoreSession();

    final syncBFuture = sync.syncIfNeeded();
    gw.pauseDocumentFetch!.complete();

    final resA = await syncAFuture;
    final resB = await syncBFuture;

    expect(resA.status, CloudSyncStatus.idle);
    expect(resB.status, CloudSyncStatus.synced);

    // User B only sees User B's document.
    final bDocs = await DocumentStorageService.getSavedDocuments();
    expect(bDocs.length, 1);
    expect(bDocs.single.id, 'doc_b');
    expect(bDocs.single.name, 'user_b_notes.pdf');

    await auth.dispose();
    await authGw.dispose();
  });

  test(
      'persistent offline outbox survives restart & intermediate User B sign-in without leaking, then flushes cleanly when User A returns',
      () async {
    final authGw = _FakeAuthGateway(_sessionFor(userA, token: 'jwt-a'));
    final auth = AuthService(
      gateway: authGw,
      readInitState: () => const SupabaseInitState(
        status: SupabaseInitStatus.initialized,
        message: 'Initialized',
      ),
    );
    await auth.restoreSession();

    final gw = _Step37InMemoryGateway(() => auth)..failAllWrites = true;
    final apiClient = AuthenticatedApiClient(
      authService: auth,
      getBaseUrl: () => 'https://learnmate-ai-backend-three.vercel.app',
      isSupabaseReady: () => true,
      isDebugBuild: false,
    );
    final pdfStorage = PdfStorageService(
      gateway: gw,
      authService: auth,
      apiClient: apiClient,
      isSupabaseReady: () => true,
    );
    final syncBeforeRestart = CloudSyncService(
      gateway: gw,
      authService: auth,
      pdfStorage: pdfStorage,
      isSupabaseReady: () => true,
      syncCooldown: Duration.zero,
      flushRagDeletes: () async {},
    );
    CloudSyncService.instanceOverride = syncBeforeRestart;

    // Seed an uploaded PDF for User A.
    const docId = '1254265';
    final localPdf = File('${testDocsDir.path}/learnmate_pdfs/$userA/$docId.pdf');
    localPdf.parent.createSync(recursive: true);
    localPdf.writeAsStringSync('%PDF-1.4\n% ddai_report\n%%EOF\n');
    await DocumentStorageService.applySyncedDocuments([
      SavedDocument(
        id: docId,
        name: 'ddai_report.pdf',
        path: localPdf.path,
        size: localPdf.lengthSync(),
        storagePath: '$userA/$docId.pdf',
      ),
    ]);
    gw.failAllWrites = false;
    await gw.upsertDocumentMetadata(
      documentId: docId,
      userId: userA,
      title: 'ddai_report.pdf',
      storagePath: '$userA/$docId.pdf',
      fileSizeBytes: localPdf.lengthSync(),
    );

    // Go offline and create multiple study records under User A.
    gw.failAllWrites = true;
    await DocumentStorageService.toggleBookmark(
      documentId: docId,
      pageNumber: 3,
    );
    await StudyNotesStorageService.saveNote(
      StudyNote(
        id: 'note_$docId',
        documentId: docId,
        title: 'Offline Summary',
        contentMarkdown: 'Offline summary content',
        createdAt: DateTime.utc(2027, 1, 2),
        updatedAt: DateTime.utc(2027, 1, 2),
      ),
    );
    await FlashcardsStorageService.saveFlashcards(docId, [
      Flashcard(
        id: 'fc_1',
        documentId: docId,
        front: 'RAG',
        back: 'Retrieval-Augmented Generation',
        isMastered: true,
        createdAt: DateTime.utc(2027, 1, 2),
      ),
    ]);
    await QuizStorageService.saveQuiz(docId, const []);
    await StudyHistoryService.logActivity(
      documentId: docId,
      documentTitle: 'ddai_report.pdf',
      activityType: 'summary',
      detail: 'Created offline',
    );
    await StudyPlannerStorageService.addTask(
      title: 'Revise Offline Notes',
      dueDate: DateTime.utc(2027, 1, 10),
      documentId: docId,
      documentTitle: 'ddai_report.pdf',
    );
    await Future<void>.delayed(const Duration(milliseconds: 30));

    final queuedCount = (await syncBeforeRestart.getPendingOps()).length;
    expect(queuedCount, 6);

    // Simulate app restart & intermediate sign-in as User B while online.
    gw.failAllWrites = false;
    authGw.setSession(_sessionFor(userB, token: 'jwt-b'));
    await auth.restoreSession();

    final syncAfterRestart = CloudSyncService(
      gateway: gw,
      authService: auth,
      pdfStorage: pdfStorage,
      isSupabaseReady: () => true,
      syncCooldown: Duration.zero,
      flushRagDeletes: () async {},
    );
    CloudSyncService.instanceOverride = syncAfterRestart;

    final userBSync = await syncAfterRestart.syncNow(force: true);
    expect(userBSync.status, CloudSyncStatus.synced);
    expect(gw.tables['bookmarks']!.where((r) => r['user_id'] == userB), isEmpty);
    expect(gw.tables['study_notes']!.where((r) => r['user_id'] == userB), isEmpty);
    expect(gw.tables['study_tasks']!.where((r) => r['user_id'] == userB), isEmpty);
    expect(gw.tables['study_activities']!.where((r) => r['user_id'] == userB), isEmpty);

    // User A returns -> persisted outbox flushes cleanly without duplicates!
    authGw.setSession(_sessionFor(userA, token: 'jwt-a'));
    await auth.restoreSession();

    final userASync1 = await syncAfterRestart.syncNow(force: true);
    expect(userASync1.status, CloudSyncStatus.synced);
    expect(await syncAfterRestart.getPendingOps(), isEmpty);
    expect(gw.tables['bookmarks']!.where((r) => r['user_id'] == userA).length, 1);
    expect(gw.tables['study_notes']!.where((r) => r['user_id'] == userA).length, 1);
    expect(gw.tables['flashcards']!.where((r) => r['user_id'] == userA).length, 1);
    expect(gw.tables['study_tasks']!.where((r) => r['user_id'] == userA).length, 1);
    expect(gw.tables['study_activities']!.where((r) => r['user_id'] == userA).length, 1);

    // Idempotent second sync creates zero duplicate cloud records.
    final userASync2 = await syncAfterRestart.syncNow(force: true);
    expect(userASync2.status, CloudSyncStatus.synced);
    expect(gw.tables['study_activities']!.where((r) => r['user_id'] == userA).length, 1);
    expect(gw.tables['study_tasks']!.where((r) => r['user_id'] == userA).length, 1);

    await auth.dispose();
    await authGw.dispose();
  });

  testWidgets('MainNavigation lifecycle resume triggers passive CloudSyncService sync',
      (WidgetTester tester) async {
    final authGw = _FakeAuthGateway(_sessionFor(userA, token: 'jwt-a'));
    final auth = AuthService(
      gateway: authGw,
      readInitState: () => const SupabaseInitState(
        status: SupabaseInitStatus.initialized,
        message: 'Initialized',
      ),
    );
    await tester.runAsync(() => auth.restoreSession());

    final gw = _Step37InMemoryGateway(() => auth);
    final apiClient = AuthenticatedApiClient(
      authService: auth,
      getBaseUrl: () => 'https://learnmate-ai-backend-three.vercel.app',
      isSupabaseReady: () => true,
      isDebugBuild: false,
    );
    final pdfStorage = PdfStorageService(
      gateway: gw,
      authService: auth,
      apiClient: apiClient,
      isSupabaseReady: () => true,
    );
    final sync = CloudSyncService(
      gateway: gw,
      authService: auth,
      pdfStorage: pdfStorage,
      isSupabaseReady: () => true,
      syncCooldown: Duration.zero,
      flushRagDeletes: () async {},
    );
    CloudSyncService.instanceOverride = sync;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: const MainNavigation(),
      ),
    );
    await tester.pump();
    expect(gw.fetchedTables, isEmpty);

    // Simulate OS resuming app -> MainNavigation invokes CloudSyncService.instance.syncIfStale().
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();

    expect(gw.fetchedTables, contains('documents'));
    expect(gw.fetchedTables, contains('profiles'));

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await tester.runAsync(() async {
      await auth.dispose();
      await authGw.dispose();
    });
  });
}
