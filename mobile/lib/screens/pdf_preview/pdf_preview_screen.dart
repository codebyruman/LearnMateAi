
import 'dart:io';
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;
import 'package:flutter/material.dart';
import 'package:pdfx/pdfx.dart';
import '../../services/document_storage_service.dart';
import 'package:path_provider/path_provider.dart';
import '../chat_pdf/chat_pdf_screen.dart';
import '../flashcards_pdf/flashcards_pdf_screen.dart';
import '../quiz_pdf/quiz_pdf_screen.dart';
import '../study_notes/study_notes_screen.dart';

class PdfPreviewScreen extends StatefulWidget {
  final String filePath;
  final String fileName;
  final String documentId;

  const PdfPreviewScreen({
    super.key,
    required this.filePath,
    required this.fileName,
    required this.documentId,
  });

  @override
  State<PdfPreviewScreen> createState() =>
      _PdfPreviewScreenState();
}

class _PdfPreviewScreenState extends State<PdfPreviewScreen> {
  late PdfControllerPinch pdfController;

  int currentPage = 1;
  int totalPages = 0;
  // PDF search state
  String searchQuery = '';

  List<sf.MatchedItem> searchResults = [];

  bool isSearching = false;
  String? highlightedPdfPath;

  String? searchError;
  String? loadingError;
  List<int> bookmarkedPages = [];
  bool isLoadingBookmarks = true;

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

