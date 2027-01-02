import 'dart:async';
import 'dart:convert';
import 'dart:io';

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
import 'package:mobile/services/pdf_storage_service.dart';
import 'package:mobile/services/supabase_service.dart';

class _NoopStorageGateway implements SupabaseStorageGateway {
  @override
  Future<void> deleteDocumentMetadata({
    required String documentId,
    required String userId,
  }) async {}

  @override
  Future<bool> objectExists(String storagePath) async => true;

  @override
  Future<void> removeObjects(List<String> storagePaths) async {}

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
}

class _FakeAuthGateway implements AuthGateway {
  _FakeAuthGateway({AuthSessionInfo? initialSession})
      : _currentSession = initialSession;

  AuthSessionInfo? _currentSession;
  final StreamController<AuthSessionInfo?> _controller =
      StreamController<AuthSessionInfo?>.broadcast();

  AuthSessionInfo? Function()? onRefresh;
  int refreshCalls = 0;

  @override
  AuthSessionInfo? get currentSession => _currentSession;

  @override
  Stream<AuthSessionInfo?> get sessionChanges => _controller.stream;

  @override
  Future<AuthSessionInfo?> refreshSession() async {
    refreshCalls += 1;
    if (onRefresh != null) {
      _currentSession = onRefresh!();
      _controller.add(_currentSession);
      return _currentSession;
    }
    return _currentSession;
  }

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
  }) async {
    return _currentSession!;
  }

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

const _initializedState = SupabaseInitState(
  status: SupabaseInitStatus.initialized,
  message: 'Initialized',
);

const _unconfiguredState = SupabaseInitState(
  status: SupabaseInitStatus.unconfigured,
  message: 'Unconfigured',
);

AuthSessionInfo _makeSession({
  required String accessToken,
  bool isExpired = false,
  String userId = 'user-123',
}) {
  return AuthSessionInfo(
    accessToken: accessToken,
    user: AuthUserInfo(id: userId, email: 'student@example.com'),
    expiresAt: isExpired
        ? DateTime.now().subtract(const Duration(minutes: 5))
        : DateTime.now().add(const Duration(hours: 1)),
  );
}

