import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/core/app_theme.dart';
import 'package:mobile/screens/history/history_screen.dart';
import 'package:mobile/screens/home/home_screen.dart';
import 'package:mobile/screens/library/library_screen.dart';
import 'package:mobile/screens/profile/profile_screen.dart';
import 'package:mobile/screens/splash/splash_screen.dart';
import 'package:mobile/services/auth_service.dart';
import 'package:mobile/services/authenticated_api_client.dart';
import 'package:mobile/services/cloud_sync_service.dart';
import 'package:mobile/services/document_storage_service.dart';
import 'package:mobile/services/local_storage_scope.dart';
import 'package:mobile/services/pdf_storage_service.dart';
import 'package:mobile/services/supabase_service.dart';
import 'package:mobile/widgets/auth_session_gate.dart';
import 'package:mobile/widgets/main_navigation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _StartupFakeAuthGateway implements AuthGateway {
  AuthSessionInfo? _session;
  Object? refreshError;
  final _controller = StreamController<AuthSessionInfo?>.broadcast();

  _StartupFakeAuthGateway(this._session);

  void setSession(AuthSessionInfo? next) {
    _session = next;
    _controller.add(next);
  }

  void pushStreamError(Object error) {
    _controller.addError(error);
  }

  @override
  AuthSessionInfo? get currentSession => _session;

  @override
  Stream<AuthSessionInfo?> get sessionChanges => _controller.stream;

  @override
  Future<AuthSessionInfo?> refreshSession() async {
    if (refreshError != null) throw refreshError!;
    return _session;
  }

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

class _StartupSyncGateway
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
  final List<String> fetchedTables = [];
  Completer<void>? pauseDocumentFetch;
  bool failFetches = false;

  _StartupSyncGateway(this._readAuth);

  String get _uid => _readAuth().currentUser?.id.trim() ?? '';
  String _ownerCol(String table) => table == 'profiles' ? 'id' : 'user_id';

  @override
  Future<List<Map<String, dynamic>>> fetchTableRows(
    String table, {
    String? orderBy,
    bool ascending = true,
  }) async {
    fetchedTables.add(table);
    if (table == 'documents' &&
        pauseDocumentFetch != null &&
        !pauseDocumentFetch!.isCompleted) {
      await pauseDocumentFetch!.future;
    }
    if (failFetches) {
      throw const SocketException('Offline simulated fetch error');
    }
    final uid = _uid;
    final col = _ownerCol(table);
    return tables[table]!
        .where((r) => r[col] == uid)
        .map((r) => Map<String, dynamic>.from(r))
        .toList();
  }

  @override
  Future<void> upsertRow(
    String table,
    Map<String, dynamic> values, {
    String? onConflict,
  }) async {}

  @override
  Future<void> upsertRows(
    String table,
    List<Map<String, dynamic>> values, {
    String? onConflict,
  }) async {}

  @override
  Future<void> deleteRowsMatch(String table, Map<String, Object> filters) async {}

  @override
  Future<Uint8List> downloadStoragePdf(String storagePath) async {
    final bytes = storageBucket[storagePath];
    if (bytes == null) {
      throw const StorageException('Not found', statusCode: '404');
    }
    return bytes;
  }

  @override
  Future<String?> fetchStorageOriginalFilename(String storagePath) async => null;

  @override
  Future<bool> objectExists(String storagePath) async =>
      storageBucket.containsKey(storagePath);

  @override
  Future<void> uploadPdf({
    required String storagePath,
    required File file,
    required Map<String, dynamic> metadata,
    StorageRetryController? retryController,
  }) async {}

  @override
  Future<void> upsertDocumentMetadata({
    required String documentId,
    required String userId,
    required String title,
    required String storagePath,
    required int fileSizeBytes,
  }) async {}

  @override
  Future<void> removeObjects(List<String> storagePaths) async {}

  @override
  Future<void> deleteDocumentMetadata({
    required String documentId,
    required String userId,
  }) async {}
}