      setState(() {
        isLoadingBookmarks = false;
      });
    }
  }

  void openStudyNotes() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => StudyNotesScreen(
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



// TOGGLE PERMANENT BOOKMARK
  Future<void> toggleCurrentBookmark() async {
    try {
      final isBookmarked =
      await DocumentStorageService.toggleBookmark(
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

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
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

// SEARCH INSIDE PDF

  Future<void> searchInPdf(String query) async {
    sf.PdfDocument? document;

    setState(() {
      isSearching = true;
      searchError = null;
    });

    try {
      // Always read the original PDF, so old highlights don't accumulate.
      final pdfBytes = await File(widget.filePath).readAsBytes();

      document = sf.PdfDocument(inputBytes: pdfBytes);

      // Find every occurrence of the searched text.
      final results =
      sf.PdfTextExtractor(document).findText([query]);

      // Draw a yellow highlight over every matching occurrence.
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

      // Create a temporary highlighted PDF only when matches exist.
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

        openPdfFile(
          highlightedFile.path,
          page: currentPage,
        );
      } else if (highlightedPdfPath != null) {
        // Return to the original PDF if the new search has no matches.

        openPdfFile(
          widget.filePath,
          page: currentPage,
        );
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
        SnackBar(
          content: Text('Unable to highlight PDF: $e'),
        ),
      );
    } finally {
      document?.dispose();
    }
  }


  Future<void> deleteTemporaryPdf(String? path) async {
    if (path == null) return;

    try {
      final file = File(path);

      if (await file.exists()) {
        await file.delete();
        debugPrint('Temporary highlighted PDF deleted: $path');
      }
    } catch (e) {
      debugPrint('Temporary PDF cleanup failed: $e');
    }
  }



  void openPdfFile(String path, {int page = 1}) {
    // Remember the old controller and temporary PDF.
    final oldController = pdfController;
    final oldHighlightedPath = highlightedPdfPath;

    // Create a controller for the new PDF.
    final newController = PdfControllerPinch(
      document: PdfDocument.openFile(path),
      initialPage: page,
    );

    // Update the viewer.
    setState(() {
      pdfController = newController;
    });

    // Remember the newly opened highlighted PDF, if any.
    highlightedPdfPath =
    path == widget.filePath ? null : path;

    // Dispose of the old controller before deleting its file.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      oldController.dispose();

      if (oldHighlightedPath != path) {
        deleteTemporaryPdf(oldHighlightedPath);
      }
    });
  }



// SEARCH INPUT DIALOG

  Future<void> showSearchDialog() async {
    final controller = TextEditingController();

    try {
      final query = await showDialog<String>(
        context: context,
        builder: (dialogContext) {
          return AlertDialog(
            title: const Text('Search PDF'),
            content: TextField(
              controller: controller,
              autofocus: true,
              decoration: const InputDecoration(
                hintText: 'Enter a word or phrase',
              ),
              onSubmitted: (value) {
                Navigator.of(dialogContext).pop(value);
              },
            ),
            actions: [
              TextButton(
                onPressed: () {
                  Navigator.of(dialogContext).pop();
                },
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                onPressed: () {
                  Navigator.of(dialogContext).pop(controller.text);
                },
                child: const Text('Search'),
              ),
            ],
          );
        },
      );

      if (!mounted) return;

      if (query != null && query.trim().isNotEmpty) {
        await searchInPdf(query.trim());
      }
    } finally {
      controller.dispose();
    }
  }


  Future<void> showSearchResults() async {
    int? selectedPage;

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF151827),
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(20),
        ),
      ),
      builder: (sheetContext) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: SizedBox(
              height: MediaQuery.of(sheetContext).size.height * 0.55,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Search results for "$searchQuery"',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),

                  const SizedBox(height: 8),

                  Text(
                    '${searchResults.length} matches found',
                    style: const TextStyle(
                      color: Color(0xFF94A3B8),
                    ),
                  ),

                  const SizedBox(height: 16),

                  if (searchResults.isEmpty)
                    const Expanded(
                      child: Center(
                        child: Text(
                          'No matching text found.',
                          style: TextStyle(
                            color: Color(0xFF94A3B8),
                          ),
                        ),
                      ),
                    )
                  else
                    Expanded(
                      child: ListView.separated(
                        itemCount: searchResults.length,
                        separatorBuilder: (context, index) =>
                        const Divider(
                          color: Color(0xFF252A3D),
                        ),
                        itemBuilder: (context, index) {
                          final result = searchResults[index];
                          final pageNumber = result.pageIndex + 1;

                          return ListTile(
                            leading: const Icon(
                              Icons.search_rounded,
                              color: Color(0xFF8B5CF6),
                            ),
                            title: Text(
                              result.text,
                              style: const TextStyle(
                                color: Colors.white,
                              ),
                            ),
                            subtitle: Text(
                              'Page $pageNumber',
                              style: const TextStyle(
                                color: Color(0xFF94A3B8),
                              ),
                            ),
                            trailing: const Icon(
                              Icons.arrow_forward_ios_rounded,
                              color: Color(0xFF38BDF8),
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
        );
      },
    );

    // Navigate only after the bottom sheet has closed.
    if (!mounted || selectedPage == null) return;

    await pdfController.animateToPage(
      pageNumber: selectedPage!,
      duration: const Duration(milliseconds: 400),
      curve: Curves.easeInOut,
    );
  }


  // INITIALIZE PDF
  @override
  void initState() {
    super.initState();

    debugPrint('PDF PATH: ${widget.filePath}');

    pdfController = PdfControllerPinch(
      document: PdfDocument.openFile(widget.filePath),
    );

    loadBookmarks();
  }


  // ZOOM IN
  Future<void> zoomIn() async {
    final currentZoom = pdfController.zoomRatio;

    if (currentZoom >= 5.0) return;

    final nextZoom =
    (currentZoom * 1.2).clamp(1.0, 5.0).toDouble();

    final scaleFactor = nextZoom / currentZoom;

    await pdfController.goTo(
      destination: pdfController.value.clone()
        ..scale(scaleFactor),
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeInOut,
    );
  }




  // ZOOM OUT
  Future<void> zoomOut() async {
    final currentZoom = pdfController.zoomRatio;

    if (currentZoom <= 1.0) return;

    final nextZoom =
    (currentZoom / 1.2).clamp(1.0, 5.0).toDouble();

    final scaleFactor = nextZoom / currentZoom;

    await pdfController.goTo(
      destination: pdfController.value.clone()
        ..scale(scaleFactor),
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeInOut,
    );
  }

  void showBookmarks() {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF151827),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(20),
        ),
      ),
      builder: (context) {
        final pages = List<int>.from(bookmarkedPages)..sort();

        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'My Bookmarks',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 16),

                if (pages.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 24),
                    child: Center(
                      child: Text(
                        'No bookmarks yet.',
                        style: TextStyle(
                          color: Color(0xFF94A3B8),
                        ),
                      ),
                    ),
                  )
                else
                  Flexible(
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: pages.length,
                      separatorBuilder: (context, index) =>
                      const Divider(color: Color(0xFF252A3D)),
                      itemBuilder: (context, index) {
                        final page = pages[index];

                        return ListTile(
                          leading: const Icon(
                            Icons.bookmark_rounded,
                            color: Color(0xFF8B5CF6),
                          ),
                          title: Text(
                            'Page $page',
                            style: const TextStyle(
                              color: Colors.white,
                            ),
                          ),
                          trailing: const Icon(
                            Icons.chevron_right_rounded,
                            color: Color(0xFF94A3B8),
                          ),
                          onTap: () async {
                            Navigator.pop(context);

                            await pdfController.animateToPage(
                              pageNumber: page,
                              duration: const Duration(milliseconds: 400),
                              curve: Curves.easeInOut,
                            );
                          },
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  // DISPOSE CONTROLLER
  @override
  void dispose() {
    // Remember the active temporary PDF.
    final tempPath = highlightedPdfPath;

    // Dispose of the PDF viewer controller.
    pdfController.dispose();

    // Delete the temporary highlighted PDF.
    deleteTemporaryPdf(tempPath);

    super.dispose();
  }

  // BUILD SCREEN
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0B0D17),

      // APP BAR
      appBar: AppBar(
        backgroundColor: const Color(0xFF151827),
        foregroundColor: Colors.white,
        title: Text(
          widget.fileName,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 16),
        ),

        actions: [
          IconButton(
            onPressed: showSearchDialog,
            icon: const Icon(Icons.search),
            tooltip: 'Search PDF',
          ),

          IconButton(
            onPressed: openStudyNotes,
            tooltip: 'AI Study Notes',
            icon: const Icon(
              Icons.auto_awesome,
              color: Color(0xFF8B5CF6),
            ),
          ),

          PopupMenuButton<String>(
            tooltip: 'More AI Tools',
            color: const Color(0xFF151827),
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
                      color: Color(0xFF38BDF8),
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
                      color: Color(0xFFFBBF24),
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
                      color: Color(0xFF38BDF8),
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

      body: Column(
        children: [
          // PDF VIEWER
          Expanded(
            child: Stack(
              children: [
                PdfViewPinch(
                  key: ObjectKey(pdfController),
                  controller: pdfController,
                  scrollDirection: Axis.vertical,
                  minScale: 1.0,
                  maxScale: 5.0,

                  // DOCUMENT LOADED
                  onDocumentLoaded: (document) {
                    if (!mounted) return;

                    setState(() {
                      totalPages = document.pagesCount;
                      loadingError = null;
                    });

                    debugPrint(
                      'PDF LOADED: ${document.pagesCount} pages',
                    );
                  },

                  // PAGE CHANGED
                  onPageChanged: (page) {
                    if (!mounted) return;

                    setState(() {
                      currentPage = page;
                    });
                  },

                  // DOCUMENT ERROR
                  onDocumentError: (error) {
                    debugPrint('PDF ERROR: $error');

                    if (!mounted) return;

                    setState(() {
                      loadingError = error.toString();
                    });
                  },
                ),

                // LOADING INDICATOR
                if (loadingError == null && totalPages == 0)
                  const Center(
                    child: CircularProgressIndicator(
                      color: Color(0xFF8B5CF6),
                    ),
                  ),

                // ERROR MESSAGE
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
                              color: Colors.white,
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                            ),
                          ),

                          const SizedBox(height: 12),

                          Text(
                            loadingError!,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: Color(0xFF94A3B8),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),

          // BOTTOM READING TOOLBAR
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 10,
            ),

            decoration: const BoxDecoration(
              color: Color(0xFF151827),
              border: Border(
                top: BorderSide(
                  color: Color(0xFF252A3D),
                  width: 1,
                ),
              ),
            ),

            child: SafeArea(
              top: false,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  // PREVIOUS PAGE
                  IconButton(
                    tooltip: 'Previous Page',
                    onPressed: currentPage > 1
                        ? () {
                      pdfController.previousPage(
                        curve: Curves.ease,
                        duration: const Duration(
                          milliseconds: 250,
                        ),
                      );
                    }
                        : null,
                    icon: const Icon(
                      Icons.arrow_back_ios_rounded,
                      color: Colors.white,
                      size: 20,
                    ),
                  ),

                  // PAGE COUNTER
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0B0D17),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      'Page $currentPage of $totalPages',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),

                  // NEXT PAGE
                  IconButton(
                    tooltip: 'Next Page',
                    onPressed: currentPage < totalPages
                        ? () {
                      pdfController.nextPage(
                        curve: Curves.ease,
                        duration: const Duration(
                          milliseconds: 250,
                        ),
                      );
                    }
                        : null,
                    icon: const Icon(
                      Icons.arrow_forward_ios_rounded,
                      color: Colors.white,
                      size: 20,
                    ),
                  ),

                  // ZOOM OUT
                  IconButton(
                    tooltip: 'Zoom Out',
                    onPressed: zoomOut,
                    icon: const Icon(
                      Icons.remove_circle_outline,
                      color: Color(0xFF38BDF8),
                      size: 24,
                    ),
                  ),

                  // ZOOM IN
                  IconButton(
                    tooltip: 'Zoom In',
                    onPressed: zoomIn,
                    icon: const Icon(
                      Icons.add_circle_outline,
                      color: Color(0xFF8B5CF6),
                      size: 24,
                    ),
                  ),

                  //Bookmark button
                  IconButton(
                    onPressed: isLoadingBookmarks
                        ? null
                        : toggleCurrentBookmark,
                    icon: Icon(
                      bookmarkedPages.contains(currentPage)
                          ? Icons.bookmark
                          : Icons.bookmark_border,
                      color: const Color(0xFF8B5CF6),
                    ),
                    tooltip: 'Bookmark this page',
                  ),

                  IconButton(
                    tooltip: 'View Bookmarks',
                    onPressed: showBookmarks,
                    icon: const Icon(
                      Icons.bookmarks_outlined,
                      color: Color(0xFF38BDF8),
                      size: 25,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