Future<String> _createTempPdfPath() async {
  final dir = await Directory.systemTemp.createTemp('learnmate_step33_');
  final file = File('${dir.path}${Platform.pathSeparator}sample.pdf');
  await file.writeAsBytes(
    utf8.encode('%PDF-1.4\n1 0 obj\n<<>>\nendobj\n%%EOF\n'),
  );
  addTearDown(() async {
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
  });
  return file.path;
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('AuthenticatedApiClient & Step 3.3 AI Services', () {
    test(
      'attaches Bearer token and omits X-User-Id on all 9 endpoints in cloud mode',
      () async {
        final gw = _FakeAuthGateway(
          initialSession: _makeSession(accessToken: 'jwt-valid-token-1'),
        );
        final auth = AuthService(
          gateway: gw,
          readInitState: () => _initializedState,
        );
        await auth.restoreSession();

        final apiClient = AuthenticatedApiClient(
          authService: auth,
          isSupabaseReady: () => true,
          getBaseUrl: () => 'https://learnmate-ai-backend-three.vercel.app',
          isDebugBuild: false,
        );
        final pdfStorage = PdfStorageService(
          gateway: _NoopStorageGateway(),
          authService: auth,
          apiClient: apiClient,
          isSupabaseReady: () => true,
        );

        final recorded = <Map<String, dynamic>>[];

        final mockClient = MockClient((request) async {
          recorded.add({
            'method': request.method,
            'path': request.url.path,
            'auth': request.headers['Authorization'] ??
                request.headers['authorization'],
            'xUserId':
                request.headers['X-User-Id'] ?? request.headers['x-user-id'],
          });

          switch (request.url.path) {
            case '/summarize-pdf':
              return http.Response(
                jsonEncode({'summary': 'Mock summary'}),
                200,
              );
            case '/study-companion':
              return http.Response(
                jsonEncode({
                  'summary': {
                    'overview': 'Companion summary',
                    'key_points': ['Point 1'],
                  },
                  'topics': [
                    {
                      'name': 'Neural Nets',
                      'youtube_query': 'neural networks explained',
                    }
                  ],
                }),
                200,
              );
            case '/chat-pdf':
              return http.Response(
                jsonEncode({'answer': 'Legacy answer'}),
                200,
              );
            case '/quiz-pdf':
              return http.Response(
                jsonEncode({
                  'questions': [
                    {
                      'question': 'What is 2+2?',
                      'options': ['3', '4', '5', '6'],
                      'correct_answer': '4',
                      'explanation': 'Math.',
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
                    {'front': 'Term', 'back': 'Definition'}
                  ],
                  'requested_count': 1,
                }),
                200,
              );
            case '/rag/documents/index':
              return http.Response(
                jsonEncode({
                  'document_id': 'doc-1',
                  'status': 'indexed',
                  'chunk_count': 4,
                  'cached': false,
                }),
                200,
              );
            case '/rag/documents/doc-1/status':
              return http.Response(
                jsonEncode({
                  'document_id': 'doc-1',
                  'indexed': true,
                  'chunk_count': 4,
                }),
                200,
              );
            case '/rag/ask':
              return http.Response(
                jsonEncode({
                  'answer': 'Grounded answer',
                  'grounded': true,
                  'sources': [
                    {
                      'page_number': 2,
                      'page_end': 3,
                      'snippet': 'Sample text',
                      'score': 0.91,
                    }
                  ],
                }),
                200,
              );
            case '/rag/documents/doc-1':
              return http.Response(
                jsonEncode({'deleted': true, 'document_id': 'doc-1'}),
                200,
              );
            default:
              return http.Response('Not found', 404);
          }
        });

        final pdfPath = await _createTempPdfPath();

        await AiSummaryService.summarizePdf(
          filePath: pdfPath,
          documentId: 'doc-1',
          client: mockClient,
          apiClient: apiClient,
          pdfStorage: pdfStorage,
        );
        await AiSummaryService.generateStudyCompanion(
          filePath: pdfPath,
          documentId: 'doc-1',
          client: mockClient,
          apiClient: apiClient,
          pdfStorage: pdfStorage,
        );
        await AiChatService.askPdfQuestion(
          filePath: pdfPath,
          documentId: 'doc-1',
          question: 'Summarize chapter 1',
          history: [
            ChatMessage(
              id: 'm1',
              documentId: 'doc-1',
              role: 'user',
              text: 'Hi',
              createdAt: DateTime.utc(2026),
            ),
          ],
          client: mockClient,
          apiClient: apiClient,
          pdfStorage: pdfStorage,
        );
        await AiQuizService.generateQuizWithMeta(
          filePath: pdfPath,
          documentId: 'doc-1',
          numQuestions: 1,
          client: mockClient,
          apiClient: apiClient,
          pdfStorage: pdfStorage,
        );
        await AiFlashcardsService.generateFlashcardsWithMeta(
          documentId: 'doc-1',
          filePath: pdfPath,
          count: 1,
          client: mockClient,
          apiClient: apiClient,
          pdfStorage: pdfStorage,
        );
        await AiChatService.indexDocument(
          documentId: 'doc-1',
          filePath: pdfPath,
          client: mockClient,
          apiClient: apiClient,
          pdfStorage: pdfStorage,
        );
        await AiChatService.getDocumentStatus(
          'doc-1',
          client: mockClient,
          apiClient: apiClient,
          pdfStorage: pdfStorage,
        );
        final ragAnswer = await AiChatService.askWithRag(
          documentId: 'doc-1',
          filePath: pdfPath,
          question: 'Explain topic A',
          client: mockClient,
          apiClient: apiClient,
          pdfStorage: pdfStorage,
        );
        await AiChatService.deleteIndexedDocument(
          'doc-1',
          client: mockClient,
          apiClient: apiClient,
        );

        expect(recorded.length, 9);
        expect(
          recorded.map((r) => '${r['method']} ${r['path']}').toList(),
          [
            'POST /summarize-pdf',
            'POST /study-companion',
            'POST /chat-pdf',
            'POST /quiz-pdf',
            'POST /flashcards-pdf',
            'POST /rag/documents/index',
            'GET /rag/documents/doc-1/status',
            'POST /rag/ask',
            'DELETE /rag/documents/doc-1',
          ],
        );
        for (final entry in recorded) {
          expect(entry['auth'], 'Bearer jwt-valid-token-1');
          expect(entry['xUserId'], isNull);
        }
        expect(ragAnswer.grounded, isTrue);
        expect(ragAnswer.sources.single.pageNumber, 2);
        expect(ragAnswer.sources.single.pageEnd, 3);

        await auth.dispose();
        await gw.dispose();
      },
    );

    test(
      'missing session or unready Supabase in cloud mode throws AuthUserFailure without HTTP call or X-User-Id',
      () async {
        final gw = _FakeAuthGateway(initialSession: null);
        final unconfiguredAuth = AuthService(
          gateway: gw,
          readInitState: () => _unconfiguredState,
        );
        await unconfiguredAuth.restoreSession();

        final uninitializedCloudClient = AuthenticatedApiClient(
          authService: unconfiguredAuth,
          isSupabaseReady: () => false,
          getBaseUrl: () => 'https://learnmate-ai-backend-three.vercel.app',
          isDebugBuild: true,
        );

        var httpCalls = 0;
        final mockClient = MockClient((request) async {
          httpCalls += 1;
          return http.Response('{}', 200);
        });

        await expectLater(
          () => AiChatService.getDocumentStatus(
            'doc-unready',
            client: mockClient,
            apiClient: uninitializedCloudClient,
          ),
          throwsA(
            isA<AuthUserFailure>().having(
              (e) => e.message,
              'message',
              'Cloud authentication is not initialized. Check Supabase configuration and sign in.',
            ),
          ),
        );

        final readyNoSessionAuth = AuthService(
          gateway: gw,
          readInitState: () => _initializedState,
        );
        await readyNoSessionAuth.restoreSession();

        final missingSessionClient = AuthenticatedApiClient(
          authService: readyNoSessionAuth,
          isSupabaseReady: () => true,
          getBaseUrl: () => 'https://learnmate-ai-backend-three.vercel.app',
          isDebugBuild: true,
        );

        await expectLater(
          () => AiChatService.getDocumentStatus(
            'doc-missing-session',
            client: mockClient,
            apiClient: missingSessionClient,
          ),
          throwsA(
            isA<AuthUserFailure>().having(
              (e) => e.message,
              'message',
              'Please sign in to your LearnMate AI account to continue.',
            ),
          ),
        );
        expect(httpCalls, 0);

        await unconfiguredAuth.dispose();
        await readyNoSessionAuth.dispose();
        await gw.dispose();
      },
    );

    test(
      'pre-call expired token refreshes seamlessly before sending request',
      () async {
        final gw = _FakeAuthGateway(
          initialSession: _makeSession(
            accessToken: 'expired-jwt',
            isExpired: true,
          ),
        )..onRefresh = () => _makeSession(accessToken: 'fresh-jwt-precall');
        final auth = AuthService(
          gateway: gw,
          readInitState: () => _initializedState,
        );
        await auth.restoreSession();

        final apiClient = AuthenticatedApiClient(
          authService: auth,
          isSupabaseReady: () => true,
          getBaseUrl: () => 'https://learnmate-ai-backend-three.vercel.app',
          isDebugBuild: false,
        );

        String? capturedAuth;
        final mockClient = MockClient((request) async {
          capturedAuth = request.headers['Authorization'];
          return http.Response(
            jsonEncode({'document_id': 'doc-2', 'indexed': false}),
            200,
          );
        });

        await AiChatService.getDocumentStatus(
          'doc-2',
          client: mockClient,
          apiClient: apiClient,
        );

        expect(gw.refreshCalls, 1);
        expect(capturedAuth, 'Bearer fresh-jwt-precall');

        await auth.dispose();
        await gw.dispose();
      },
    );

    test(
      'HTTP 401 refreshes token and retries multipart request at most once (succeeds on attempt 2)',
      () async {
        final gw = _FakeAuthGateway(
          initialSession: _makeSession(accessToken: 'stale-jwt'),
        )..onRefresh = () => _makeSession(accessToken: 'refreshed-jwt');
        final auth = AuthService(
          gateway: gw,
          readInitState: () => _initializedState,
        );
        await auth.restoreSession();

        final apiClient = AuthenticatedApiClient(
          authService: auth,
          isSupabaseReady: () => true,
          getBaseUrl: () => 'https://learnmate-ai-backend-three.vercel.app',
          isDebugBuild: false,
        );

        final seenTokens = <String?>[];
        final mockClient = MockClient((request) async {
          seenTokens.add(request.headers['Authorization']);
          if (seenTokens.length == 1) {
            return http.Response(
              jsonEncode({'detail': 'Token expired'}),
              401,
            );
          }
          return http.Response(
            jsonEncode({'summary': 'Retried multipart summary'}),
            200,
          );
        });

        final pdfStorage = PdfStorageService(
          gateway: _NoopStorageGateway(),
          authService: auth,
          apiClient: apiClient,
          isSupabaseReady: () => true,
        );

        final pdfPath = await _createTempPdfPath();
        final summary = await AiSummaryService.summarizePdf(
          filePath: pdfPath,
          documentId: 'doc-retry-401',
          client: mockClient,
          apiClient: apiClient,
          pdfStorage: pdfStorage,
        );

        expect(summary, 'Retried multipart summary');
        expect(seenTokens, ['Bearer stale-jwt', 'Bearer refreshed-jwt']);
        expect(gw.refreshCalls, 1);

        await auth.dispose();
        await gw.dispose();
      },
    );

    test(
      'HTTP 401 persisting after one retry marks session expired and stops without looping',
      () async {
        final gw = _FakeAuthGateway(
          initialSession: _makeSession(accessToken: 'stale-jwt'),
        )..onRefresh = () => _makeSession(accessToken: 'still-rejected-jwt');
        final auth = AuthService(
          gateway: gw,
          readInitState: () => _initializedState,
        );
        await auth.restoreSession();

        final apiClient = AuthenticatedApiClient(
          authService: auth,
          isSupabaseReady: () => true,
          getBaseUrl: () => 'https://learnmate-ai-backend-three.vercel.app',
          isDebugBuild: false,
        );

        var attempts = 0;
        final mockClient = MockClient((request) async {
          attempts += 1;
          return http.Response(jsonEncode({'detail': 'Unauthorized'}), 401);
        });

        await expectLater(
          () => AiChatService.getDocumentStatus(
            'doc-401',
            client: mockClient,
            apiClient: apiClient,
          ),
          throwsA(
            isA<AuthUserFailure>().having(
              (e) => e.message,
              'message',
              'Your session has expired. Please sign in again.',
            ),
          ),
        );

        expect(attempts, 2);
        expect(gw.refreshCalls, 1);
        expect(auth.snapshot.status, AuthGateStatus.unauthenticated);
        expect(
          auth.snapshot.errorMessage,
          'Your session has expired. Please sign in again.',
        );

        await auth.dispose();
        await gw.dispose();
      },
    );

    test(
      'HTTP 429 parses Retry-After and provides fallback wait message without auto-retrying',
      () async {
        final gw = _FakeAuthGateway(
          initialSession: _makeSession(accessToken: 'jwt-429'),
        );
        final auth = AuthService(
          gateway: gw,
          readInitState: () => _initializedState,
        );
        await auth.restoreSession();

        final apiClient = AuthenticatedApiClient(
          authService: auth,
          isSupabaseReady: () => true,
          getBaseUrl: () => 'https://learnmate-ai-backend-three.vercel.app',
          isDebugBuild: false,
        );

        var attempts = 0;
        final mockClientWithHeader = MockClient((request) async {
          attempts += 1;
          return http.Response(
            jsonEncode({'detail': 'Rate limit exceeded'}),
            429,
            headers: {'retry-after': '45'},
          );
        });

        await expectLater(
          () => AiChatService.getDocumentStatus(
            'doc-429',
            client: mockClientWithHeader,
            apiClient: apiClient,
          ),
          throwsA(
            predicate<Exception>(
              (e) => e.toString().contains(
                    'Temporary request limit reached. Please wait 45 seconds before trying again.',
                  ),
            ),
          ),
        );
        expect(attempts, 1);

        final mockClientNoHeader = MockClient((request) async {
          attempts += 1;
          return http.Response('Too Many Requests', 429);
        });

        await expectLater(
          () => AiChatService.getDocumentStatus(
            'doc-429-fallback',
            client: mockClientNoHeader,
            apiClient: apiClient,
          ),
          throwsA(
            predicate<Exception>(
              (e) => e.toString().contains(
                    'Temporary request limit reached. Please wait a moment and try again.',
                  ),
            ),
          ),
        );
        expect(attempts, 2);

        await auth.dispose();
        await gw.dispose();
      },
    );

    test(
      'local offline dev mode attaches X-User-Id in debug, omits in non-debug, and supports RAG citations',
      () async {
        final gw = _FakeAuthGateway(initialSession: null);
        final auth = AuthService(
          gateway: gw,
          readInitState: () => _unconfiguredState,
        );
        await auth.restoreSession();

        final debugClient = AuthenticatedApiClient(
          authService: auth,
          isSupabaseReady: () => false,
          getBaseUrl: () => 'http://10.0.2.2:8000',
          isDebugBuild: true,
        );

        String? debugXUserId;
        String? debugAuth;
        final pdfPath = await _createTempPdfPath();

        final debugMock = MockClient((request) async {
          debugXUserId = request.headers['X-User-Id'];
          debugAuth = request.headers['Authorization'];
          if (request.url.path == '/rag/documents/index') {
            return http.Response(
              jsonEncode({
                'document_id': 'doc-local',
                'status': 'indexed',
                'chunk_count': 2,
                'cached': false,
              }),
              200,
            );
          }
          return http.Response(
            jsonEncode({
              'answer': 'Local grounded answer',
              'grounded': true,
              'sources': [
                {
                  'page_number': 4,
                  'page_end': 5,
                  'snippet': 'Local snippet',
                  'score': 0.88,
                }
              ],
            }),
            200,
          );
        });

        await AiChatService.indexDocument(
          documentId: 'doc-local',
          filePath: pdfPath,
          client: debugMock,
          apiClient: debugClient,
        );
        expect(debugXUserId, 'local_default');
        expect(debugAuth, isNull);

        final ragResult = await AiChatService.askWithRag(
          documentId: 'doc-local',
          filePath: pdfPath,
          question: 'Local question?',
          client: debugMock,
          apiClient: debugClient,
        );
        expect(ragResult.grounded, isTrue);
        expect(ragResult.sources.single.pageNumber, 4);
        expect(ragResult.sources.single.pageEnd, 5);

        final releaseLocalClient = AuthenticatedApiClient(
          authService: auth,
          isSupabaseReady: () => false,
          getBaseUrl: () => 'http://10.0.2.2:8000',
          isDebugBuild: false,
        );

        String? releaseXUserId;
        final releaseMock = MockClient((request) async {
          releaseXUserId = request.headers['X-User-Id'];
          return http.Response(
            jsonEncode({'document_id': 'doc-rel', 'indexed': false}),
            200,
          );
        });

        await AiChatService.getDocumentStatus(
          'doc-rel',
          client: releaseMock,
          apiClient: releaseLocalClient,
        );
        expect(releaseXUserId, isNull);

        await auth.dispose();
        await gw.dispose();
      },
    );
  });
}
