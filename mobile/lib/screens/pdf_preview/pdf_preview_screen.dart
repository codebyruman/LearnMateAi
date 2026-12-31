import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdfx/pdfx.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;

import '../../core/app_theme.dart';
import '../../services/document_storage_service.dart';
import '../ai_study_companion/ai_study_companion_screen.dart';
import '../chat_pdf/chat_pdf_screen.dart';
import '../flashcards_pdf/flashcards_pdf_screen.dart';
import '../quiz_pdf/quiz_pdf_screen.dart';

class PdfPreviewScreen extends StatefulWidget {
  final String filePath;
  final String fileName;
  final String documentId;
  final int initialPage;

  @visibleForTesting
  final Widget? viewerOverride;

  @visibleForTesting
  final int? initialTotalPagesOverride;

  const PdfPreviewScreen({
    super.key,
    required this.filePath,
    required this.fileName,
    required this.documentId,
    this.initialPage = 1,
    this.viewerOverride,
    this.initialTotalPagesOverride,
  });

  @override
  State<PdfPreviewScreen> createState() => _PdfPreviewScreenState();
}

class _PdfPreviewScreenState extends State<PdfPreviewScreen> {
  PdfControllerPinch? pdfController;

  int currentPage = 1;
  int totalPages = 0;
  double _zoomRatio = 1.0;

  // PDF search state
  String searchQuery = '';
  List<sf.MatchedItem> searchResults = [];
  bool isSearching = false;
  String? highlightedPdfPath;
  String? searchError;
  String? loadingError;

  // Bookmarks state
  List<int> bookmarkedPages = [];
  bool isLoadingBookmarks = true;

  // Redesigned reader chrome state
  bool _showSecondaryToolbar = false;
  bool _isFocusMode = false;

  @override
  void initState() {
    super.initState();

    final safeStartPage = widget.initialPage >= 1 ? widget.initialPage : 1;

    if (widget.viewerOverride == null) {
      debugPrint('PDF PATH: ${widget.filePath}');
      currentPage = safeStartPage;
      pdfController = PdfControllerPinch(
        document: PdfDocument.openFile(widget.filePath),
        initialPage: safeStartPage,
      );
    } else {
      totalPages = widget.initialTotalPagesOverride ?? 5;
      currentPage = totalPages > 0
          ? safeStartPage.clamp(1, totalPages)
          : safeStartPage;
    }

    loadBookmarks();
  }

  Future<void> loadBookmarks() async {
    try {
      final pages = await DocumentStorageService.getBookmarks(
        widget.documentId,
      );
      if (!mounted) return;
      setState(() {
        bookmarkedPages = pages;
        isLoadingBookmarks = false;
      });
    } catch (error) {
      debugPrint('Error loading bookmarks: $error');
      if (!mounted) return;
      setState(() => isLoadingBookmarks = false);
    }
  }

  Duration _motionDuration(BuildContext context, int milliseconds) {
    return MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : Duration(milliseconds: milliseconds);
  }

