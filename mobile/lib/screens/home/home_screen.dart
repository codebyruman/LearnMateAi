import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import '../../core/utils/activity_navigation.dart';
import '../../models/study_activity.dart';
import '../../services/document_storage_service.dart';
import '../../services/study_history_service.dart';
import '../../widgets/action_card.dart';
import '../../widgets/activity_card.dart';
import '../../widgets/lm_components.dart';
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
      backgroundColor: AppTheme.background,
      body: DecoratedBox(
        decoration: AppTheme.ambientBackgroundDecoration,
        child: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 28),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const LmTwoToneTitle(
                            leading: 'Welcome ',
                            accent: 'back',
                          ),
                          const SizedBox(height: 4),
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
                      child: Material(
                        color: AppTheme.surface,
                        borderRadius: BorderRadius.circular(14),
                        child: InkWell(
                          onTap: () => widget.onNavigateTab?.call(3),
                          borderRadius: BorderRadius.circular(14),
                          child: Container(
                            width: 48,
                            height: 48,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: AppTheme.border),
                            ),
                            child: const Icon(
                              Icons.person_outline_rounded,
                              color: AppTheme.textMain,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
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
                const SizedBox(height: 24),
                const Text(
                  'Study Tools',
                  style: TextStyle(
                    color: AppTheme.textMain,
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 12),
                GridView.count(
                  crossAxisCount: 2,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 12,
                  childAspectRatio: 1.12,
                  children: [
                    ActionCard(
                      title: 'Study Notes',
                      subtitle: 'Structured AI notes',
                      icon: Icons.auto_awesome_rounded,
                      color: AppTheme.violetAccent,
                      surfaceColor: AppTheme.pastelLavender,
                      borderColor: AppTheme.pastelLavenderBorder,
                      onTap: () => _launchQuickTool('summary', 'Study Notes'),
                    ),
                    ActionCard(
                      title: 'Ask AI',
                      subtitle: 'Chat with your study PDF',
                      icon: Icons.chat_bubble_outline_rounded,
                      color: AppTheme.secondary,
                      surfaceColor: AppTheme.pastelSky,
                      borderColor: AppTheme.pastelSkyBorder,
                      onTap: () => _launchQuickTool('chat', 'Chat with PDF'),
                    ),
                    ActionCard(
                      title: 'Generate Quiz',
                      subtitle: 'Test your knowledge',
                      icon: Icons.quiz_outlined,
                      color: AppTheme.warning,
                      surfaceColor: AppTheme.pastelAmber,
                      borderColor: AppTheme.pastelAmberBorder,
                      onTap: () => _launchQuickTool('quiz', 'AI Quiz'),
                    ),
                    ActionCard(
                      title: 'Flashcards',
                      subtitle: 'Active recall flip cards',
                      icon: Icons.style_outlined,
                      color: AppTheme.success,
                      surfaceColor: AppTheme.pastelMint,
                      borderColor: AppTheme.pastelMintBorder,
                      onTap: () =>
                          _launchQuickTool('flashcards', 'AI Flashcards'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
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
                          color: AppTheme.primary,
                          size: 18,
                        ),
                        label: const Text('Study Planner'),
                        style: OutlinedButton.styleFrom(
                          backgroundColor: AppTheme.surface,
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
                          color: AppTheme.secondary,
                          size: 18,
                        ),
                        label: const Text('Analytics'),
                        style: OutlinedButton.styleFrom(
                          backgroundColor: AppTheme.surface,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 24),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Recent Activity',
                      style: TextStyle(
                        color: AppTheme.textMain,
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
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
                const SizedBox(height: 10),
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
                    const SizedBox(height: 10),
                  ],
              ],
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
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [AppTheme.pastelPeach, AppTheme.primarySoft],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: AppTheme.pastelPeachBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: AppTheme.primary,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.auto_awesome, color: Colors.white, size: 13),
                    SizedBox(width: 5),
                    Text(
                      'AI WORKSPACE',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.7,
                      ),
                    ),
                  ],
                ),
              ),
              const Spacer(),
              const Icon(
                Icons.picture_as_pdf_outlined,
                color: AppTheme.textMuted,
                size: 20,
              ),
            ],
          ),
          const SizedBox(height: 14),
          const Text(
            'Learn Smarter, Faster',
            style: TextStyle(
              color: AppTheme.textMain,
              fontSize: 20,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            latestDocument == null
                ? 'Generate structured study notes, chat with PDFs, and practice with quizzes & flashcards.'
                : 'Continue reading: ${latestDocName(latestDocument!)}',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: AppTheme.textBody,
              fontSize: 13.5,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 16),
          ElevatedButton.icon(
            onPressed: onPrimaryAction,
            icon: const Icon(Icons.arrow_forward_rounded, size: 18),
            label: Text(
              latestDocument != null ? 'Resume Studying' : 'Open Library',
            ),
          ),
        ],
      ),
    );
  }

  String latestDocName(SavedDocument doc) => doc.name;
}

class _EmptyActivityCard extends StatelessWidget {
  final VoidCallback? onOpenLibrary;

  const _EmptyActivityCard({this.onOpenLibrary});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppTheme.border),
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
          const SizedBox(height: 4),
          const Text(
            'Open a PDF from your Library to start reading or generating AI notes.',
            style: TextStyle(
              color: AppTheme.textMuted,
              fontSize: 13,
              height: 1.45,
            ),
          ),
          if (onOpenLibrary != null) ...[
            const SizedBox(height: 10),
            TextButton.icon(
              onPressed: onOpenLibrary,
              icon: const Icon(Icons.menu_book_outlined, size: 18),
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
                    color: AppTheme.borderStrong,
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
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 12),
              if (widget.documents.length > 3) ...[
                TextField(
                  controller: _searchController,
                  onChanged: (value) => setState(() => _query = value.trim()),
                  style: const TextStyle(color: AppTheme.textMain, fontSize: 14),
                  decoration: const InputDecoration(
                    hintText: 'Filter PDFs...',
                    prefixIcon: Icon(
                      Icons.search_rounded,
                      color: AppTheme.textMuted,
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
                          borderRadius: BorderRadius.circular(14),
                        ),
                        leading: const Icon(
                          Icons.picture_as_pdf_rounded,
                          color: AppTheme.danger,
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
