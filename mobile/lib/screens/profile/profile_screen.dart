import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../../core/app_theme.dart';
import '../../core/config/app_config.dart';
import '../../core/constants/api_constants.dart';
import '../../services/analytics_service.dart';
import '../../services/auth_service.dart';
import '../../services/cloud_sync_service.dart';
import '../../services/document_storage_service.dart';
import '../../services/profile_storage_service.dart';
import '../../services/study_history_service.dart';
import '../../services/study_planner_storage_service.dart';
import '../../widgets/lm_components.dart';
import '../analytics/learning_analytics_screen.dart';
import '../planner/study_planner_screen.dart';

class ProfileScreen extends StatefulWidget {
  final AuthService? authService;
  final bool? isDebugModeOverride;

  const ProfileScreen({
    super.key,
    this.authService,
    this.isDebugModeOverride,
  });

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  UserProfile _profile = const UserProfile();
  LearningAnalyticsSummary? _summary;
  bool _isSigningOut = false;

  AuthService get _auth => widget.authService ?? AuthService.instance;
  bool get _isDebugMode => widget.isDebugModeOverride ?? kDebugMode;

  @override
  void initState() {
    super.initState();
    _auth.stateListenable.addListener(_onAuthChanged);
    ProfileStorageService.changeVersion.addListener(_loadData);
    DocumentStorageService.documentsVersion.addListener(_loadData);
    StudyHistoryService.changeVersion.addListener(_loadData);
    StudyPlannerStorageService.changeVersion.addListener(_loadData);
    _loadData();
  }

  @override
  void dispose() {
    _auth.stateListenable.removeListener(_onAuthChanged);
    ProfileStorageService.changeVersion.removeListener(_loadData);
    DocumentStorageService.documentsVersion.removeListener(_loadData);
    StudyHistoryService.changeVersion.removeListener(_loadData);
    StudyPlannerStorageService.changeVersion.removeListener(_loadData);
    super.dispose();
  }

  void _onAuthChanged() {
    if (mounted) _loadData();
  }

  Future<void> _loadData() async {
    final profile = await ProfileStorageService.getProfile();
    final summary = await AnalyticsService.computeSummary();
    if (!mounted) return;
    setState(() {
      _profile = profile;
      _summary = summary;
    });
  }

  Future<void> _editProfileDialog() async {
    await showDialog<void>(
      context: context,
      builder: (_) => _EditProfileDialog(profile: _profile),
    );
  }

  Future<void> _configureBackendUrlDialog() async {
    if (!_isDebugMode) return;
    await showDialog<void>(
      context: context,
      builder: (_) => _BackendUrlDialog(profile: _profile),
    );
  }

