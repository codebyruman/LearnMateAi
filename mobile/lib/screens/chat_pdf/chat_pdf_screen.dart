import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/app_theme.dart';
import '../../models/chat_message.dart';
import '../../services/ai_chat_service.dart';
import '../../services/chat_storage_service.dart';
import '../../services/study_history_service.dart';

typedef PdfQuestionAsker = Future<String> Function({
  required String filePath,
  required String question,
  List<ChatMessage> history,
});

/// Dedicated interactive Q&A screen grounded in a single PDF document.
class ChatPdfScreen extends StatefulWidget {
  final String documentId;
  final String filePath;
  final String fileName;
  final PdfQuestionAsker askQuestion;

  const ChatPdfScreen({
    super.key,
    required this.documentId,
    required this.filePath,
    required this.fileName,
    this.askQuestion = AiChatService.askPdfQuestion,
  });

  @override
  State<ChatPdfScreen> createState() => _ChatPdfScreenState();
}

class _ChatPdfScreenState extends State<ChatPdfScreen> {
  final TextEditingController _inputController = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  List<ChatMessage> _messages = [];
  bool _isLoadingHistory = true;
  bool _isSending = false;
  String? _lastError;
  String? _failedQuestion;

  static const List<String> _suggestedPrompts = [
    'Summarize the core concepts in simple terms',
    'What are the most important exam topics here?',
    'Explain key definitions and examples',
  ];

  @override
  void initState() {
    super.initState();
    _loadHistory();
  }

  @override
  void dispose() {
    _inputController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _loadHistory() async {
    try {
      final saved = await ChatStorageService.getMessages(widget.documentId);
      if (!mounted) return;
      setState(() {
        _messages = saved;
        _isLoadingHistory = false;
      });
      _scrollToBottom();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _isLoadingHistory = false;
        _lastError = _formatError(error);
      });
    }
  }

  Future<void> _sendQuestion([String? overrideQuestion]) async {
    final question = (overrideQuestion ?? _inputController.text).trim();
    if (question.isEmpty || _isSending) return;

    if (overrideQuestion == null) {
      _inputController.clear();
    }

    final isRetry = _failedQuestion == question &&
        _messages.isNotEmpty &&
        _messages.last.isUser &&
        _messages.last.text == question;

    final priorHistory = isRetry
        ? _messages.sublist(0, _messages.length - 1)
        : List<ChatMessage>.from(_messages);

    final userMessage = ChatMessage(
      id: 'user_${DateTime.now().microsecondsSinceEpoch}',
      documentId: widget.documentId,
      role: 'user',
      text: question,
      createdAt: DateTime.now().toUtc(),
    );

    setState(() {
      if (!isRetry) {
        _messages = [..._messages, userMessage];
      }
      _isSending = true;
      _lastError = null;
      _failedQuestion = null;
    });

    await ChatStorageService.saveMessages(widget.documentId, _messages);
    _scrollToBottom();

    try {
      final answer = await widget.askQuestion(
        filePath: widget.filePath,
        question: question,
        history: priorHistory,
      );

      final assistantMessage = ChatMessage(
        id: 'ai_${DateTime.now().microsecondsSinceEpoch}',
        documentId: widget.documentId,
        role: 'assistant',
        text: answer.trim(),
        createdAt: DateTime.now().toUtc(),
      );

      if (!mounted) return;
      setState(() {
        _messages = [..._messages, assistantMessage];
        _isSending = false;
      });

      await ChatStorageService.saveMessages(widget.documentId, _messages);
      await StudyHistoryService.logActivity(
        documentId: widget.documentId,
        documentTitle: widget.fileName,
        activityType: 'chat',
        detail: question,
      );
      _scrollToBottom();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _isSending = false;
        _lastError = _formatError(error);
        _failedQuestion = question;
      });
    }
  }

  Future<void> _confirmClearChat() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          backgroundColor: AppTheme.surface,
          title: const Text(
            'Clear Conversation?',
            style: TextStyle(color: Colors.white),
          ),
          content: const Text(
            'This will remove all saved Q&A messages for this PDF.',
            style: TextStyle(color: Color(0xFF94A3B8)),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text(
                'Clear',
                style: TextStyle(color: Colors.redAccent),
              ),
            ),
          ],
        );
      },
    );

    if (confirmed != true) return;

    await ChatStorageService.clearChatForDocument(widget.documentId);
    if (!mounted) return;
    setState(() {
      _messages = [];
      _lastError = null;
      _failedQuestion = null;
    });
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        );
      }
    });
  }

  String _formatError(Object error) {
    final raw = error.toString();
    return raw.startsWith('Exception: ') ? raw.substring(11) : raw;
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
              'Chat with PDF',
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
        actions: _messages.isEmpty
            ? null
            : [
                IconButton(
                  tooltip: 'Clear Chat',
                  onPressed: _isSending ? null : _confirmClearChat,
                  icon: const Icon(Icons.delete_sweep_outlined),
                ),
              ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(child: _buildMessagesArea()),
            if (_lastError != null) _buildErrorBanner(),
            _buildInputBar(),
          ],
        ),
      ),
    );
  }

  Widget _buildMessagesArea() {
    if (_isLoadingHistory) {
      return const Center(
        child: CircularProgressIndicator(color: AppTheme.primary),
      );
    }

    if (_messages.isEmpty) {
      return SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          children: [
            const SizedBox(height: 24),
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: AppTheme.surface,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: AppTheme.secondary.withValues(alpha: 0.3),
                ),
              ),
              child: const Icon(
                Icons.chat_bubble_outline_rounded,
                color: AppTheme.secondary,
                size: 44,
              ),
            ),
            const SizedBox(height: 20),
            const Text(
              'Ask Anything About This PDF',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Color(0xFFF8FAFC),
                fontSize: 20,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 10),
            const Text(
              'Your AI tutor answers strictly from the contents of this document.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Color(0xFF94A3B8),
                fontSize: 14,
                height: 1.5,
              ),
            ),
            const SizedBox(height: 24),
            for (final prompt in _suggestedPrompts) ...[
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  onPressed: _isSending ? null : () => _sendQuestion(prompt),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFFE2E8F0),
                    backgroundColor: AppTheme.surface,
                    side: BorderSide(
                      color: AppTheme.primary.withValues(alpha: 0.3),
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 14,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      prompt,
                      style: const TextStyle(fontSize: 13),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
            ],
          ],
        ),
      );
    }

    return ListView.builder(
      controller: _scrollController,
      padding: const EdgeInsets.all(16),
      itemCount: _messages.length + (_isSending ? 1 : 0),
      itemBuilder: (context, index) {
        if (_isSending && index == _messages.length) {
          return _buildThinkingBubble();
        }
        return _ChatBubble(message: _messages[index]);
      },
    );
  }

  Widget _buildThinkingBubble() {
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(bottom: 12, right: 48),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: AppTheme.surface,
          borderRadius: BorderRadius.circular(16),
        ),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: AppTheme.secondary,
              ),
            ),
            SizedBox(width: 12),
            Text(
              'Analyzing PDF & thinking...',
              style: TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildErrorBanner() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      color: Colors.redAccent.withValues(alpha: 0.14),
      child: Row(
        children: [
          const Icon(
            Icons.error_outline_rounded,
            color: Colors.redAccent,
            size: 18,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              _lastError!,
              style: const TextStyle(color: Color(0xFFFCA5A5), fontSize: 12),
            ),
          ),
          if (_failedQuestion != null)
            TextButton(
              onPressed:
                  _isSending ? null : () => _sendQuestion(_failedQuestion),
              child: const Text('Retry'),
            ),
        ],
      ),
    );
  }

  Widget _buildInputBar() {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      decoration: const BoxDecoration(
        color: AppTheme.surface,
        border: Border(
          top: BorderSide(color: Color(0xFF252A3D), width: 1),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: _inputController,
              enabled: !_isSending,
              minLines: 1,
              maxLines: 4,
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => _sendQuestion(),
              style: const TextStyle(color: Colors.white, fontSize: 14),
              decoration: InputDecoration(
                hintText: 'Ask a question about this PDF...',
                hintStyle: const TextStyle(color: Color(0xFF94A3B8)),
                filled: true,
                fillColor: AppTheme.background,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          IconButton.filled(
            tooltip: 'Send Question',
            onPressed: _isSending ? null : () => _sendQuestion(),
            style: IconButton.styleFrom(
              backgroundColor: AppTheme.primary,
              foregroundColor: Colors.white,
              minimumSize: const Size(48, 48),
            ),
            icon: const Icon(Icons.send_rounded),
          ),
        ],
      ),
    );
  }
}

