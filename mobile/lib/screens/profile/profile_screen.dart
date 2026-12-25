import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../../core/app_theme.dart';
import '../../core/constants/api_constants.dart';
import '../../services/analytics_service.dart';
import '../../services/document_storage_service.dart';
import '../../services/profile_storage_service.dart';
import '../../services/study_history_service.dart';
import '../../services/study_planner_storage_service.dart';
import '../analytics/learning_analytics_screen.dart';
import '../planner/study_planner_screen.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  UserProfile _profile = const UserProfile();
  LearningAnalyticsSummary? _summary;

  @override
  void initState() {
    super.initState();
    ProfileStorageService.changeVersion.addListener(_loadData);
    DocumentStorageService.documentsVersion.addListener(_loadData);
    StudyHistoryService.changeVersion.addListener(_loadData);
    StudyPlannerStorageService.changeVersion.addListener(_loadData);
    _loadData();
  }

  @override
  void dispose() {
    ProfileStorageService.changeVersion.removeListener(_loadData);
    DocumentStorageService.documentsVersion.removeListener(_loadData);
    StudyHistoryService.changeVersion.removeListener(_loadData);
    StudyPlannerStorageService.changeVersion.removeListener(_loadData);
    super.dispose();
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
    await showDialog<void>(
      context: context,
      builder: (_) => _BackendUrlDialog(profile: _profile),
    );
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
            padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'My Profile',
                style: TextStyle(
                  color: AppTheme.textMain,
                  fontSize: 28,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 20),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.fromLTRB(20, 18, 12, 20),
                decoration: BoxDecoration(
                  color: AppTheme.surface,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: AppTheme.borderSubtle),
                ),
                child: Column(
                  children: [
                    Align(
                      alignment: Alignment.topRight,
                      child: IconButton(
                        tooltip: 'Quick Edit Profile',
                        constraints: const BoxConstraints(
                          minWidth: 48,
                          minHeight: 48,
                        ),
                        onPressed: _editProfileDialog,
                        icon: const Icon(
                          Icons.edit_outlined,
                          color: AppTheme.secondary,
                          size: 20,
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.all(4),
                      decoration: const BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: LinearGradient(
                          colors: [AppTheme.primary, AppTheme.secondary],
                        ),
                      ),
                      child: const CircleAvatar(
                        radius: 40,
                        backgroundColor: AppTheme.surfaceElevated,
                        child: Icon(
                          Icons.person_rounded,
                          size: 44,
                          color: Color(0xFFA78BFA),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      _profile.displayName,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: AppTheme.textMain,
                        fontSize: 21,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${_profile.email} · Goal ${_profile.dailyGoalMinutes} min/day',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: AppTheme.textMuted,
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),
              const Text(
                'Learning Statistics',
                style: TextStyle(
                  color: AppTheme.textMain,
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: _buildStatCard(
                      Icons.folder_rounded,
                      '${summary?.documentCount ?? 0}',
                      'Documents',
                      const Color(0xFFA78BFA),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _buildStatCard(
                      Icons.quiz_rounded,
                      '${summary?.quizzesCompleted ?? 0}',
                      'Quizzes',
                      AppTheme.secondary,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _buildStatCard(
                      Icons.local_fire_department_rounded,
                      '${summary?.dayStreak ?? 0}',
                      'Day Streak',
                      const Color(0xFFFBBF24),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 24),
              const Text(
                'Study Tools & Settings',
                style: TextStyle(
                  color: AppTheme.textMain,
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 12),
              _ProfileSettingCard(
                icon: Icons.event_note_rounded,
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
              _ProfileSettingCard(
                icon: Icons.insights_rounded,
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
              _ProfileSettingCard(
                icon: Icons.person_outline_rounded,
                title: 'Edit Profile',
                subtitle: 'Update name, email, and daily goal',
                onTap: _editProfileDialog,
              ),
              _ProfileSettingCard(
                icon: Icons.dns_outlined,
                title: 'Backend Server URL',
                subtitle: _profile.backendUrl,
                onTap: _configureBackendUrlDialog,
              ),
              _ProfileSettingCard(
                icon: Icons.storage_rounded,
                title: 'Local PDF Storage',
                subtitle: summary == null
                    ? 'Calculating storage...'
                    : '${summary.documentCount} PDF(s) · ${summary.formattedStorageSize}',
                onTap: _loadData,
              ),
              _ProfileSettingCard(
                icon: Icons.info_outline_rounded,
                title: 'About LearnMate AI',
                subtitle: 'Version 1.0.0 · Material 3 Dark Theme',
                onTap: _showAboutDialog,
              ),
            ],
          ),
        ),
      ),
      ),
    );
  }

  Widget _buildStatCard(
    IconData icon,
    String value,
    String label,
    Color color,
  ) {
    return Semantics(
      label: '$label: $value',
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 8),
        decoration: BoxDecoration(
          color: AppTheme.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppTheme.borderSubtle),
        ),
        child: Column(
          children: [
            Icon(icon, color: color, size: 24),
            const SizedBox(height: 8),
            Text(
              value,
              style: const TextStyle(
                color: AppTheme.textMain,
                fontSize: 19,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 4),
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

class _ProfileSettingCard extends StatefulWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _ProfileSettingCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  State<_ProfileSettingCard> createState() => _ProfileSettingCardState();
}

class _ProfileSettingCardState extends State<_ProfileSettingCard> {
  bool _isFocused = false;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Semantics(
        button: true,
        label: '${widget.title}, ${widget.subtitle}',
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: widget.onTap,
            onFocusChange: (focused) => setState(() => _isFocused = focused),
            borderRadius: BorderRadius.circular(16),
            child: Ink(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
              decoration: BoxDecoration(
                color: AppTheme.surface,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: _isFocused ? AppTheme.secondary : AppTheme.borderSubtle,
                  width: _isFocused ? 1.6 : 1.0,
                ),
              ),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppTheme.primary.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      widget.icon,
                      color: const Color(0xFFA78BFA),
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 14),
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
                        const SizedBox(height: 3),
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
                    Icons.arrow_forward_ios_rounded,
                    size: 15,
                    color: AppTheme.textSubtle,
                  ),
                ],
              ),
            ),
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
        backgroundColor: AppTheme.surface,
        title: const Text(
          'Edit Profile',
          style: TextStyle(color: AppTheme.textMain),
        ),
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
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primary,
              foregroundColor: Colors.white,
            ),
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
    setState(() {
      _isTesting = true;
      _connectionStatus = null;
    });
    final base = _urlController.text.trim().replaceAll(RegExp(r'/+$'), '');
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
    setState(() => _isSaving = true);

    await ProfileStorageService.saveProfile(
      widget.profile.copyWith(backendUrl: _urlController.text.trim()),
    );
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return FocusScope(
      autofocus: true,
      child: AlertDialog(
        backgroundColor: AppTheme.surface,
        title: const Text(
          'Backend Server URL',
          style: TextStyle(color: AppTheme.textMain),
        ),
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
                      ? const Color(0xFF22C55E)
                      : Colors.redAccent,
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
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primary,
              foregroundColor: Colors.white,
            ),
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }
}
