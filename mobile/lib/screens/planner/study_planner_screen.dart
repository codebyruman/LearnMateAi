import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import '../../models/study_task.dart';
import '../../services/document_storage_service.dart';
import '../../services/study_planner_storage_service.dart';

/// Persisted Study Planner screen for scheduling study sessions and deadlines.
class StudyPlannerScreen extends StatefulWidget {
  const StudyPlannerScreen({super.key});

  @override
  State<StudyPlannerScreen> createState() => _StudyPlannerScreenState();
}

class _StudyPlannerScreenState extends State<StudyPlannerScreen> {
  List<StudyTask> _tasks = [];
  bool _isLoading = true;
  String _filter = 'all'; // all | pending | completed

  @override
  void initState() {
    super.initState();
    StudyPlannerStorageService.changeVersion.addListener(_loadTasks);
    _loadTasks();
  }

  @override
  void dispose() {
    StudyPlannerStorageService.changeVersion.removeListener(_loadTasks);
    super.dispose();
  }

  Future<void> _loadTasks() async {
    final tasks = await StudyPlannerStorageService.getTasks();
    if (!mounted) return;
    setState(() {
      _tasks = tasks;
      _isLoading = false;
    });
  }

  List<StudyTask> get _filteredTasks {
    switch (_filter) {
      case 'pending':
        return _tasks.where((t) => !t.isCompleted).toList();
      case 'completed':
        return _tasks.where((t) => t.isCompleted).toList();
      default:
        return _tasks;
    }
  }