class _ChatBubble extends StatelessWidget {
  final ChatMessage message;

  const _ChatBubble({required this.message});

  @override
  Widget build(BuildContext context) {
    final isUser = message.isUser;

    return Align(
      alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: EdgeInsets.only(
          bottom: 12,
          left: isUser ? 48 : 0,
          right: isUser ? 0 : 32,
        ),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: isUser
              ? AppTheme.primary.withValues(alpha: 0.22)
              : AppTheme.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isUser
                ? AppTheme.primary.withValues(alpha: 0.45)
                : Colors.white.withValues(alpha: 0.06),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  isUser ? Icons.person_outline : Icons.auto_awesome,
                  size: 14,
                  color: isUser ? AppTheme.primary : AppTheme.secondary,
                ),
                const SizedBox(width: 6),
                Text(
                  isUser ? 'You' : 'LearnMate AI',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: isUser ? AppTheme.primary : AppTheme.secondary,
                  ),
                ),
                if (!isUser) ...[
                  const SizedBox(width: 12),
                  InkWell(
                    onTap: () async {
                      await Clipboard.setData(
                        ClipboardData(text: message.text),
                      );
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Answer copied to clipboard.'),
                        ),
                      );
                    },
                    child: const Icon(
                      Icons.copy_rounded,
                      size: 14,
                      color: Color(0xFF94A3B8),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 8),
            SelectableText(
              message.text,
              style: const TextStyle(
                color: Color(0xFFE2E8F0),
                fontSize: 14,
                height: 1.5,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
