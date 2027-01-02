import 'package:flutter/material.dart';

import '../../models/study_activity.dart';
import '../../screens/ai_study_companion/ai_study_companion_screen.dart';
import '../../screens/chat_pdf/chat_pdf_screen.dart';
import '../../screens/flashcards_pdf/flashcards_pdf_screen.dart';
import '../../screens/pdf_preview/pdf_preview_screen.dart';
import '../../screens/quiz_pdf/quiz_pdf_screen.dart';
import '../../services/document_storage_service.dart';

import '../app_theme.dart';

({IconData icon, Color color}) activityVisuals(String activityType) {
  switch (activityType) {
    case 'summary':
      return (icon: Icons.auto_awesome, color: AppTheme.violetAccent);
    case 'chat':
      return (
        icon: Icons.chat_bubble_outline_rounded,
        color: AppTheme.secondary,
      );
    case 'quiz':
      return (icon: Icons.quiz_rounded, color: AppTheme.warning);
    case 'flashcards':
      return (icon: Icons.style_rounded, color: AppTheme.success);
    case 'read':
    default:
      return (
        icon: Icons.picture_as_pdf_rounded,
        color: AppTheme.danger,
      );
  }
}

String formatRelativeTime(DateTime timestamp) {
  final diff = DateTime.now().toUtc().difference(timestamp.toUtc());
  if (diff.inMinutes < 1) return 'Just now';
  if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
  if (diff.inHours < 24) return '${diff.inHours}h ago';
  if (diff.inDays < 7) return '${diff.inDays}d ago';
  final local = timestamp.toLocal();
  return '${local.year}-${local.month.toString().padLeft(2, '0')}-${local.day.toString().padLeft(2, '0')}';
}

Future<void> openToolForDocument(
  BuildContext context,
  SavedDocument document,
  String activityType,
) async {
  try {
    if (!document.isLocallyCached) {
      await DocumentStorageService.ensureLocalPdfAvailable(document);
    }
  } catch (error) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Unable to load PDF: $error')),
      );
    }
    return;
  }
  if (!context.mounted) return;

  Widget destination;
  switch (activityType) {
    case 'summary':
      destination = AiStudyCompanionScreen(
        documentId: document.id,
        filePath: document.path,
        fileName: document.name,
      );
      break;
    case 'chat':
      destination = ChatPdfScreen(
        documentId: document.id,
        filePath: document.path,
        fileName: document.name,
      );
      break;
    case 'quiz':
      destination = QuizPdfScreen(
        documentId: document.id,
        filePath: document.path,
        fileName: document.name,
      );
      break;
    case 'flashcards':
      destination = FlashcardsPdfScreen(
        documentId: document.id,
        filePath: document.path,
        fileName: document.name,
      );
      break;
    case 'read':
    default:
      destination = PdfPreviewScreen(
        filePath: document.path,
        fileName: document.name,
        documentId: document.id,
      );
      break;
  }

  await Navigator.push(
    context,
    MaterialPageRoute(builder: (_) => destination),
  );
}

Future<void> openActivityTarget(
  BuildContext context,
  StudyActivity activity,
) async {
  final docs = await DocumentStorageService.getSavedDocuments();
  if (!context.mounted) return;

  final match = docs.where((d) => d.id == activity.documentId);
  if (match.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('This PDF is no longer in your Library.'),
      ),
    );
    return;
  }

  await openToolForDocument(context, match.first, activity.activityType);
}
