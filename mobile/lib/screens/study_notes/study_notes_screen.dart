import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/app_theme.dart';
import '../../models/study_note.dart';
import '../../services/ai_summary_service.dart';
import '../../services/share_service.dart';
import '../../services/study_history_service.dart';
import '../../services/study_notes_storage_service.dart';

typedef StudyNotesGenerator = Future<String> Function({
  required String filePath,
});

/// Dedicated screen for viewing, generating, persisting, copying, and sharing
/// AI-generated study notes linked to a specific PDF document.
class StudyNotesScreen extends StatefulWidget {
  final String documentId;
  final String filePath;
  final String fileName;
  final StudyNotesGenerator generateNotes;

  const StudyNotesScreen({
    super.key,
    required this.documentId,
    required this.filePath,
    required this.fileName,
    this.generateNotes = AiSummaryService.summarizePdf,
  });

  @override
  State<StudyNotesScreen> createState() => _StudyNotesScreenState();
}

class _StudyNotesScreenState extends State<StudyNotesScreen> {
  final TextEditingController _filterController = TextEditingController();

  StudyNote? _note;
  bool _isLoadingSaved = true;
  bool _isGenerating = false;
  bool _isSharing = false;
  bool _justCopied = false;
  String? _errorMessage;
  String _filterQuery = '';
  final Set<int> _collapsedSections = {};
  Timer? _copiedResetTimer;

  @override
  void initState() {
    super.initState();
    _loadSavedNote();
  }

  @override
  void dispose() {
    _copiedResetTimer?.cancel();
    _filterController.dispose();
    super.dispose();
  }

  Future<void> _loadSavedNote() async {
    try {
      final savedNote = await StudyNotesStorageService.getNoteForDocument(
        widget.documentId,
      );
      if (!mounted) return;
      setState(() {
        _note = savedNote;
        _isLoadingSaved = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _isLoadingSaved = false;
        _errorMessage = _formatError(error);
      });
    }
  }

  Future<void> _generateOrRegenerateNotes() async {
    if (_isGenerating) return;

    setState(() {
      _isGenerating = true;
      _errorMessage = null;
    });

    try {
      final generatedContent = widget.generateNotes == AiSummaryService.summarizePdf
          ? await AiSummaryService.summarizePdf(
              filePath: widget.filePath,
              documentId: widget.documentId,
            )
          : await widget.generateNotes(
              filePath: widget.filePath,
            );

      final trimmedContent = generatedContent.trim();
      if (trimmedContent.isEmpty) {
        throw Exception('AI returned empty study notes. Please try again.');
      }

      final now = DateTime.now().toUtc();
      final note = StudyNote(
        id: _note?.id ?? 'note_${widget.documentId}',
        documentId: widget.documentId,
        userId: _note?.userId,
        title: widget.fileName,
        contentMarkdown: trimmedContent,
        createdAt: _note?.createdAt ?? now,
        updatedAt: now,
      );

      await StudyNotesStorageService.saveNote(note);
      await StudyHistoryService.logActivity(
        documentId: widget.documentId,
        documentTitle: widget.fileName,
        activityType: 'summary',
        detail:
            _note == null ? 'Generated study notes' : 'Regenerated study notes',
      );

      if (!mounted) return;
      final wasRegenerating = _note != null;
      setState(() {
        _note = note;
        _isGenerating = false;
        _collapsedSections.clear();
      });

      if (wasRegenerating) {
        _showSnackBar('Study notes updated and saved.');
      }
    } catch (error) {
      if (!mounted) return;
      final formatted = _formatError(error);

      if (_note != null) {
        setState(() => _isGenerating = false);
        _showSnackBar('Regeneration failed: $formatted', isError: true);
      } else {
        setState(() {
          _isGenerating = false;
          _errorMessage = formatted;
        });
      }
    }
  }

