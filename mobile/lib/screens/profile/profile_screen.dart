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
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'My Profile',
                style: TextStyle(fontSize: 28, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 28),
              Center(
                child: Column(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(4),
                      decoration: const BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: LinearGradient(
                          colors: [Color(0xFF8B5CF6), Color(0xFF38BDF8)],
                        ),
                      ),
                      child: const CircleAvatar(
                        radius: 45,
                        backgroundColor: AppTheme.surface,
                        child: Icon(
                          Icons.person_rounded,
                          size: 50,
                          color: Color(0xFFA78BFA),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      _profile.displayName,
                      style: const TextStyle(
                        fontSize: 21,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${_profile.email} · Goal ${_profile.dailyGoalMinutes} min/day',
                      style: const TextStyle(
                        color: Color(0xFF94A3B8),
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 32),
              const Text(
                'Learning Statistics',
                style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 16),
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
                      const Color(0xFF38BDF8),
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
              const SizedBox(height: 32),
              const Text(
                'Study Tools & Settings',
                style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 12),
              _buildSettingTile(
                Icons.event_note_rounded,
                'Study Planner',
                summary == null
                    ? 'Schedule revision sessions'
                    : '${summary.pendingTasks} pending · ${summary.completedTasks} completed',
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const StudyPlannerScreen(),
                  ),
                ),
              ),
              _buildSettingTile(
                Icons.insights_rounded,
                'Learning Analytics',
                summary == null
                    ? 'View progress & quiz accuracy'
                    : 'Quiz avg ${summary.averageQuizPercentage}% · ${summary.masteredFlashcards}/${summary.totalFlashcards} cards mastered',
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const LearningAnalyticsScreen(),
                  ),
                ),
              ),
              _buildSettingTile(
                Icons.person_outline_rounded,
                'Edit Profile',
                'Update name, email, and daily goal',
                onTap: _editProfileDialog,
              ),
              _buildSettingTile(
                Icons.dns_outlined,
                'Backend Server URL',
                _profile.backendUrl,
                onTap: _configureBackendUrlDialog,
              ),
              _buildSettingTile(
                Icons.storage_rounded,
                'Local PDF Storage',
                summary == null
                    ? 'Calculating storage...'
                    : '${summary.documentCount} PDF(s) · ${summary.formattedStorageSize}',
                onTap: _loadData,
              ),
              _buildSettingTile(
                Icons.info_outline_rounded,
                'About LearnMate AI',
                'Version 1.0.0 · Material 3 Dark Theme',
                onTap: _showAboutDialog,
              ),
            ],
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
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 8),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        children: [
          Icon(icon, color: color, size: 25),
          const SizedBox(height: 10),
          Text(
            value,
            style: const TextStyle(fontSize: 19, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 5),
          Text(
            label,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 10),
          ),
        ],
      ),
    );
  }

  Widget _buildSettingTile(
    IconData icon,
    String title,
    String subtitle, {
    required VoidCallback onTap,
  }) {
    return ListTile(
      onTap: onTap,
      contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      leading: Icon(icon, color: const Color(0xFFA78BFA)),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Text(
        subtitle,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
      ),
      trailing: const Icon(
        Icons.arrow_forward_ios_rounded,
        size: 15,
        color: Color(0xFF64748B),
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

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    _goalController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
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
    return AlertDialog(
      backgroundColor: AppTheme.surface,
      title: const Text('Edit Profile', style: TextStyle(color: Colors.white)),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _nameController,
              style: const TextStyle(color: Colors.white),
              decoration: const InputDecoration(labelText: 'Display Name'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _emailController,
              style: const TextStyle(color: Colors.white),
              decoration: const InputDecoration(labelText: 'Email'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _goalController,
              keyboardType: TextInputType.number,
              style: const TextStyle(color: Colors.white),
              decoration: const InputDecoration(
                labelText: 'Daily Study Goal (minutes)',
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          onPressed: _save,
          style: ElevatedButton.styleFrom(
            backgroundColor: AppTheme.primary,
            foregroundColor: Colors.white,
          ),
          child: const Text('Save'),
        ),
      ],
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
    await ProfileStorageService.saveProfile(
      widget.profile.copyWith(backendUrl: _urlController.text.trim()),
    );
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppTheme.surface,
      title: const Text(
        'Backend Server URL',
        style: TextStyle(color: Colors.white),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _urlController,
            style: const TextStyle(color: Colors.white),
            decoration: const InputDecoration(
              labelText: 'FastAPI Base URL',
              hintText: ApiConstants.defaultBaseUrl,
            ),
          ),
          const SizedBox(height: 10),
          const Text(
            'Emulator: http://10.0.2.2:8000\nPhysical phone: http://<PC-LAN-IP>:8000',
            style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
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
          onPressed: () {
            _urlController.text = ApiConstants.defaultBaseUrl;
          },
          child: const Text('Reset'),
        ),
        TextButton(
          onPressed: _isTesting ? null : _testConnection,
          child: Text(_isTesting ? 'Testing...' : 'Test'),
        ),
        ElevatedButton(
          onPressed: _save,
          style: ElevatedButton.styleFrom(
            backgroundColor: AppTheme.primary,
            foregroundColor: Colors.white,
          ),
          child: const Text('Save'),
        ),
      ],
    );
  }
}