AuthSessionInfo _sessionFor(
  String uid, {
  Duration expiresIn = const Duration(hours: 1),
}) =>
    AuthSessionInfo(
      accessToken: 'jwt-$uid',
      user: AuthUserInfo(id: uid, email: '$uid@learnmate.ai'),
      expiresAt: DateTime.now().toUtc().add(expiresIn),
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
    testDocsDir = Directory.systemTemp.createTempSync('lm_startup_test_');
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

  testWidgets('SplashScreen navigates once and renders Home opaque immediately',
      (WidgetTester tester) async {
    var nextBuilds = 0;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: SplashScreen(
          splashDuration: const Duration(milliseconds: 80),
          fallbackTimeout: const Duration(milliseconds: 120),
          nextScreenBuilder: (_) {
            nextBuilds++;
            return const Scaffold(body: Text('Home Destination'));
          },
        ),
      ),
    );

    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();
    expect(find.text('Home Destination'), findsOneWidget);
    expect(nextBuilds, 1);

    // Waiting past fallbackTimeout must never trigger a second navigation.
    await tester.pump(const Duration(milliseconds: 200));
    expect(nextBuilds, 1);
  });

  testWidgets(
      'MainNavigation initializes only Home on launch, lazy-mounts tabs on first visit, and preserves tab state',
      (WidgetTester tester) async {
    final pdfFile = File('${testDocsDir.path}/learnmate_pdfs/doc_1.pdf');
    pdfFile.parent.createSync(recursive: true);
    pdfFile.writeAsStringSync('%PDF-1.4\n% hello\n%%EOF\n');

    await tester.runAsync(() async {
      await DocumentStorageService.applySyncedDocuments([
        SavedDocument(
          id: 'doc_1',
          name: 'Algorithms_Notes.pdf',
          path: pdfFile.path,
          size: pdfFile.lengthSync(),
        ),
      ]);
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: const MediaQuery(
          data: MediaQueryData(disableAnimations: true),
          child: MainNavigation(),
        ),
      ),
    );
    await tester.pump();

    // Only HomeScreen is mounted on frame 1; other tabs are lazy placeholders.
    expect(find.byType(HomeScreen, skipOffstage: false), findsOneWidget);
    expect(find.byType(LibraryScreen, skipOffstage: false), findsNothing);
    expect(find.byType(HistoryScreen, skipOffstage: false), findsNothing);
    expect(find.byType(ProfileScreen, skipOffstage: false), findsNothing);

    // First tap on Library mounts LibraryScreen.
    await tester.tap(find.text('Library'));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pump();
    expect(find.byType(LibraryScreen, skipOffstage: false), findsOneWidget);
    expect(find.byType(HistoryScreen, skipOffstage: false), findsNothing);
    expect(find.text('Algorithms_Notes.pdf'), findsOneWidget);

    // Enter a search filter in Library, switch away to Home & History, then return.
    await tester.enterText(find.byType(TextField), 'Algo');
    await tester.pump();

    await tester.tap(find.text('History'));
    await tester.pump();
    expect(find.byType(HistoryScreen, skipOffstage: false), findsOneWidget);

    await tester.tap(find.text('Home'));
    await tester.pump();

    await tester.tap(find.text('Library'));
    await tester.pump();
    final filterField = tester.widget<TextField>(find.byType(TextField));
    expect(filterField.controller?.text, 'Algo');
  });

  testWidgets(
      'AuthSessionGate renders Home before CloudSyncService runs, triggers sync post-frame, handles sync errors safely, and re-syncs on account switch & resume',
      (WidgetTester tester) async {
    final authGw = _StartupFakeAuthGateway(_sessionFor(userA));
    final auth = AuthService(
      gateway: authGw,
      readInitState: () => const SupabaseInitState(
        status: SupabaseInitStatus.initialized,
        message: 'Initialized',
      ),
    );
    await tester.runAsync(() => auth.restoreSession());

    final gw = _StartupSyncGateway(() => auth);
    gw.tables['documents']!.add({
      'id': 'doc_b',
      'user_id': userB,
      'title': 'user_b_doc.pdf',
      'storage_path': '$userB/doc_b.pdf',
      'file_size_bytes': 12,
      'updated_at': '2027-01-01T10:00:00Z',
    });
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
    CloudSyncService.instanceOverride = sync;

    // Pause sync so we prove Home becomes interactive even before sync completes.
    gw.pauseDocumentFetch = Completer<void>();

    var fetchedDuringFirstBuild = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: AuthSessionGate(
          authService: auth,
          cloudSyncService: sync,
          authenticatedBuilder: (_) {
            if (fetchedDuringFirstBuild.isEmpty) {
              fetchedDuringFirstBuild = List<String>.from(gw.fetchedTables);
            }
            return const MainNavigation();
          },
        ),
      ),
    );

    // Frame 1 build occurs BEFORE post-frame sync begins, and MainNavigation
    // displays Home immediately without waiting for sync to finish.
    expect(fetchedDuringFirstBuild, isEmpty);
    expect(find.byType(MainNavigation), findsOneWidget);
    expect(find.byType(HomeScreen), findsOneWidget);

    // Wait cleanly for post-frame sync to pause at documents fetch.
    await tester.runAsync(() async {
      while (!gw.fetchedTables.contains('documents')) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    });
    expect(gw.fetchedTables, contains('profiles'));
    expect(find.byType(HomeScreen), findsOneWidget);

    // Simulated fetch failure leaves Home visible instead of crashing/blanking.
    gw.failFetches = true;
    gw.pauseDocumentFetch!.complete();
    final failRes = await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      return sync.syncNow(force: false);
    });
    expect(failRes, isNotNull);
    await tester.pump();
    expect(find.byType(HomeScreen), findsOneWidget);

    // Account switch triggers sync for User B when connectivity works.
    gw.failFetches = false;
    gw.fetchedTables.clear();
    await tester.runAsync(() async {
      authGw.setSession(_sessionFor(userB));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final res = await sync.syncNow(force: false);
      expect(res.status, CloudSyncStatus.synced);
    });
    expect(gw.fetchedTables, contains('documents'));

    // Lifecycle resume triggers passive syncIfStale().
    gw.fetchedTables.clear();
    await tester.runAsync(() async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await sync.syncNow(force: false);
    });
    expect(gw.fetchedTables, contains('documents'));

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await tester.runAsync(() async {
      await auth.dispose();
      await authGw.dispose();
    });
  });

  test(
      'AuthService preserves persisted local session on offline AuthRetryableFetchException',
      () async {
    final authGw = _StartupFakeAuthGateway(
      _sessionFor(userA, expiresIn: const Duration(seconds: -30)),
    )..refreshError = AuthRetryableFetchException(
        message: 'ClientException with SocketException: Failed host lookup',
      );

    final auth = AuthService(
      gateway: authGw,
      readInitState: () => const SupabaseInitState(
        status: SupabaseInitStatus.initialized,
        message: 'Initialized',
      ),
    );

    final snap = await auth.restoreSession();
    expect(snap.status, AuthGateStatus.authenticated);
    expect(auth.currentUser?.id, userA);
    expect(LocalStorageScope.activeUserId, userA);

    // Background stream AuthRetryableFetchException must not crash or sign out.
    authGw.pushStreamError(
      AuthRetryableFetchException(message: 'SocketException: Failed host lookup'),
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(auth.snapshot.status, AuthGateStatus.authenticated);
    expect(LocalStorageScope.activeUserId, userA);

    await auth.dispose();
    await authGw.dispose();
  });
}
