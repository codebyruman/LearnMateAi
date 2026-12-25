import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import '../../core/utils/activity_navigation.dart';
import '../../models/study_activity.dart';
import '../../services/document_storage_service.dart';
import '../../services/study_history_service.dart';
import '../../widgets/action_card.dart';
import '../../widgets/activity_card.dart';
import '../analytics/learning_analytics_screen.dart';
import '../planner/study_planner_screen.dart';

class HomeScreen extends StatefulWidget {
  final ValueChanged<int>? onNavigateTab;

  const HomeScreen({super.key, this.onNavigateTab});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  List<SavedDocument> _documents = [];
  List<StudyActivity> _recentActivities = [];

  @override
  void initState() {
    super.initState();
    DocumentStorageService.documentsVersion.addListener(_loadDashboardData);
    StudyHistoryService.changeVersion.addListener(_loadDashboardData);
    _loadDashboardData();
  }

  @override
  void dispose() {
    DocumentStorageService.documentsVersion.removeListener(_loadDashboardData);
    StudyHistoryService.changeVersion.removeListener(_loadDashboardData);
    super.dispose();
  }

  Future<void> _loadDashboardData() async {
    final docs = await DocumentStorageService.getSavedDocuments();
    final activities = await StudyHistoryService.getActivities();
    if (!mounted) return;
    setState(() {
      _documents = docs;
      _recentActivities = activities.take(3).toList();
    });
  }

