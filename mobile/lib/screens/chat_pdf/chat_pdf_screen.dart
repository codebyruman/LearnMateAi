import 'dart:async';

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
  bool _hasText = false;
  bool _showJumpToBottom = false;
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
    _inputController.addListener(_onInputChanged);
    _scrollController.addListener(_onScrollChanged);
    _loadHistory();
  }

  @override
  void dispose() {
    _inputController.removeListener(_onInputChanged);
    _scrollController.removeListener(_onScrollChanged);
    _inputController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _onInputChanged() {
    final hasText = _inputController.text.trim().isNotEmpty;
    if (hasText != _hasText) {
      setState(() => _hasText = hasText);
    }
  }

  void _onScrollChanged() {
    if (!_scrollController.hasClients) return;
    final distanceFromBottom = _scrollController.position.maxScrollExtent -
        _scrollController.position.pixels;
    final shouldShow = distanceFromBottom > 120;
    if (shouldShow != _showJumpToBottom) {
      setState(() => _showJumpToBottom = shouldShow);
    }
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

  Future<void> _openQuickPromptsSheet() async {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final selectedPrompt = await showModalBottomSheet<String>(
      context: context,
      sheetAnimationStyle: reduceMotion ? AnimationStyle.noAnimation : null,
      builder: (sheetContext) {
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
                    'Suggested Questions',
                    style: TextStyle(
                      color: AppTheme.textMain,
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 12),
                  for (final prompt in _suggestedPrompts)
                    ListTile(
                      minTileHeight: 50,
                      leading: const Icon(
                        Icons.auto_awesome,
                        color: AppTheme.secondary,
                        size: 20,
                      ),
                      title: Text(
                        prompt,
                        style: const TextStyle(
                          color: AppTheme.textMain,
                          fontSize: 14,
                        ),
                      ),
                      onTap: () => Navigator.pop(sheetContext, prompt),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );

    if (selectedPrompt != null && mounted) {
      await _sendQuestion(selectedPrompt);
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
            style: TextStyle(color: AppTheme.textMain),
          ),
          content: const Text(
            'This will remove all saved Q&A messages for this PDF.',
            style: TextStyle(color: AppTheme.textMuted),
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
      _showJumpToBottom = false;
    });
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients || !mounted) return;
      final reduceMotion = MediaQuery.disableAnimationsOf(context);
      final target = _scrollController.position.maxScrollExtent;
      if (reduceMotion) {
        _scrollController.jumpTo(target);
      } else {
        _scrollController.animateTo(
          target,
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
    final reduceMotion = MediaQuery.disableAnimationsOf(context);

    return Scaffold(
      backgroundColor: AppTheme.background,
      appBar: AppBar(
        backgroundColor: AppTheme.surface,
        foregroundColor: AppTheme.textMain,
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
                color: AppTheme.textMuted,
              ),
            ),
          ],
        ),
        actions: _messages.isEmpty
            ? null
            : [
                IconButton(
                  tooltip: 'Clear Chat',
                  constraints:
                      const BoxConstraints(minWidth: 48, minHeight: 48),
                  onPressed: _isSending ? null : _confirmClearChat,
                  icon: const Icon(Icons.delete_sweep_outlined),
                ),
              ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: Stack(
                children: [
                  AnimatedSwitcher(
                    duration: reduceMotion
                        ? Duration.zero
                        : const Duration(milliseconds: 180),
                    child: _buildMessagesArea(),
                  ),
                  if (_showJumpToBottom)
                    Positioned(
                      right: 16,
                      bottom: 12,
                      child: FloatingActionButton.small(
                        tooltip: 'Jump to Latest',
                        backgroundColor: AppTheme.surfaceElevated,
                        foregroundColor: AppTheme.textMain,
                        onPressed: _scrollToBottom,
                        child: const Icon(Icons.arrow_downward_rounded),
                      ),
                    ),
                ],
              ),
            ),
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
        key: ValueKey('loading_chat'),
        child: CircularProgressIndicator(color: AppTheme.primary),
      );
    }

    if (_messages.isEmpty) {
      return SingleChildScrollView(
        key: const ValueKey('empty_chat'),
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
                color: AppTheme.textMain,
                fontSize: 20,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 10),
            const Text(
              'Your AI tutor answers strictly from the contents of this document.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: AppTheme.textMuted,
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
                    minimumSize: const Size(0, 48),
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
      key: const ValueKey('messages_chat'),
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
          border: Border.all(color: AppTheme.borderSubtle),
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
              style: TextStyle(color: AppTheme.textMuted, fontSize: 13),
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
    final canSend = !_isSending && _hasText;

    return Container(
      padding: const EdgeInsets.fromLTRB(8, 10, 12, 12),
      decoration: const BoxDecoration(
        color: AppTheme.surface,
        border: Border(
          top: BorderSide(color: Color(0xFF252A3D), width: 1),
        ),
      ),
      child: Row(
        children: [
          IconButton(
            tooltip: 'Suggested Prompts',
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            onPressed: _isSending ? null : _openQuickPromptsSheet,
            icon: const Icon(
              Icons.auto_awesome_outlined,
              color: AppTheme.secondary,
            ),
          ),
          Expanded(
            child: TextField(
              controller: _inputController,
              enabled: !_isSending,
              minLines: 1,
              maxLines: 4,
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => _sendQuestion(),
              style: const TextStyle(color: AppTheme.textMain, fontSize: 14),
              decoration: InputDecoration(
                hintText: 'Ask a question about this PDF...',
                hintStyle: const TextStyle(color: AppTheme.textMuted),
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
          const SizedBox(width: 8),
          IconButton.filled(
            tooltip: 'Send Question',
            onPressed: canSend ? () => _sendQuestion() : null,
            style: IconButton.styleFrom(
              backgroundColor: AppTheme.primary,
              disabledBackgroundColor: AppTheme.primary.withValues(alpha: 0.25),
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

class _ChatBubble extends StatefulWidget {
  final ChatMessage message;

  const _ChatBubble({required this.message});

  @override
  State<_ChatBubble> createState() => _ChatBubbleState();
}

class _ChatBubbleState extends State<_ChatBubble> {
  bool _justCopied = false;
  Timer? _resetTimer;

  @override
  void dispose() {
    _resetTimer?.cancel();
    super.dispose();
  }

  Future<void> _copyMessage() async {
    await Clipboard.setData(ClipboardData(text: widget.message.text));
    if (!mounted) return;

    _resetTimer?.cancel();
    setState(() => _justCopied = true);
    _resetTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) {
        setState(() => _justCopied = false);
      }
    });

    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(content: Text('Answer copied to clipboard.')),
      );
  }

  @override
  Widget build(BuildContext context) {
    final isUser = widget.message.isUser;

    return Align(
      alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: EdgeInsets.only(
          bottom: 12,
          left: isUser ? 48 : 0,
          right: isUser ? 0 : 24,
        ),
        padding: const EdgeInsets.fromLTRB(14, 10, 10, 14),
        decoration: BoxDecoration(
          color: isUser
              ? AppTheme.primary.withValues(alpha: 0.22)
              : AppTheme.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isUser
                ? AppTheme.primary.withValues(alpha: 0.45)
                : AppTheme.borderSubtle,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  isUser ? Icons.person_outline : Icons.auto_awesome,
                  size: 14,
                  color: isUser ? AppTheme.primary : AppTheme.secondary,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    isUser ? 'You' : 'LearnMate AI',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      color: isUser ? AppTheme.primary : AppTheme.secondary,
                    ),
                  ),
                ),
                if (!isUser)
                  IconButton(
                    tooltip: 'Copy Answer',
                    constraints:
                        const BoxConstraints(minWidth: 48, minHeight: 48),
                    padding: EdgeInsets.zero,
                    onPressed: _copyMessage,
                    icon: Icon(
                      _justCopied ? Icons.check_rounded : Icons.copy_rounded,
                      size: 16,
                      color: _justCopied
                          ? const Color(0xFF22C55E)
                          : AppTheme.textMuted,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: SelectableText(
                widget.message.text,
                style: const TextStyle(
                  color: Color(0xFFE2E8F0),
                  fontSize: 14,
                  height: 1.5,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
