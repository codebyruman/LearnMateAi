import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import '../../services/document_storage_service.dart';
import '../../services/pdf_service.dart';
import '../../services/study_history_service.dart';
import '../ai_study_companion/ai_study_companion_screen.dart';
import '../chat_pdf/chat_pdf_screen.dart';
import '../flashcards_pdf/flashcards_pdf_screen.dart';
import '../pdf_preview/pdf_preview_screen.dart';
import '../quiz_pdf/quiz_pdf_screen.dart';

typedef PdfPickerCallback = Future<List<PickedPdfFile>> Function();
typedef SavePdfCallback = Future<SavedDocument> Function({
  required String sourcePath,
  required String originalName,
});

class LibraryScreen extends StatefulWidget {
  final PdfPickerCallback pickPdfs;
  final SavePdfCallback savePdf;

  const LibraryScreen({
    super.key,
    this.pickPdfs = PdfService.pickPdfs,
    this.savePdf = DocumentStorageService.savePdf,
  });

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  final TextEditingController _searchController = TextEditingController();

  List<SavedDocument> selectedFiles = [];
  String _searchQuery = '';
  bool isLoading = true;
  bool isUploading = false;
  bool _isOpeningSheet = false;
  String? _loadError;

  @override
  void initState() {
    super.initState();
    loadDocuments();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> loadDocuments() async {
    setState(() {
      _loadError = null;
      if (selectedFiles.isEmpty) {
        isLoading = true;
      }
    });

    try {
      final documents = await DocumentStorageService.getSavedDocuments();
      if (!mounted) return;
      setState(() {
        selectedFiles = documents;
        isLoading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        isLoading = false;
        _loadError = error.toString();
      });
    }
  }

  Future<void> uploadDocument() async {
    if (isUploading) return;

    final files = await widget.pickPdfs();
    if (!mounted || files.isEmpty) return;

    setState(() => isUploading = true);

    int savedCount = 0;
    int failedCount = 0;

    for (final file in files) {
      try {
        final filePath = file.path;
        if (filePath == null) {
          failedCount++;
          continue;
        }

        await widget.savePdf(
          sourcePath: filePath,
          originalName: file.name,
        );
        savedCount++;
      } catch (error) {
        debugPrint('PDF SAVE ERROR: $error');
        failedCount++;
      }
    }

    if (!mounted) return;
    await loadDocuments();
    if (!mounted) return;

    setState(() => isUploading = false);

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          failedCount == 0
              ? '$savedCount PDF(s) saved successfully!'
              : '$savedCount saved, $failedCount failed.',
        ),
      ),
    );
  }

  Future<void> confirmAndRemoveDocument(SavedDocument document) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          backgroundColor: AppTheme.surface,
          title: Text(
            'Delete "${document.name}"?',
            style: const TextStyle(color: AppTheme.textMain),
          ),
          content: const Text(
            'This permanently deletes the PDF along with its saved bookmarks, study notes, chat history, quizzes, and flashcards.',
            style: TextStyle(color: AppTheme.textMuted, height: 1.45),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text(
                'Delete',
                style: TextStyle(color: Colors.redAccent),
              ),
            ),
          ],
        );
      },
    );

    if (confirmed == true) {
      await removeDocument(document);
    }
  }

  Future<void> removeDocument(SavedDocument document) async {
    try {
      await DocumentStorageService.deleteDocument(document.id);
      if (!mounted) return;

      setState(() {
        selectedFiles.removeWhere((item) => item.id == document.id);
      });

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${document.name} deleted successfully.'),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Unable to delete PDF: $error'),
        ),
      );
    }
  }

  void openDocument(SavedDocument document) {
    StudyHistoryService.logActivity(
      documentId: document.id,
      documentTitle: document.name,
      activityType: 'read',
      detail: 'Opened PDF',
    );
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => PdfPreviewScreen(
          filePath: document.path,
          fileName: document.name,
          documentId: document.id,
        ),
      ),
    );
  }

  void openStudyNotes(SavedDocument document) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => AiStudyCompanionScreen(
          documentId: document.id,
          filePath: document.path,
          fileName: document.name,
        ),
      ),
    );
  }

  void openChatPdf(SavedDocument document) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => ChatPdfScreen(
          documentId: document.id,
          filePath: document.path,
          fileName: document.name,
        ),
      ),
    );
  }

  void openQuizPdf(SavedDocument document) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => QuizPdfScreen(
          documentId: document.id,
          filePath: document.path,
          fileName: document.name,
        ),
      ),
    );
  }

  void openFlashcardsPdf(SavedDocument document) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => FlashcardsPdfScreen(
          documentId: document.id,
          filePath: document.path,
          fileName: document.name,
        ),
      ),
    );
  }

  Future<void> _openDocumentActions(SavedDocument document) async {
    if (_isOpeningSheet) return;
    _isOpeningSheet = true;

    try {
      final reduceMotion = MediaQuery.disableAnimationsOf(context);
      final action = await showModalBottomSheet<String>(
        context: context,
        isScrollControlled: true,
        sheetAnimationStyle: reduceMotion ? AnimationStyle.noAnimation : null,
        builder: (_) => _DocumentActionsSheet(
          document: document,
          formattedSize: _formatBytes(document.size),
        ),
      );

      if (!mounted || action == null) return;
      switch (action) {
        case 'read':
          openDocument(document);
          break;
        case 'notes':
          openStudyNotes(document);
          break;
        case 'chat':
          openChatPdf(document);
          break;
        case 'quiz':
          openQuizPdf(document);
          break;
        case 'flashcards':
          openFlashcardsPdf(document);
          break;
        case 'delete':
          await confirmAndRemoveDocument(document);
          break;
      }
    } finally {
      _isOpeningSheet = false;
    }
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    final kb = bytes / 1024;
    if (kb < 1024) return '${kb.toStringAsFixed(1)} KB';
    return '${(kb / 1024).toStringAsFixed(2)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final totalBytes = selectedFiles.fold<int>(0, (sum, d) => sum + d.size);
    final filteredFiles = _searchQuery.isEmpty
        ? selectedFiles
        : selectedFiles
            .where(
              (d) => d.name.toLowerCase().contains(_searchQuery.toLowerCase()),
            )
            .toList();

    return Scaffold(
      body: DecoratedBox(
        decoration: AppTheme.ambientBackgroundDecoration,
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
              const Text(
                'My Library',
                style: TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.bold,
                  color: AppTheme.textMain,
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'Manage your study documents',
                style: TextStyle(
                  fontSize: 14,
                  color: AppTheme.textMuted,
                ),
              ),
              const SizedBox(height: 20),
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
                        Icons.folder_rounded,
                        color: AppTheme.primary,
                        size: 26,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${selectedFiles.length} ${selectedFiles.length == 1 ? 'Document' : 'Documents'}',
                            style: const TextStyle(
                              color: AppTheme.textMain,
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            selectedFiles.isEmpty
                                ? 'Your uploaded study materials'
                                : '${_formatBytes(totalBytes)} stored locally',
                            style: const TextStyle(
                              color: AppTheme.textMuted,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                    ElevatedButton.icon(
                      onPressed: isUploading ? null : uploadDocument,
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: const Text('Add PDF'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.primary,
                        foregroundColor: Colors.white,
                        minimumSize: const Size(0, 48),
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (isUploading) ...[
                const SizedBox(height: 12),
                const LinearProgressIndicator(
                  color: AppTheme.primary,
                  backgroundColor: AppTheme.surface,
                ),
                const SizedBox(height: 6),
                const Text(
                  'Saving selected PDFs...',
                  style: TextStyle(color: AppTheme.textMuted, fontSize: 12),
                ),
              ],
              if (selectedFiles.isNotEmpty) ...[
                const SizedBox(height: 16),
                TextField(
                  controller: _searchController,
                  onChanged: (value) =>
                      setState(() => _searchQuery = value.trim()),
                  style: const TextStyle(color: AppTheme.textMain, fontSize: 14),
                  decoration: InputDecoration(
                    hintText: 'Filter your PDFs...',
                    hintStyle: const TextStyle(color: AppTheme.textMuted),
                    prefixIcon: const Icon(
                      Icons.search_rounded,
                      color: AppTheme.textMuted,
                    ),
                    suffixIcon: _searchQuery.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Clear Search',
                            onPressed: () {
                              _searchController.clear();
                              setState(() => _searchQuery = '');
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
              const SizedBox(height: 18),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Your Documents',
                    style: TextStyle(
                      color: AppTheme.textMain,
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  if (selectedFiles.isNotEmpty)
                    Text(
                      'Long-press or tap ⋮ for AI tools',
                      style: const TextStyle(
                        color: AppTheme.textSubtle,
                        fontSize: 11,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Expanded(child: _buildBody(filteredFiles)),
            ],
          ),
        ),
      ),
      ),
    );
  }

  Widget _buildBody(List<SavedDocument> filteredFiles) {
    if (isLoading) {
      return const Center(
        child: CircularProgressIndicator(color: AppTheme.primary),
      );
    }

    if (_loadError != null && selectedFiles.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.error_outline_rounded,
              color: Colors.redAccent,
              size: 54,
            ),
            const SizedBox(height: 12),
            const Text(
              'Unable to Load Documents',
              style: TextStyle(
                color: AppTheme.textMain,
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              _loadError!,
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppTheme.textMuted, fontSize: 13),
            ),
            const SizedBox(height: 16),
            ElevatedButton.icon(
              onPressed: loadDocuments,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Retry'),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primary,
                foregroundColor: Colors.white,
              ),
            ),
          ],
        ),
      );
    }

    if (selectedFiles.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.picture_as_pdf_rounded,
              size: 72,
              color: Colors.grey.shade700,
            ),
            const SizedBox(height: 14),
            const Text(
              'No Documents Yet',
              style: TextStyle(
                color: AppTheme.textMain,
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Upload your study PDFs to get started.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: AppTheme.textMuted,
                fontSize: 13,
              ),
            ),
            const SizedBox(height: 20),
            ElevatedButton.icon(
              onPressed: isUploading ? null : uploadDocument,
              icon: const Icon(Icons.upload_file_rounded),
              label: Text(isUploading ? 'Saving PDFs...' : 'Upload PDF'),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primary,
                foregroundColor: Colors.white,
                minimumSize: const Size(0, 48),
                padding: const EdgeInsets.symmetric(
                  horizontal: 22,
                  vertical: 14,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ],
        ),
      );
    }

    if (filteredFiles.isEmpty) {
      return const Center(
        child: Text(
          'No matching PDFs found.',
          style: TextStyle(color: AppTheme.textMuted, fontSize: 14),
        ),
      );
    }

    return ListView.separated(
      itemCount: filteredFiles.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (context, index) {
        final document = filteredFiles[index];
        return _LibraryDocumentCard(
          document: document,
          sizeLabel: _formatBytes(document.size),
          onOpen: () => openDocument(document),
          onOpenActions: () => _openDocumentActions(document),
        );
      },
    );
  }
}

