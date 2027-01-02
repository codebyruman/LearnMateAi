import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile/core/app_theme.dart';
import 'package:mobile/models/chat_message.dart';
import 'package:mobile/models/flashcard.dart';
import 'package:mobile/models/quiz_question.dart';
import 'package:mobile/models/study_note.dart';
import 'package:mobile/screens/auth/auth_screen.dart';
import 'package:mobile/screens/profile/profile_screen.dart';
import 'package:mobile/services/ai_chat_service.dart';
import 'package:mobile/services/auth_service.dart';
import 'package:mobile/services/chat_storage_service.dart';
import 'package:mobile/services/document_storage_service.dart';
import 'package:mobile/services/flashcards_storage_service.dart';
import 'package:mobile/services/local_storage_scope.dart';
import 'package:mobile/services/profile_storage_service.dart';
import 'package:mobile/services/quiz_storage_service.dart';
import 'package:mobile/services/study_history_service.dart';
import 'package:mobile/services/study_notes_storage_service.dart';
import 'package:mobile/services/study_planner_storage_service.dart';
import 'package:mobile/services/supabase_service.dart';
import 'package:mobile/widgets/auth_session_gate.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _FakeAuthGateway implements AuthGateway {
  AuthSessionInfo? sessionToReturn;
  AuthSessionInfo? refreshedSession;
  AuthSignUpResult? nextSignUpResult;
  Object? signInError;
  Object? signUpError;
  Object? refreshError;
  Object? signOutError;
  Object? resetError;

  final StreamController<AuthSessionInfo?> _controller =
      StreamController<AuthSessionInfo?>.broadcast();
  int signOutCalls = 0;
  int refreshCalls = 0;
  String? lastResetEmail;

  @override
  AuthSessionInfo? get currentSession => sessionToReturn;

  @override
  Stream<AuthSessionInfo?> get sessionChanges => _controller.stream;

  void pushExternalSession(AuthSessionInfo? next) {
    sessionToReturn = next;
    _controller.add(next);
  }

  @override
  Future<AuthSessionInfo> signInWithPassword({
    required String email,
    required String password,
  }) async {
    if (signInError != null) throw signInError!;
    sessionToReturn ??= AuthSessionInfo(
      user: AuthUserInfo(
        id: '11111111-1111-4111-8111-111111111111',
        email: email,
        emailConfirmed: true,
      ),
      accessToken: 'jwt-access-token-user-a',
      expiresAt: DateTime.now().toUtc().add(const Duration(hours: 1)),
    );
    return sessionToReturn!;
  }

  @override
  Future<AuthSignUpResult> signUp({
    required String email,
    required String password,
    String? fullName,
  }) async {
    if (signUpError != null) throw signUpError!;
    if (nextSignUpResult != null) {
      if (nextSignUpResult!.session != null) {
        sessionToReturn = nextSignUpResult!.session;
      }
      return nextSignUpResult!;
    }
    return AuthSignUpResult(
      requiresEmailConfirmation: true,
      session: null,
      email: email,
      message:
          'Account created! Please check your email and confirm your address before signing in.',
    );
  }

  @override
  Future<AuthSessionInfo?> refreshSession() async {
    refreshCalls++;
    if (refreshError != null) throw refreshError!;
    sessionToReturn = refreshedSession;
    return refreshedSession;
  }

  @override
  Future<void> resetPasswordForEmail(String email) async {
    if (resetError != null) throw resetError!;
    lastResetEmail = email;
  }

  @override
  Future<void> signOut() async {
    if (signOutError != null) throw signOutError!;
    signOutCalls++;
    sessionToReturn = null;
  }

  Future<void> dispose() => _controller.close();
}

const _initializedState = SupabaseInitState(
  status: SupabaseInitStatus.initialized,
  message: 'Supabase initialized.',
);

const _unconfiguredState = SupabaseInitState(
  status: SupabaseInitStatus.unconfigured,
  message: 'Not configured.',
);

const _failedState = SupabaseInitState(
  status: SupabaseInitStatus.failed,
  message: 'Supabase initialization failed (StateError).',
);

