import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/app_theme.dart';
import '../../models/chat_message.dart';
import '../../services/ai_chat_service.dart';
import '../../services/chat_storage_service.dart';
import '../../services/study_history_service.dart';
import '../../widgets/lm_components.dart';
import '../pdf_preview/pdf_preview_screen.dart';

typedef PdfQuestionAsker = Future<String> Function({
  required String filePath,
  required String question,
  List<ChatMessage> history,
});

typedef RagStatusChecker = Future<RagIndexStatus> Function(String documentId);

typedef RagDocumentIndexer = Future<RagIndexResult> Function({
  required String documentId,
  required String filePath,
  bool forceReindex,
});

typedef RagQuestionAsker = Future<RagAnswerResult> Function({
  required String documentId,
  required String filePath,
  required String question,
  List<ChatMessage> history,
});

enum _RagIndexState {
  checking,
  indexing,
  ready,
  failed,
}

/// Dedicated interactive Q&A screen grounded in a single PDF document via RAG.
class ChatPdfScreen extends StatefulWidget {
  final String documentId;
  final String filePath;
  final String fileName;
  final PdfQuestionAsker? askQuestion;
  final RagStatusChecker? checkIndexStatus;
  final RagDocumentIndexer? indexDocument;
  final RagQuestionAsker? askRag;
  final ValueChanged<int>? onJumpToPage;

