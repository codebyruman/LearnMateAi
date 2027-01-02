import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import '../../services/cloud_sync_service.dart';
import '../../services/document_storage_service.dart';
import '../../services/pdf_service.dart';
import '../../services/study_history_service.dart';
import '../../services/study_notes_storage_service.dart';
import '../../widgets/lm_components.dart';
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
  Map<String, int> _bookmarkCounts = {};
  Set<String> _docsWithNotes = {};
  String _searchQuery = '';
  int _selectedFilterIndex = 0; // 0 = All PDFs, 1 = Bookmarked
  bool isLoading = true;
  bool isUploading = false;
  bool _isOpeningSheet = false;
  String? _loadError;

  @override
  void initState() {
    super.initState();
    DocumentStorageService.documentsVersion.addListener(loadDocuments);
    StudyHistoryService.changeVersion.addListener(loadDocuments);
    loadDocuments();
  }

  @override
  void dispose() {
    DocumentStorageService.documentsVersion.removeListener(loadDocuments);
    StudyHistoryService.changeVersion.removeListener(loadDocuments);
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
      final noteDocIds = <String>{};
      final counts = <String, int>{};
      for (final doc in documents) {
        final bookmarks = await DocumentStorageService.getBookmarks(doc.id);
        counts[doc.id] = bookmarks.length;
        final note = await StudyNotesStorageService.getNoteForDocument(doc.id);
        if (note != null) {
          noteDocIds.add(doc.id);
        }
      }

      if (!mounted) return;
      setState(() {
        selectedFiles = documents;
        _bookmarkCounts = counts;
        _docsWithNotes = noteDocIds;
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
    String? firstFailureMessage;

    for (final file in files) {
      try {
        final filePath = file.path;
        if (filePath == null) {
          failedCount++;
          firstFailureMessage ??= 'Selected file path is unavailable.';
          continue;
        }

        await widget.savePdf(
          sourcePath: filePath,
          originalName: file.name,
        );
        savedCount++;
      } catch (error) {
        debugPrint('PDF SAVE ERROR (${error.runtimeType})');
        failedCount++;
        firstFailureMessage ??= error.toString();
      }
    }

    if (!mounted) return;
    await loadDocuments();
    if (!mounted) return;

    setState(() => isUploading = false);

    final statusMessage = failedCount == 0
        ? '$savedCount PDF(s) saved successfully!'
        : (savedCount == 0 && firstFailureMessage != null
            ? firstFailureMessage
            : '$savedCount saved, $failedCount failed.');

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(statusMessage)),
    );
  }

  Future<void> confirmAndRemoveDocument(SavedDocument document) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: Text('Delete "${document.name}"?'),
          content: const Text(
            'This permanently deletes the PDF along with its saved bookmarks, study notes, chat history, quizzes, and flashcards.',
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
                style: TextStyle(color: AppTheme.danger),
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
      final remoteDeleted =
          await DocumentStorageService.deleteDocument(document.id);
      if (!mounted) return;

      setState(() {
        selectedFiles.removeWhere((item) => item.id == document.id);
        _bookmarkCounts.remove(document.id);
        _docsWithNotes.remove(document.id);
      });

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            remoteDeleted
                ? '${document.name} deleted successfully.'
                : '${document.name} removed locally; backend RAG index cleanup queued for next connection.',
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Unable to delete PDF: $error')),
      );
    }
  }

  Future<void> _openWithLocalCheck(
    SavedDocument document,
    void Function(SavedDocument readyDoc) onReady,
  ) async {
    if (document.isLocallyCached) {
      onReady(document);
      return;
    }

    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(content: Text('Downloading PDF from cloud storage...')),
      );
    try {
      await DocumentStorageService.ensureLocalPdfAvailable(document);
      if (!mounted) return;
      onReady(document);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text('Could not download PDF: $error')),
        );
    }
  }

  void openDocument(SavedDocument document) {
    _openWithLocalCheck(document, (readyDoc) {
      StudyHistoryService.logActivity(
        documentId: readyDoc.id,
        documentTitle: readyDoc.name,
        activityType: 'read',
        detail: 'Opened PDF',
      );
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (context) => PdfPreviewScreen(
            filePath: readyDoc.path,
            fileName: readyDoc.name,
            documentId: readyDoc.id,
          ),
        ),
      );
    });
  }

  void openStudyNotes(SavedDocument document) {
    _openWithLocalCheck(document, (readyDoc) {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (context) => AiStudyCompanionScreen(
            documentId: readyDoc.id,
            filePath: readyDoc.path,
            fileName: readyDoc.name,
          ),
        ),
      );
    });
  }

  void openChatPdf(SavedDocument document) {
    _openWithLocalCheck(document, (readyDoc) {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (context) => ChatPdfScreen(
            documentId: readyDoc.id,
            filePath: readyDoc.path,
            fileName: readyDoc.name,
          ),
        ),
      );
    });
  }

  void openQuizPdf(SavedDocument document) {
    _openWithLocalCheck(document, (readyDoc) {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (context) => QuizPdfScreen(
            documentId: readyDoc.id,
            filePath: readyDoc.path,
            fileName: readyDoc.name,
          ),
        ),
      );
    });
  }

  void openFlashcardsPdf(SavedDocument document) {
    _openWithLocalCheck(document, (readyDoc) {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (context) => FlashcardsPdfScreen(
            documentId: readyDoc.id,
            filePath: readyDoc.path,
            fileName: readyDoc.name,
          ),
        ),
      );
    });
  }

  Future<void> _handleManualRefresh() async {
    if (CloudSyncService.instance.isCloudSyncEnabled) {
      await CloudSyncService.instance.syncNow(force: true);
    }
    await loadDocuments();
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

  String _padTwo(int value) => value.toString().padLeft(2, '0');

  @override
  Widget build(BuildContext context) {
    final totalBytes = selectedFiles.fold<int>(0, (sum, d) => sum + d.size);
    final notesReadyCount = selectedFiles
        .where((doc) => _docsWithNotes.contains(doc.id))
        .length;

    final filteredFiles = selectedFiles.where((doc) {
      if (_selectedFilterIndex == 1 && (_bookmarkCounts[doc.id] ?? 0) == 0) {
        return false;
      }
      if (_searchQuery.isNotEmpty &&
          !doc.name.toLowerCase().contains(_searchQuery.toLowerCase())) {
        return false;
      }
      return true;
    }).toList();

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
                  children: [
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          LmTwoToneTitle(leading: 'My ', accent: 'Library'),
                          SizedBox(height: 4),
                          Text(
                            'Manage your PDFs, bookmarks & AI notes',
                            style: TextStyle(
                              fontSize: 13.5,
                              color: AppTheme.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    ElevatedButton.icon(
                      onPressed: isUploading ? null : uploadDocument,
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: const Text('Add PDF'),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: LmStatTile(
                        value: _padTwo(selectedFiles.length),
                        label:
                            '${selectedFiles.length} ${selectedFiles.length == 1 ? 'Document' : 'Documents'}',
                        badgeColor: AppTheme.pastelSkyBorder,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: LmStatTile(
                        value: _padTwo(notesReadyCount),
                        label: selectedFiles.isEmpty
                            ? 'Notes Ready'
                            : 'Notes · ${_formatBytes(totalBytes)}',
                        badgeColor: AppTheme.pastelAmberBorder,
                      ),
                    ),
                  ],
                ),
                if (isUploading) ...[
                  const SizedBox(height: 12),
                  const LinearProgressIndicator(
                    color: AppTheme.primary,
                    backgroundColor: AppTheme.peachTrack,
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Saving selected PDFs...',
                    style: TextStyle(color: AppTheme.textMuted, fontSize: 12),
                  ),
                ],
                if (selectedFiles.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  LmSegmentedPill(
                    firstLabel: 'All PDFs',
                    secondLabel: 'Bookmarked',
                    selectedIndex: _selectedFilterIndex,
                    onChanged: (idx) =>
                        setState(() => _selectedFilterIndex = idx),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _searchController,
                    onChanged: (value) =>
                        setState(() => _searchQuery = value.trim()),
                    style: const TextStyle(
                      color: AppTheme.textMain,
                      fontSize: 14,
                    ),
                    decoration: InputDecoration(
                      hintText: 'Filter your PDFs...',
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
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Your Documents',
                      style: TextStyle(
                        color: AppTheme.textMain,
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (selectedFiles.isNotEmpty)
                      const Text(
                        'Tap ⋮ for AI tools',
                        style: TextStyle(
                          color: AppTheme.textSubtle,
                          fontSize: 11.5,
                        ),
                      ),
                  ],
                ),
                ValueListenableBuilder<CloudSyncState>(
                  valueListenable: CloudSyncService.instance.stateListenable,
                  builder: (context, syncState, _) {
                    if (syncState.status == CloudSyncStatus.offline ||
                        syncState.status == CloudSyncStatus.idle) {
                      return const SizedBox.shrink();
                    }
                    final isErr = syncState.status == CloudSyncStatus.error ||
                        syncState.status == CloudSyncStatus.partialError;
                    final label = syncState.isSyncing
                        ? 'Syncing cloud library...'
                        : isErr
                            ? (syncState.errorMessage ?? 'Sync incomplete')
                            : 'Cloud library synced';
                    return Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Row(
                        children: [
                          if (syncState.isSyncing)
                            const SizedBox(
                              width: 12,
                              height: 12,
                              child: CircularProgressIndicator(
                                strokeWidth: 1.8,
                                color: AppTheme.primary,
                              ),
                            )
                          else
                            Icon(
                              isErr
                                  ? Icons.cloud_off_rounded
                                  : Icons.cloud_done_rounded,
                              size: 14,
                              color: isErr ? AppTheme.danger : AppTheme.success,
                            ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                color: isErr
                                    ? AppTheme.danger
                                    : AppTheme.textMuted,
                              ),
                            ),
                          ),
                          if (isErr)
                            TextButton(
                              onPressed: _handleManualRefresh,
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                ),
                                minimumSize: const Size(0, 28),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              child: const Text(
                                'Retry',
                                style: TextStyle(fontSize: 11.5),
                              ),
                            ),
                        ],
                      ),
                    );
                  },
                ),
                const SizedBox(height: 10),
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
      return LmErrorState(
        title: 'Unable to Load Documents',
        message: _loadError!,
        onRetry: loadDocuments,
      );
    }

    if (selectedFiles.isEmpty) {
      return LmEmptyState(
        icon: Icons.picture_as_pdf_rounded,
        title: 'No Documents Yet',
        message: 'Upload your study PDFs to read and unlock AI study tools.',
        actionLabel: isUploading ? 'Saving PDFs...' : 'Upload PDF',
        onAction: isUploading ? null : uploadDocument,
      );
    }

    if (filteredFiles.isEmpty) {
      return LmEmptyState(
        icon: _selectedFilterIndex == 1
            ? Icons.bookmark_border_rounded
            : Icons.search_off_rounded,
        title: _selectedFilterIndex == 1
            ? 'No Bookmarked PDFs'
            : 'No matching PDFs found.',
        message: _selectedFilterIndex == 1
            ? 'Bookmark pages while reading a PDF to see them here.'
            : 'Try clearing your search query or switching tabs.',
        accentColor: AppTheme.secondary,
        surfaceColor: AppTheme.pastelSky,
      );
    }

    return RefreshIndicator(
      onRefresh: _handleManualRefresh,
      child: ListView.separated(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(bottom: 24),
        itemCount: filteredFiles.length,
        separatorBuilder: (_, _) => const SizedBox(height: 10),
        itemBuilder: (context, index) {
          final document = filteredFiles[index];
          final bookmarkCount = _bookmarkCounts[document.id] ?? 0;
          final hasNotes = _docsWithNotes.contains(document.id);
          return _LibraryDocumentCard(
            document: document,
            sizeLabel: _formatBytes(document.size),
            bookmarkCount: bookmarkCount,
            hasNotes: hasNotes,
            onOpen: () => openDocument(document),
            onOpenNotes: () => openStudyNotes(document),
            onOpenActions: () => _openDocumentActions(document),
          );
        },
      ),
    );
  }
}