  Future<void> _launchQuickTool(String activityType, String toolTitle) async {
    if (_documents.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Upload a PDF in Library first to use $toolTitle.'),
          action: widget.onNavigateTab != null
              ? SnackBarAction(
                  label: 'Library',
                  onPressed: () => widget.onNavigateTab!(1),
                )
              : null,
        ),
      );
      widget.onNavigateTab?.call(1);
      return;
    }

    if (_documents.length == 1) {
      await openToolForDocument(context, _documents.first, activityType);
      return;
    }

    final selected = await showModalBottomSheet<SavedDocument>(
      context: context,
      backgroundColor: AppTheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Choose a PDF for $toolTitle',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 12),
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: _documents.length,
                    itemBuilder: (context, index) {
                      final doc = _documents[index];
                      return ListTile(
                        leading: const Icon(
                          Icons.picture_as_pdf_rounded,
                          color: Color(0xFFEF4444),
                        ),
                        title: Text(
                          doc.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white),
                        ),
                        onTap: () => Navigator.pop(sheetContext, doc),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );

    if (selected != null && mounted) {
      await openToolForDocument(context, selected, activityType);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.all(24.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Welcome back 👋',
                            style: Theme.of(context)
                                .textTheme
                                .headlineSmall
                                ?.copyWith(fontWeight: FontWeight.bold),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            _documents.isEmpty
                                ? 'Upload a PDF to start studying with AI.'
                                : '${_documents.length} PDF${_documents.length == 1 ? '' : 's'} ready in your library',
                            style: Theme.of(context).textTheme.bodyMedium,
                          ),
                        ],
                      ),
                    ),
                    InkWell(
                      onTap: () => widget.onNavigateTab?.call(3),
                      borderRadius: BorderRadius.circular(25),
                      child: const CircleAvatar(
                        radius: 25,
                        child: Icon(Icons.person_outline),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 32),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(22),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [
                        Color(0xFF8B5CF6),
                        Color(0xFF4F46E5),
                        Color(0xFF2563EB),
                      ],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(24),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(
                        Icons.auto_awesome,
                        color: Colors.white,
                        size: 32,
                      ),
                      const SizedBox(height: 20),
                      const Text(
                        'Your AI Study Assistant',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 22,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 10),
                      const Text(
                        'Learn smarter, not harder. '
                        'Generate study notes, chat with PDFs, '
                        'and practice with quizzes & flashcards.',
                        style: TextStyle(
                          color: Colors.white70,
                          fontSize: 14,
                          height: 1.5,
                        ),
                      ),
                      const SizedBox(height: 24),
                      ElevatedButton.icon(
                        onPressed: () {
                          if (_documents.isNotEmpty) {
                            openToolForDocument(
                              context,
                              _documents.last,
                              'read',
                            );
                          } else {
                            widget.onNavigateTab?.call(1);
                          }
                        },
                        icon: const Icon(Icons.arrow_forward_rounded),
                        label: Text(
                          _documents.isNotEmpty
                              ? 'Resume Studying'
                              : 'Open Library',
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.white,
                          foregroundColor: const Color(0xFF6D28D9),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 20,
                            vertical: 14,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 32),
                const Text(
                  'Quick Actions',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 16),
                GridView.count(
                  crossAxisCount: 2,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  crossAxisSpacing: 14,
                  mainAxisSpacing: 14,
                  childAspectRatio: 1.05,
                  children: [
                    ActionCard(
                      title: 'Study Notes',
                      subtitle: 'Structured AI notes from PDFs',
                      icon: Icons.auto_awesome,
                      color: const Color(0xFF8B5CF6),
                      onTap: () => _launchQuickTool('summary', 'Study Notes'),
                    ),
                    ActionCard(
                      title: 'Ask AI',
                      subtitle: 'Chat with your study PDF',
                      icon: Icons.chat_bubble_outline_rounded,
                      color: const Color(0xFF38BDA9),
                      onTap: () => _launchQuickTool('chat', 'Chat with PDF'),
                    ),
                    ActionCard(
                      title: 'Generate Quiz',
                      subtitle: 'Test your knowledge',
                      icon: Icons.psychology_alt_rounded,
                      color: const Color(0xFFFBBF24),
                      onTap: () => _launchQuickTool('quiz', 'AI Quiz'),
                    ),
                    ActionCard(
                      title: 'Flashcards',
                      subtitle: 'Active recall flip cards',
                      icon: Icons.style_rounded,
                      color: const Color(0xFF38BDF8),
                      onTap: () =>
                          _launchQuickTool('flashcards', 'AI Flashcards'),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => const StudyPlannerScreen(),
                          ),
                        ),
                        icon: const Icon(
                          Icons.event_note_rounded,
                          color: AppTheme.secondary,
                        ),
                        label: const Text('Study Planner'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.white,
                          backgroundColor: AppTheme.surface,
                          side: BorderSide(
                            color: AppTheme.secondary.withValues(alpha: 0.3),
                          ),
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => const LearningAnalyticsScreen(),
                          ),
                        ),
                        icon: const Icon(
                          Icons.insights_rounded,
                          color: AppTheme.primary,
                        ),
                        label: const Text('Analytics'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.white,
                          backgroundColor: AppTheme.surface,
                          side: BorderSide(
                            color: AppTheme.primary.withValues(alpha: 0.3),
                          ),
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 32),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Recent Activity',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    if (_recentActivities.isNotEmpty &&
                        widget.onNavigateTab != null)
                      TextButton(
                        onPressed: () => widget.onNavigateTab!(2),
                        child: const Text('See All'),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                if (_recentActivities.isEmpty)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: AppTheme.surface,
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: const Text(
                      'No recent study activity yet. Open a PDF from Library to get started.',
                      style: TextStyle(
                        color: Color(0xFF94A3B8),
                        fontSize: 13,
                        height: 1.5,
                      ),
                    ),
                  )
                else
                  for (final activity in _recentActivities) ...[
                    Builder(
                      builder: (context) {
                        final visuals = activityVisuals(activity.activityType);
                        final subtitle = activity.detail.isEmpty
                            ? activity.typeLabel
                            : '${activity.typeLabel} · ${activity.detail}';
                        return ActivityCard(
                          title: activity.documentTitle,
                          subtitle: subtitle,
                          time: formatRelativeTime(activity.createdAt),
                          icon: visuals.icon,
                          color: visuals.color,
                          onTap: () => openActivityTarget(context, activity),
                        );
                      },
                    ),
                    const SizedBox(height: 12),
                  ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
