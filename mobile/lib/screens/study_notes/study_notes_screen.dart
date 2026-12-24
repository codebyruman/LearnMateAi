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
  StudyNote? _note;
  bool _isLoadingSaved = true;
  bool _isGenerating = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _loadSavedNote();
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
      final generatedContent = await widget.generateNotes(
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
        detail: _note == null ? 'Generated study notes' : 'Regenerated study notes',
      );

      if (!mounted) return;
      final wasRegenerating = _note != null;
      setState(() {
        _note = note;
        _isGenerating = false;
      });

      if (wasRegenerating) {
        _showSnackBar('Study notes updated and saved.');
      }
    } catch (error) {
      if (!mounted) return;
      final formatted = _formatError(error);

      if (_note != null) {
        setState(() {
          _isGenerating = false;
        });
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
    _showSnackBar('Study notes copied to clipboard.');
  }

  Future<void> _shareNotes() async {
    final note = _note;
    if (note == null) return;

    try {
      await ShareService.shareText(
        subject: '${widget.fileName} — AI Study Notes',
        text: note.contentMarkdown,
      );
    } catch (error) {
      if (!mounted) return;
      _showSnackBar('Unable to share notes: ${_formatError(error)}',
          isError: true);
    }
  }

  String _formatError(Object error) {
    final raw = error.toString();
    return raw.startsWith('Exception: ') ? raw.substring(11) : raw;
  }

  void _showSnackBar(String message, {bool isError = false}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? Colors.redAccent : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.background,
      appBar: AppBar(
        backgroundColor: AppTheme.surface,
        foregroundColor: Colors.white,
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
                color: Color(0xFF94A3B8),
              ),
            ),
          ],
        ),
        actions: _note == null
            ? null
            : [
                IconButton(
                  tooltip: 'Copy Notes',
                  onPressed: _isGenerating ? null : _copyNotes,
                  icon: const Icon(Icons.copy_rounded),
                ),
                IconButton(
                  tooltip: 'Share Notes',
                  onPressed: _isGenerating ? null : _shareNotes,
                  icon: const Icon(Icons.share_rounded),
                ),
                IconButton(
                  tooltip: 'Regenerate Notes',
                  onPressed:
                      _isGenerating ? null : _generateOrRegenerateNotes,
                  icon: const Icon(
                    Icons.refresh_rounded,
                    color: AppTheme.secondary,
                  ),
                ),
              ],
      ),
      body: SafeArea(
        child: _buildBody(),
      ),
    );
  }

  Widget _buildBody() {
    if (_isLoadingSaved) {
      return const Center(
        child: CircularProgressIndicator(color: AppTheme.primary),
      );
    }

    if (_isGenerating && _note == null) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(color: AppTheme.primary),
              SizedBox(height: 20),
              Text(
                'Extracting PDF text & generating structured notes...',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Color(0xFFF8FAFC),
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
              SizedBox(height: 8),
              Text(
                'This may take a moment for longer documents.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Color(0xFF94A3B8),
                  fontSize: 13,
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (_errorMessage != null && _note == null) {
      return Center(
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
                  color: Color(0xFFF8FAFC),
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                _errorMessage!,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Color(0xFF94A3B8),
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
                  color: Color(0xFFF8FAFC),
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 10),
              const Text(
                'Generate structured, exam-focused study notes from this PDF and keep them saved for revision.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Color(0xFF94A3B8),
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
    final sections = _parseNoteSections(note.contentMarkdown);

    return Column(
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
              _buildMetadataBanner(note),
              const SizedBox(height: 16),
              for (final section in sections) ...[
                _NoteSectionCard(section: section),
                const SizedBox(height: 12),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildMetadataBanner(StudyNote note) {
    final localUpdated = note.updatedAt.toLocal();
    final formattedDate =
        '${localUpdated.year}-${localUpdated.month.toString().padLeft(2, '0')}-${localUpdated.day.toString().padLeft(2, '0')} '
        '${localUpdated.hour.toString().padLeft(2, '0')}:${localUpdated.minute.toString().padLeft(2, '0')}';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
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
              'Saved locally · Updated $formattedDate',
              style: const TextStyle(
                color: Color(0xFF94A3B8),
                fontSize: 12,
              ),
            ),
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

class _NoteSectionCard extends StatelessWidget {
  final _NoteSection section;

  const _NoteSectionCard({required this.section});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.06),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (section.heading != null) ...[
            Text(
              section.heading!,
              style: const TextStyle(
                color: AppTheme.primary,
                fontSize: 16,
                fontWeight: FontWeight.bold,
              ),
            ),
            if (section.lines.isNotEmpty) const SizedBox(height: 10),
          ],
          for (final line in section.lines) _buildLine(line),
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
                  color: Color(0xFFE2E8F0),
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
          color: Color(0xFFE2E8F0),
          fontSize: 14,
          height: 1.55,
        ),
      ),
    );
  }
}
