
import 'package:flutter/material.dart';
import '../../services/pdf_service.dart';
import '../../services/document_storage_service.dart';
import '../../services/study_history_service.dart';
import '../chat_pdf/chat_pdf_screen.dart';
import '../flashcards_pdf/flashcards_pdf_screen.dart';
import '../pdf_preview/pdf_preview_screen.dart';
import '../quiz_pdf/quiz_pdf_screen.dart';
import '../study_notes/study_notes_screen.dart';

class LibraryScreen extends StatefulWidget {
  const LibraryScreen({super.key});

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  // Stores documents saved permanently on the device.
  List<SavedDocument> selectedFiles = [];

  bool isLoading = true;
  bool isUploading = false;

  @override
  void initState() {
    super.initState();
    loadDocuments();
  }

  // Loads previously saved PDFs whenever Library opens.
  Future<void> loadDocuments() async {
    try {
      final documents =
      await DocumentStorageService.getSavedDocuments();

      if (!mounted) return;

      setState(() {
        selectedFiles = documents;
        isLoading = false;
      });
    } catch (error) {
      if (!mounted) return;

      setState(() {
        isLoading = false;
      });

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Unable to load documents: $error'),
        ),
      );
    }
  }

  // Picks PDFs and copies them into permanent storage.
  Future<void> uploadDocument() async {
    if (isUploading) return;

    final files = await PdfService.pickPdfs();

    if (!mounted || files.isEmpty) return;

    setState(() {
      isUploading = true;
    });

    int savedCount = 0;
    int failedCount = 0;

    for (final file in files) {
      try {
        final filePath = file.path;

        if (filePath == null) {
          failedCount++;
          continue;
        }

        await DocumentStorageService.savePdf(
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

    setState(() {
      isUploading = false;
    });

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

  // Deletes a PDF and all its associated bookmarks.
  Future<void> removeDocument(SavedDocument document) async {
    try {
      await DocumentStorageService.deleteDocument(document.id);

      if (!mounted) return;

      setState(() {
        selectedFiles.removeWhere(
              (item) => item.id == document.id,
        );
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

  // Opens a permanently saved PDF.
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

  // Opens saved AI Study Notes for a PDF directly from Library.
  void openStudyNotes(SavedDocument document) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => StudyNotesScreen(
          documentId: document.id,
          filePath: document.path,
          fileName: document.name,
        ),
      ),
    );
  }

  // Opens Chat with PDF directly from Library.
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

  // Opens AI Quiz directly from Library.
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

  // Opens AI Flashcards directly from Library.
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header
              const Text(
                'My Library',
                style: TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFFF8FAFC),
                ),
              ),

              const SizedBox(height: 8),

              const Text(
                'Manage your study documents',
                style: TextStyle(
                  fontSize: 14,
                  color: Color(0xFF94A3B8),
                ),
              ),

              const SizedBox(height: 25),

              // Document count card
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: const Color(0xFF151827),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.folder_rounded,
                      color: Color(0xFF8B5CF6),
                      size: 30,
                    ),

                    const SizedBox(width: 15),

                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${selectedFiles.length} Documents',
                          style: const TextStyle(
                            color: Color(0xFFF8FAFC),
                            fontSize: 20,
                            fontWeight: FontWeight.bold,
                          ),
                        ),

                        const SizedBox(height: 4),

                        const Text(
                          'Your uploaded study materials',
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

              const SizedBox(height: 30),

              // Documents heading and upload button
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Your Documents',
                    style: TextStyle(
                      color: Color(0xFFF8FAFC),
                      fontSize: 19,
                      fontWeight: FontWeight.bold,
                    ),
                  ),

                  TextButton.icon(
                    onPressed: isUploading ? null : uploadDocument,
                    icon: const Icon(Icons.add_rounded),
                    label: const Text('Add PDF'),
                    style: TextButton.styleFrom(
                      foregroundColor: const Color(0xFF8B5CF6),
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 15),

              // Loading, empty state or PDF list
              Expanded(
                child: isLoading
                    ? const Center(
                  child: CircularProgressIndicator(
                    color: Color(0xFF8B5CF6),
                  ),
                )
                    : selectedFiles.isEmpty
                    ? Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.picture_as_pdf_rounded,
                        size: 75,
                        color: Colors.grey.shade700,
                      ),

                      const SizedBox(height: 15),

                      const Text(
                        'No Documents Yet',
                        style: TextStyle(
                          color: Color(0xFFF8FAFC),
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),

                      const SizedBox(height: 8),

                      const Text(
                        'Upload your study PDFs to get started.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Color(0xFF94A3B8),
                          fontSize: 13,
                        ),
                      ),

                      const SizedBox(height: 22),

                      ElevatedButton.icon(
                        onPressed:
                        isUploading ? null : uploadDocument,
                        icon: const Icon(
                          Icons.upload_file_rounded,
                        ),
                        label: Text(
                          isUploading
                              ? 'Saving PDFs...'
                              : 'Upload PDF',
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor:
                          const Color(0xFF8B5CF6),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 22,
                            vertical: 14,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius:
                            BorderRadius.circular(12),
                          ),
                        ),
                      ),
                    ],
                  ),
                )
                    : ListView.builder(
                  itemCount: selectedFiles.length,
                  itemBuilder: (context, index) {
                    final document = selectedFiles[index];

                    final sizeInKB = document.size / 1024;

                    return Card(
                      color: const Color(0xFF151827),
                      margin: const EdgeInsets.only(bottom: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius:
                        BorderRadius.circular(14),
                      ),
                      child: ListTile(
                        onTap: () => openDocument(document),

                        contentPadding:
                        const EdgeInsets.symmetric(
                          horizontal: 15,
                          vertical: 8,
                        ),

                        leading: const Icon(
                          Icons.picture_as_pdf_rounded,
                          color: Color(0xFFEF4444),
                          size: 35,
                        ),

                        title: Text(
                          document.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Color(0xFFF8FAFC),
                            fontWeight: FontWeight.w600,
                          ),
                        ),

                        subtitle: Text(
                          '${sizeInKB.toStringAsFixed(2)} KB',
                          style: const TextStyle(
                            color: Color(0xFF94A3B8),
                          ),
                        ),

                        trailing: PopupMenuButton<String>(
                          color: const Color(0xFF151827),
                          icon: const Icon(
                            Icons.more_vert_rounded,
                            color: Color(0xFF94A3B8),
                          ),
                          onSelected: (action) {
                            if (action == 'notes') {
                              openStudyNotes(document);
                            } else if (action == 'chat') {
                              openChatPdf(document);
                            } else if (action == 'quiz') {
                              openQuizPdf(document);
                            } else if (action == 'flashcards') {
                              openFlashcardsPdf(document);
                            } else if (action == 'delete') {
                              removeDocument(document);
                            }
                          },
                          itemBuilder: (context) => const [
                            PopupMenuItem(
                              value: 'notes',
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.auto_awesome,
                                    color: Color(0xFF8B5CF6),
                                    size: 20,
                                  ),
                                  SizedBox(width: 10),
                                  Text('AI Study Notes'),
                                ],
                              ),
                            ),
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
                            PopupMenuItem(
                              value: 'delete',
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.delete_outline_rounded,
                                    color: Colors.redAccent,
                                    size: 20,
                                  ),
                                  SizedBox(width: 10),
                                  Text('Delete PDF'),
                                ],
                              ),
                            ),
                          ],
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
