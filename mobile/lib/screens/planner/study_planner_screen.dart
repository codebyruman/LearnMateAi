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
    final pendingCount = _tasks.where((t) => !t.isCompleted).length;
    final completedCount = _tasks.where((t) => t.isCompleted).length;
    final visibleTasks = _filteredTasks;

    return Scaffold(
      backgroundColor: AppTheme.background,
      appBar: AppBar(
        backgroundColor: AppTheme.surface,
        foregroundColor: Colors.white,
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
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.event_note_rounded,
                      color: AppTheme.secondary,
                      size: 30,
                    ),
                    const SizedBox(width: 14),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '$pendingCount Pending · $completedCount Completed',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 4),
                        const Text(
                          'Plan revision sessions and exam goals',
                          style: TextStyle(
                            color: Color(0xFF94A3B8),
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
                      labelStyle: TextStyle(
                        color: _filter == entry.$1
                            ? Colors.white
                            : const Color(0xFF94A3B8),
                      ),
                      onSelected: (_) => setState(() => _filter = entry.$1),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              Expanded(
                child: _isLoading
                    ? const Center(
                        child: CircularProgressIndicator(
                          color: AppTheme.primary,
                        ),
                      )
                    : visibleTasks.isEmpty
                        ? Center(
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
                                    color: Colors.white,
                                    fontSize: 18,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                const Text(
                                  'Tap Add Task to schedule a study session or deadline.',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    color: Color(0xFF94A3B8),
                                    fontSize: 13,
                                  ),
                                ),
                              ],
                            ),
                          )
                        : ListView.separated(
                            padding: const EdgeInsets.only(bottom: 80),
                            itemCount: visibleTasks.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(height: 10),
                            itemBuilder: (context, index) {
                              final task = visibleTasks[index];
                              final due = task.dueDate.toLocal();
                              final dueText =
                                  '${due.year}-${due.month.toString().padLeft(2, '0')}-${due.day.toString().padLeft(2, '0')}';

                              return Container(
                                decoration: BoxDecoration(
                                  color: AppTheme.surface,
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                child: ListTile(
                                  leading: Checkbox(
                                    value: task.isCompleted,
                                    activeColor: const Color(0xFF22C55E),
                                    onChanged: (_) =>
                                        StudyPlannerStorageService.toggleTask(
                                      task.id,
                                    ),
                                  ),
                                  title: Text(
                                    task.title,
                                    style: TextStyle(
                                      color: task.isCompleted
                                          ? const Color(0xFF64748B)
                                          : Colors.white,
                                      decoration: task.isCompleted
                                          ? TextDecoration.lineThrough
                                          : null,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  subtitle: Text(
                                    task.documentTitle == null
                                        ? 'Due $dueText'
                                        : 'Due $dueText · ${task.documentTitle}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Color(0xFF94A3B8),
                                      fontSize: 12,
                                    ),
                                  ),
                                  trailing: IconButton(
                                    tooltip: 'Delete Task',
                                    onPressed: () =>
                                        StudyPlannerStorageService.deleteTask(
                                      task.id,
                                    ),
                                    icon: const Icon(
                                      Icons.delete_outline_rounded,
                                      color: Colors.redAccent,
                                    ),
                                  ),
                                ),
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
        style: TextStyle(color: Colors.white),
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _titleController,
              autofocus: true,
              style: const TextStyle(color: Colors.white),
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
                  style: const TextStyle(color: Color(0xFF94A3B8)),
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
