import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/app_theme.dart';
import '../../models/study_note.dart';
import '../../services/ai_summary_service.dart';
import '../../services/share_service.dart';
import '../../services/study_history_service.dart';
import '../../services/study_notes_storage_service.dart';
import '../../widgets/lm_components.dart';
import '../pdf_preview/pdf_preview_screen.dart';

typedef StudyCompanionGenerator = Future<StudyCompanionResponseData> Function({
  required String filePath,
});

typedef ExternalUriLauncher = Future<bool> Function(Uri uri);

/// Dedicated AI Study Companion screen combining a structured PDF explanation
/// (Section A — Understand) with direct YouTube search recommendations
/// for extracted learning topics (Section B — Watch & Learn).
class AiStudyCompanionScreen extends StatefulWidget {
  final String documentId;
  final String filePath;
  final String fileName;
  final StudyCompanionGenerator? generateCompanion;
  final ExternalUriLauncher? uriLauncher;

  const AiStudyCompanionScreen({
    super.key,
    required this.documentId,
    required this.filePath,
    required this.fileName,
    this.generateCompanion,
    this.uriLauncher,
  });

  @override
  State<AiStudyCompanionScreen> createState() => _AiStudyCompanionScreenState();
}

class _AiStudyCompanionScreenState extends State<AiStudyCompanionScreen> {
  final ScrollController _scrollController = ScrollController();
  final GlobalKey _summaryKey = GlobalKey();
  final GlobalKey _watchLearnKey = GlobalKey();

  StudyNote? _note;
  bool _isLoadingSaved = true;
  bool _isGenerating = false;
  bool _isSharing = false;
  bool _justCopied = false;
  int _activeJumpTab = 0;
  String? _errorMessage;
  Timer? _copiedResetTimer;

  @override
  void initState() {
    super.initState();
    _loadSavedNote();
  }