class _LibraryDocumentCard extends StatefulWidget {
  final SavedDocument document;
  final String sizeLabel;
  final int bookmarkCount;
  final bool hasNotes;
  final VoidCallback onOpen;
  final VoidCallback onOpenNotes;
  final VoidCallback onOpenActions;

  const _LibraryDocumentCard({
    required this.document,
    required this.sizeLabel,
    required this.bookmarkCount,
    required this.hasNotes,
    required this.onOpen,
    required this.onOpenNotes,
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
    final Color cardFill;
    final Color cardBorder;
    final Color tagBg;
    final Color tagFg;
    final String tagLabel;

    if (widget.hasNotes) {
      cardFill = AppTheme.pastelMint;
      cardBorder = AppTheme.pastelMintBorder;
      tagBg = AppTheme.pastelMintBorder;
      tagFg = const Color(0xFF065F46);
      tagLabel = 'AI Notes';
    } else if (widget.bookmarkCount > 0) {
      cardFill = AppTheme.pastelLavender;
      cardBorder = AppTheme.pastelLavenderBorder;
      tagBg = AppTheme.pastelLavenderBorder;
      tagFg = const Color(0xFF5B21B6);
      tagLabel = 'Bookmarked';
    } else {
      cardFill = AppTheme.pastelSky;
      cardBorder = AppTheme.pastelSkyBorder;
      tagBg = AppTheme.pastelSkyBorder;
      tagFg = const Color(0xFF1E40AF);
      tagLabel = 'PDF Study';
    }

    return AnimatedScale(
      scale: (_isPressed && !reduceMotion) ? 0.985 : 1.0,
      duration: reduceMotion ? Duration.zero : const Duration(milliseconds: 120),
      curve: Curves.easeOut,
      child: Material(
        color: cardFill,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: _isFocused ? AppTheme.secondary : cardBorder,
              width: _isFocused ? 2.0 : 1.0,
            ),
          ),
          child: Semantics(
            button: true,
            label:
                'Open ${widget.document.name}, ${widget.sizeLabel}. Long press for actions',
            child: InkWell(
              onTap: widget.onOpen,
              onLongPress: widget.onOpenActions,
              onHighlightChanged: (value) {
                if (_isPressed != value) setState(() => _isPressed = value);
              },
              onFocusChange: (value) {
                if (_isFocused != value) setState(() => _isFocused = value);
              },
              borderRadius: BorderRadius.circular(20),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: tagBg,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            tagLabel,
                            style: TextStyle(
                              color: tagFg,
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        if (widget.hasNotes)
                          const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.check_circle_rounded,
                                color: AppTheme.success,
                                size: 14,
                              ),
                              SizedBox(width: 4),
                              Text(
                                'Notes Ready',
                                style: TextStyle(
                                  color: AppTheme.success,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          )
                        else
                          const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.auto_awesome_outlined,
                                color: AppTheme.primary,
                                size: 14,
                              ),
                              SizedBox(width: 4),
                              Text(
                                'Ready for AI',
                                style: TextStyle(
                                  color: AppTheme.primary,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        const Spacer(),
                        IconButton(
                          tooltip: 'More actions for ${widget.document.name}',
                          onPressed: widget.onOpenActions,
                          constraints: const BoxConstraints(
                            minWidth: 48,
                            minHeight: 48,
                          ),
                          icon: const Icon(
                            Icons.more_vert_rounded,
                            color: AppTheme.textMuted,
                            size: 20,
                          ),
                        ),
                      ],
                    ),
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: Text(
                        widget.document.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: AppTheme.textMain,
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: Row(
                        children: [
                          Text(
                            widget.bookmarkCount > 0
                                ? '${widget.sizeLabel} · ${widget.bookmarkCount} bookmark${widget.bookmarkCount == 1 ? '' : 's'}'
                                : widget.sizeLabel,
                            style: const TextStyle(
                              color: AppTheme.textMuted,
                              fontSize: 12,
                            ),
                          ),
                          const Spacer(),
                          InkWell(
                            onTap: widget.hasNotes
                                ? widget.onOpenNotes
                                : widget.onOpen,
                            borderRadius: BorderRadius.circular(999),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 6,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(color: AppTheme.border),
                              ),
                              child: Text(
                                widget.hasNotes ? 'View Notes' : 'Open PDF',
                                style: const TextStyle(
                                  color: AppTheme.textMain,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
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
                    color: AppTheme.borderStrong,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  const Icon(
                    Icons.picture_as_pdf_rounded,
                    color: AppTheme.danger,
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
                            fontWeight: FontWeight.w700,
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
              const Divider(color: AppTheme.border),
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
                color: AppTheme.warning,
                label: 'AI Quiz',
                onTap: () => Navigator.pop(context, 'quiz'),
              ),
              _ActionSheetTile(
                icon: Icons.style_rounded,
                color: AppTheme.success,
                label: 'AI Flashcards',
                onTap: () => Navigator.pop(context, 'flashcards'),
              ),
              const Divider(color: AppTheme.border),
              _ActionSheetTile(
                icon: Icons.delete_outline_rounded,
                color: AppTheme.danger,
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
          color: color == AppTheme.danger ? AppTheme.danger : AppTheme.textMain,
          fontWeight: FontWeight.w500,
        ),
      ),
      onTap: onTap,
    );
  }
}
