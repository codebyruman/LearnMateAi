import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import '../../core/utils/activity_navigation.dart';
import '../../models/study_activity.dart';
import '../../services/study_history_service.dart';

class HistoryScreen extends StatefulWidget {
  const HistoryScreen({super.key});

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  final TextEditingController _searchController = TextEditingController();
  List<StudyActivity> _activities = [];
  bool _isLoading = true;
  String _searchQuery = '';
  String _selectedFilter = 'all';

  static const List<({String id, String label})> _filters = [
    (id: 'all', label: 'All'),
    (id: 'summary', label: 'Notes'),
    (id: 'chat', label: 'Chat'),
    (id: 'quiz', label: 'Quiz'),
    (id: 'flashcards', label: 'Flashcards'),
    (id: 'read', label: 'Reader'),
  ];

  @override
  void initState() {
    super.initState();
    StudyHistoryService.changeVersion.addListener(_loadHistory);
    _loadHistory();
  }

  @override
  void dispose() {
    StudyHistoryService.changeVersion.removeListener(_loadHistory);
    _searchController.dispose();
    super.dispose();
  }

  List<StudyActivity> get _filteredActivities {
    final query = _searchQuery.trim().toLowerCase();
    return _activities.where((activity) {
      if (_selectedFilter != 'all' &&
          activity.activityType != _selectedFilter) {
        return false;
      }
      if (query.isEmpty) return true;
      return activity.documentTitle.toLowerCase().contains(query) ||
          activity.detail.toLowerCase().contains(query) ||
          activity.typeLabel.toLowerCase().contains(query);
    }).toList();
  }

  Future<void> _loadHistory() async {
    final activities = await StudyHistoryService.getActivities();
    if (!mounted) return;
    setState(() {
      _activities = activities;
      _isLoading = false;
    });
  }

  void _resetFilters() {
    _searchController.clear();
    setState(() {
      _searchQuery = '';
      _selectedFilter = 'all';
    });
  }