  @override
  void dispose() {
    _copiedResetTimer?.cancel();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _loadSavedNote() async {
    try {
      final saved = await StudyNotesStorageService.getNoteForDocument(
        widget.documentId,
      );
      if (!mounted) return;
      setState(() {
        _note = saved;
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

  Future<void> _generateOrRegenerate() async {
    if (_isGenerating) return;

    setState(() {
      _isGenerating = true;
      _errorMessage = null;
    });

    try {
      final data = widget.generateCompanion != null
          ? await widget.generateCompanion!(filePath: widget.filePath)
          : await AiSummaryService.generateStudyCompanion(
              filePath: widget.filePath,
              documentId: widget.documentId,
            );
      final markdown = data.summary.markdown.trim().isNotEmpty
          ? data.summary.markdown.trim()
          : _fallbackMarkdown(data.summary);

      if (markdown.isEmpty) {
        throw Exception('AI returned an empty summary. Please try again.');
      }

      final now = DateTime.now().toUtc();
      final wasRegenerating = _note != null;
      final note = StudyNote(
        id: _note?.id ?? 'note_${widget.documentId}',
        documentId: widget.documentId,
        userId: _note?.userId,
        title: data.summary.title.isNotEmpty
            ? data.summary.title
            : widget.fileName,
        contentMarkdown: markdown,
        structuredSummary: data.summary,
        topics: data.topics,
        createdAt: _note?.createdAt ?? now,
        updatedAt: now,
      );

      await StudyNotesStorageService.saveNote(note);
      await StudyHistoryService.logActivity(
        documentId: widget.documentId,
        documentTitle: widget.fileName,
        activityType: 'summary',
        detail: wasRegenerating
            ? 'Updated AI Study Companion'
            : 'Generated AI Study Companion',
      );

      if (!mounted) return;
      setState(() {
        _note = note;
        _isGenerating = false;
      });

      if (wasRegenerating) {
        _showSnackBar('AI Study Companion updated and saved.');
      }
    } catch (error) {
      if (!mounted) return;
      final formatted = _formatError(error);
      if (_note != null) {
        setState(() => _isGenerating = false);
        _showSnackBar('Update failed: $formatted', isError: true);
      } else {
        setState(() {
          _isGenerating = false;
          _errorMessage = formatted;
        });
      }
    }
  }

  String _fallbackMarkdown(StudyCompanionSummary summary) {
    final buffer = StringBuffer();
    if (summary.overview.isNotEmpty) {
      buffer.writeln('## Document Overview');
      buffer.writeln(summary.overview);
    }
    if (summary.introduction.isNotEmpty) {
      buffer.writeln('\n## Introduction');
      buffer.writeln(summary.introduction);
    }
    if (summary.keyPoints.isNotEmpty) {
      buffer.writeln('\n## Key Points');
      for (final point in summary.keyPoints) {
        buffer.writeln('- $point');
      }
    }
    return buffer.toString().trim();
  }

  Future<void> _copyAll() async {
    final note = _note;
    if (note == null) return;

    final buffer = StringBuffer(note.contentMarkdown);
    if (note.topics.isNotEmpty) {
      buffer.writeln('\n\n## Recommended Study Topics (YouTube Search)');
      for (final topic in note.topics) {
        buffer.writeln(
          '- ${topic.name} (${topic.level}): ${topic.searchQuery}',
        );
      }
    }

    await Clipboard.setData(ClipboardData(text: buffer.toString()));
    if (!mounted) return;

    _copiedResetTimer?.cancel();
    setState(() => _justCopied = true);
    _copiedResetTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) {
        setState(() => _justCopied = false);
      }
    });
    _showSnackBar('Study Companion copied to clipboard.');
  }

  Future<void> _shareAll() async {
    final note = _note;
    if (note == null || _isSharing) return;

    setState(() => _isSharing = true);
    try {
      await ShareService.shareText(
        subject: '${widget.fileName} — AI Study Companion',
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

  Future<void> _openTopicOnYouTube(StudyTopic topic) async {
    final uri = topic.youtubeSearchUri;
    var launched = false;
    try {
      if (widget.uriLauncher != null) {
        launched = await widget.uriLauncher!(uri);
      } else {
        launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
        if (!launched) {
          launched = await launchUrl(uri, mode: LaunchMode.platformDefault);
        }
      }
    } catch (_) {
      launched = false;
    }

    if (!launched && mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              'No YouTube app or browser available. Search: "${topic.searchQuery}"',
            ),
            action: SnackBarAction(
              label: 'Copy Query',
              onPressed: () {
                Clipboard.setData(ClipboardData(text: topic.searchQuery));
              },
            ),
          ),
        );
    }
  }

  Future<void> _scrollToSummary() async {
    if (!mounted) return;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (_scrollController.hasClients) {
      if (reduceMotion) {
        _scrollController.jumpTo(0);
      } else {
        await _scrollController.animateTo(
          0,
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOutCubic,
        );
      }
      return;
    }

    final targetContext = _summaryKey.currentContext;
    if (targetContext == null) return;
    await Scrollable.ensureVisible(
      targetContext,
      alignment: 0.0,
      duration:
          reduceMotion ? Duration.zero : const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
    );
  }

  Future<void> _scrollToWatchLearn({bool retryAfterFrame = true}) async {
    if (!mounted) return;
    final targetContext = _watchLearnKey.currentContext;
    if (targetContext == null) {
      if (retryAfterFrame) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            unawaited(_scrollToWatchLearn(retryAfterFrame: false));
          }
        });
      }
      return;
    }
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    await Scrollable.ensureVisible(
      targetContext,
      alignment: 0.0,
      duration:
          reduceMotion ? Duration.zero : const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
    );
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
          backgroundColor: isError ? AppTheme.danger : null,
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
            const LmTwoToneTitle(
              leading: 'Study ',
              accent: 'Companion',
              fontSize: 17,
            ),
            Text(
              widget.fileName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11.5, color: AppTheme.textMuted),
            ),
          ],
        ),
        actions: _note == null
            ? null
            : [
                IconButton(
                  tooltip: 'Copy Study Companion',
                  constraints:
                      const BoxConstraints(minWidth: 48, minHeight: 48),
                  onPressed: _isGenerating ? null : _copyAll,
                  icon: Icon(
                    _justCopied ? Icons.check_rounded : Icons.copy_rounded,
                    color: _justCopied ? AppTheme.success : AppTheme.textMuted,
                  ),
                ),
                IconButton(
                  tooltip: 'Share Study Companion',
                  constraints:
                      const BoxConstraints(minWidth: 48, minHeight: 48),
                  onPressed: (_isGenerating || _isSharing) ? null : _shareAll,
                  icon: _isSharing
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: AppTheme.primary,
                          ),
                        )
                      : const Icon(
                          Icons.share_rounded,
                          color: AppTheme.textMuted,
                        ),
                ),
                IconButton(
                  tooltip: 'Regenerate Study Companion',
                  constraints:
                      const BoxConstraints(minWidth: 48, minHeight: 48),
                  onPressed: _isGenerating ? null : _generateOrRegenerate,
                  icon: const Icon(
                    Icons.refresh_rounded,
                    color: AppTheme.primary,
                  ),
                ),
              ],
      ),
      body: DecoratedBox(
        decoration: AppTheme.ambientBackgroundDecoration,
        child: SafeArea(
          child: AnimatedSwitcher(
            duration:
                reduceMotion ? Duration.zero : const Duration(milliseconds: 180),
            child: _buildBody(),
          ),
        ),
      ),
    );
  }

  Widget _buildBody() {
    if (_isLoadingSaved) {
      return const Center(
        key: ValueKey('companion_loading'),
        child: CircularProgressIndicator(color: AppTheme.primary),
      );
    }

    if (_isGenerating && _note == null) {
      return Center(
        key: const ValueKey('companion_generating'),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: AppTheme.pastelPeach,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: AppTheme.pastelPeachBorder),
            ),
            child: const Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircularProgressIndicator(color: AppTheme.primary),
                SizedBox(height: 18),
                Text(
                  'AI is analyzing your PDF content...',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: AppTheme.textMain,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                SizedBox(height: 6),
                Text(
                  'Preparing your structured study explanation and YouTube learning topic searches.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: AppTheme.textMuted, fontSize: 13),
                ),
              ],
            ),
          ),
        ),
      );
    }

    if (_errorMessage != null && _note == null) {
      return KeyedSubtree(
        key: const ValueKey('companion_error'),
        child: LmErrorState(
          title: 'Could Not Generate Study Companion',
          message: _errorMessage!,
          onRetry: _generateOrRegenerate,
        ),
      );
    }

    if (_note == null) {
      return _buildEmptyState();
    }

    return _buildCompanionContent(_note!);
  }

  Widget _buildEmptyState() {
    return Center(
      key: const ValueKey('companion_empty'),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: AppTheme.pastelLavender,
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: AppTheme.pastelLavenderBorder),
              ),
              child: const Icon(
                Icons.auto_awesome,
                color: AppTheme.violetAccent,
                size: 42,
              ),
            ),
            const SizedBox(height: 18),
            const Text(
              'AI Study Companion',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: AppTheme.textMain,
                fontSize: 22,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Generate a structured student-friendly explanation from this PDF along with targeted YouTube educational topic searches.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: AppTheme.textMuted,
                fontSize: 14,
                height: 1.5,
              ),
            ),
            const SizedBox(height: 22),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: _generateOrRegenerate,
                icon: const Icon(Icons.auto_awesome),
                label: const Text('Generate Study Companion'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCompanionContent(StudyNote note) {
    final structured = note.structuredSummary;

    return Column(
      key: const ValueKey('companion_content'),
      children: [
        if (_isGenerating)
          const LinearProgressIndicator(
            color: AppTheme.primary,
            backgroundColor: AppTheme.peachTrack,
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
          child: LmSegmentedPill(
            firstLabel: 'Summary',
            secondLabel: 'Video Topics (${note.topics.length})',
            selectedIndex: _activeJumpTab,
            onChanged: (idx) {
              setState(() => _activeJumpTab = idx);
              if (idx == 0) {
                unawaited(_scrollToSummary());
              } else {
                unawaited(_scrollToWatchLearn());
              }
            },
          ),
        ),
        Expanded(
          child: SingleChildScrollView(
            controller: _scrollController,
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildSourceHeaderCard(note),
                const SizedBox(height: 18),
                Container(
                  key: _summaryKey,
                  child: _buildSectionHeading(
                    tag: 'SECTION A',
                    title: 'Understand',
                    subtitle: 'Structured AI explanation from your PDF',
                    accent: AppTheme.violetAccent,
                    pillBg: AppTheme.pastelLavender,
                  ),
                ),
                const SizedBox(height: 12),
                if (structured != null)
                  ..._buildStructuredSummaryCards(structured)
                else
                  _buildLegacyMarkdownCard(note),
                const SizedBox(height: 20),
                Container(
                  key: _watchLearnKey,
                  child: _buildSectionHeading(
                    tag: 'SECTION B',
                    title: 'Watch & Learn',
                    subtitle: 'Targeted YouTube educational topic searches',
                    accent: AppTheme.primary,
                    pillBg: AppTheme.pastelPeach,
                  ),
                ),
                const SizedBox(height: 12),
                if (note.topics.isNotEmpty)
                  for (final topic in note.topics)
                    _TopicSearchCard(
                      topic: topic,
                      onWatch: () => _openTopicOnYouTube(topic),
                      onOpenPage: (page) {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => PdfPreviewScreen(
                              filePath: widget.filePath,
                              fileName: widget.fileName,
                              documentId: widget.documentId,
                              initialPage: page,
                            ),
                          ),
                        );
                      },
                    )
                else
                  _buildEmptyTopicsCard(hasLegacyNote: structured == null),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSourceHeaderCard(StudyNote note) {
    final local = note.updatedAt.toLocal();
    final updatedLabel =
        '${local.year}-${local.month.toString().padLeft(2, '0')}-${local.day.toString().padLeft(2, '0')}';

    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: AppTheme.pastelLavender,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppTheme.pastelLavenderBorder),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Icon(
              Icons.menu_book_rounded,
              color: AppTheme.violetAccent,
              size: 21,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  note.structuredSummary?.title.isNotEmpty == true
                      ? note.structuredSummary!.title
                      : note.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: AppTheme.textMain,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  '${widget.fileName} · Updated $updatedLabel',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: AppTheme.textMuted,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSectionHeading({
    required String tag,
    required String title,
    required String subtitle,
    required Color accent,
    required Color pillBg,
  }) {
    return Row(
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
          decoration: BoxDecoration(
            color: pillBg,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            tag,
            style: TextStyle(
              color: accent,
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.6,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  color: AppTheme.textMain,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                subtitle,
                style: const TextStyle(
                  color: AppTheme.textMuted,
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  List<Widget> _buildStructuredSummaryCards(StudyCompanionSummary summary) {
    final cards = <Widget>[];

    if (summary.overview.isNotEmpty) {
      cards.add(
        _SummaryBlockCard(
          title: 'Document Overview',
          icon: Icons.summarize_outlined,
          accent: AppTheme.success,
          surfaceColor: AppTheme.pastelMint,
          borderColor: AppTheme.pastelMintBorder,
          child: SelectableText(
            summary.overview,
            style: const TextStyle(
              color: AppTheme.textBody,
              fontSize: 14,
              height: 1.55,
            ),
          ),
        ),
      );
    }

    if (summary.introduction.isNotEmpty) {
      cards.add(
        _SummaryBlockCard(
          title: 'Introduction',
          icon: Icons.lightbulb_outline_rounded,
          accent: AppTheme.primary,
          surfaceColor: AppTheme.pastelPeach,
          borderColor: AppTheme.pastelPeachBorder,
          child: SelectableText(
            summary.introduction,
            style: const TextStyle(
              color: AppTheme.textBody,
              fontSize: 14,
              height: 1.55,
            ),
          ),
        ),
      );
    }

    if (summary.importantConcepts.isNotEmpty) {
      cards.add(
        _SummaryBlockCard(
          title: 'Important Concepts',
          icon: Icons.hub_outlined,
          accent: AppTheme.secondary,
          surfaceColor: AppTheme.pastelSky,
          borderColor: AppTheme.pastelSkyBorder,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final concept in summary.importantConcepts)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        concept.title,
                        style: const TextStyle(
                          color: AppTheme.textMain,
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 3),
                      SelectableText(
                        concept.explanation,
                        style: const TextStyle(
                          color: AppTheme.textBody,
                          fontSize: 13.5,
                          height: 1.48,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      );
    }

    if (summary.keyPoints.isNotEmpty) {
      cards.add(
        _SummaryBlockCard(
          title: 'Key Points',
          icon: Icons.checklist_rounded,
          accent: AppTheme.warning,
          surfaceColor: AppTheme.pastelAmber,
          borderColor: AppTheme.pastelAmberBorder,
          child: _BulletList(items: summary.keyPoints),
        ),
      );
    }

    if (summary.definitions.isNotEmpty) {
      cards.add(
        _SummaryBlockCard(
          title: 'Important Definitions',
          icon: Icons.menu_book_outlined,
          accent: AppTheme.violetAccent,
          surfaceColor: AppTheme.pastelLavender,
          borderColor: AppTheme.pastelLavenderBorder,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final def in summary.definitions)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: RichText(
                    text: TextSpan(
                      style: const TextStyle(
                        color: AppTheme.textBody,
                        fontSize: 13.5,
                        height: 1.48,
                      ),
                      children: [
                        TextSpan(
                          text: '${def.term}: ',
                          style: const TextStyle(
                            color: AppTheme.textMain,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        TextSpan(text: def.definition),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    }

    if (summary.examples.isNotEmpty) {
      cards.add(
        _SummaryBlockCard(
          title: 'Relevant Examples',
          icon: Icons.extension_outlined,
          accent: AppTheme.secondary,
          surfaceColor: AppTheme.pastelSky,
          borderColor: AppTheme.pastelSkyBorder,
          child: _BulletList(items: summary.examples),
        ),
      );
    }

    if (summary.formulasOrTerms.isNotEmpty) {
      cards.add(
        _SummaryBlockCard(
          title: 'Formulas & Technical Terms',
          icon: Icons.functions_rounded,
          accent: AppTheme.warning,
          surfaceColor: AppTheme.pastelAmber,
          borderColor: AppTheme.pastelAmberBorder,
          child: _BulletList(items: summary.formulasOrTerms),
        ),
      );
    }

    if (summary.revisionNotes.isNotEmpty) {
      cards.add(
        _SummaryBlockCard(
          title: 'Final Revision Points',
          icon: Icons.school_outlined,
          accent: AppTheme.success,
          surfaceColor: AppTheme.pastelMint,
          borderColor: AppTheme.pastelMintBorder,
          child: _BulletList(items: summary.revisionNotes),
        ),
      );
    }

    return cards;
  }

  Widget _buildLegacyMarkdownCard(StudyNote note) {
    return _SummaryBlockCard(
      title: 'Saved Study Notes',
      icon: Icons.notes_rounded,
      accent: AppTheme.violetAccent,
      surfaceColor: AppTheme.pastelLavender,
      borderColor: AppTheme.pastelLavenderBorder,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LmMarkdownText(
            data: note.contentMarkdown,
            baseStyle: const TextStyle(
              color: AppTheme.textBody,
              fontSize: 14,
              height: 1.55,
            ),
          ),
          const SizedBox(height: 14),
          OutlinedButton.icon(
            onPressed: _isGenerating ? null : _generateOrRegenerate,
            icon: const Icon(Icons.auto_awesome, size: 18),
            label: const Text('Upgrade with Structured Topics & Videos'),
            style: OutlinedButton.styleFrom(
              foregroundColor: AppTheme.primary,
              minimumSize: const Size(double.infinity, 48),
              side: const BorderSide(color: AppTheme.primary),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyTopicsCard({required bool hasLegacyNote}) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppTheme.border),
      ),
      child: Text(
        hasLegacyNote
            ? 'Tap Upgrade or Regenerate above to extract YouTube learning topics from this PDF.'
            : 'No distinct external video topics were extracted for this document.',
        style: const TextStyle(
          color: AppTheme.textMuted,
          fontSize: 13.5,
          height: 1.45,
        ),
      ),
    );
  }
}

class _SummaryBlockCard extends StatelessWidget {
  final String title;
  final IconData icon;
  final Color accent;
  final Color surfaceColor;
  final Color borderColor;
  final Widget child;

  const _SummaryBlockCard({
    required this.title,
    required this.icon,
    required this.accent,
    required this.surfaceColor,
    required this.borderColor,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: surfaceColor,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: accent, size: 19),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    color: AppTheme.textMain,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          child,
        ],
      ),
    );
  }
}

class _BulletList extends StatelessWidget {
  final List<String> items;

  const _BulletList({required this.items});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final item in items)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '• ',
                  style: TextStyle(
                    color: AppTheme.primary,
                    fontWeight: FontWeight.bold,
                    fontSize: 14,
                  ),
                ),
                Expanded(
                  child: SelectableText(
                    item,
                    style: const TextStyle(
                      color: AppTheme.textBody,
                      fontSize: 13.5,
                      height: 1.48,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _TopicSearchCard extends StatelessWidget {
  final StudyTopic topic;
  final VoidCallback onWatch;
  final ValueChanged<int>? onOpenPage;

  const _TopicSearchCard({
    required this.topic,
    required this.onWatch,
    this.onOpenPage,
  });

  (Color bg, Color fg) _levelColors() {
    switch (topic.level.toLowerCase()) {
      case 'beginner':
        return (AppTheme.pastelMintBorder, const Color(0xFF065F46));
      case 'advanced':
        return (AppTheme.pastelLavenderBorder, const Color(0xFF5B21B6));
      case 'intermediate':
      default:
        return (AppTheme.pastelSkyBorder, const Color(0xFF1E40AF));
    }
  }

  @override
  Widget build(BuildContext context) {
    final (badgeBg, badgeFg) = _levelColors();

    return Semantics(
      label:
          '${topic.name}, ${topic.level} level. ${topic.description}. Search YouTube for ${topic.searchQuery}',
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppTheme.pastelPeach,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: AppTheme.pastelPeachBorder),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    topic.name,
                    style: const TextStyle(
                      color: AppTheme.textMain,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: badgeBg,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    topic.level,
                    style: TextStyle(
                      color: badgeFg,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            if (topic.description.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                topic.description,
                style: const TextStyle(
                  color: AppTheme.textBody,
                  fontSize: 13.5,
                  height: 1.45,
                ),
              ),
            ],
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: AppTheme.border),
              ),
              child: Text(
                'Query: "${topic.searchQuery}"',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: AppTheme.textMuted,
                  fontSize: 12,
                ),
              ),
            ),
            if (topic.pageNumbers.isNotEmpty) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final page in topic.pageNumbers)
                    ActionChip(
                      avatar: const Icon(
                        Icons.menu_book_rounded,
                        size: 14,
                        color: AppTheme.secondary,
                      ),
                      label: Text(
                        'Page $page',
                        style: const TextStyle(
                          color: AppTheme.secondary,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      backgroundColor: AppTheme.pastelSky,
                      side: const BorderSide(color: AppTheme.pastelSkyBorder),
                      shape: const StadiumBorder(),
                      visualDensity: VisualDensity.compact,
                      onPressed: onOpenPage == null
                          ? null
                          : () => onOpenPage!(page),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: onWatch,
                icon: const Icon(Icons.play_circle_outline_rounded, size: 20),
                label: const Text('Watch Video on YouTube'),
                style: OutlinedButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: AppTheme.primary,
                  side: const BorderSide(color: AppTheme.primary),
                  shape: const StadiumBorder(),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