  void openStudyNotes() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => AiStudyCompanionScreen(
          documentId: widget.documentId,
          filePath: widget.filePath,
          fileName: widget.fileName,
        ),
      ),
    );
  }

  void openChatPdf() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => ChatPdfScreen(
          documentId: widget.documentId,
          filePath: widget.filePath,
          fileName: widget.fileName,
          onJumpToPage: (page) {
            if (!mounted) return;
            _goToPage(page);
          },
        ),
      ),
    );
  }

  void openQuizPdf() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => QuizPdfScreen(
          documentId: widget.documentId,
          filePath: widget.filePath,
          fileName: widget.fileName,
        ),
      ),
    );
  }

  void openFlashcardsPdf() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => FlashcardsPdfScreen(
          documentId: widget.documentId,
          filePath: widget.filePath,
          fileName: widget.fileName,
        ),
      ),
    );
  }

  Future<void> toggleCurrentBookmark() async {
    try {
      final isBookmarked = await DocumentStorageService.toggleBookmark(
        documentId: widget.documentId,
        pageNumber: currentPage,
      );

      if (!mounted) return;

      setState(() {
        if (isBookmarked) {
          if (!bookmarkedPages.contains(currentPage)) {
            bookmarkedPages.add(currentPage);
          }
        } else {
          bookmarkedPages.remove(currentPage);
        }
      });

      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 2),
            content: Text(
              isBookmarked
                  ? 'Page $currentPage bookmarked!'
                  : 'Bookmark removed!',
            ),
          ),
        );
    } catch (error) {
      debugPrint('Error updating bookmark: $error');
    }
  }

  Future<void> _goToPage(int page) async {
    if (page < 1 || (totalPages > 0 && page > totalPages)) return;
    final controller = pdfController;
    if (controller == null) {
      setState(() => currentPage = page);
      return;
    }

    final duration = _motionDuration(context, 350);
    if (duration == Duration.zero) {
      controller.jumpToPage(page);
    } else {
      await controller.animateToPage(
        pageNumber: page,
        duration: duration,
        curve: Curves.easeInOut,
      );
    }
  }

  Future<void> _previousPage() async {
    if (currentPage <= 1) return;
    final controller = pdfController;
    if (controller == null) {
      setState(() => currentPage--);
      return;
    }
    final duration = _motionDuration(context, 250);
    if (duration == Duration.zero) {
      controller.jumpToPage(currentPage - 1);
    } else {
      await controller.previousPage(
        curve: Curves.ease,
        duration: duration,
      );
    }
  }

  Future<void> _nextPage() async {
    if (totalPages > 0 && currentPage >= totalPages) return;
    final controller = pdfController;
    if (controller == null) {
      setState(() => currentPage++);
      return;
    }
    final duration = _motionDuration(context, 250);
    if (duration == Duration.zero) {
      controller.jumpToPage(currentPage + 1);
    } else {
      await controller.nextPage(
        curve: Curves.ease,
        duration: duration,
      );
    }
  }

  Future<void> _showGoToPageDialog() async {
    if (totalPages <= 1) return;
    final pickedPage = await showDialog<int>(
      context: context,
      builder: (_) => _GoToPageDialog(
        currentPage: currentPage,
        totalPages: totalPages,
      ),
    );
    if (pickedPage != null && mounted) {
      await _goToPage(pickedPage);
    }
  }

  Future<void> searchInPdf(String query) async {
    sf.PdfDocument? document;

    setState(() {
      isSearching = true;
      searchError = null;
    });

    try {
      final pdfBytes = await File(widget.filePath).readAsBytes();
      document = sf.PdfDocument(inputBytes: pdfBytes);

      final results = sf.PdfTextExtractor(document).findText([query]);

      for (final result in results) {
        final page = document.pages[result.pageIndex];
        page.graphics.save();
        page.graphics.setTransparency(0.4);
        page.graphics.drawRectangle(
          bounds: result.bounds,
          brush: sf.PdfBrushes.yellow,
        );
        page.graphics.restore();
      }

      if (!mounted) return;

      if (results.isNotEmpty) {
        final tempDirectory = await getTemporaryDirectory();
        document.fileStructure.incrementalUpdate = false;
        final highlightedBytes = await document.save();

        final highlightedFile = File(
          '${tempDirectory.path}/learnmate_highlighted_'
          '${DateTime.now().microsecondsSinceEpoch}.pdf',
        );

        await highlightedFile.writeAsBytes(highlightedBytes);

        if (!mounted) return;
        openPdfFile(highlightedFile.path, page: currentPage);
      } else if (highlightedPdfPath != null) {
        openPdfFile(widget.filePath, page: currentPage);
      }

      setState(() {
        searchResults = results;
        searchQuery = query;
        isSearching = false;
      });

      showSearchResults();
    } catch (e) {
      if (!mounted) return;

      setState(() {
        isSearching = false;
        searchError = e.toString();
      });

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Unable to highlight PDF: $e')),
      );
    } finally {
      document?.dispose();
    }
  }

  void _clearHighlights() {
    if (highlightedPdfPath != null) {
      openPdfFile(widget.filePath, page: currentPage);
    }
    setState(() {
      searchQuery = '';
      searchResults = [];
      searchError = null;
    });
  }

  Future<void> deleteTemporaryPdf(String? path) async {
    if (path == null) return;
    try {
      final file = File(path);
      if (file.existsSync()) {
        file.deleteSync();
        debugPrint('Temporary highlighted PDF deleted: $path');
      }
    } catch (e) {
      debugPrint('Temporary PDF cleanup failed: $e');
    }
  }

  void openPdfFile(String path, {int page = 1}) {
    final oldController = pdfController;
    final oldHighlightedPath = highlightedPdfPath;

    final newController = widget.viewerOverride == null
        ? PdfControllerPinch(
            document: PdfDocument.openFile(path),
            initialPage: page,
          )
        : null;

    setState(() {
      pdfController = newController;
    });

    highlightedPdfPath = path == widget.filePath ? null : path;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      oldController?.dispose();
      if (oldHighlightedPath != path) {
        deleteTemporaryPdf(oldHighlightedPath);
      }
    });
  }

  Future<void> showSearchDialog() async {
    final query = await showDialog<String>(
      context: context,
      builder: (_) => _SearchPdfDialog(initialQuery: searchQuery),
    );

    if (!mounted) return;
    if (query != null && query.trim().isNotEmpty) {
      await searchInPdf(query.trim());
    }
  }

  Future<void> showSearchResults() async {
    int? selectedPage;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      sheetAnimationStyle: reduceMotion ? AnimationStyle.noAnimation : null,
      builder: (sheetContext) {
        return FocusScope(
          autofocus: true,
          child: SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
              child: SizedBox(
                height: MediaQuery.sizeOf(sheetContext).height * 0.55,
                child: Column(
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
                    Text(
                      'Search results for "$searchQuery"',
                      style: const TextStyle(
                        color: AppTheme.textMain,
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${searchResults.length} matches found',
                      style: const TextStyle(color: AppTheme.textMuted),
                    ),
                    const SizedBox(height: 14),
                    if (searchResults.isEmpty)
                      const Expanded(
                        child: Center(
                          child: Text(
                            'No matching text found.',
                            style: TextStyle(color: AppTheme.textMuted),
                          ),
                        ),
                      )
                    else
                      Expanded(
                        child: ListView.separated(
                          itemCount: searchResults.length,
                          separatorBuilder: (_, _) =>
                              const Divider(color: AppTheme.borderSubtle),
                          itemBuilder: (context, index) {
                            final result = searchResults[index];
                            final pageNumber = result.pageIndex + 1;

                            return ListTile(
                              minTileHeight: 52,
                              leading: const Icon(
                                Icons.search_rounded,
                                color: AppTheme.primary,
                              ),
                              title: Text(
                                result.text,
                                style: const TextStyle(color: AppTheme.textMain),
                              ),
                              subtitle: Text(
                                'Page $pageNumber',
                                style: const TextStyle(
                                  color: AppTheme.textMuted,
                                ),
                              ),
                              trailing: const Icon(
                                Icons.arrow_forward_ios_rounded,
                                color: AppTheme.secondary,
                                size: 16,
                              ),
                              onTap: () {
                                selectedPage = pageNumber;
                                Navigator.pop(sheetContext);
                              },
                            );
                          },
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );

    if (!mounted || selectedPage == null) return;
    await _goToPage(selectedPage!);
  }

  Future<void> zoomIn() async {
    final controller = pdfController;
    final currentZoom = controller?.zoomRatio ?? _zoomRatio;
    if (currentZoom >= 5.0) return;

    final nextZoom = (currentZoom * 1.2).clamp(1.0, 5.0).toDouble();
    final scaleFactor = nextZoom / currentZoom;

    setState(() => _zoomRatio = nextZoom);

    if (controller == null) return;
    final matrix = controller.value.clone()
      ..scaleByDouble(scaleFactor, scaleFactor, scaleFactor, 1.0);
    await controller.goTo(
      destination: matrix,
      duration: _motionDuration(context, 200),
      curve: Curves.easeInOut,
    );
  }

  Future<void> zoomOut() async {
    final controller = pdfController;
    final currentZoom = controller?.zoomRatio ?? _zoomRatio;
    if (currentZoom <= 1.0) return;

    final nextZoom = (currentZoom / 1.2).clamp(1.0, 5.0).toDouble();
    final scaleFactor = nextZoom / currentZoom;

    setState(() => _zoomRatio = nextZoom);

    if (controller == null) return;
    final matrix = controller.value.clone()
      ..scaleByDouble(scaleFactor, scaleFactor, scaleFactor, 1.0);
    await controller.goTo(
      destination: matrix,
      duration: _motionDuration(context, 200),
      curve: Curves.easeInOut,
    );
  }

  Future<void> showBookmarks() async {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    int? selectedPage;

    await showModalBottomSheet<void>(
      context: context,
      sheetAnimationStyle: reduceMotion ? AnimationStyle.noAnimation : null,
      builder: (sheetContext) {
        final pages = List<int>.from(bookmarkedPages)..sort();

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
                  const Text(
                    'My Bookmarks',
                    style: TextStyle(
                      color: AppTheme.textMain,
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (pages.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 24),
                      child: Center(
                        child: Text(
                          'No bookmarks yet.',
                          style: TextStyle(color: AppTheme.textMuted),
                        ),
                      ),
                    )
                  else
                    Flexible(
                      child: ListView.separated(
                        shrinkWrap: true,
                        itemCount: pages.length,
                        separatorBuilder: (_, _) =>
                            const Divider(color: AppTheme.borderSubtle),
                        itemBuilder: (context, index) {
                          final page = pages[index];
                          return ListTile(
                            minTileHeight: 50,
                            leading: const Icon(
                              Icons.bookmark_rounded,
                              color: AppTheme.primary,
                            ),
                            title: Text(
                              'Page $page',
                              style: const TextStyle(color: AppTheme.textMain),
                            ),
                            trailing: const Icon(
                              Icons.chevron_right_rounded,
                              color: AppTheme.textMuted,
                            ),
                            onTap: () {
                              selectedPage = page;
                              Navigator.pop(sheetContext);
                            },
                          );
                        },
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );

    if (selectedPage != null && mounted) {
      await _goToPage(selectedPage!);
    }
  }

  @override
  void dispose() {
    final tempPath = highlightedPdfPath;
    pdfController?.dispose();
    deleteTemporaryPdf(tempPath);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final zoomDisplay = '${(_zoomRatio * 100).round()}%';

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowRight): _nextPage,
        const SingleActivator(LogicalKeyboardKey.pageDown): _nextPage,
        const SingleActivator(LogicalKeyboardKey.arrowLeft): _previousPage,
        const SingleActivator(LogicalKeyboardKey.pageUp): _previousPage,
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          backgroundColor: AppTheme.readerCanvas,
          appBar: _isFocusMode
              ? null
              : AppBar(
                  backgroundColor: AppTheme.surfaceElevated,
                  foregroundColor: AppTheme.textMain,
                  shape: const Border(
                    bottom: BorderSide(color: AppTheme.border, width: 1),
                  ),
                  title: Text(
                    widget.fileName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  actions: [
                    IconButton(
                      onPressed: isSearching ? null : showSearchDialog,
                      icon: const Icon(Icons.search_rounded),
                      tooltip: 'Search PDF',
                    ),
                    IconButton(
                      onPressed: () => setState(() => _isFocusMode = true),
                      icon: const Icon(Icons.fullscreen_rounded),
                      tooltip: 'Focus Reading Mode',
                    ),
                    Padding(
                      padding: const EdgeInsets.only(right: 2),
                      child: IconButton(
                        onPressed: openStudyNotes,
                        tooltip: 'AI Study Notes',
                        icon: Container(
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(
                            color: AppTheme.primarySoft,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Icon(
                            Icons.auto_awesome,
                            color: AppTheme.primary,
                            size: 18,
                          ),
                        ),
                      ),
                    ),
                    PopupMenuButton<String>(
                      tooltip: 'More AI Tools',
                      color: AppTheme.surfaceElevated,
                      icon: const Icon(Icons.more_vert_rounded),
                      onSelected: (action) {
                        if (action == 'chat') {
                          openChatPdf();
                        } else if (action == 'quiz') {
                          openQuizPdf();
                        } else if (action == 'flashcards') {
                          openFlashcardsPdf();
                        }
                      },
                      itemBuilder: (context) => const [
                        PopupMenuItem(
                          value: 'chat',
                          child: Row(
                            children: [
                              Icon(
                                Icons.chat_bubble_outline_rounded,
                                color: AppTheme.secondary,
                                size: 20,
                              ),
                              SizedBox(width: 10),
                              Text('Chat with PDF'),
                            ],
                          ),
                        ),
                        PopupMenuItem(
                          value: 'quiz',
                          child: Row(
                            children: [
                              Icon(
                                Icons.quiz_outlined,
                                color: AppTheme.warning,
                                size: 20,
                              ),
                              SizedBox(width: 10),
                              Text('AI Quiz'),
                            ],
                          ),
                        ),
                        PopupMenuItem(
                          value: 'flashcards',
                          child: Row(
                            children: [
                              Icon(
                                Icons.style_rounded,
                                color: AppTheme.success,
                                size: 20,
                              ),
                              SizedBox(width: 10),
                              Text('AI Flashcards'),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
          floatingActionButton: _isFocusMode
              ? FloatingActionButton.small(
                  tooltip: 'Exit Focus Mode',
                  backgroundColor: AppTheme.surfaceElevated,
                  foregroundColor: AppTheme.primary,
                  onPressed: () => setState(() => _isFocusMode = false),
                  child: const Icon(Icons.fullscreen_exit_rounded),
                )
              : null,
          body: DecoratedBox(
            decoration: const BoxDecoration(color: AppTheme.readerCanvas),
            child: Column(
              children: [
              if (isSearching) ...[
                const LinearProgressIndicator(
                  color: AppTheme.primary,
                  backgroundColor: AppTheme.peachTrack,
                ),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  color: AppTheme.pastelPeach,
                  child: const Text(
                    'Searching PDF and highlighting matches...',
                    style: TextStyle(color: AppTheme.textBody, fontSize: 12),
                  ),
                ),
              ] else if (highlightedPdfPath != null)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 6,
                  ),
                  decoration: const BoxDecoration(
                    color: AppTheme.pastelPeach,
                    border: Border(
                      bottom: BorderSide(color: AppTheme.pastelPeachBorder),
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.highlight_rounded,
                        size: 16,
                        color: AppTheme.warning,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Showing highlights for "$searchQuery"',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Color(0xFF9A3412),
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: _clearHighlights,
                        child: const Text('Clear Highlights'),
                      ),
                    ],
                  ),
                ),
              Expanded(
                child: Stack(
                  children: [
                    if (widget.viewerOverride != null)
                      widget.viewerOverride!
                    else if (pdfController != null)
                      PdfViewPinch(
                        key: ObjectKey(pdfController),
                        controller: pdfController!,
                        scrollDirection: Axis.vertical,
                        minScale: 1.0,
                        maxScale: 5.0,
                        onDocumentLoaded: (document) {
                          if (!mounted) return;
                          final pageCount = document.pagesCount;
                          final requested = currentPage;
                          final clamped = pageCount > 0
                              ? requested.clamp(1, pageCount)
                              : 1;
                          setState(() {
                            totalPages = pageCount;
                            currentPage = clamped;
                            loadingError = null;
                          });
                          if (pageCount > 0 && clamped != requested) {
                            pdfController?.jumpToPage(clamped);
                            ScaffoldMessenger.of(context)
                              ..hideCurrentSnackBar()
                              ..showSnackBar(
                                SnackBar(
                                  content: Text(
                                    'Cited page was out of range (1–$pageCount). Opened Page $clamped.',
                                  ),
                                ),
                              );
                          }
                        },
                        onPageChanged: (page) {
                          if (!mounted) return;
                          setState(() => currentPage = page);
                        },
                        onDocumentError: (error) {
                          debugPrint('PDF ERROR: $error');
                          if (!mounted) return;
                          setState(() => loadingError = error.toString());
                        },
                      ),
                    if (widget.viewerOverride == null &&
                        loadingError == null &&
                        totalPages == 0)
                      const Center(
                        child: CircularProgressIndicator(
                          color: AppTheme.primary,
                        ),
                      ),
                    if (loadingError != null)
                      Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.error_outline_rounded,
                                color: Colors.redAccent,
                                size: 55,
                              ),
                              const SizedBox(height: 15),
                              const Text(
                                'Unable to load PDF',
                                style: TextStyle(
                                  color: AppTheme.textMain,
                                  fontSize: 18,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              const SizedBox(height: 12),
                              Text(
                                loadingError!,
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  color: AppTheme.textMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              if (!_isFocusMode)
                SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: AppTheme.surfaceElevated,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: AppTheme.border),
                        boxShadow: [
                          BoxShadow(
                            color: AppTheme.textMain.withValues(alpha: 0.06),
                            blurRadius: 16,
                            offset: const Offset(0, 6),
                          ),
                        ],
                      ),
                      child: AnimatedSwitcher(
                        duration: reduceMotion
                            ? Duration.zero
                            : const Duration(milliseconds: 200),
                        child: _showSecondaryToolbar
                            ? _buildSecondaryToolbar(zoomDisplay)
                            : _buildPrimaryToolbar(),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          ),
        ),
      ),
    );
  }

  Widget _buildPrimaryToolbar() {
    final isBookmarked = bookmarkedPages.contains(currentPage);

    return Row(
      key: const ValueKey('primary_toolbar'),
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        IconButton(
          tooltip: 'Previous Page',
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          onPressed: currentPage > 1 ? _previousPage : null,
          icon: const Icon(
            Icons.arrow_back_ios_rounded,
            color: AppTheme.textMain,
            size: 20,
          ),
        ),
        Semantics(
          button: true,
          label: 'Page $currentPage of $totalPages. Jump to page',
          child: InkWell(
            onTap: _showGoToPageDialog,
            borderRadius: BorderRadius.circular(10),
            child: Container(
              constraints: const BoxConstraints(minHeight: 40),
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              decoration: BoxDecoration(
                color: AppTheme.surface,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: AppTheme.border),
              ),
              child: Text(
                'Page $currentPage of $totalPages',
                style: const TextStyle(
                  color: AppTheme.textMain,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
        ),
        IconButton(
          tooltip: 'Next Page',
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          onPressed:
              (totalPages == 0 || currentPage < totalPages) ? _nextPage : null,
          icon: const Icon(
            Icons.arrow_forward_ios_rounded,
            color: AppTheme.textMain,
            size: 20,
          ),
        ),
        IconButton(
          tooltip: isBookmarked ? 'Remove Bookmark' : 'Bookmark this page',
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          onPressed: isLoadingBookmarks ? null : toggleCurrentBookmark,
          icon: Icon(
            isBookmarked ? Icons.bookmark : Icons.bookmark_border,
            color: AppTheme.primary,
          ),
        ),
        IconButton(
          tooltip: 'Zoom & Bookmarks',
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          onPressed: () => setState(() => _showSecondaryToolbar = true),
          icon: const Icon(
            Icons.tune_rounded,
            color: AppTheme.secondary,
          ),
        ),
      ],
    );
  }

  Widget _buildSecondaryToolbar(String zoomDisplay) {
    return Row(
      key: const ValueKey('secondary_toolbar'),
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        IconButton(
          tooltip: 'Back to Page Controls',
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          onPressed: () => setState(() => _showSecondaryToolbar = false),
          icon: const Icon(
            Icons.arrow_back_rounded,
            color: AppTheme.textMain,
          ),
        ),
        IconButton(
          tooltip: 'Zoom Out',
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          onPressed: zoomOut,
          icon: const Icon(
            Icons.remove_circle_outline,
            color: AppTheme.secondary,
            size: 24,
          ),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
          decoration: BoxDecoration(
            color: AppTheme.surface,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: AppTheme.border),
          ),
          child: Text(
            zoomDisplay,
            style: const TextStyle(
              color: AppTheme.textMain,
              fontSize: 13,
              fontWeight: FontWeight.w600,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ),
        IconButton(
          tooltip: 'Zoom In',
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          onPressed: zoomIn,
          icon: const Icon(
            Icons.add_circle_outline,
            color: AppTheme.primary,
            size: 24,
          ),
        ),
        IconButton(
          tooltip: 'View Bookmarks',
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          onPressed: showBookmarks,
          icon: const Icon(
            Icons.bookmarks_outlined,
            color: AppTheme.secondary,
            size: 24,
          ),
        ),
      ],
    );
  }
}

class _SearchPdfDialog extends StatefulWidget {
  final String initialQuery;

  const _SearchPdfDialog({required this.initialQuery});

  @override
  State<_SearchPdfDialog> createState() => _SearchPdfDialogState();
}

class _SearchPdfDialogState extends State<_SearchPdfDialog> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.initialQuery);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Search PDF'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        style: const TextStyle(color: AppTheme.textMain),
        decoration: const InputDecoration(hintText: 'Enter a word or phrase'),
        onSubmitted: (value) => Navigator.of(context).pop(value),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          onPressed: () => Navigator.of(context).pop(_controller.text),
          child: const Text('Search'),
        ),
      ],
    );
  }
}

class _GoToPageDialog extends StatefulWidget {
  final int currentPage;
  final int totalPages;

  const _GoToPageDialog({
    required this.currentPage,
    required this.totalPages,
  });

  @override
  State<_GoToPageDialog> createState() => _GoToPageDialogState();
}

class _GoToPageDialogState extends State<_GoToPageDialog> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.currentPage.toString());
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final parsed = int.tryParse(_controller.text.trim());
    if (parsed == null || parsed < 1 || parsed > widget.totalPages) {
      setState(
        () => _error = 'Enter a page between 1 and ${widget.totalPages}.',
      );
      return;
    }
    Navigator.of(context).pop(parsed);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Go to Page'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        keyboardType: TextInputType.number,
        style: const TextStyle(color: AppTheme.textMain),
        decoration: InputDecoration(
          labelText: 'Page (1 - ${widget.totalPages})',
          errorText: _error,
        ),
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          onPressed: _submit,
          child: const Text('Go'),
        ),
      ],
    );
  }
}