  Future<void> _showAddTaskDialog() async {
    final docs = await DocumentStorageService.getSavedDocuments();
    if (!mounted) return;

    await showDialog<void>(
      context: context,
      builder: (_) => _AddStudyTaskDialog(documents: docs),
    );
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final pendingCount = _tasks.where((t) => !t.isCompleted).length;
    final completedCount = _tasks.where((t) => t.isCompleted).length;
    final visibleTasks = _filteredTasks;

    return Scaffold(
      backgroundColor: AppTheme.background,
      appBar: AppBar(
        backgroundColor: AppTheme.surface,
        foregroundColor: AppTheme.textMain,
        title: const Text('Study Planner'),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _showAddTaskDialog,
        backgroundColor: AppTheme.primary,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.add_rounded),
        label: const Text('Add Task'),
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(18),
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
                        color: AppTheme.secondary.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(
                        Icons.event_note_rounded,
                        color: AppTheme.secondary,
                        size: 26,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '$pendingCount Pending · $completedCount Completed',
                          style: const TextStyle(
                            color: AppTheme.textMain,
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 4),
                        const Text(
                          'Plan revision sessions and exam goals',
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
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final entry in const [
                    ('all', 'All'),
                    ('pending', 'Pending'),
                    ('completed', 'Completed'),
                  ])
                    ChoiceChip(
                      label: Text(entry.$2),
                      selected: _filter == entry.$1,
                      selectedColor: AppTheme.primary,
                      backgroundColor: AppTheme.surface,
                      side: BorderSide(
                        color: _filter == entry.$1
                            ? AppTheme.primary
                            : AppTheme.borderSubtle,
                      ),
                      labelStyle: TextStyle(
                        color: _filter == entry.$1
                            ? Colors.white
                            : AppTheme.textMuted,
                        fontWeight: _filter == entry.$1
                            ? FontWeight.w600
                            : FontWeight.normal,
                      ),
                      onSelected: (_) => setState(() => _filter = entry.$1),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              Expanded(
                child: AnimatedSwitcher(
                  duration: reduceMotion
                      ? Duration.zero
                      : const Duration(milliseconds: 180),
                  child: _buildTaskBody(visibleTasks),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTaskBody(List<StudyTask> visibleTasks) {
    if (_isLoading) {
      return const Center(
        key: ValueKey('loading_planner'),
        child: CircularProgressIndicator(color: AppTheme.primary),
      );
    }

    if (visibleTasks.isEmpty) {
      return Center(
        key: ValueKey('empty_planner_$_filter'),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.calendar_today_rounded,
              size: 60,
              color: Colors.grey.shade700,
            ),
            const SizedBox(height: 14),
            const Text(
              'No Study Tasks Scheduled',
              style: TextStyle(
                color: AppTheme.textMain,
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Tap Add Task to schedule a study session or deadline.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: AppTheme.textMuted,
                fontSize: 13,
              ),
            ),
          ],
        ),
      );
    }

    final now = DateTime.now();
    final todayStart = DateTime(now.year, now.month, now.day);

    return ListView.separated(
      key: ValueKey('list_planner_$_filter'),
      padding: const EdgeInsets.only(bottom: 80),
      itemCount: visibleTasks.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (context, index) {
        final task = visibleTasks[index];
        final due = task.dueDate.toLocal();
        final dueDay = DateTime(due.year, due.month, due.day);
        final dueText =
            '${due.year}-${due.month.toString().padLeft(2, '0')}-${due.day.toString().padLeft(2, '0')}';

        final isOverdue = !task.isCompleted && dueDay.isBefore(todayStart);
        final isToday = !task.isCompleted && dueDay == todayStart;

        return _PlannerTaskCard(
          task: task,
          dueText: dueText,
          statusLabel: isOverdue ? 'Overdue' : (isToday ? 'Today' : null),
          statusColor: isOverdue
              ? Colors.redAccent
              : (isToday ? AppTheme.secondary : AppTheme.textMuted),
          onToggle: () => StudyPlannerStorageService.toggleTask(task.id),
          onDelete: () => StudyPlannerStorageService.deleteTask(task.id),
        );
      },
    );
  }
}

class _PlannerTaskCard extends StatelessWidget {
  final StudyTask task;
  final String dueText;
  final String? statusLabel;
  final Color statusColor;
  final VoidCallback onToggle;
  final VoidCallback onDelete;

  const _PlannerTaskCard({
    required this.task,
    required this.dueText,
    required this.statusLabel,
    required this.statusColor,
    required this.onToggle,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final subtitle = task.documentTitle == null
        ? 'Due $dueText'
        : 'Due $dueText · ${task.documentTitle}';

    return Semantics(
      label: '${task.title}, $subtitle, ${task.isCompleted ? 'completed' : 'pending'}',
      child: Container(
        decoration: BoxDecoration(
          color: AppTheme.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: statusLabel == 'Overdue'
                ? Colors.redAccent.withValues(alpha: 0.4)
                : AppTheme.borderSubtle,
          ),
        ),
        child: ListTile(
          contentPadding: const EdgeInsets.fromLTRB(8, 4, 4, 4),
          leading: SizedBox(
            width: 48,
            height: 48,
            child: Checkbox(
              value: task.isCompleted,
              activeColor: const Color(0xFF22C55E),
              onChanged: (_) => onToggle(),
            ),
          ),
          title: Row(
            children: [
              Expanded(
                child: Text(
                  task.title,
                  style: TextStyle(
                    color: task.isCompleted
                        ? AppTheme.textSubtle
                        : AppTheme.textMain,
                    decoration:
                        task.isCompleted ? TextDecoration.lineThrough : null,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (statusLabel != null)
                Container(
                  margin: const EdgeInsets.only(left: 8),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: statusColor.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    statusLabel!,
                    style: TextStyle(
                      color: statusColor,
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
            ],
          ),
          subtitle: Text(
            subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: AppTheme.textMuted,
              fontSize: 12,
            ),
          ),
          trailing: IconButton(
            tooltip: 'Delete Task',
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            onPressed: onDelete,
            icon: const Icon(
              Icons.delete_outline_rounded,
              color: Colors.redAccent,
            ),
          ),
        ),
      ),
    );
  }
}

class _AddStudyTaskDialog extends StatefulWidget {
  final List<SavedDocument> documents;

  const _AddStudyTaskDialog({required this.documents});

  @override
  State<_AddStudyTaskDialog> createState() => _AddStudyTaskDialogState();
}

class _AddStudyTaskDialogState extends State<_AddStudyTaskDialog> {
  final TextEditingController _titleController = TextEditingController();
  DateTime _selectedDate = DateTime.now().add(const Duration(days: 1));
  SavedDocument? _selectedDoc;

  @override
  void dispose() {
    _titleController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final title = _titleController.text.trim();
    if (title.isEmpty) return;

    await StudyPlannerStorageService.addTask(
      title: title,
      dueDate: _selectedDate,
      documentId: _selectedDoc?.id,
      documentTitle: _selectedDoc?.name,
    );

    if (mounted) {
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final dateLabel =
        '${_selectedDate.year}-${_selectedDate.month.toString().padLeft(2, '0')}-${_selectedDate.day.toString().padLeft(2, '0')}';

    return AlertDialog(
      backgroundColor: AppTheme.surface,
      title: const Text(
        'New Study Task',
        style: TextStyle(color: AppTheme.textMain),
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _titleController,
              autofocus: true,
              style: const TextStyle(color: AppTheme.textMain),
              decoration: const InputDecoration(
                labelText: 'Task or topic',
                hintText: 'e.g., Revise OS Deadlocks',
              ),
            ),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Due: $dateLabel',
                  style: const TextStyle(color: AppTheme.textMuted),
                ),
                TextButton(
                  onPressed: () async {
                    final picked = await showDatePicker(
                      context: context,
                      initialDate: _selectedDate,
                      firstDate: DateTime.now().subtract(
                        const Duration(days: 1),
                      ),
                      lastDate: DateTime.now().add(
                        const Duration(days: 365),
                      ),
                    );
                    if (picked != null && mounted) {
                      setState(() => _selectedDate = picked);
                    }
                  },
                  child: const Text('Change Date'),
                ),
              ],
            ),
            if (widget.documents.isNotEmpty) ...[
              const SizedBox(height: 12),
              DropdownButtonFormField<SavedDocument?>(
                initialValue: _selectedDoc,
                dropdownColor: AppTheme.surface,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Link PDF (optional)',
                ),
                items: [
                  const DropdownMenuItem<SavedDocument?>(
                    value: null,
                    child: Text('None'),
                  ),
                  for (final doc in widget.documents)
                    DropdownMenuItem<SavedDocument?>(
                      value: doc,
                      child: Text(
                        doc.name,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (value) {
                  setState(() => _selectedDoc = value);
                },
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          onPressed: _submit,
          style: ElevatedButton.styleFrom(
            backgroundColor: AppTheme.primary,
            foregroundColor: Colors.white,
          ),
          child: const Text('Add Task'),
        ),
      ],
    );
  }
}
