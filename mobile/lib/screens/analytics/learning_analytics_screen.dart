import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import '../../services/analytics_service.dart';

/// Displays real learning metrics aggregated from local PDFs, quizzes,
/// flashcards, study history, and planner tasks.
class LearningAnalyticsScreen extends StatefulWidget {
  const LearningAnalyticsScreen({super.key});

  @override
  State<LearningAnalyticsScreen> createState() =>
      _LearningAnalyticsScreenState();
}

class _LearningAnalyticsScreenState extends State<LearningAnalyticsScreen> {
  LearningAnalyticsSummary? _summary;
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadAnalytics();
  }

  Future<void> _loadAnalytics() async {
    final summary = await AnalyticsService.computeSummary();
    if (!mounted) return;
    setState(() {
      _summary = summary;
      _isLoading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.background,
      appBar: AppBar(
        backgroundColor: AppTheme.surface,
        foregroundColor: Colors.white,
        title: const Text('Learning Analytics'),
      ),
      body: SafeArea(
        child: _isLoading || _summary == null
            ? const Center(
                child: CircularProgressIndicator(color: AppTheme.primary),
              )
            : _buildContent(_summary!),
      ),
    );
  }

  Widget _buildContent(LearningAnalyticsSummary summary) {
    return RefreshIndicator(
      onRefresh: _loadAnalytics,
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Row(
            children: [
              Expanded(
                child: _MetricTile(
                  icon: Icons.local_fire_department_rounded,
                  value: '${summary.dayStreak}d',
                  label: 'Day Streak',
                  color: const Color(0xFFFBBF24),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _MetricTile(
                  icon: Icons.folder_rounded,
                  value: '${summary.documentCount}',
                  label: 'Saved PDFs',
                  color: AppTheme.primary,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _MetricTile(
                  icon: Icons.bolt_rounded,
                  value: '${summary.totalActivities}',
                  label: 'Sessions',
                  color: AppTheme.secondary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          _ProgressCard(
            title: 'Quiz Accuracy',
            subtitle: summary.quizzesCompleted == 0
                ? 'No quizzes completed yet'
                : '${summary.quizzesCompleted} quiz${summary.quizzesCompleted == 1 ? '' : 'zes'} completed',
            percentage: summary.averageQuizPercentage,
            color: const Color(0xFFFBBF24),
          ),
          const SizedBox(height: 12),
          _ProgressCard(
            title: 'Flashcard Mastery',
            subtitle: summary.totalFlashcards == 0
                ? 'No flashcards generated yet'
                : '${summary.masteredFlashcards} of ${summary.totalFlashcards} cards mastered',
            percentage: summary.flashcardMasteryPercentage,
            color: const Color(0xFF22C55E),
          ),
          const SizedBox(height: 20),
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: AppTheme.surface,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Activity Breakdown',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 14),
                _BreakdownRow(
                  label: 'PDF Reading',
                  count: summary.activityCounts['read'] ?? 0,
                  total: summary.totalActivities,
                  color: const Color(0xFFEF4444),
                ),
                _BreakdownRow(
                  label: 'AI Study Notes',
                  count: summary.activityCounts['summary'] ?? 0,
                  total: summary.totalActivities,
                  color: AppTheme.primary,
                ),
                _BreakdownRow(
                  label: 'Chat with PDF',
                  count: summary.activityCounts['chat'] ?? 0,
                  total: summary.totalActivities,
                  color: AppTheme.secondary,
                ),
                _BreakdownRow(
                  label: 'AI Quizzes',
                  count: summary.activityCounts['quiz'] ?? 0,
                  total: summary.totalActivities,
                  color: const Color(0xFFFBBF24),
                ),
                _BreakdownRow(
                  label: 'AI Flashcards',
                  count: summary.activityCounts['flashcards'] ?? 0,
                  total: summary.totalActivities,
                  color: const Color(0xFF38BDA9),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: AppTheme.surface,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Study Planner & Storage',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Tasks: ${summary.completedTasks} done · ${summary.pendingTasks} pending',
                      style: const TextStyle(
                        color: Color(0xFF94A3B8),
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'PDF Storage: ${summary.formattedStorageSize}',
                      style: const TextStyle(
                        color: Color(0xFF94A3B8),
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
                const Icon(
                  Icons.insights_rounded,
                  color: AppTheme.primary,
                  size: 32,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MetricTile extends StatelessWidget {
  final IconData icon;
  final String value;
  final String label;
  final Color color;

  const _MetricTile({
    required this.icon,
    required this.value,
    required this.label,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 10),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        children: [
          Icon(icon, color: color, size: 24),
          const SizedBox(height: 8),
          Text(
            value,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 19,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            label,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
          ),
        ],
      ),
    );
  }
}

class _ProgressCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final int percentage;
  final Color color;

  const _ProgressCard({
    required this.title,
    required this.subtitle,
    required this.percentage,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                title,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                ),
              ),
              Text(
                '$percentage%',
                style: TextStyle(
                  color: color,
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            subtitle,
            style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
          ),
          const SizedBox(height: 10),
          LinearProgressIndicator(
            value: percentage / 100,
            backgroundColor: AppTheme.background,
            color: color,
            minHeight: 7,
            borderRadius: BorderRadius.circular(4),
          ),
        ],
      ),
    );
  }
}

class _BreakdownRow extends StatelessWidget {
  final String label;
  final int count;
  final int total;
  final Color color;

  const _BreakdownRow({
    required this.label,
    required this.count,
    required this.total,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final ratio = total == 0 ? 0.0 : count / total;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                label,
                style: const TextStyle(color: Color(0xFFE2E8F0), fontSize: 13),
              ),
              Text(
                '$count',
                style: const TextStyle(
                  color: Color(0xFF94A3B8),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          LinearProgressIndicator(
            value: ratio,
            backgroundColor: AppTheme.background,
            color: color,
            minHeight: 5,
            borderRadius: BorderRadius.circular(4),
          ),
        ],
      ),
    );
  }
}