  Future<void> _confirmAndSignOut() async {
    if (_isSigningOut) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Sign Out?'),
          content: const Text(
            'You will return to the sign-in screen. Your account-scoped local files stay isolated and will not be shared with other accounts.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              key: const Key('confirm_sign_out_button'),
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Sign Out'),
            ),
          ],
        );
      },
    );

    if (confirmed != true || !mounted) return;
    setState(() => _isSigningOut = true);

    try {
      await _auth.signOut();
      if (!mounted) return;
      Navigator.of(context).popUntil((route) => route.isFirst);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(AuthService.mapAuthError(error)),
          backgroundColor: AppTheme.danger,
        ),
      );
    } finally {
      if (mounted) setState(() => _isSigningOut = false);
    }
  }

  void _showAboutDialog() {
    showAboutDialog(
      context: context,
      applicationName: 'LearnMate AI',
      applicationVersion: '1.0.0',
      applicationIcon: const Icon(
        Icons.auto_awesome,
        color: AppTheme.primary,
        size: 36,
      ),
      children: const [
        Text(
          'Intelligent personal study assistant powered by Flutter, FastAPI, PyMuPDF, and Google Gemini.',
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final summary = _summary;

    return Scaffold(
      backgroundColor: AppTheme.background,
      body: DecoratedBox(
        decoration: AppTheme.ambientBackgroundDecoration,
        child: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 28),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const LmTwoToneTitle(leading: 'My ', accent: 'Profile'),
                const SizedBox(height: 16),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.fromLTRB(16, 16, 8, 16),
                  decoration: BoxDecoration(
                    color: AppTheme.pastelPeach,
                    borderRadius: BorderRadius.circular(22),
                    border: Border.all(color: AppTheme.pastelPeachBorder),
                  ),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(3),
                        decoration: const BoxDecoration(
                          shape: BoxShape.circle,
                          color: AppTheme.primary,
                        ),
                        child: const CircleAvatar(
                          radius: 28,
                          backgroundColor: Colors.white,
                          child: Icon(
                            Icons.person_rounded,
                            size: 32,
                            color: AppTheme.primary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _profile.displayName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: AppTheme.textMain,
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '${_auth.currentUser?.email ?? _profile.email} · Goal ${_profile.dailyGoalMinutes} min/day',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: AppTheme.textMuted,
                                fontSize: 12.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Quick Edit Profile',
                        constraints: const BoxConstraints(
                          minWidth: 48,
                          minHeight: 48,
                        ),
                        onPressed: _editProfileDialog,
                        icon: const Icon(
                          Icons.edit_outlined,
                          color: AppTheme.primary,
                          size: 20,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: _buildStatCard(
                        Icons.folder_rounded,
                        '${summary?.documentCount ?? 0}',
                        'Documents',
                        AppTheme.secondary,
                        AppTheme.pastelSky,
                        AppTheme.pastelSkyBorder,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _buildStatCard(
                        Icons.quiz_rounded,
                        '${summary?.quizzesCompleted ?? 0}',
                        'Quizzes',
                        AppTheme.violetAccent,
                        AppTheme.pastelLavender,
                        AppTheme.pastelLavenderBorder,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _buildStatCard(
                        Icons.local_fire_department_rounded,
                        '${summary?.dayStreak ?? 0}d',
                        'Day Streak',
                        AppTheme.primary,
                        AppTheme.pastelPeach,
                        AppTheme.pastelPeachBorder,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 22),
                const Text(
                  'STUDY TOOLS',
                  style: TextStyle(
                    color: AppTheme.textMuted,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.7,
                  ),
                ),
                const SizedBox(height: 8),
                _ProfileGroupCard(
                  children: [
                    _ProfileSettingRow(
                      icon: Icons.event_note_rounded,
                      iconColor: AppTheme.primary,
                      title: 'Study Planner',
                      subtitle: summary == null
                          ? 'Schedule revision sessions'
                          : '${summary.pendingTasks} pending · ${summary.completedTasks} completed',
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const StudyPlannerScreen(),
                        ),
                      ),
                    ),
                    const Divider(height: 1, color: AppTheme.border),
                    _ProfileSettingRow(
                      icon: Icons.insights_rounded,
                      iconColor: AppTheme.secondary,
                      title: 'Learning Analytics',
                      subtitle: summary == null
                          ? 'View progress & quiz accuracy'
                          : 'Quiz avg ${summary.averageQuizPercentage}% · ${summary.masteredFlashcards}/${summary.totalFlashcards} cards mastered',
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const LearningAnalyticsScreen(),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                Text(
                  _isDebugMode ? 'PREFERENCES & SERVER' : 'PREFERENCES',
                  style: const TextStyle(
                    color: AppTheme.textMuted,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.7,
                  ),
                ),
                const SizedBox(height: 8),
                _ProfileGroupCard(
                  children: [
                    _ProfileSettingRow(
                      icon: Icons.person_outline_rounded,
                      iconColor: AppTheme.violetAccent,
                      title: 'Edit Profile',
                      subtitle: 'Update name, email, and daily goal',
                      onTap: _editProfileDialog,
                    ),
                    const Divider(height: 1, color: AppTheme.border),
                    if (_isDebugMode) ...[
                      _ProfileSettingRow(
                        icon: Icons.dns_outlined,
                        iconColor: AppTheme.secondary,
                        title: 'Backend Server URL',
                        subtitle: _profile.backendUrl,
                        onTap: _configureBackendUrlDialog,
                      ),
                      const Divider(height: 1, color: AppTheme.border),
                    ],
                    _ProfileSettingRow(
                      icon: Icons.storage_rounded,
                      iconColor: AppTheme.success,
                      title: 'Local PDF Storage',
                      subtitle: summary == null
                          ? 'Calculating storage...'
                          : '${summary.documentCount} PDF(s) · ${summary.formattedStorageSize}',
                      onTap: _loadData,
                    ),
                    const Divider(height: 1, color: AppTheme.border),
                    _ProfileSettingRow(
                      icon: Icons.info_outline_rounded,
                      iconColor: AppTheme.textMuted,
                      title: 'About LearnMate AI',
                      subtitle: 'Version 1.0.0 · Warm Scholar Light Theme',
                      onTap: _showAboutDialog,
                    ),
                  ],
                ),
                if (_auth.isAuthenticated) ...[
                  const SizedBox(height: 18),
                  const Text(
                    'ACCOUNT',
                    style: TextStyle(
                      color: AppTheme.textMuted,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.7,
                    ),
                  ),
                  const SizedBox(height: 8),
                  _ProfileGroupCard(
                    children: [
                      ValueListenableBuilder<CloudSyncState>(
                        valueListenable:
                            CloudSyncService.instance.stateListenable,
                        builder: (context, syncState, _) {
                          final isErr =
                              syncState.status == CloudSyncStatus.error ||
                                  syncState.status ==
                                      CloudSyncStatus.partialError;
                          final subtitle = syncState.isSyncing
                              ? 'Syncing study data...'
                              : isErr
                                  ? (syncState.errorMessage ??
                                      'Sync incomplete. Tap to retry.')
                                  : syncState.status == CloudSyncStatus.synced &&
                                          syncState.lastSyncedAt != null
                                      ? 'Last synced ${_formatSyncTime(syncState.lastSyncedAt!)}'
                                      : 'Tap to sync study data';
                          return _ProfileSettingRow(
                            key: const Key('profile_cloud_sync_button'),
                            icon: isErr
                                ? Icons.sync_problem_rounded
                                : Icons.cloud_sync_rounded,
                            iconColor: isErr
                                ? AppTheme.danger
                                : syncState.status == CloudSyncStatus.synced
                                    ? AppTheme.success
                                    : AppTheme.secondary,
                            title: isErr ? 'Retry Cloud Sync' : 'Cloud Sync',
                            subtitle: subtitle,
                            onTap: syncState.isSyncing
                                ? () {}
                                : () => CloudSyncService.instance
                                    .syncNow(force: true),
                          );
                        },
                      ),
                      const Divider(height: 1, color: AppTheme.border),
                      _ProfileSettingRow(
                        key: const Key('profile_logout_button'),
                        icon: Icons.logout_rounded,
                        iconColor: AppTheme.danger,
                        title: _isSigningOut ? 'Signing Out...' : 'Sign Out',
                        subtitle:
                            _auth.currentUser?.email ?? 'Authenticated session',
                        onTap: _isSigningOut ? () {} : _confirmAndSignOut,
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _formatSyncTime(DateTime utcTime) {
    final local = utcTime.toLocal();
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }

  Widget _buildStatCard(
    IconData icon,
    String value,
    String label,
    Color iconColor,
    Color surfaceColor,
    Color borderColor,
  ) {
    return Semantics(
      label: '$label: $value',
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
        decoration: BoxDecoration(
          color: surfaceColor,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: borderColor),
        ),
        child: Column(
          children: [
            Icon(icon, color: iconColor, size: 21),
            const SizedBox(height: 6),
            Text(
              value,
              style: const TextStyle(
                color: AppTheme.textMain,
                fontSize: 18,
                fontWeight: FontWeight.w700,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppTheme.textMuted, fontSize: 11),
            ),
          ],
        ),
      ),
    );
  }
}

class _ProfileGroupCard extends StatelessWidget {
  final List<Widget> children;

  const _ProfileGroupCard({required this.children});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppTheme.surfaceElevated,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppTheme.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(children: children),
    );
  }
}

class _ProfileSettingRow extends StatefulWidget {
  final IconData icon;
  final Color iconColor;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _ProfileSettingRow({
    super.key,
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  State<_ProfileSettingRow> createState() => _ProfileSettingRowState();
}

class _ProfileSettingRowState extends State<_ProfileSettingRow> {
  bool _isFocused = false;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: '${widget.title}, ${widget.subtitle}',
      child: InkWell(
        onTap: widget.onTap,
        onFocusChange: (focused) => setState(() => _isFocused = focused),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          decoration: _isFocused
              ? BoxDecoration(
                  border: Border.all(color: AppTheme.secondary, width: 1.5),
                )
              : null,
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  color: AppTheme.surfaceMuted,
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(
                  widget.icon,
                  color: widget.iconColor,
                  size: 19,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.title,
                      style: const TextStyle(
                        color: AppTheme.textMain,
                        fontWeight: FontWeight.w600,
                        fontSize: 14,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      widget.subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: AppTheme.textMuted,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: AppTheme.textSubtle,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EditProfileDialog extends StatefulWidget {
  final UserProfile profile;

  const _EditProfileDialog({required this.profile});

  @override
  State<_EditProfileDialog> createState() => _EditProfileDialogState();
}

class _EditProfileDialogState extends State<_EditProfileDialog> {
  late final TextEditingController _nameController =
      TextEditingController(text: widget.profile.displayName);
  late final TextEditingController _emailController =
      TextEditingController(text: widget.profile.email);
  late final TextEditingController _goalController =
      TextEditingController(text: widget.profile.dailyGoalMinutes.toString());
  bool _isSaving = false;

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    _goalController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_isSaving) return;
    setState(() => _isSaving = true);

    final goal = int.tryParse(_goalController.text.trim()) ?? 45;
    await ProfileStorageService.saveProfile(
      widget.profile.copyWith(
        displayName: _nameController.text.trim(),
        email: _emailController.text.trim(),
        dailyGoalMinutes: goal.clamp(5, 600),
      ),
    );
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return FocusScope(
      autofocus: true,
      child: AlertDialog(
        title: const Text('Edit Profile'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: _nameController,
                style: const TextStyle(color: AppTheme.textMain),
                decoration: const InputDecoration(labelText: 'Display Name'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _emailController,
                style: const TextStyle(color: AppTheme.textMain),
                decoration: const InputDecoration(labelText: 'Email'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _goalController,
                keyboardType: TextInputType.number,
                style: const TextStyle(color: AppTheme.textMain),
                decoration: const InputDecoration(
                  labelText: 'Daily Study Goal (minutes)',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _isSaving ? null : () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: _isSaving ? null : _save,
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }
}

class _BackendUrlDialog extends StatefulWidget {
  final UserProfile profile;

  const _BackendUrlDialog({required this.profile});

  @override
  State<_BackendUrlDialog> createState() => _BackendUrlDialogState();
}

class _BackendUrlDialogState extends State<_BackendUrlDialog> {
  late final TextEditingController _urlController =
      TextEditingController(text: widget.profile.backendUrl);
  String? _connectionStatus;
  bool _isTesting = false;
  bool _isSaving = false;

  @override
  void dispose() {
    _urlController.dispose();
    super.dispose();
  }

  Future<void> _testConnection() async {
    final base = _urlController.text.trim().replaceAll(RegExp(r'/+$'), '');
    final validationErr = AppConfig.validateBackendUrl(
      base,
      requireHttps: false,
    );
    if (validationErr != null) {
      setState(() => _connectionStatus = validationErr);
      return;
    }

    setState(() {
      _isTesting = true;
      _connectionStatus = null;
    });
    try {
      final res = await http
          .get(Uri.parse('$base/health'))
          .timeout(const Duration(seconds: 4));
      if (!mounted) return;
      setState(() {
        _isTesting = false;
        _connectionStatus = res.statusCode == 200
            ? 'Connected (HTTP 200)'
            : 'Server returned HTTP ${res.statusCode}';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isTesting = false;
        _connectionStatus = 'Connection failed: $e';
      });
    }
  }

  Future<void> _save() async {
    if (_isSaving) return;
    final trimmed = _urlController.text.trim();
    final validationErr = AppConfig.validateBackendUrl(
      trimmed,
      requireHttps: false,
    );
    if (validationErr != null) {
      setState(() => _connectionStatus = validationErr);
      return;
    }

    setState(() => _isSaving = true);
    try {
      await ProfileStorageService.saveBackendUrl(widget.profile, trimmed);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isSaving = false;
        _connectionStatus = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return FocusScope(
      autofocus: true,
      child: AlertDialog(
        title: const Text('Backend Server URL'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _urlController,
              style: const TextStyle(color: AppTheme.textMain),
              decoration: const InputDecoration(
                labelText: 'FastAPI Base URL',
                hintText: ApiConstants.defaultBaseUrl,
              ),
            ),
            const SizedBox(height: 10),
            const Text(
              'Emulator: http://10.0.2.2:8000\nPhysical phone: http://<PC-LAN-IP>:8000',
              style: TextStyle(color: AppTheme.textMuted, fontSize: 12),
            ),
            if (_connectionStatus != null) ...[
              const SizedBox(height: 10),
              Text(
                _connectionStatus!,
                style: TextStyle(
                  color: _connectionStatus!.startsWith('Connected')
                      ? AppTheme.success
                      : AppTheme.danger,
                  fontSize: 12,
                ),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: _isSaving
                ? null
                : () {
                    _urlController.text = ApiConstants.defaultBaseUrl;
                  },
            child: const Text('Reset'),
          ),
          TextButton(
            onPressed: _isTesting || _isSaving ? null : _testConnection,
            child: Text(_isTesting ? 'Testing...' : 'Test'),
          ),
          ElevatedButton(
            onPressed: _isSaving ? null : _save,
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }
}
