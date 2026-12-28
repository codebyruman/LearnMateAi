import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import '../../core/utils/activity_navigation.dart';
import '../../models/study_activity.dart';
import '../../services/study_history_service.dart';
import '../../widgets/activity_card.dart';
import '../../widgets/lm_components.dart';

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
          title: const Text('Clear Study History?'),
          content: const Text(
            'This removes your activity log. Saved PDFs, notes, chats, quizzes, and flashcards stay intact.',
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
                style: TextStyle(color: AppTheme.danger),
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

  (Color fill, Color border) _cardPastelForType(String activityType) {
    switch (activityType) {
      case 'summary':
        return (AppTheme.pastelLavender, AppTheme.pastelLavenderBorder);
      case 'chat':
        return (AppTheme.pastelSky, AppTheme.pastelSkyBorder);
      case 'quiz':
        return (AppTheme.pastelAmber, AppTheme.pastelAmberBorder);
      case 'flashcards':
        return (AppTheme.pastelMint, AppTheme.pastelMintBorder);
      case 'read':
      default:
        return (AppTheme.pastelPeach, AppTheme.pastelPeachBorder);
    }
  }

  String _dayGroupLabel(DateTime timestamp, DateTime nowLocal) {
    final local = timestamp.toLocal();
    final activityDay = DateTime(local.year, local.month, local.day);
    final today = DateTime(nowLocal.year, nowLocal.month, nowLocal.day);
    final diff = today.difference(activityDay).inDays;
    if (diff <= 0) return 'TODAY';
    if (diff == 1) return 'YESTERDAY';
    return 'EARLIER';
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final countText =
        '${_activities.length} ${_activities.length == 1 ? 'Activity' : 'Activities'}';

    return Scaffold(
      backgroundColor: AppTheme.background,
      body: DecoratedBox(
        decoration: AppTheme.ambientBackgroundDecoration,
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const LmTwoToneTitle(leading: 'Study ', accent: 'History'),
                    if (_activities.isNotEmpty)
                      IconButton(
                        tooltip: 'Clear History',
                        constraints: const BoxConstraints(
                          minWidth: 48,
                          minHeight: 48,
                        ),
                        onPressed: _confirmClearHistory,
                        icon: const Icon(
                          Icons.delete_sweep_outlined,
                          color: AppTheme.textMuted,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                const Text(
                  'Keep track of your learning journey.',
                  style: TextStyle(color: AppTheme.textMuted, fontSize: 13.5),
                ),
                const SizedBox(height: 16),
                LmStatTile(
                  value: _activities.length.toString().padLeft(2, '0'),
                  label: countText,
                  badgeColor: AppTheme.pastelPeachBorder,
                ),
                if (_activities.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  TextField(
                    controller: _searchController,
                    onChanged: (value) => setState(() => _searchQuery = value),
                    style: const TextStyle(
                      color: AppTheme.textMain,
                      fontSize: 14,
                    ),
                    decoration: InputDecoration(
                      hintText: 'Search activities or PDFs...',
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
                            backgroundColor: AppTheme.peachTrack,
                            checkmarkColor: Colors.white,
                            side: const BorderSide(color: Colors.transparent),
                            labelStyle: TextStyle(
                              color:
                                  selected ? Colors.white : AppTheme.textMain,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                            onSelected: (_) =>
                                setState(() => _selectedFilter = filter.id),
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                ],
                const SizedBox(height: 14),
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
      return const SingleChildScrollView(
        key: ValueKey('empty_history'),
        child: LmEmptyState(
          icon: Icons.history_toggle_off_rounded,
          title: 'No Study Activity Yet',
          message:
              'Open a PDF, generate study notes, chat, or take a quiz to see your history here.',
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
              style: TextButton.styleFrom(minimumSize: const Size(120, 48)),
              child: const Text('Reset Filters'),
            ),
          ],
        ),
      );
    }

    final nowLocal = DateTime.now();
    return ListView.builder(
      key: const ValueKey('list_history'),
      padding: const EdgeInsets.only(bottom: 24),
      itemCount: filtered.length,
      itemBuilder: (context, index) {
        final activity = filtered[index];
        final group = _dayGroupLabel(activity.createdAt, nowLocal);
        final showHeader = index == 0 ||
            _dayGroupLabel(filtered[index - 1].createdAt, nowLocal) != group;
        final visuals = activityVisuals(activity.activityType);
        final (cardFill, cardBorder) =
            _cardPastelForType(activity.activityType);
        final subtitle = activity.detail.isEmpty
            ? activity.typeLabel
            : '${activity.typeLabel} · ${activity.detail}';

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (showHeader) ...[
              if (index > 0) const SizedBox(height: 6),
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  group,
                  style: const TextStyle(
                    color: AppTheme.textMuted,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.7,
                  ),
                ),
              ),
            ],
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: ActivityCard(
                title: activity.documentTitle,
                subtitle: subtitle,
                time: formatRelativeTime(activity.createdAt),
                icon: visuals.icon,
                color: visuals.color,
                surfaceColor: cardFill,
                borderColor: cardBorder,
                actionLabel: 'Open',
                onTap: () => openActivityTarget(context, activity),
              ),
            ),
          ],
        );
      },
    );
  }
}
