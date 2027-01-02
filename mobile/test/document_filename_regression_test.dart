import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/core/app_theme.dart';
import 'package:mobile/screens/library/library_screen.dart';
import 'package:mobile/services/auth_service.dart';
import 'package:mobile/services/authenticated_api_client.dart';
import 'package:mobile/services/cloud_sync_service.dart';
import 'package:mobile/services/document_storage_service.dart';
import 'package:mobile/services/local_storage_scope.dart';
import 'package:mobile/services/pdf_storage_service.dart';
import 'package:mobile/services/supabase_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _FakeAuthGateway implements AuthGateway {
  AuthSessionInfo? _session;
  final _controller = StreamController<AuthSessionInfo?>.broadcast();

  _FakeAuthGateway(this._session);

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

class _InMemorySyncGateway implements CloudSyncGateway, SupabaseStorageGateway {
  final String Function() _readUid;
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

  _InMemorySyncGateway(this._readUid);

  String _ownerCol(String table) => table == 'profiles' ? 'id' : 'user_id';

  @override
  Future<List<Map<String, dynamic>>> fetchTableRows(
    String table, {
    String? orderBy,
    bool ascending = true,
  }) async {
    final uid = _readUid();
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
    final uid = _readUid();
    final row = Map<String, dynamic>.from(values);
    row[_ownerCol(table)] = uid;
    row['updated_at'] ??= DateTime.now().toUtc().toIso8601String();
    row['created_at'] ??= DateTime.now().toUtc().toIso8601String();
    final list = tables[table]!;
    final cols =
        (onConflict ?? '').split(',').where((c) => c.isNotEmpty).toList();
    list.removeWhere(
      (e) => cols.isNotEmpty && cols.every((c) => e[c]?.toString() == row[c]?.toString()),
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
    final uid = _readUid();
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const uid = '11111111-1111-4111-8111-111111111111';
  late Directory tempDocsDir;
  late Directory sourceDir;

  setUpAll(() async {
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getApplicationDocumentsDirectory') {
        return tempDocsDir.path;
      }
      return null;
    });
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    tempDocsDir = Directory.systemTemp.createTempSync('lm_fn_docs_');
    sourceDir = Directory.systemTemp.createTempSync('lm_fn_src_');
    LocalStorageScope.setActiveUserId(uid);
  });

  tearDown(() {
    LocalStorageScope.setActiveUserId(null);
    if (tempDocsDir.existsSync()) {
      tempDocsDir.deleteSync(recursive: true);
    }
    if (sourceDir.existsSync()) {
      sourceDir.deleteSync(recursive: true);
    }
  });

  Future<File> createSamplePdf(String filename) async {
    final file = File('${sourceDir.path}/$filename');
    await file.writeAsString('%PDF-1.4\n1 0 obj\n<<>>\nendobj\n');
    return file;
  }

  test(
      'preserves original filename across initial upload, polluted cloud title, restart sync, and second-device restore',
      () async {
    final authGw = _FakeAuthGateway(
      AuthSessionInfo(
        accessToken: 'jwt-user-a',
        user: const AuthUserInfo(id: uid, email: 'student@learnmate.ai'),
        expiresAt: DateTime.now().toUtc().add(const Duration(hours: 1)),
      ),
    );
    final auth = AuthService(
      gateway: authGw,
      readInitState: () => const SupabaseInitState(
        status: SupabaseInitStatus.initialized,
        message: 'Initialized',
      ),
    );
    await auth.restoreSession();

    final gateway = _InMemorySyncGateway(() => uid);
    final apiClient = AuthenticatedApiClient(
      authService: auth,
      getBaseUrl: () => 'https://learnmate-ai-backend-three.vercel.app',
      isSupabaseReady: () => true,
      isDebugBuild: false,
    );
    final pdfStorage = PdfStorageService(
      gateway: gateway,
      authService: auth,
      apiClient: apiClient,
      isSupabaseReady: () => true,
    );
    final sync = CloudSyncService(
      gateway: gateway,
      authService: auth,
      pdfStorage: pdfStorage,
      isSupabaseReady: () => true,
      syncCooldown: Duration.zero,
      flushRagDeletes: () async {},
    );

    try {
      // 1. Import & initial cloud upload of ddai_report.pdf
      final pickedFile = await createSamplePdf('ddai_report.pdf');
      final saved = await DocumentStorageService.savePdf(
        sourcePath: pickedFile.path,
        originalName: 'ddai_report.pdf',
        pdfStorage: pdfStorage,
      );

      expect(saved.name, 'ddai_report.pdf');
      expect(saved.storagePath, '$uid/${saved.id}.pdf');
      expect(
        gateway.storageMetadata[saved.storagePath!]?['original_filename'],
        'ddai_report.pdf',
      );
      expect(gateway.tables['documents']!.single['title'], 'ddai_report.pdf');

      // 2. Simulate regression: cloud documents.title gets polluted with "<docId>.pdf"
      gateway.tables['documents']!.single['title'] = '${saved.id}.pdf';

      // Same-device sync must keep ddai_report.pdf AND heal cloud documents.title
      final syncState1 = await sync.syncNow(force: true);
      expect(syncState1.status, CloudSyncStatus.synced);

      final afterSameDevice = await DocumentStorageService.getSavedDocuments();
      expect(afterSameDevice.single.id, saved.id);
      expect(afterSameDevice.single.name, 'ddai_report.pdf');
      expect(afterSameDevice.single.storagePath, '$uid/${saved.id}.pdf');
      expect(gateway.tables['documents']!.single['title'], 'ddai_report.pdf');

      // 3. Simulate second device (fresh SharedPreferences + fresh local cache)
      //    including a polluted cloud title recovered from Storage metadata
      SharedPreferences.setMockInitialValues({});
      await tempDocsDir.delete(recursive: true);
      tempDocsDir = await Directory.systemTemp.createTemp('lm_fn_dev2_');
      gateway.tables['documents']!.single['title'] = '${saved.id}.pdf';

      final syncState2 = await sync.syncNow(force: true);
      expect(syncState2.status, CloudSyncStatus.synced);

      final restoredDevice2 = await DocumentStorageService.getSavedDocuments();
      expect(restoredDevice2.length, 1);
      final restoredDoc = restoredDevice2.single;
      expect(restoredDoc.id, saved.id);
      expect(restoredDoc.name, 'ddai_report.pdf');
      expect(restoredDoc.storagePath, '$uid/${saved.id}.pdf');
      expect(File(restoredDoc.path).existsSync(), isTrue);
      // App restart & subsequent sync must remain stable
      final syncState3 = await sync.syncNow(force: true);
      expect(syncState3.status, CloudSyncStatus.synced);
      final afterRestart = await DocumentStorageService.getSavedDocuments();
      expect(afterRestart.single.name, 'ddai_report.pdf');
    } finally {
      await authGw.dispose();
    }
  });

  test(
      'restores numeric-polluted doc from activity metadata when Storage metadata is absent, and never invents fake titles when genuinely missing',
      () async {
    final authGw = _FakeAuthGateway(
      AuthSessionInfo(
        accessToken: 'jwt-user-a',
        user: const AuthUserInfo(id: uid, email: 'student@learnmate.ai'),
        expiresAt: DateTime.now().toUtc().add(const Duration(hours: 1)),
      ),
    );
    final auth = AuthService(
      gateway: authGw,
      readInitState: () => const SupabaseInitState(
        status: SupabaseInitStatus.initialized,
        message: 'Initialized',
      ),
    );
    await auth.restoreSession();

    final gateway = _InMemorySyncGateway(() => uid);
    final apiClient = AuthenticatedApiClient(
      authService: auth,
      getBaseUrl: () => 'https://learnmate-ai-backend-three.vercel.app',
      isSupabaseReady: () => true,
      isDebugBuild: false,
    );
    final pdfStorage = PdfStorageService(
      gateway: gateway,
      authService: auth,
      apiClient: apiClient,
      isSupabaseReady: () => true,
    );
    final sync = CloudSyncService(
      gateway: gateway,
      authService: auth,
      pdfStorage: pdfStorage,
      isSupabaseReady: () => true,
      syncCooldown: Duration.zero,
      flushRagDeletes: () async {},
    );

    try {
      final validBytes =
          Uint8List.fromList('%PDF-1.4\n%content'.codeUnits);

      // Doc A: polluted title "1254265.pdf", no Storage metadata, has activity title "ddai_report.pdf"
      const docA = '1254265';
      const pathA = '$uid/$docA.pdf';
      gateway.storageBucket[pathA] = validBytes;
      gateway.tables['documents']!.add({
        'id': docA,
        'user_id': uid,
        'title': '1254265.pdf',
        'storage_path': pathA,
        'file_size_bytes': validBytes.length,
        'updated_at': '2027-01-01T10:00:00Z',
      });
      gateway.tables['study_activities']!.add({
        'id': 'act_1',
        'user_id': uid,
        'document_id': docA,
        'document_title': 'ddai_report.pdf',
        'activity_type': 'summary',
        'detail': 'Generated',
        'created_at': '2027-01-01T10:05:00Z',
      });

      // Doc B: genuinely missing metadata everywhere -> keeps "9988776.pdf", never fabricated
      const docB = '9988776';
      const pathB = '$uid/$docB.pdf';
      gateway.storageBucket[pathB] = validBytes;
      gateway.tables['documents']!.add({
        'id': docB,
        'user_id': uid,
        'title': '9988776.pdf',
        'storage_path': pathB,
        'file_size_bytes': validBytes.length,
        'updated_at': '2027-01-01T09:00:00Z',
      });

      final state = await sync.syncNow(force: true);
      expect(state.status, CloudSyncStatus.synced);

      final docs = await DocumentStorageService.getSavedDocuments();
      final byId = {for (final d in docs) d.id: d};
      expect(byId[docA]?.name, 'ddai_report.pdf');
      expect(byId[docB]?.name, '9988776.pdf');
    } finally {
      await authGw.dispose();
    }
  });

  testWidgets('LibraryScreen displays restored original filename instead of numeric document ID',
      (WidgetTester tester) async {
    final cachedFile = File('${tempDocsDir.path}/1254265.pdf');
    cachedFile.writeAsStringSync('%PDF-1.4\n1 0 obj\n<<>>\nendobj\n');

    await tester.runAsync(() async {
      await DocumentStorageService.applySyncedDocuments([
        SavedDocument(
          id: '1254265',
          name: 'ddai_report.pdf',
          path: cachedFile.path,
          size: cachedFile.lengthSync(),
          storagePath: '$uid/1254265.pdf',
        ),
      ]);
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: const MediaQuery(
          data: MediaQueryData(disableAnimations: true),
          child: LibraryScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('ddai_report.pdf'), findsOneWidget);
    expect(find.text('1254265.pdf'), findsNothing);
  });
}
