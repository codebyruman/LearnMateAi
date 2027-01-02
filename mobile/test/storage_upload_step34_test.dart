import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:mobile/models/chat_message.dart';
import 'package:mobile/services/ai_chat_service.dart';
import 'package:mobile/services/ai_flashcards_service.dart';
import 'package:mobile/services/ai_quiz_service.dart';
import 'package:mobile/services/ai_summary_service.dart';
import 'package:mobile/services/auth_service.dart';
import 'package:mobile/services/authenticated_api_client.dart';
import 'package:mobile/services/document_storage_service.dart';
import 'package:mobile/services/local_storage_scope.dart';
import 'package:mobile/services/pdf_storage_service.dart';
import 'package:mobile/services/supabase_service.dart';

class _FakeAuthGateway implements AuthGateway {
  _FakeAuthGateway({AuthSessionInfo? initialSession})
      : _currentSession = initialSession;

  AuthSessionInfo? _currentSession;
  final StreamController<AuthSessionInfo?> _controller =
      StreamController<AuthSessionInfo?>.broadcast();

  void setSession(AuthSessionInfo? session) {
    _currentSession = session;
    _controller.add(session);
  }

  @override
  AuthSessionInfo? get currentSession => _currentSession;

  @override
  Stream<AuthSessionInfo?> get sessionChanges => _controller.stream;

  @override
  Future<AuthSessionInfo?> refreshSession() async => _currentSession;

  @override
  Future<AuthSignUpResult> signUp({
    required String email,
    required String password,
    String? fullName,
  }) async {
    return AuthSignUpResult(
      requiresEmailConfirmation: false,
      session: _currentSession,
      email: email,
      message: 'Signed up',
    );
  }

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

class _InMemoryStorageGateway implements SupabaseStorageGateway {
  final Set<String> storedObjects = <String>{};
  final Map<String, Map<String, dynamic>> metadataRows = {};
  final List<String> uploadCalls = [];
  final List<String> existsCalls = [];
  final List<String> removeCalls = [];

  bool failUpload = false;
  bool failMetadata = false;
  bool failDelete = false;
  Map<String, dynamic>? lastUploadMetadata;

  @override
  Future<bool> objectExists(String storagePath) async {
    existsCalls.add(storagePath);
    return storedObjects.contains(storagePath);
  }

  @override
  Future<void> uploadPdf({
    required String storagePath,
    required File file,
    required Map<String, dynamic> metadata,
    StorageRetryController? retryController,
  }) async {
    uploadCalls.add(storagePath);
    lastUploadMetadata = metadata;
    if (failUpload) {
      throw const StorageException('Simulated upload failure', statusCode: '500');
    }
    if (storedObjects.contains(storagePath)) {
      throw const StorageException(
        'The resource already exists',
        statusCode: '409',
      );
    }
    storedObjects.add(storagePath);
  }

  @override
  Future<void> upsertDocumentMetadata({
    required String documentId,
    required String userId,
    required String title,
    required String storagePath,
    required int fileSizeBytes,
  }) async {
    if (failMetadata) {
      throw Exception('Simulated PostgREST failure');
    }
    metadataRows['$userId:$documentId'] = {
      'id': documentId,
      'user_id': userId,
      'title': title,
      'storage_path': storagePath,
      'file_size_bytes': fileSizeBytes,
    };
  }

  @override
  Future<void> removeObjects(List<String> storagePaths) async {
    removeCalls.addAll(storagePaths);
    if (failDelete) {
      throw const StorageException('Simulated delete error', statusCode: '503');
    }
    for (final p in storagePaths) {
      storedObjects.remove(p);
    }
  }

  @override
  Future<void> deleteDocumentMetadata({
    required String documentId,
    required String userId,
  }) async {
    if (failDelete) {
      throw Exception('Simulated metadata delete error');
    }
    metadataRows.remove('$userId:$documentId');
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

AuthSessionInfo _sessionFor(String userId, {String token = 'jwt-token'}) {
  return AuthSessionInfo(
    accessToken: token,
    user: AuthUserInfo(id: userId, email: '$userId@example.com'),
    expiresAt: DateTime.now().add(const Duration(hours: 1)),
  );
}

Future<String> _writeTempFile(
  String filename, {
  List<int>? bytes,
}) async {
  final dir = await Directory.systemTemp.createTemp('learnmate_step34_');
  final file = File('${dir.path}${Platform.pathSeparator}$filename');
  await file.writeAsBytes(
    bytes ?? utf8.encode('%PDF-1.4\n1 0 obj\n<<>>\nendobj\n%%EOF\n'),
  );
  addTearDown(() async {
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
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
    testDocsDir =
        await Directory.systemTemp.createTemp('learnmate_docs_step34_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, (call) async {
      if (call.method == 'getApplicationDocumentsDirectory') {
        return testDocsDir.path;
      }
      return null;
    });
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, null);
    if (await testDocsDir.exists()) {
      await testDocsDir.delete(recursive: true);
    }
    LocalStorageScope.resetForTest();
  });

