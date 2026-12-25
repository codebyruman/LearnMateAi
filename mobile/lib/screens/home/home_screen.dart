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
  bool _isPickingTool = false;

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
    if (_isPickingTool) return;
    _isPickingTool = true;

    try {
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

      final reduceMotion = MediaQuery.disableAnimationsOf(context);
      final selected = await showModalBottomSheet<SavedDocument>(
        context: context,
        isScrollControlled: true,
        sheetAnimationStyle: reduceMotion ? AnimationStyle.noAnimation : null,
        builder: (_) => _PdfPickerSheet(
          documents: _documents,
          toolTitle: toolTitle,
        ),
      );

      if (selected != null && mounted) {
        await openToolForDocument(context, selected, activityType);
      }
    } finally {
      _isPickingTool = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final latestDoc = _documents.isNotEmpty ? _documents.last : null;

    return Scaffold(
      body: DecoratedBox(
        decoration: BoxDecoration(
          color: AppTheme.background,
          gradient: RadialGradient(
            center: const Alignment(-0.75, -0.85),
            radius: 1.35,
            colors: [
              AppTheme.primary.withValues(alpha: 0.11),
              AppTheme.secondary.withValues(alpha: 0.05),
              AppTheme.background,
            ],
            stops: const [0.0, 0.42, 1.0],
          ),
        ),
        child: SafeArea(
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
                          const SizedBox(height: 6),
                          Text(
                            _documents.isEmpty
                                ? 'Upload a PDF to start studying with AI.'
                                : '${_documents.length} PDF${_documents.length == 1 ? '' : 's'} ready in your library',
                            style: Theme.of(context).textTheme.bodyMedium,
                          ),
                        ],
                      ),
                    ),
                    Semantics(
                      button: true,
                      label: 'Open My Profile',
                      child: InkWell(
                        onTap: () => widget.onNavigateTab?.call(3),
                        borderRadius: BorderRadius.circular(25),
                        child: Container(
                          width: 48,
                          height: 48,
                          decoration: BoxDecoration(
                            color: AppTheme.surfaceElevated,
                            shape: BoxShape.circle,
                            border: Border.all(color: AppTheme.border),
                          ),
                          child: const Icon(
                            Icons.person_outline_rounded,
                            color: AppTheme.textMain,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 24),
                _HeroAssistantCard(
                  latestDocument: latestDoc,
                  onPrimaryAction: () {
                    if (latestDoc != null) {
                      openToolForDocument(context, latestDoc, 'read');
                    } else {
                      widget.onNavigateTab?.call(1);
                    }
                  },
                ),
                const SizedBox(height: 28),
                const Text(
                  'Quick Actions',
                  style: TextStyle(
                    color: AppTheme.textMain,
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 14),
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
                      color: AppTheme.primary,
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
                      color: AppTheme.secondary,
                      onTap: () =>
                          _launchQuickTool('flashcards', 'AI Flashcards'),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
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
                          foregroundColor: AppTheme.textMain,
                          backgroundColor: AppTheme.surface,
                          minimumSize: const Size(0, 48),
                          side: const BorderSide(color: AppTheme.border),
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
                          foregroundColor: AppTheme.textMain,
                          backgroundColor: AppTheme.surface,
                          minimumSize: const Size(0, 48),
                          side: const BorderSide(color: AppTheme.border),
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 28),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Recent Activity',
                      style: TextStyle(
                        color: AppTheme.textMain,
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
                const SizedBox(height: 14),
                if (_recentActivities.isEmpty)
                  _EmptyActivityCard(
                    onOpenLibrary: widget.onNavigateTab != null
                        ? () => widget.onNavigateTab!(1)
                        : null,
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
      ),
    );
  }
}

class _HeroAssistantCard extends StatelessWidget {
  final SavedDocument? latestDocument;
  final VoidCallback onPrimaryAction;

  const _HeroAssistantCard({
    required this.latestDocument,
    required this.onPrimaryAction,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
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
        border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(20),
            ),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.auto_awesome, color: Colors.white, size: 15),
                SizedBox(width: 6),
                Text(
                  'AI STUDY ASSISTANT',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.8,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          const Text(
            'Learn Smarter, Faster',
            style: TextStyle(
              color: Colors.white,
              fontSize: 22,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            latestDocument == null
                ? 'Generate structured study notes, chat with PDFs, and practice with quizzes & flashcards.'
                : 'Continue reading: ${latestDocument!.name}',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Colors.white70,
              fontSize: 14,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 20),
          ElevatedButton.icon(
            onPressed: onPrimaryAction,
            icon: const Icon(Icons.arrow_forward_rounded),
            label: Text(
              latestDocument != null ? 'Resume Studying' : 'Open Library',
            ),
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.white,
              foregroundColor: const Color(0xFF5B21B6),
              minimumSize: const Size(0, 48),
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyActivityCard extends StatelessWidget {
  final VoidCallback? onOpenLibrary;

  const _EmptyActivityCard({this.onOpenLibrary});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppTheme.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'No recent study activity yet.',
            style: TextStyle(
              color: AppTheme.textMain,
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'Open a PDF from your Library to start reading or generating AI notes.',
            style: TextStyle(
              color: AppTheme.textMuted,
              fontSize: 13,
              height: 1.45,
            ),
          ),
          if (onOpenLibrary != null) ...[
            const SizedBox(height: 12),
            TextButton.icon(
              onPressed: onOpenLibrary,
              icon: const Icon(Icons.library_books_outlined, size: 18),
              label: const Text('Browse Library'),
            ),
          ],
        ],
      ),
    );
  }
}

class _PdfPickerSheet extends StatefulWidget {
  final List<SavedDocument> documents;
  final String toolTitle;

  const _PdfPickerSheet({
    required this.documents,
    required this.toolTitle,
  });

  @override
  State<_PdfPickerSheet> createState() => _PdfPickerSheetState();
}

class _PdfPickerSheetState extends State<_PdfPickerSheet> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _query.isEmpty
        ? widget.documents
        : widget.documents
            .where((d) => d.name.toLowerCase().contains(_query.toLowerCase()))
            .toList();

    return FocusScope(
      autofocus: true,
      child: SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            12,
            20,
            20 + MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppTheme.textSubtle.withValues(alpha: 0.5),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Choose a PDF for ${widget.toolTitle}',
                style: const TextStyle(
                  color: AppTheme.textMain,
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 12),
              if (widget.documents.length > 3) ...[
                TextField(
                  controller: _searchController,
                  onChanged: (value) => setState(() => _query = value.trim()),
                  style: const TextStyle(color: AppTheme.textMain, fontSize: 14),
                  decoration: InputDecoration(
                    hintText: 'Filter PDFs...',
                    hintStyle: const TextStyle(color: AppTheme.textMuted),
                    prefixIcon: const Icon(
                      Icons.search_rounded,
                      color: AppTheme.textMuted,
                    ),
                    filled: true,
                    fillColor: AppTheme.background,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              if (filtered.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 20),
                  child: Center(
                    child: Text(
                      'No matching PDFs found.',
                      style: TextStyle(color: AppTheme.textMuted),
                    ),
                  ),
                )
              else
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.sizeOf(context).height * 0.45,
                  ),
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: filtered.length,
                    itemBuilder: (context, index) {
                      final doc = filtered[index];
                      final sizeKb = (doc.size / 1024).toStringAsFixed(1);
                      return ListTile(
                        minTileHeight: 56,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        leading: const Icon(
                          Icons.picture_as_pdf_rounded,
                          color: Color(0xFFEF4444),
                        ),
                        title: Text(
                          doc.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: AppTheme.textMain,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        subtitle: Text(
                          '$sizeKb KB',
                          style: const TextStyle(
                            color: AppTheme.textMuted,
                            fontSize: 12,
                          ),
                        ),
                        onTap: () => Navigator.pop(context, doc),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