  const ChatPdfScreen({
    super.key,
    required this.documentId,
    required this.filePath,
    required this.fileName,
    this.askQuestion,
    this.checkIndexStatus,
    this.indexDocument,
    this.askRag,
    this.onJumpToPage,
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

  _RagIndexState _indexState = _RagIndexState.checking;
  int _indexedChunks = 0;
  bool _wasCachedIndex = false;
  String? _indexError;

  static const List<String> _suggestedPrompts = [
    'Summarize the core concepts in simple terms',
    'What are the most important exam topics here?',
    'Explain key definitions and examples',
  ];

  bool get _usesRagPipeline => widget.askQuestion == null;

  @override
  void initState() {
    super.initState();
    _inputController.addListener(_onInputChanged);
    _scrollController.addListener(_onScrollChanged);
    _initializeForDocument();
  }

  @override
  void didUpdateWidget(covariant ChatPdfScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.documentId != widget.documentId ||
        oldWidget.filePath != widget.filePath) {
      _messages = [];
      _lastError = null;
      _failedQuestion = null;
      _indexError = null;
      _indexedChunks = 0;
      _wasCachedIndex = false;
      _isLoadingHistory = true;
      _initializeForDocument();
    }
  }

  void _initializeForDocument() {
    _loadHistory();
    if (_usesRagPipeline) {
      _ensureIndexed();
    } else {
      _indexState = _RagIndexState.ready;
    }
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
    final targetDocId = widget.documentId;
    try {
      final saved = await ChatStorageService.getMessages(targetDocId);
      if (!mounted || widget.documentId != targetDocId) return;
      setState(() {
        _messages = saved;
        _isLoadingHistory = false;
      });
      _scrollToBottom();
    } catch (error) {
      if (!mounted || widget.documentId != targetDocId) return;
      setState(() {
        _isLoadingHistory = false;
        _lastError = _formatError(error);
      });
    }
  }

  Future<bool> _ensureIndexed({bool forceReindex = false}) async {
    final targetDocId = widget.documentId;
    if (mounted) {
      setState(() {
        _indexState =
            forceReindex ? _RagIndexState.indexing : _RagIndexState.checking;
        _indexError = null;
      });
    }

    try {
      if (!forceReindex) {
        final status = await (widget.checkIndexStatus ??
            AiChatService.getDocumentStatus)(targetDocId);
        if (!mounted || widget.documentId != targetDocId) return false;

        if (status.indexed && status.compatible) {
          setState(() {
            _indexState = _RagIndexState.ready;
            _indexedChunks = status.chunkCount;
            _wasCachedIndex = true;
            _indexError = null;
          });
          return true;
        }

        if (mounted) {
          setState(() => _indexState = _RagIndexState.indexing);
        }
        return await _runIndex(
          targetDocId: targetDocId,
          forceReindex: status.indexed && !status.compatible,
        );
      }

      return await _runIndex(targetDocId: targetDocId, forceReindex: true);
    } catch (error) {
      if (!mounted || widget.documentId != targetDocId) return false;
      setState(() {
        _indexState = _RagIndexState.failed;
        _indexError = _formatError(error);
      });
      return false;
    }
  }

  Future<bool> _runIndex({
    required String targetDocId,
    required bool forceReindex,
  }) async {
    final res = widget.indexDocument != null
        ? await widget.indexDocument!(
            documentId: targetDocId,
            filePath: widget.filePath,
            forceReindex: forceReindex,
          )
        : await AiChatService.indexDocument(
            documentId: targetDocId,
            filePath: widget.filePath,
            filename: widget.fileName,
            forceReindex: forceReindex,
          );
    if (!mounted || widget.documentId != targetDocId) return false;

    setState(() {
      _indexState = _RagIndexState.ready;
      _indexedChunks = res.chunkCount;
      _wasCachedIndex = res.alreadyIndexed;
      _indexError = null;
    });
    return true;
  }

  Future<void> _sendQuestion([String? overrideQuestion]) async {
    final question = (overrideQuestion ?? _inputController.text).trim();
    if (question.isEmpty || _isSending) return;

    if (overrideQuestion == null) {
      _inputController.clear();
    }

    final targetDocId = widget.documentId;
    final isRetry = _failedQuestion == question &&
        _messages.isNotEmpty &&
        _messages.last.isUser &&
        _messages.last.text == question;

    final priorHistory = isRetry
        ? _messages.sublist(0, _messages.length - 1)
        : List<ChatMessage>.from(_messages);

    final userMessage = ChatMessage(
      id: 'user_${DateTime.now().microsecondsSinceEpoch}',
      documentId: targetDocId,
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

    await ChatStorageService.saveMessages(targetDocId, _messages);
    _scrollToBottom();

    try {
      if (_usesRagPipeline && _indexState != _RagIndexState.ready) {
        final indexedOk = await _ensureIndexed();
        if (!indexedOk) {
          throw Exception(
            _indexError ?? 'Document must be indexed before asking questions.',
          );
        }
      }

      final RagAnswerResult result;
      if (widget.askQuestion != null) {
        final legacyAnswer = await widget.askQuestion!(
          filePath: widget.filePath,
          question: question,
          history: priorHistory,
        );
        result = RagAnswerResult(
          answer: legacyAnswer.trim(),
          grounded: true,
        );
      } else {
        result = await (widget.askRag ?? AiChatService.askWithRag)(
          documentId: targetDocId,
          filePath: widget.filePath,
          question: question,
          history: priorHistory,
        );
      }

      if (!mounted || widget.documentId != targetDocId) return;

      final assistantMessage = ChatMessage(
        id: 'ai_${DateTime.now().microsecondsSinceEpoch}',
        documentId: targetDocId,
        role: 'assistant',
        text: result.answer.trim(),
        grounded: result.grounded,
        sources: result.grounded ? result.sources : const [],
        createdAt: DateTime.now().toUtc(),
      );

      setState(() {
        _messages = [..._messages, assistantMessage];
        _isSending = false;
      });

      await ChatStorageService.saveMessages(targetDocId, _messages);
      await StudyHistoryService.logActivity(
        documentId: targetDocId,
        documentTitle: widget.fileName,
        activityType: 'chat',
        detail: question,
      );
      _scrollToBottom();
    } catch (error) {
      if (!mounted || widget.documentId != targetDocId) return;
      setState(() {
        _isSending = false;
        _lastError = _formatError(error);
        _failedQuestion = question;
      });
    }
  }

  void _openCitationPage(RagSourceReference source) {
    final targetPage = source.pageNumber < 1 ? 1 : source.pageNumber;
    if (widget.onJumpToPage != null) {
      Navigator.pop(context);
      widget.onJumpToPage!(targetPage);
      return;
    }

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PdfPreviewScreen(
          filePath: widget.filePath,
          fileName: widget.fileName,
          documentId: widget.documentId,
          initialPage: targetPage,
        ),
      ),
    );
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
            if (_usesRagPipeline) _buildIndexStatusBar(),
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

  Widget _buildIndexStatusBar() {
    switch (_indexState) {
      case _RagIndexState.checking:
      case _RagIndexState.indexing:
        final label = _indexState == _RagIndexState.checking
            ? 'Checking PDF search index...'
            : 'Indexing PDF for semantic Q&A...';
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          decoration: const BoxDecoration(
            color: AppTheme.surface,
            border: Border(bottom: BorderSide(color: AppTheme.border)),
          ),
          child: Row(
            children: [
              const SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: AppTheme.primary,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  label,
                  style: const TextStyle(
                    color: AppTheme.textMuted,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        );

      case _RagIndexState.ready:
        final chunkWord = _indexedChunks == 1 ? 'chunk' : 'chunks';
        final prefix = _wasCachedIndex ? 'Indexed (cached)' : 'Indexed';
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          decoration: const BoxDecoration(
            color: AppTheme.surface,
            border: Border(bottom: BorderSide(color: AppTheme.border)),
          ),
          child: Row(
            children: [
              const Icon(
                Icons.verified_rounded,
                size: 15,
                color: AppTheme.success,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '$prefix · $_indexedChunks $chunkWord ready',
                  style: const TextStyle(
                    color: AppTheme.textMuted,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              TextButton(
                onPressed:
                    _isSending ? null : () => _ensureIndexed(forceReindex: true),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: const Size(0, 32),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Text(
                  'Re-index',
                  style: TextStyle(fontSize: 12),
                ),
              ),
            ],
          ),
        );

      case _RagIndexState.failed:
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          decoration: BoxDecoration(
            color: AppTheme.danger.withValues(alpha: 0.08),
            border: const Border(bottom: BorderSide(color: AppTheme.border)),
          ),
          child: Row(
            children: [
              const Icon(
                Icons.cloud_off_rounded,
                size: 16,
                color: AppTheme.danger,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _indexError ?? 'PDF indexing failed.',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: AppTheme.danger,
                    fontSize: 12,
                  ),
                ),
              ),
              TextButton(
                onPressed: _isSending ? null : () => _ensureIndexed(),
                child: const Text('Retry Index'),
              ),
            ],
          ),
        );
    }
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
              'Your AI tutor retrieves matching passages and cites exact PDF pages.',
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
                    foregroundColor: AppTheme.textMain,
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
        return _ChatBubble(
          message: _messages[index],
          onTapSource: _openCitationPage,
        );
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
            Flexible(
              child: Text(
                'Searching PDF & generating grounded answer...',
                style: TextStyle(color: AppTheme.textMuted, fontSize: 13),
              ),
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
      color: AppTheme.danger.withValues(alpha: 0.1),
      child: Row(
        children: [
          const Icon(
            Icons.error_outline_rounded,
            color: AppTheme.danger,
            size: 18,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              _lastError!,
              style: const TextStyle(color: AppTheme.danger, fontSize: 12),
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
        color: AppTheme.surfaceElevated,
        border: Border(
          top: BorderSide(color: AppTheme.border, width: 1),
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
  final ValueChanged<RagSourceReference> onTapSource;

  const _ChatBubble({
    required this.message,
    required this.onTapSource,
  });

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
    final isUngrounded = !isUser && !widget.message.grounded;
    final sources = widget.message.sources;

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
              ? AppTheme.pastelPeach
              : isUngrounded
                  ? AppTheme.pastelAmber
                  : AppTheme.surface,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: isUser
                ? AppTheme.pastelPeachBorder
                : isUngrounded
                    ? AppTheme.pastelAmberBorder
                    : AppTheme.border,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  isUser
                      ? Icons.person_outline
                      : isUngrounded
                          ? Icons.info_outline_rounded
                          : Icons.auto_awesome,
                  size: 14,
                  color: isUser
                      ? AppTheme.primary
                      : isUngrounded
                          ? AppTheme.warning
                          : AppTheme.secondary,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    isUser
                        ? 'You'
                        : isUngrounded
                            ? 'LearnMate AI · Not in PDF'
                            : 'LearnMate AI',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      color: isUser
                          ? AppTheme.primary
                          : isUngrounded
                              ? AppTheme.warning
                              : AppTheme.secondary,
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
              child: isUser
                  ? SelectableText(
                      widget.message.text,
                      style: const TextStyle(
                        color: AppTheme.textMain,
                        fontSize: 14,
                        height: 1.5,
                      ),
                    )
                  : LmMarkdownText(
                      data: widget.message.text,
                      baseStyle: const TextStyle(
                        color: AppTheme.textMain,
                        fontSize: 14,
                        height: 1.5,
                      ),
                    ),
            ),
            if (!isUser && widget.message.grounded && sources.isNotEmpty) ...[
              const SizedBox(height: 10),
              const Text(
                'Sources',
                style: TextStyle(
                  color: AppTheme.textMuted,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final source in sources)
                    Semantics(
                      button: true,
                      label: 'Open ${source.pageLabel} in PDF',
                      child: ActionChip(
                        avatar: const Icon(
                          Icons.menu_book_rounded,
                          size: 15,
                          color: AppTheme.secondary,
                        ),
                        label: Text(
                          source.pageLabel,
                          style: const TextStyle(
                            color: AppTheme.secondary,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        backgroundColor: AppTheme.pastelSky,
                        side: const BorderSide(color: AppTheme.pastelSkyBorder),
                        shape: const StadiumBorder(),
                        visualDensity: VisualDensity.compact,
                        onPressed: () => widget.onTapSource(source),
                      ),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