  group('Phase 3 Step 3.4: Direct Supabase Storage PDF Uploads', () {
    test(
      'savePdf uploads to user-scoped path, upserts metadata, and persists storagePath',
      () async {
        const userId = '11111111-1111-4111-8111-111111111111';
        final authGw = _FakeAuthGateway(initialSession: _sessionFor(userId));
        final auth = AuthService(
          gateway: authGw,
          readInitState: () => _initializedState,
        );
        await auth.restoreSession();

        final apiClient = AuthenticatedApiClient(
          authService: auth,
          isSupabaseReady: () => true,
          getBaseUrl: () => 'https://learnmate-ai-backend-three.vercel.app',
          isDebugBuild: false,
        );
        final storageGw = _InMemoryStorageGateway();
        final pdfStorage = PdfStorageService(
          gateway: storageGw,
          authService: auth,
          apiClient: apiClient,
          isSupabaseReady: () => true,
        );

        final sourcePath = await _writeTempFile('OS_Lecture_1.pdf');
        final saved = await DocumentStorageService.savePdf(
          sourcePath: sourcePath,
          originalName: 'OS_Lecture_1.pdf',
          pdfStorage: pdfStorage,
        );

        final expectedPath = '$userId/${saved.id}.pdf';
        expect(saved.storagePath, expectedPath);
        expect(storageGw.uploadCalls, [expectedPath]);
        expect(storageGw.storedObjects.contains(expectedPath), isTrue);
        expect(
          storageGw.lastUploadMetadata?['original_filename'],
          'OS_Lecture_1.pdf',
        );
        expect(
          storageGw.metadataRows['$userId:${saved.id}']?['title'],
          'OS_Lecture_1.pdf',
        );
        expect(
          storageGw.metadataRows['$userId:${saved.id}']?['storage_path'],
          expectedPath,
        );

        final reloaded = await DocumentStorageService.getSavedDocuments();
        expect(reloaded.single.storagePath, expectedPath);

        await auth.dispose();
        await authGw.dispose();
      },
    );

    test(
      'upload failure and metadata failure roll back cleanly without leaving orphan files',
      () async {
        const userId = '11111111-1111-4111-8111-111111111111';
        final authGw = _FakeAuthGateway(initialSession: _sessionFor(userId));
        final auth = AuthService(
          gateway: authGw,
          readInitState: () => _initializedState,
        );
        await auth.restoreSession();

        final apiClient = AuthenticatedApiClient(
          authService: auth,
          isSupabaseReady: () => true,
          getBaseUrl: () => 'https://learnmate-ai-backend-three.vercel.app',
          isDebugBuild: false,
        );
        final storageGw = _InMemoryStorageGateway()..failMetadata = true;
        final pdfStorage = PdfStorageService(
          gateway: storageGw,
          authService: auth,
          apiClient: apiClient,
          isSupabaseReady: () => true,
        );

        final sourcePath = await _writeTempFile('notes.pdf');

        await expectLater(
          () => DocumentStorageService.savePdf(
            sourcePath: sourcePath,
            originalName: 'notes.pdf',
            pdfStorage: pdfStorage,
          ),
          throwsA(isA<PdfStorageException>()),
        );

        // Storage object must be rolled back and no document metadata left locally or remotely
        expect(storageGw.storedObjects, isEmpty);
        expect(storageGw.removeCalls.length, 1);
        expect(storageGw.metadataRows, isEmpty);
        expect(await DocumentStorageService.getSavedDocuments(), isEmpty);

        // Storage upload failure also cleans up local copy cleanly
        storageGw
          ..failMetadata = false
          ..failUpload = true;
        await expectLater(
          () => DocumentStorageService.savePdf(
            sourcePath: sourcePath,
            originalName: 'notes.pdf',
            pdfStorage: pdfStorage,
          ),
          throwsA(isA<PdfStorageException>()),
        );
        expect(storageGw.storedObjects, isEmpty);
        expect(await DocumentStorageService.getSavedDocuments(), isEmpty);

        await auth.dispose();
        await authGw.dispose();
      },
    );

    test(
      'rejects invalid, empty, path-traversal, and oversized PDFs plus signed-out cloud uploads',
      () async {
        const userId = '11111111-1111-4111-8111-111111111111';
        final authGw = _FakeAuthGateway(initialSession: null);
        final auth = AuthService(
          gateway: authGw,
          readInitState: () => _initializedState,
        );
        await auth.restoreSession();

        final apiClient = AuthenticatedApiClient(
          authService: auth,
          isSupabaseReady: () => true,
          getBaseUrl: () => 'https://learnmate-ai-backend-three.vercel.app',
          isDebugBuild: false,
        );
        final storageGw = _InMemoryStorageGateway();
        final pdfStorage = PdfStorageService(
          gateway: storageGw,
          authService: auth,
          apiClient: apiClient,
          isSupabaseReady: () => true,
        );

        final validPath = await _writeTempFile('ok.pdf');
        final emptyPath = await _writeTempFile('empty.pdf', bytes: []);
        final nonPdfPath = await _writeTempFile(
          'fake.pdf',
          bytes: utf8.encode('<html>not a pdf</html>'),
        );
        final txtPath = await _writeTempFile('note.txt');

        // Signed out user cannot upload in cloud mode
        await expectLater(
          () => pdfStorage.uploadDocument(
            documentId: 'doc_1',
            filePath: validPath,
            originalName: 'ok.pdf',
          ),
          throwsA(isA<AuthUserFailure>()),
        );

        authGw.setSession(_sessionFor(userId));
        await auth.restoreSession();

        // Path traversal filename rejected
        await expectLater(
          () => pdfStorage.uploadDocument(
            documentId: 'doc_1',
            filePath: validPath,
            originalName: '../secret.pdf',
          ),
          throwsA(isA<PdfStorageException>()),
        );

        // Empty PDF rejected
        await expectLater(
          () => pdfStorage.uploadDocument(
            documentId: 'doc_1',
            filePath: emptyPath,
            originalName: 'empty.pdf',
          ),
          throwsA(
            isA<PdfStorageException>().having(
              (e) => e.message,
              'message',
              contains('empty'),
            ),
          ),
        );

        // Non-%PDF- content rejected
        await expectLater(
          () => pdfStorage.uploadDocument(
            documentId: 'doc_1',
            filePath: nonPdfPath,
            originalName: 'fake.pdf',
          ),
          throwsA(
            isA<PdfStorageException>().having(
              (e) => e.message,
              'message',
              contains('valid PDF'),
            ),
          ),
        );

        // Non-.pdf extension rejected
        await expectLater(
          () => pdfStorage.uploadDocument(
            documentId: 'doc_1',
            filePath: txtPath,
            originalName: 'note.txt',
          ),
          throwsA(isA<PdfStorageException>()),
        );

        // Cross-user path ownership validation returns false
        expect(
          PdfStorageService.isOwnedStoragePath(
            '22222222-2222-4222-8222-222222222222/doc_1.pdf',
            userId: userId,
          ),
          isFalse,
        );
        expect(storageGw.uploadCalls, isEmpty);

        await auth.dispose();
        await authGw.dispose();
      },
    );

    test(
      'cloud AI requests send storage_path (zero PDF bytes), no X-User-Id, and reuse stored PDF',
      () async {
        const userId = '11111111-1111-4111-8111-111111111111';
        final authGw = _FakeAuthGateway(
          initialSession: _sessionFor(userId, token: 'cloud-jwt-34'),
        );
        final auth = AuthService(
          gateway: authGw,
          readInitState: () => _initializedState,
        );
        await auth.restoreSession();

        final apiClient = AuthenticatedApiClient(
          authService: auth,
          isSupabaseReady: () => true,
          getBaseUrl: () => 'https://learnmate-ai-backend-three.vercel.app',
          isDebugBuild: false,
        );
        final storageGw = _InMemoryStorageGateway();
        final pdfStorage = PdfStorageService(
          gateway: storageGw,
          authService: auth,
          apiClient: apiClient,
          isSupabaseReady: () => true,
        );

        final sourcePath = await _writeTempFile('Algorithms.pdf');
        final saved = await DocumentStorageService.savePdf(
          sourcePath: sourcePath,
          originalName: 'Algorithms.pdf',
          pdfStorage: pdfStorage,
        );
        expect(storageGw.uploadCalls.length, 1);

        final requests = <http.Request>[];
        final mockClient = MockClient((req) async {
          requests.add(req);
          switch (req.url.path) {
            case '/summarize-pdf':
              return http.Response(jsonEncode({'summary': 'Algo summary'}), 200);
            case '/study-companion':
              return http.Response(
                jsonEncode({
                  'summary': {'overview': 'Companion overview'},
                  'topics': [],
                }),
                200,
              );
            case '/chat-pdf':
              return http.Response(jsonEncode({'answer': 'Quick chat'}), 200);
            case '/quiz-pdf':
              return http.Response(
                jsonEncode({
                  'questions': [
                    {
                      'question': 'Q1?',
                      'options': ['A', 'B', 'C', 'D'],
                      'correct_answer': 'A',
                      'explanation': 'Because.',
                    }
                  ],
                  'requested_count': 1,
                }),
                200,
              );
            case '/flashcards-pdf':
              return http.Response(
                jsonEncode({
                  'flashcards': [
                    {'front': 'Big-O', 'back': 'Asymptotic bound'}
                  ],
                  'requested_count': 1,
                }),
                200,
              );
            case '/rag/documents/index':
              return http.Response(
                jsonEncode({
                  'document_id': saved.id,
                  'status': 'indexed',
                  'chunk_count': 5,
                  'cached': false,
                }),
                200,
              );
            case '/rag/ask':
              return http.Response(
                jsonEncode({
                  'answer': 'Grounded citation answer',
                  'grounded': true,
                  'sources': [
                    {
                      'page_number': 3,
                      'page_end': 4,
                      'excerpt': 'Binary search runs in O(log n).',
                      'similarity': 0.92,
                    }
                  ],
                }),
                200,
              );
            default:
              return http.Response('Not found', 404);
          }
        });

        await AiSummaryService.summarizePdf(
          filePath: saved.path,
          documentId: saved.id,
          client: mockClient,
          apiClient: apiClient,
          pdfStorage: pdfStorage,
        );
        await AiSummaryService.generateStudyCompanion(
          filePath: saved.path,
          documentId: saved.id,
          client: mockClient,
          apiClient: apiClient,
          pdfStorage: pdfStorage,
        );
        await AiChatService.askPdfQuestion(
          filePath: saved.path,
          documentId: saved.id,
          question: 'What is binary search?',
          client: mockClient,
          apiClient: apiClient,
          pdfStorage: pdfStorage,
        );
        await AiQuizService.generateQuizWithMeta(
          filePath: saved.path,
          documentId: saved.id,
          numQuestions: 1,
          client: mockClient,
          apiClient: apiClient,
          pdfStorage: pdfStorage,
        );
        await AiFlashcardsService.generateFlashcardsWithMeta(
          documentId: saved.id,
          filePath: saved.path,
          count: 1,
          client: mockClient,
          apiClient: apiClient,
          pdfStorage: pdfStorage,
        );
        await AiChatService.indexDocument(
          documentId: saved.id,
          filePath: saved.path,
          client: mockClient,
          apiClient: apiClient,
          pdfStorage: pdfStorage,
        );
        final ragResult = await AiChatService.askWithRag(
          documentId: saved.id,
          filePath: saved.path,
          question: 'Explain complexity',
          history: [
            ChatMessage(
              id: 'm1',
              documentId: saved.id,
              role: 'user',
              text: 'Hi',
              createdAt: DateTime.utc(2026),
            ),
          ],
          client: mockClient,
          apiClient: apiClient,
          pdfStorage: pdfStorage,
        );

        // Zero repeat uploads across 7 AI calls!
        expect(storageGw.uploadCalls.length, 1);
        expect(requests.length, 7);

        for (final req in requests) {
          expect(req.headers['Authorization'], 'Bearer cloud-jwt-34');
          expect(req.headers['X-User-Id'], isNull);
          expect(req.body.contains('%PDF-1.4'), isFalse);
          if (req.url.path != '/rag/ask') {
            expect(req.bodyFields['storage_path'], saved.storagePath);
            expect(req.bodyFields['document_id'], saved.id);
          }
          if (req.url.path == '/rag/documents/index') {
            expect(req.bodyFields['filename'], 'Algorithms.pdf');
          }
        }
        expect(ragResult.sources.single.pageNumber, 3);
        expect(ragResult.sources.single.pageEnd, 4);

        await auth.dispose();
        await authGw.dispose();
      },
    );

    test(
      'local dev mode preserves multipart file uploads without touching Supabase Storage',
      () async {
        final authGw = _FakeAuthGateway(initialSession: null);
        final auth = AuthService(
          gateway: authGw,
          readInitState: () => _unconfiguredState,
        );
        await auth.restoreSession();

        final localClient = AuthenticatedApiClient(
          authService: auth,
          isSupabaseReady: () => false,
          getBaseUrl: () => 'http://10.0.2.2:8000',
          isDebugBuild: true,
        );
        final storageGw = _InMemoryStorageGateway();
        final pdfStorage = PdfStorageService(
          gateway: storageGw,
          authService: auth,
          apiClient: localClient,
          isSupabaseReady: () => false,
        );

        final sourcePath = await _writeTempFile('LocalDoc.pdf');
        final saved = await DocumentStorageService.savePdf(
          sourcePath: sourcePath,
          originalName: 'LocalDoc.pdf',
          pdfStorage: pdfStorage,
        );
        expect(saved.storagePath, isNull);
        expect(storageGw.uploadCalls, isEmpty);

        var sawMultipart = false;
        String? xUserId;
        final mockClient = MockClient((req) async {
          xUserId = req.headers['X-User-Id'];
          sawMultipart =
              req.headers['content-type']?.contains('multipart/form-data') ??
                  false;
          return http.Response(jsonEncode({'summary': 'Local summary'}), 200);
        });

        final summary = await AiSummaryService.summarizePdf(
          filePath: saved.path,
          documentId: saved.id,
          client: mockClient,
          apiClient: localClient,
          pdfStorage: pdfStorage,
        );

        expect(summary, 'Local summary');
        expect(sawMultipart, isTrue);
        expect(xUserId, 'local_default');
        expect(storageGw.uploadCalls, isEmpty);

        await auth.dispose();
        await authGw.dispose();
      },
    );

    test(
      'document deletion cleans up Storage + metadata + queues offline retries scoped by user',
      () async {
        const userA = '11111111-1111-4111-8111-111111111111';
        const userB = '22222222-2222-4222-8222-222222222222';
        final authGw = _FakeAuthGateway(initialSession: _sessionFor(userA));
        final auth = AuthService(
          gateway: authGw,
          readInitState: () => _initializedState,
        );
        await auth.restoreSession();

        final apiClient = AuthenticatedApiClient(
          authService: auth,
          isSupabaseReady: () => true,
          getBaseUrl: () => 'https://learnmate-ai-backend-three.vercel.app',
          isDebugBuild: false,
        );
        final storageGw = _InMemoryStorageGateway();
        final pdfStorage = PdfStorageService(
          gateway: storageGw,
          authService: auth,
          apiClient: apiClient,
          isSupabaseReady: () => true,
        );

        final sourcePath = await _writeTempFile('DeleteMe.pdf');
        final saved = await DocumentStorageService.savePdf(
          sourcePath: sourcePath,
          originalName: 'DeleteMe.pdf',
          pdfStorage: pdfStorage,
        );

        // Online deletion cleans both storage object and metadata row
        final deletedOnline = await DocumentStorageService.deleteDocument(
          saved.id,
          deleteRemoteIndex: (_) async => true,
          pdfStorage: pdfStorage,
        );
        expect(deletedOnline, isTrue);
        expect(storageGw.storedObjects, isEmpty);
        expect(storageGw.metadataRows, isEmpty);
        expect(await pdfStorage.getPendingStorageDeletions(), isEmpty);

        // Offline storage failure queues deletion and flushes only for owning user A
        final sourcePath2 = await _writeTempFile('RetryDelete.pdf');
        final saved2 = await DocumentStorageService.savePdf(
          sourcePath: sourcePath2,
          originalName: 'RetryDelete.pdf',
          pdfStorage: pdfStorage,
        );
        storageGw.failDelete = true;

        final deletedOffline = await DocumentStorageService.deleteDocument(
          saved2.id,
          deleteRemoteIndex: (_) async => true,
          pdfStorage: pdfStorage,
        );
        expect(deletedOffline, isFalse);
        expect((await pdfStorage.getPendingStorageDeletions()).length, 1);

        // Switching to User B must NEVER flush User A's pending deletion
        storageGw.failDelete = false;
        authGw.setSession(_sessionFor(userB));
        await auth.restoreSession();
        await pdfStorage.flushPendingStorageDeletions();
        expect(storageGw.storedObjects.contains(saved2.storagePath), isTrue);

        // Restoring User A flushes User A's queued deletion cleanly
        authGw.setSession(_sessionFor(userA));
        await auth.restoreSession();
        await pdfStorage.flushPendingStorageDeletions();
        expect(storageGw.storedObjects.contains(saved2.storagePath), isFalse);
        expect(await pdfStorage.getPendingStorageDeletions(), isEmpty);

        await auth.dispose();
        await authGw.dispose();
      },
    );
  });
}