  Future<void> _confirmClearHistory() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          backgroundColor: AppTheme.surface,
          title: const Text(
            'Clear Study History?',
            style: TextStyle(color: AppTheme.textMain),
          ),
          content: const Text(
            'This removes your activity log. Saved PDFs, notes, chats, quizzes, and flashcards stay intact.',
            style: TextStyle(color: AppTheme.textMuted),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text(
                'Clear',
                style: TextStyle(color: Colors.redAccent),
              ),
            ),
          ],
        );
      },
    );

    if (confirmed == true) {
      await StudyHistoryService.clearHistory();
      if (mounted) _resetFilters();
    }
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);

    return Scaffold(
      backgroundColor: AppTheme.background,
      body: DecoratedBox(
        decoration: AppTheme.ambientBackgroundDecoration,
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Study History',
                    style: TextStyle(
                      color: AppTheme.textMain,
                      fontSize: 28,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  if (_activities.isNotEmpty)
                    IconButton(
                      tooltip: 'Clear History',
                      constraints:
                          const BoxConstraints(minWidth: 48, minHeight: 48),
                      onPressed: _confirmClearHistory,
                      icon: const Icon(
                        Icons.delete_sweep_outlined,
                        color: AppTheme.textMuted,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              const Text(
                'Keep track of your learning journey.',
                style: TextStyle(
                  color: AppTheme.textMuted,
                  fontSize: 14,
                ),
              ),
              const SizedBox(height: 18),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: AppTheme.surface,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: AppTheme.borderSubtle),
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Color.alphaBlend(
                          AppTheme.primary.withValues(alpha: 0.14),
                          AppTheme.surfaceElevated,
                        ),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: AppTheme.primary.withValues(alpha: 0.35),
                        ),
                      ),
                      child: const Icon(
                        Icons.history_rounded,
                        color: Color(0xFFA78BFA),
                        size: 26,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${_activities.length} ${_activities.length == 1 ? 'Activity' : 'Activities'}',
                          style: const TextStyle(
                            color: AppTheme.textMain,
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 3),
                        const Text(
                          'Your recorded learning sessions',
                          style: TextStyle(
                            color: AppTheme.textMuted,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (_activities.isNotEmpty) ...[
                const SizedBox(height: 14),
                TextField(
                  controller: _searchController,
                  onChanged: (value) => setState(() => _searchQuery = value),
                  style: const TextStyle(color: AppTheme.textMain, fontSize: 14),
                  decoration: InputDecoration(
                    hintText: 'Search activities or PDFs...',
                    hintStyle: const TextStyle(color: AppTheme.textMuted),
                    prefixIcon: const Icon(
                      Icons.search_rounded,
                      color: AppTheme.textMuted,
                      size: 20,
                    ),
                    suffixIcon: _searchQuery.isNotEmpty
                        ? IconButton(
                            tooltip: 'Clear Search',
                            constraints: const BoxConstraints(
                              minWidth: 48,
                              minHeight: 48,
                            ),
                            onPressed: () {
                              _searchController.clear();
                              setState(() => _searchQuery = '');
                            },
                            icon: const Icon(
                              Icons.close_rounded,
                              color: AppTheme.textMuted,
                              size: 18,
                            ),
                          )
                        : null,
                    filled: true,
                    fillColor: AppTheme.surface,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide:
                          const BorderSide(color: AppTheme.borderSubtle),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide:
                          const BorderSide(color: AppTheme.borderSubtle),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: _filters.map((filter) {
                      final selected = _selectedFilter == filter.id;
                      return Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: FilterChip(
                          label: Text(filter.label),
                          selected: selected,
                          selectedColor: AppTheme.primary,
                          backgroundColor: AppTheme.surface,
                          checkmarkColor: Colors.white,
                          side: BorderSide(
                            color: selected
                                ? AppTheme.primary
                                : AppTheme.borderSubtle,
                          ),
                          labelStyle: TextStyle(
                            color:
                                selected ? Colors.white : AppTheme.textMuted,
                            fontSize: 12,
                            fontWeight:
                                selected ? FontWeight.w600 : FontWeight.normal,
                          ),
                          onSelected: (_) =>
                              setState(() => _selectedFilter = filter.id),
                        ),
                      );
                    }).toList(),
                  ),
                ),
              ],
              const SizedBox(height: 16),
              const Text(
                'Recent Activities',
                style: TextStyle(
                  color: AppTheme.textMain,
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 12),
              Expanded(
                child: AnimatedSwitcher(
                  duration: reduceMotion
                      ? Duration.zero
                      : const Duration(milliseconds: 180),
                  child: _buildContent(),
                ),
              ),
            ],
          ),
        ),
      ),
      ),
    );
  }

  Widget _buildContent() {
    if (_isLoading) {
      return const Center(
        key: ValueKey('loading_history'),
        child: CircularProgressIndicator(color: AppTheme.primary),
      );
    }

    if (_activities.isEmpty) {
      return Center(
        key: const ValueKey('empty_history'),
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: 24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.history_toggle_off_rounded,
                size: 64,
                color: Colors.grey.shade700,
              ),
              const SizedBox(height: 14),
              const Text(
                'No Study Activity Yet',
                style: TextStyle(
                  color: AppTheme.textMain,
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Open a PDF, generate study notes, chat, or take a quiz to see your history here.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: AppTheme.textMuted,
                  fontSize: 13,
                ),
              ),
            ],
          ),
        ),
      );
    }

    final filtered = _filteredActivities;
    if (filtered.isEmpty) {
      return Center(
        key: const ValueKey('filtered_empty_history'),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(
              Icons.filter_list_off_rounded,
              size: 46,
              color: AppTheme.textMuted,
            ),
            const SizedBox(height: 12),
            const Text(
              'No matching study activities',
              style: TextStyle(
                color: AppTheme.textMain,
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            TextButton(
              onPressed: _resetFilters,
              style: TextButton.styleFrom(
                minimumSize: const Size(120, 48),
              ),
              child: const Text('Reset Filters'),
            ),
          ],
        ),
      );
    }

    return ListView.separated(
      key: const ValueKey('list_history'),
      padding: const EdgeInsets.only(bottom: 24),
      itemCount: filtered.length,
      separatorBuilder: (context, index) => const SizedBox(height: 12),
      itemBuilder: (context, index) {
        final activity = filtered[index];
        return _HistoryActivityCard(
          activity: activity,
          onTap: () => openActivityTarget(context, activity),
        );
      },
    );
  }
}

class _HistoryActivityCard extends StatefulWidget {
  final StudyActivity activity;
  final VoidCallback onTap;

  const _HistoryActivityCard({
    required this.activity,
    required this.onTap,
  });

  @override
  State<_HistoryActivityCard> createState() => _HistoryActivityCardState();
}

class _HistoryActivityCardState extends State<_HistoryActivityCard> {
  bool _isFocused = false;

  @override
  Widget build(BuildContext context) {
    final activity = widget.activity;
    final visuals = activityVisuals(activity.activityType);
    final subtitle = activity.detail.isEmpty
        ? activity.typeLabel
        : '${activity.typeLabel} · ${activity.detail}';
    final timeAgo = formatRelativeTime(activity.createdAt);

    return Semantics(
      button: true,
      label: '${activity.documentTitle}, $subtitle, $timeAgo',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: widget.onTap,
          onFocusChange: (focused) => setState(() => _isFocused = focused),
          borderRadius: BorderRadius.circular(18),
          child: Ink(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: AppTheme.surface,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: _isFocused ? AppTheme.secondary : AppTheme.borderSubtle,
                width: _isFocused ? 1.6 : 1.0,
              ),
            ),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: visuals.color.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    visuals.icon,
                    color: visuals.color,
                    size: 24,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        activity.documentTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: AppTheme.textMain,
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppTheme.textMuted,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        timeAgo,
                        style: const TextStyle(
                          fontSize: 11,
                          color: AppTheme.textSubtle,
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
    );
  }
}