class _LibraryDocumentCard extends StatefulWidget {
  final SavedDocument document;
  final String sizeLabel;
  final VoidCallback onOpen;
  final VoidCallback onOpenActions;

  const _LibraryDocumentCard({
    required this.document,
    required this.sizeLabel,
    required this.onOpen,
    required this.onOpenActions,
  });

  @override
  State<_LibraryDocumentCard> createState() => _LibraryDocumentCardState();
}

class _LibraryDocumentCardState extends State<_LibraryDocumentCard> {
  bool _isPressed = false;
  bool _isFocused = false;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);

    return AnimatedScale(
      scale: (_isPressed && !reduceMotion) ? 0.98 : 1.0,
      duration: reduceMotion ? Duration.zero : const Duration(milliseconds: 120),
      curve: Curves.easeOut,
      child: Material(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: _isFocused ? AppTheme.secondary : AppTheme.borderSubtle,
              width: _isFocused ? 2.0 : 1.0,
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Semantics(
                  button: true,
                  label:
                      'Open ${widget.document.name}, ${widget.sizeLabel}. Long press for actions',
                  child: InkWell(
                    onTap: widget.onOpen,
                    onLongPress: widget.onOpenActions,
                    onHighlightChanged: (value) {
                      if (_isPressed != value) {
                        setState(() => _isPressed = value);
                      }
                    },
                    onFocusChange: (value) {
                      if (_isFocused != value) {
                        setState(() => _isFocused = value);
                      }
                    },
                    borderRadius: const BorderRadius.horizontal(
                      left: Radius.circular(16),
                    ),
                    child: ExcludeSemantics(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 15,
                          vertical: 14,
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.picture_as_pdf_rounded,
                              color: Color(0xFFEF4444),
                              size: 34,
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    widget.document.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: AppTheme.textMain,
                                      fontSize: 15,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    widget.sizeLabel,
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
                      ),
                    ),
                  ),
                ),
              ),
              IconButton(
                tooltip: 'More actions for ${widget.document.name}',
                onPressed: widget.onOpenActions,
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                icon: const Icon(
                  Icons.more_vert_rounded,
                  color: AppTheme.textMuted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DocumentActionsSheet extends StatelessWidget {
  final SavedDocument document;
  final String formattedSize;

  const _DocumentActionsSheet({
    required this.document,
    required this.formattedSize,
  });

  @override
  Widget build(BuildContext context) {
    return FocusScope(
      autofocus: true,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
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
              Row(
                children: [
                  const Icon(
                    Icons.picture_as_pdf_rounded,
                    color: Color(0xFFEF4444),
                    size: 28,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          document.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: AppTheme.textMain,
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          formattedSize,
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
              const SizedBox(height: 14),
              const Divider(color: AppTheme.borderSubtle),
              _ActionSheetTile(
                icon: Icons.menu_book_rounded,
                color: AppTheme.textMain,
                label: 'Open PDF Reader',
                onTap: () => Navigator.pop(context, 'read'),
              ),
              _ActionSheetTile(
                icon: Icons.auto_awesome,
                color: AppTheme.primary,
                label: 'AI Study Notes',
                onTap: () => Navigator.pop(context, 'notes'),
              ),
              _ActionSheetTile(
                icon: Icons.chat_bubble_outline_rounded,
                color: AppTheme.secondary,
                label: 'Chat with PDF',
                onTap: () => Navigator.pop(context, 'chat'),
              ),
              _ActionSheetTile(
                icon: Icons.quiz_outlined,
                color: const Color(0xFFFBBF24),
                label: 'AI Quiz',
                onTap: () => Navigator.pop(context, 'quiz'),
              ),
              _ActionSheetTile(
                icon: Icons.style_rounded,
                color: const Color(0xFF38BDA9),
                label: 'AI Flashcards',
                onTap: () => Navigator.pop(context, 'flashcards'),
              ),
              const Divider(color: AppTheme.borderSubtle),
              _ActionSheetTile(
                icon: Icons.delete_outline_rounded,
                color: Colors.redAccent,
                label: 'Delete PDF',
                onTap: () => Navigator.pop(context, 'delete'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ActionSheetTile extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String label;
  final VoidCallback onTap;

  const _ActionSheetTile({
    required this.icon,
    required this.color,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return ListTile(
      minTileHeight: 50,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      leading: Icon(icon, color: color, size: 22),
      title: Text(
        label,
        style: TextStyle(
          color: color == Colors.redAccent ? Colors.redAccent : AppTheme.textMain,
          fontWeight: FontWeight.w500,
        ),
      ),
      onTap: onTap,
    );
  }
}