  Future<void> _copyNotes() async {
    final note = _note;
    if (note == null) return;

    await Clipboard.setData(ClipboardData(text: note.contentMarkdown));
    if (!mounted) return;

    _copiedResetTimer?.cancel();
    setState(() => _justCopied = true);
    _copiedResetTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) {
        setState(() => _justCopied = false);
      }
    });

    _showSnackBar('Study notes copied to clipboard.');
  }

  Future<void> _shareNotes() async {
    final note = _note;
    if (note == null || _isSharing) return;

    setState(() => _isSharing = true);
    try {
      await ShareService.shareText(
        subject: '${widget.fileName} — AI Study Notes',
        text: note.contentMarkdown,
      );
    } catch (error) {
      if (!mounted) return;
      _showSnackBar(
        'Unable to share notes: ${_formatError(error)}',
        isError: true,
      );
    } finally {
      if (mounted) {
        setState(() => _isSharing = false);
      }
    }
  }

  String _formatError(Object error) {
    final raw = error.toString();
    return raw.startsWith('Exception: ') ? raw.substring(11) : raw;
  }

  void _showSnackBar(String message, {bool isError = false}) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          backgroundColor: isError ? Colors.redAccent : null,
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);

    return Scaffold(
      backgroundColor: AppTheme.background,
      appBar: AppBar(
        backgroundColor: AppTheme.surfaceElevated,
        foregroundColor: AppTheme.textMain,
        shape: const Border(
          bottom: BorderSide(color: AppTheme.border, width: 1),
        ),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'AI Study Notes',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
            ),
            Text(
              widget.fileName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12,
                color: AppTheme.textMuted,
              ),
            ),
          ],
        ),
        actions: _note == null
            ? null
            : [
                IconButton(
                  tooltip: 'Copy Notes',
                  constraints:
                      const BoxConstraints(minWidth: 48, minHeight: 48),
                  onPressed: _isGenerating ? null : _copyNotes,
                  icon: Icon(
                    _justCopied ? Icons.check_rounded : Icons.copy_rounded,
                    color: _justCopied ? const Color(0xFF22C55E) : null,
                  ),
                ),
                IconButton(
                  tooltip: 'Share Notes',
                  constraints:
                      const BoxConstraints(minWidth: 48, minHeight: 48),
                  onPressed: (_isGenerating || _isSharing) ? null : _shareNotes,
                  icon: _isSharing
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: AppTheme.secondary,
                          ),
                        )
                      : const Icon(Icons.share_rounded),
                ),
                IconButton(
                  tooltip: 'Regenerate Notes',
                  constraints:
                      const BoxConstraints(minWidth: 48, minHeight: 48),
                  onPressed:
                      _isGenerating ? null : _generateOrRegenerateNotes,
                  icon: const Icon(
                    Icons.refresh_rounded,
                    color: AppTheme.secondary,
                  ),
                ),
              ],
      ),
      body: DecoratedBox(
        decoration: AppTheme.ambientBackgroundDecoration,
        child: SafeArea(
          child: AnimatedSwitcher(
            duration:
                reduceMotion ? Duration.zero : const Duration(milliseconds: 200),
            child: _buildBody(),
          ),
        ),
      ),
    );
  }

  Widget _buildBody() {
    if (_isLoadingSaved) {
      return const Center(
        key: ValueKey('loading_saved'),
        child: CircularProgressIndicator(color: AppTheme.primary),
      );
    }

    if (_isGenerating && _note == null) {
      return Center(
        key: const ValueKey('generating_notes'),
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: AppTheme.surface,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: AppTheme.primary.withValues(alpha: 0.3),
              ),
            ),
            child: const Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircularProgressIndicator(color: AppTheme.primary),
                SizedBox(height: 20),
                Text(
                  'Extracting PDF text & generating structured notes...',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: AppTheme.textMain,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                SizedBox(height: 8),
                Text(
                  'This may take a moment for longer documents.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: AppTheme.textMuted,
                    fontSize: 13,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    if (_errorMessage != null && _note == null) {
      return Center(
        key: const ValueKey('error_notes'),
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.error_outline_rounded,
                color: Colors.redAccent,
                size: 56,
              ),
              const SizedBox(height: 16),
              const Text(
                'Could Not Generate Study Notes',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: AppTheme.textMain,
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                _errorMessage!,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: AppTheme.textMuted,
                  fontSize: 13,
                  height: 1.5,
                ),
              ),
              const SizedBox(height: 24),
              ElevatedButton.icon(
                onPressed: _generateOrRegenerateNotes,
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Retry'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primary,
                  foregroundColor: Colors.white,
                  minimumSize: const Size(0, 48),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 14,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (_note == null) {
      return Center(
        key: const ValueKey('empty_notes'),
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: AppTheme.surface,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: AppTheme.primary.withValues(alpha: 0.3),
                  ),
                ),
                child: const Icon(
                  Icons.auto_awesome,
                  color: AppTheme.primary,
                  size: 48,
                ),
              ),
              const SizedBox(height: 20),
              const Text(
                'No Study Notes Yet',
                style: TextStyle(
                  color: AppTheme.textMain,
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 10),
              const Text(
                'Generate structured, exam-focused study notes from this PDF and keep them saved for revision.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: AppTheme.textMuted,
                  fontSize: 14,
                  height: 1.5,
                ),
              ),
              const SizedBox(height: 24),
              ElevatedButton.icon(
                onPressed: _generateOrRegenerateNotes,
                icon: const Icon(Icons.auto_awesome),
                label: const Text('Generate Study Notes'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primary,
                  foregroundColor: Colors.white,
                  minimumSize: const Size(0, 48),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 14,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    final note = _note!;
    final allSections = _parseNoteSections(note.contentMarkdown);
    final indexedSections = [
      for (var i = 0; i < allSections.length; i++) (index: i, section: allSections[i]),
    ];

    final filteredSections = _filterQuery.isEmpty
        ? indexedSections
        : indexedSections.where((entry) {
            final q = _filterQuery.toLowerCase();
            final headingMatch =
                entry.section.heading?.toLowerCase().contains(q) ?? false;
            final bodyMatch = entry.section.lines
                .any((line) => line.toLowerCase().contains(q));
            return headingMatch || bodyMatch;
          }).toList();

    final allCollapsed = allSections.isNotEmpty &&
        _collapsedSections.length >= allSections.length;

    return Column(
      key: const ValueKey('loaded_notes'),
      children: [
        if (_isGenerating)
          const LinearProgressIndicator(
            color: AppTheme.primary,
            backgroundColor: AppTheme.surface,
          ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              _buildMetadataBanner(
                note,
                sectionCount: allSections.length,
                allCollapsed: allCollapsed,
                onToggleAll: () {
                  setState(() {
                    if (allCollapsed) {
                      _collapsedSections.clear();
                    } else {
                      _collapsedSections.addAll(
                        List.generate(allSections.length, (i) => i),
                      );
                    }
                  });
                },
              ),
              if (allSections.length > 1) ...[
                const SizedBox(height: 12),
                TextField(
                  controller: _filterController,
                  onChanged: (value) =>
                      setState(() => _filterQuery = value.trim()),
                  style: const TextStyle(color: AppTheme.textMain, fontSize: 14),
                  decoration: InputDecoration(
                    hintText: 'Filter study notes...',
                    hintStyle: const TextStyle(color: AppTheme.textMuted),
                    prefixIcon: const Icon(
                      Icons.search_rounded,
                      color: AppTheme.textMuted,
                    ),
                    suffixIcon: _filterQuery.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Clear Filter',
                            onPressed: () {
                              _filterController.clear();
                              setState(() => _filterQuery = '');
                            },
                            icon: const Icon(
                              Icons.close_rounded,
                              color: AppTheme.textMuted,
                            ),
                          ),
                    filled: true,
                    fillColor: AppTheme.surface,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: const BorderSide(color: AppTheme.borderSubtle),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: const BorderSide(color: AppTheme.borderSubtle),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 14),
              if (filteredSections.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 32),
                  child: Center(
                    child: Text(
                      'No matching sections found.',
                      style: TextStyle(color: AppTheme.textMuted),
                    ),
                  ),
                )
              else
                for (final entry in filteredSections) ...[
                  _NoteSectionCard(
                    section: entry.section,
                    isExpanded: !_collapsedSections.contains(entry.index),
                    onToggleExpanded: () {
                      setState(() {
                        if (_collapsedSections.contains(entry.index)) {
                          _collapsedSections.remove(entry.index);
                        } else {
                          _collapsedSections.add(entry.index);
                        }
                      });
                    },
                  ),
                  const SizedBox(height: 12),
                ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildMetadataBanner(
    StudyNote note, {
    required int sectionCount,
    required bool allCollapsed,
    required VoidCallback onToggleAll,
  }) {
    final localUpdated = note.updatedAt.toLocal();
    final formattedDate =
        '${localUpdated.year}-${localUpdated.month.toString().padLeft(2, '0')}-${localUpdated.day.toString().padLeft(2, '0')} '
        '${localUpdated.hour.toString().padLeft(2, '0')}:${localUpdated.minute.toString().padLeft(2, '0')}';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: AppTheme.primary.withValues(alpha: 0.25),
        ),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.bookmark_added_rounded,
            color: AppTheme.secondary,
            size: 20,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Saved · Updated $formattedDate',
              style: const TextStyle(
                color: AppTheme.textMuted,
                fontSize: 12,
              ),
            ),
          ),
          if (sectionCount > 1)
            TextButton(
              onPressed: onToggleAll,
              child: Text(allCollapsed ? 'Expand All' : 'Collapse All'),
            ),
        ],
      ),
    );
  }
}

class _NoteSection {
  final String? heading;
  final List<String> lines;

  const _NoteSection({this.heading, required this.lines});
}

List<_NoteSection> _parseNoteSections(String markdown) {
  final rawLines = markdown.replaceAll('\r\n', '\n').split('\n');
  final sections = <_NoteSection>[];
  String? currentHeading;
  var currentLines = <String>[];

  final markdownHeadingPattern = RegExp(r'^#{1,3}\s+(.+)$');
  final numberedHeadingPattern = RegExp(
    r'^(?:\*\*)?(\d+\.\s+[A-Za-z][^*\n]{2,60})(?:\*\*)?$',
  );

  for (final rawLine in rawLines) {
    final line = rawLine.trim();
    if (line.isEmpty) {
      if (currentLines.isNotEmpty && currentLines.last.isNotEmpty) {
        currentLines.add('');
      }
      continue;
    }

    final mdMatch = markdownHeadingPattern.firstMatch(line);
    final numMatch =
        mdMatch == null ? numberedHeadingPattern.firstMatch(line) : null;

    if (mdMatch != null || numMatch != null) {
      if (currentHeading != null || currentLines.isNotEmpty) {
        sections.add(
          _NoteSection(
            heading: currentHeading,
            lines: List<String>.from(currentLines),
          ),
        );
      }
      currentHeading = (mdMatch?.group(1) ?? numMatch?.group(1) ?? '')
          .replaceAll('**', '')
          .trim();
      currentLines = <String>[];
    } else {
      currentLines.add(line);
    }
  }

  if (currentHeading != null || currentLines.isNotEmpty) {
    sections.add(
      _NoteSection(
        heading: currentHeading,
        lines: currentLines,
      ),
    );
  }

  return sections.where((s) => s.heading != null || s.lines.isNotEmpty).toList();
}

class _NoteSectionCard extends StatefulWidget {
  final _NoteSection section;
  final bool isExpanded;
  final VoidCallback onToggleExpanded;

  const _NoteSectionCard({
    required this.section,
    required this.isExpanded,
    required this.onToggleExpanded,
  });

  @override
  State<_NoteSectionCard> createState() => _NoteSectionCardState();
}

class _NoteSectionCardState extends State<_NoteSectionCard> {
  bool _isFocused = false;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final hasHeading = widget.section.heading != null;

    final bodyContent =
        (!hasHeading || widget.isExpanded) && widget.section.lines.isNotEmpty
            ? Padding(
                padding: EdgeInsets.fromLTRB(
                  16,
                  hasHeading ? 0 : 16,
                  16,
                  14,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final line in widget.section.lines) _buildLine(line),
                  ],
                ),
              )
            : const SizedBox.shrink();

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: _isFocused ? AppTheme.secondary : AppTheme.borderSubtle,
          width: _isFocused ? 2.0 : 1.0,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (hasHeading)
            Semantics(
              button: true,
              expanded: widget.isExpanded,
              label:
                  '${widget.section.heading!}, ${widget.isExpanded ? 'expanded' : 'collapsed'}',
              child: InkWell(
                onTap: widget.onToggleExpanded,
                onFocusChange: (value) {
                  if (_isFocused != value) {
                    setState(() => _isFocused = value);
                  }
                },
                borderRadius: BorderRadius.circular(16),
                child: ExcludeSemantics(
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 48),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            widget.section.heading!,
                            style: const TextStyle(
                              color: AppTheme.primary,
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        Icon(
                          widget.isExpanded
                              ? Icons.expand_less_rounded
                              : Icons.expand_more_rounded,
                          color: AppTheme.textMuted,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          if (reduceMotion)
            bodyContent
          else
            AnimatedSize(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeInOut,
              child: bodyContent,
            ),
        ],
      ),
    );
  }

  Widget _buildLine(String line) {
    if (line.isEmpty) {
      return const SizedBox(height: 6);
    }

    final isBullet = line.startsWith('- ') || line.startsWith('* ');
    final cleanText = (isBullet ? line.substring(2) : line)
        .replaceAll('**', '')
        .trim();

    if (isBullet) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '•  ',
              style: TextStyle(
                color: AppTheme.secondary,
                fontSize: 14,
                fontWeight: FontWeight.bold,
                height: 1.5,
              ),
            ),
            Expanded(
              child: SelectableText(
                cleanText,
                style: const TextStyle(
                  color: AppTheme.textBody,
                  fontSize: 14,
                  height: 1.55,
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: SelectableText(
        cleanText,
        style: const TextStyle(
          color: AppTheme.textBody,
          fontSize: 14,
          height: 1.55,
        ),
      ),
    );
  }
}