AuthSessionInfo _sessionFor(
  String uid,
  String email, {
  Duration expiresIn = const Duration(hours: 1),
}) {
  return AuthSessionInfo(
    user: AuthUserInfo(id: uid, email: email, emailConfirmed: true),
    accessToken: 'jwt-$uid',
    expiresAt: DateTime.now().toUtc().add(expiresIn),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    LocalStorageScope.resetForTest();
  });

  tearDown(() {
    LocalStorageScope.resetForTest();
  });

  group('AuthService session lifecycle & error handling', () {
    test('enters offlineUnconfigured cleanly without Supabase credentials', () async {
      final gw = _FakeAuthGateway();
      final auth = AuthService(gateway: gw, readInitState: () => _unconfiguredState);
      final snap = await auth.restoreSession();

      expect(snap.status, AuthGateStatus.offlineUnconfigured);
      expect(LocalStorageScope.activeUserId, isNull);
      expect(await auth.getAccessToken(), isNull);
      await auth.dispose();
      await gw.dispose();
    });

    test('restores active session and refreshes expired tokens cleanly', () async {
      const uidA = '11111111-1111-4111-8111-111111111111';
      final gw = _FakeAuthGateway()
        ..sessionToReturn = _sessionFor(
          uidA,
          'alice@example.com',
          expiresIn: const Duration(seconds: 10),
        )
        ..refreshedSession = _sessionFor(uidA, 'alice@example.com');

      final auth = AuthService(gateway: gw, readInitState: () => _initializedState);
      final snap = await auth.restoreSession();

      expect(snap.status, AuthGateStatus.authenticated);
      expect(gw.refreshCalls, 1);
      expect(await auth.getAccessToken(), 'jwt-$uidA');
      expect(LocalStorageScope.activeUserId, uidA);

      // Expired refresh failure clears session safely to unauthenticated
      gw.sessionToReturn = _sessionFor(
        uidA,
        'alice@example.com',
        expiresIn: const Duration(seconds: -60),
      );
      gw.refreshError = const AuthException('refresh_token_not_found');
      final tokenAfterFailure = await auth.getAccessToken();

      expect(tokenAfterFailure, isNull);
      expect(auth.snapshot.status, AuthGateStatus.unauthenticated);
      expect(auth.snapshot.errorMessage, contains('expired'));
      expect(LocalStorageScope.activeUserId, isNull);
      await auth.dispose();
      await gw.dispose();
    });

    test('maps common auth & network exceptions into safe friendly messages', () {
      expect(
        AuthService.mapAuthError(const AuthException('Invalid login credentials')),
        contains('Incorrect email or password'),
      );
      expect(
        AuthService.mapAuthError(const AuthException('Email not confirmed')),
        contains('confirm your email'),
      );
      expect(
        AuthService.mapAuthError(const AuthException('User already registered')),
        contains('already exists'),
      );
      expect(
        AuthService.mapAuthError(const AuthException('Password should be at least 6 characters')),
        contains('too weak'),
      );
      expect(
        AuthService.mapAuthError(const SocketException('Connection refused')),
        contains('Network error'),
      );
    });
  });

  group('AuthScreen form validation, signup confirmation, & visibility toggles', () {
    testWidgets('validates login inputs and switches to signup confirmation flow', (
      WidgetTester tester,
    ) async {
      final gw = _FakeAuthGateway();
      final auth = AuthService(gateway: gw, readInitState: () => _initializedState);
      await auth.restoreSession();

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: AuthScreen(authService: auth),
        ),
      );

      // Empty login submit triggers inline validation errors
      await tester.tap(find.byKey(const Key('auth_submit_button')));
      await tester.pumpAndSettle();
      expect(find.text('Please enter your email address.'), findsOneWidget);
      expect(find.text('Please enter your password.'), findsOneWidget);

      // Switch to Sign Up mode
      await tester.tap(find.text('Sign Up'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('auth_confirm_password_field')), findsOneWidget);

      // Mismatched confirm password & weak password validation
      await tester.enterText(
        find.byKey(const Key('auth_email_field')),
        'student@example.com',
      );
      await tester.enterText(
        find.byKey(const Key('auth_password_field')),
        'weak',
      );
      await tester.enterText(
        find.byKey(const Key('auth_confirm_password_field')),
        'other123',
      );
      await tester.ensureVisible(find.byKey(const Key('auth_submit_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('auth_submit_button')));
      await tester.pumpAndSettle();
      expect(
        find.text('Password must be at least 8 characters long.'),
        findsOneWidget,
      );
      expect(find.text('Passwords do not match.'), findsOneWidget);

      // Password visibility toggle works cleanly
      await tester.ensureVisible(find.byKey(const Key('auth_password_visibility')));
      await tester.pumpAndSettle();
      final pwdFieldBefore = tester.widget<TextField>(
        find.descendant(
          of: find.byKey(const Key('auth_password_field')),
          matching: find.byType(TextField),
        ),
      );
      expect(pwdFieldBefore.obscureText, isTrue);
      await tester.tap(find.byKey(const Key('auth_password_visibility')));
      await tester.pump();
      final pwdFieldAfter = tester.widget<TextField>(
        find.descendant(
          of: find.byKey(const Key('auth_password_field')),
          matching: find.byType(TextField),
        ),
      );
      expect(pwdFieldAfter.obscureText, isFalse);

      // Valid signup requiring email confirmation switches back cleanly with info banner
      await tester.enterText(
        find.byKey(const Key('auth_password_field')),
        'StrongPass123',
      );
      await tester.enterText(
        find.byKey(const Key('auth_confirm_password_field')),
        'StrongPass123',
      );
      await tester.ensureVisible(find.byKey(const Key('auth_submit_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('auth_submit_button')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('auth_info_banner')), findsOneWidget);
      expect(find.textContaining('confirm your address'), findsOneWidget);
      expect(find.text('Create Account'), findsWidgets);

      // Invalid login displays clean error banner
      gw.signInError = const AuthException('Invalid login credentials');
      await tester.enterText(
        find.byKey(const Key('auth_password_field')),
        'WrongPass123',
      );
      await tester.ensureVisible(find.byKey(const Key('auth_submit_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('auth_submit_button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('auth_error_banner')), findsOneWidget);
      expect(find.textContaining('Incorrect email or password'), findsOneWidget);
    });
  });

  group('AuthSessionGate routing & ProfileScreen logout', () {
    testWidgets('routes cleanly for unconfigured, unauthenticated, failed, authenticated, and logout', (
      WidgetTester tester,
    ) async {
      // 1. Offline unconfigured preserves offline access
      final gwOffline = _FakeAuthGateway();
      final authOffline = AuthService(
        gateway: gwOffline,
        readInitState: () => _unconfiguredState,
      );
      await authOffline.restoreSession();

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: AuthSessionGate(
            authService: authOffline,
            authenticatedBuilder: (_) => const Scaffold(body: Text('Workspace Active')),
          ),
        ),
      );
      expect(find.text('Workspace Active'), findsOneWidget);

      // 2. Failed initialization renders error recovery screen
      final gwFailed = _FakeAuthGateway();
      final authFailed = AuthService(
        gateway: gwFailed,
        readInitState: () => _failedState,
      );
      await authFailed.restoreSession();

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: AuthSessionGate(
            authService: authFailed,
            authenticatedBuilder: (_) => const Scaffold(body: Text('Workspace Active')),
          ),
        ),
      );
      expect(find.byKey(const Key('auth_init_failed_screen')), findsOneWidget);

      // 3. Authenticated session -> Main workspace -> Sign out with confirmation -> AuthScreen
      const uidA = '11111111-1111-4111-8111-111111111111';
      final gw = _FakeAuthGateway()..sessionToReturn = _sessionFor(uidA, 'alice@example.com');
      final auth = AuthService(gateway: gw, readInitState: () => _initializedState);
      await auth.restoreSession();

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: AuthSessionGate(
            authService: auth,
            authenticatedBuilder: (_) => ProfileScreen(authService: auth),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('profile_logout_button')), findsOneWidget);
      expect(find.textContaining('alice@example.com'), findsWidgets);

      // Failed signOut shows error without leaving authenticated view
      gw.signOutError = const SocketException('Network error');
      await tester.ensureVisible(find.byKey(const Key('profile_logout_button')));
      await tester.tap(find.byKey(const Key('profile_logout_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirm_sign_out_button')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Network error'), findsOneWidget);
      expect(auth.isAuthenticated, isTrue);

      // Let SnackBar dismiss, then successful signOut returns cleanly to AuthScreen
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      gw.signOutError = null;
      await tester.ensureVisible(find.byKey(const Key('profile_logout_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('profile_logout_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirm_sign_out_button')));
      await tester.pumpAndSettle();

      expect(auth.isAuthenticated, isFalse);
      expect(LocalStorageScope.activeUserId, isNull);
      expect(gw.signOutCalls, 1);
      expect(find.byType(AuthScreen), findsOneWidget);
    });
  });

  group('Multi-user local data & pending RAG deletion isolation', () {
    test('isolates all local storage stores and PDF directories between User A, User B, and anonymous mode', () async {
      const uidA = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
      const uidB = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';

      // Pre-existing legacy anonymous offline data
      await StudyNotesStorageService.saveNote(
        StudyNote(
          id: 'note_legacy',
          documentId: 'legacy_doc',
          title: 'Legacy.pdf',
          contentMarkdown: 'Legacy anonymous note',
          createdAt: DateTime.utc(2026, 12, 1),
          updatedAt: DateTime.utc(2026, 12, 1),
        ),
      );
      await DocumentStorageService.toggleBookmark(
        documentId: 'legacy_doc',
        pageNumber: 3,
      );

      // Switch to User A and store account-scoped data
      LocalStorageScope.setActiveUserId(uidA);
      expect(LocalStorageScope.scopedDocumentsFolder(), 'learnmate_pdfs/$uidA');
      expect(
        await StudyNotesStorageService.getNoteForDocument('legacy_doc'),
        isNull, // Legacy data MUST NOT bleed into User A automatically
      );

      await StudyNotesStorageService.saveNote(
        StudyNote(
          id: 'note_a1',
          documentId: 'doc_1',
          title: 'OS.pdf',
          contentMarkdown: 'Alice private notes',
          createdAt: DateTime.utc(2026, 12, 2),
          updatedAt: DateTime.utc(2026, 12, 2),
        ),
      );
      await ChatStorageService.saveMessages('doc_1', [
        ChatMessage(
          id: 'm1',
          documentId: 'doc_1',
          role: 'user',
          text: 'Alice chat question',
          createdAt: DateTime.utc(2026, 12, 2),
        ),
      ]);
      await QuizStorageService.saveQuiz('doc_1', const [
        QuizQuestion(
          id: 'q1',
          question: 'Alice Q?',
          options: ['A', 'B', 'C', 'D'],
          correctIndex: 0,
          explanation: 'Exp',
        ),
      ]);
      await FlashcardsStorageService.saveFlashcards('doc_1', [
        Flashcard(
          id: 'fc1',
          documentId: 'doc_1',
          front: 'Alice Front',
          back: 'Alice Back',
          createdAt: DateTime.utc(2026, 12, 2),
        ),
      ]);
      await StudyHistoryService.logActivity(
        documentId: 'doc_1',
        documentTitle: 'OS.pdf',
        activityType: 'read',
      );
      await StudyPlannerStorageService.addTask(
        title: 'Alice Task',
        dueDate: DateTime.utc(2026, 12, 10),
      );
      await ProfileStorageService.saveProfile(
        const UserProfile(displayName: 'Alice', email: 'alice@example.com'),
      );
      await DocumentStorageService.toggleBookmark(
        documentId: 'doc_1',
        pageNumber: 7,
      );

      // Switch to User B -> User B sees ZERO of User A's or legacy's data
      LocalStorageScope.setActiveUserId(uidB);
      expect(LocalStorageScope.scopedDocumentsFolder(), 'learnmate_pdfs/$uidB');
      expect(await StudyNotesStorageService.getNoteForDocument('doc_1'), isNull);
      expect(await ChatStorageService.getMessages('doc_1'), isEmpty);
      expect(await QuizStorageService.getSavedQuiz('doc_1'), isEmpty);
      expect(await FlashcardsStorageService.getFlashcards('doc_1'), isEmpty);
      expect(await StudyHistoryService.getActivities(), isEmpty);
      expect(await StudyPlannerStorageService.getTasks(), isEmpty);
      expect(await DocumentStorageService.getBookmarks('doc_1'), isEmpty);
      expect((await ProfileStorageService.getProfile()).displayName, 'LearnMate Student');

      // Logout (null scope) preserves anonymous legacy data intact
      LocalStorageScope.setActiveUserId(null);
      expect(LocalStorageScope.scopedDocumentsFolder(), 'learnmate_pdfs');
      expect(
        (await StudyNotesStorageService.getNoteForDocument('legacy_doc'))
            ?.contentMarkdown,
        'Legacy anonymous note',
      );
      expect(await DocumentStorageService.getBookmarks('legacy_doc'), [3]);

      // Sign back in as User A -> User A's local data was never deleted
      LocalStorageScope.setActiveUserId(uidA);
      expect(
        (await StudyNotesStorageService.getNoteForDocument('doc_1'))
            ?.contentMarkdown,
        'Alice private notes',
      );
      expect((await ChatStorageService.getMessages('doc_1')).single.text, 'Alice chat question');
      expect(await DocumentStorageService.getBookmarks('doc_1'), [7]);
    });

    test('pending RAG deletions for User A never execute under User B identity', () async {
      const uidA = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
      const uidB = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';

      final deletedUrls = <String>[];
      final failClient = MockClient(
        (_) async => http.Response('{"detail":"offline"}', 503),
      );
      final okClient = MockClient((req) async {
        deletedUrls.add(req.url.toString());
        return http.Response(jsonEncode({'deleted': true}), 200);
      });

      // User A queues an offline deletion
      LocalStorageScope.setActiveUserId(uidA);
      final deletedNow = await AiChatService.deleteIndexedDocument(
        'doc_alice_only',
        client: failClient,
      );
      expect(deletedNow, isFalse);
      expect(await AiChatService.getPendingDeletions(), ['doc_alice_only']);

      // User B signs in and triggers flushPendingDeletions -> MUST NOT delete Alice's doc
      LocalStorageScope.setActiveUserId(uidB);
      expect(await AiChatService.getPendingDeletions(), isEmpty);
      await AiChatService.flushPendingDeletions(client: okClient);
      expect(deletedUrls, isEmpty);

      // User A returns -> Alice's queued deletion flushes cleanly
      LocalStorageScope.setActiveUserId(uidA);
      await AiChatService.flushPendingDeletions(client: okClient);
      expect(deletedUrls.length, 1);
      expect(deletedUrls.single, contains('/rag/documents/doc_alice_only'));
      expect(await AiChatService.getPendingDeletions(), isEmpty);
    });
  });
}
