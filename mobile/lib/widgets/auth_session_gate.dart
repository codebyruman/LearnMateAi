import 'package:flutter/material.dart';

import '../core/app_theme.dart';
import '../screens/auth/auth_screen.dart';
import '../services/auth_service.dart';
import '../services/cloud_sync_service.dart';
import '../services/supabase_service.dart';
import 'main_navigation.dart';

/// Authentication-aware root router opened cleanly after SplashScreen.
class AuthSessionGate extends StatefulWidget {
  final AuthService? authService;
  final CloudSyncService? cloudSyncService;
  final WidgetBuilder? authenticatedBuilder;

  const AuthSessionGate({
    super.key,
    this.authService,
    this.cloudSyncService,
    this.authenticatedBuilder,
  });

  @override
  State<AuthSessionGate> createState() => _AuthSessionGateState();
}

class _AuthSessionGateState extends State<AuthSessionGate> {
  AuthService get _auth => widget.authService ?? AuthService.instance;
  CloudSyncService get _sync =>
      widget.cloudSyncService ?? CloudSyncService.instance;
  bool _retrying = false;
  bool _syncBindingScheduled = false;

  @override
  void initState() {
    super.initState();
    _scheduleSyncBindingAfterFirstFrame();
    if (_auth.snapshot.status == AuthGateStatus.restoring) {
      _auth.restoreSession();
    }
  }

  void _scheduleSyncBindingAfterFirstFrame() {
    if (_syncBindingScheduled) return;
    _syncBindingScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _sync.bindAuthLifecycle();
    });
  }

  Future<void> _retryCloudSetup() async {
    if (_retrying) return;
    setState(() => _retrying = true);
    await SupabaseService.initialize();
    await _auth.restoreSession();
    if (mounted) setState(() => _retrying = false);
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<AuthSnapshot>(
      valueListenable: _auth.stateListenable,
      builder: (context, snapshot, _) {
        switch (snapshot.status) {
          case AuthGateStatus.offlineUnconfigured:
          case AuthGateStatus.authenticated:
            return widget.authenticatedBuilder?.call(context) ??
                const MainNavigation();
          case AuthGateStatus.unauthenticated:
            return AuthScreen(
              authService: _auth,
              initialNotice: snapshot.errorMessage,
            );
          case AuthGateStatus.restoring:
            return Scaffold(
              backgroundColor: AppTheme.background,
              body: DecoratedBox(
                decoration: AppTheme.ambientBackgroundDecoration,
                child: const Center(
                  child: CircularProgressIndicator(color: AppTheme.primary),
                ),
              ),
            );
          case AuthGateStatus.initializationFailed:
            return Scaffold(
              key: const Key('auth_init_failed_screen'),
              backgroundColor: AppTheme.background,
              body: DecoratedBox(
                decoration: AppTheme.ambientBackgroundDecoration,
                child: SafeArea(
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 420),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.cloud_off_rounded,
                              color: AppTheme.danger,
                              size: 46,
                            ),
                            const SizedBox(height: 14),
                            const Text(
                              'Cloud Setup Unavailable',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: AppTheme.textMain,
                                fontSize: 20,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              snapshot.errorMessage ??
                                  'Unable to initialize cloud authentication.',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: AppTheme.textMuted,
                                fontSize: 13.5,
                                height: 1.45,
                              ),
                            ),
                            const SizedBox(height: 20),
                            ElevatedButton.icon(
                              onPressed: _retrying ? null : _retryCloudSetup,
                              icon: const Icon(Icons.refresh_rounded),
                              label: Text(
                                _retrying ? 'Retrying...' : 'Retry Initialization',
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
        }
      },
    );
  }
}
