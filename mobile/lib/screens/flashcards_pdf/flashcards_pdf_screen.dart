import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import '../../models/flashcard.dart';
import '../../services/ai_flashcards_service.dart';
import '../../services/flashcards_storage_service.dart';
import '../../services/study_history_service.dart';
import '../../widgets/lm_components.dart';

typedef PdfFlashcardsGenerator = Future<List<Flashcard>> Function({
  required String documentId,
  required String filePath,
  int count,
});

/// Interactive flip-card revision screen linked to a saved PDF document.
class FlashcardsPdfScreen extends StatefulWidget {
  final String documentId;
  final String filePath;
  final String fileName;
  final PdfFlashcardsGenerator? generateFlashcards;

  const FlashcardsPdfScreen({
    super.key,
    required this.documentId,
    required this.filePath,
    required this.fileName,
    this.generateFlashcards,
  });

  @override
  State<FlashcardsPdfScreen> createState() => _FlashcardsPdfScreenState();
}

class _FlashcardsPdfScreenState extends State<FlashcardsPdfScreen> {
  final TextEditingController _customCountController = TextEditingController();

  List<Flashcard> _cards = [];
  bool _isLoadingSaved = true;
  bool _isGenerating = false;
  String? _errorMessage;
  String? _partialWarning;

  int _selectedCount = 10;
  bool _isCustomCount = false;
  String? _customCountError;
  int _currentIndex = 0;
  bool _showBack = false;
  bool _showSetup = false;
  bool _showResults = false;
  bool _isCompleting = false;
  bool _sessionLogged = false;
  bool _cardFocused = false;

  bool get _isLastCard =>
      _cards.isNotEmpty && _currentIndex == _cards.length - 1;

  @override
  void initState() {
    super.initState();
    _loadSavedCards();
  }

  @override
  void dispose() {
    _customCountController.dispose();
    super.dispose();
  }

  Future<void> _loadSavedCards() async {
    try {
      final saved = await FlashcardsStorageService.getFlashcards(
        widget.documentId,
      );
      if (!mounted) return;
      setState(() {
        _cards = saved;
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

  int? _resolveValidatedCount() {
    if (!_isCustomCount) return _selectedCount;
    final validationError = validateQuantityInput(_customCountController.text);
    if (validationError != null) {
      setState(() => _customCountError = validationError);
      return null;
    }
    final parsed = int.parse(_customCountController.text.trim());
    setState(() {
      _selectedCount = parsed;
      _customCountError = null;
    });
    return parsed;
  }

  Future<void> _generateCards() async {
    if (_isGenerating) return;
    final targetCount = _resolveValidatedCount();
    if (targetCount == null) return;

    setState(() {
      _isGenerating = true;
      _errorMessage = null;
      _partialWarning = null;
    });

    try {
      final List<Flashcard> cards;
      int requestedCount = targetCount;
      bool complete;

      if (widget.generateFlashcards != null) {
        cards = await widget.generateFlashcards!(
          documentId: widget.documentId,
          filePath: widget.filePath,
          count: targetCount,
        );
        complete = cards.length >= targetCount;
      } else {
        final result = await AiFlashcardsService.generateFlashcardsWithMeta(
          documentId: widget.documentId,
          filePath: widget.filePath,
          count: targetCount,
        );
        cards = result.flashcards;
        requestedCount = result.requestedCount;
        complete = result.complete;
      }

      if (cards.isEmpty) {
        throw Exception('No flashcards were generated. Please try again.');
      }

      await FlashcardsStorageService.saveFlashcards(widget.documentId, cards);
      await StudyHistoryService.logActivity(
        documentId: widget.documentId,
        documentTitle: widget.fileName,
        activityType: 'flashcards',
        detail: 'Generated ${cards.length} flashcards',
      );

      if (!mounted) return;
      setState(() {
        _cards = cards;
        _currentIndex = 0;
        _showBack = false;
        _showSetup = false;
        _showResults = false;
        _isCompleting = false;
        _sessionLogged = false;
        _partialWarning = !complete && cards.length < requestedCount
            ? 'Generated ${cards.length} of $requestedCount requested flashcards. Showing all distinct verified cards.'
            : null;
        _isGenerating = false;
      });
    } catch (error) {
      if (!mounted) return;
      final formatted = _formatError(error);
      if (_cards.isNotEmpty) {
        setState(() => _isGenerating = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Regeneration failed: $formatted'),
            backgroundColor: AppTheme.danger,
          ),
        );
      } else {
        setState(() {
          _isGenerating = false;
          _errorMessage = formatted;
        });
      }
    }
  }

  Future<void> _toggleMastered() async {
    if (_cards.isEmpty) return;
    final current = _cards[_currentIndex];
    final updated = current.copyWith(isMastered: !current.isMastered);
    final updatedList = List<Flashcard>.from(_cards);
    updatedList[_currentIndex] = updated;

    setState(() {
      _cards = updatedList;
    });

    await FlashcardsStorageService.saveFlashcards(
      widget.documentId,
      updatedList,
    );
  }

  void _shuffleCards() {
    if (_cards.length <= 1) return;
    final shuffled = List<Flashcard>.from(_cards)..shuffle();
    setState(() {
      _cards = shuffled;
      _currentIndex = 0;
      _showBack = false;
      _showResults = false;
      _sessionLogged = false;
    });
  }

  void _goToCard(int index) {
    setState(() {
      _currentIndex = index;
      _showBack = false;
    });
  }

  Future<void> _completeSession() async {
    if (_cards.isEmpty || _isCompleting || _showResults) return;
    setState(() => _isCompleting = true);

    try {
      final totalCount = _cards.length;
      final masteredCount = _cards.where((c) => c.isMastered).length;
      final pct =
          totalCount == 0 ? 0 : ((masteredCount / totalCount) * 100).round();

      await FlashcardsStorageService.saveFlashcards(widget.documentId, _cards);

      if (!_sessionLogged) {
        _sessionLogged = true;
        await StudyHistoryService.logActivity(
          documentId: widget.documentId,
          documentTitle: widget.fileName,
          activityType: 'flashcards',
          detail:
              'Completed $totalCount ${totalCount == 1 ? 'card' : 'cards'}: $masteredCount mastered ($pct%)',
        );
      }

      if (!mounted) return;
      setState(() {
        _showResults = true;
        _isCompleting = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _isCompleting = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not save session: ${_formatError(error)}'),
          backgroundColor: AppTheme.danger,
        ),
      );
    }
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
              'AI Flashcards',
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
        actions: _cards.isNotEmpty && !_isGenerating && !_showSetup
            ? [
                if (!_showResults)
                  IconButton(
                    tooltip: 'Shuffle Cards',
                    constraints:
                        const BoxConstraints(minWidth: 48, minHeight: 48),
                    onPressed: _shuffleCards,
                    icon: const Icon(Icons.shuffle_rounded),
                  ),
                IconButton(
                  tooltip: 'Deck Setup',
                  constraints:
                      const BoxConstraints(minWidth: 48, minHeight: 48),
                  onPressed: () => setState(() {
                    _showSetup = true;
                    _showResults = false;
                  }),
                  icon: const Icon(
                    Icons.tune_rounded,
                    color: AppTheme.textMuted,
                  ),
                ),
                IconButton(
                  tooltip: 'Regenerate Flashcards',
                  constraints:
                      const BoxConstraints(minWidth: 48, minHeight: 48),
                  onPressed: _generateCards,
                  icon: const Icon(
                    Icons.refresh_rounded,
                    color: AppTheme.secondary,
                  ),
                ),
              ]
            : null,
      ),
      body: SafeArea(
        child: AnimatedSwitcher(
          duration: reduceMotion
              ? Duration.zero
              : const Duration(milliseconds: 180),
          child: _buildBody(reduceMotion),
        ),
      ),
    );
  }

  Widget _buildBody(bool reduceMotion) {
    if (_isLoadingSaved) {
      return const Center(
        key: ValueKey('loading_deck'),
        child: CircularProgressIndicator(color: AppTheme.primary),
      );
    }

    if (_isGenerating && _cards.isEmpty) {
      return Center(
        key: const ValueKey('generating_deck'),
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(color: AppTheme.primary),
              const SizedBox(height: 20),
              Text(
                'Creating $_selectedCount active-recall ${_selectedCount == 1 ? 'flashcard' : 'flashcards'} from your PDF...',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: AppTheme.textMain,
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (_errorMessage != null && _cards.isEmpty) {
      return Center(
        key: const ValueKey('error_deck'),
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.error_outline_rounded,
                color: Colors.redAccent,
                size: 56,
              ),
              const SizedBox(height: 16),
              const Text(
                'Could Not Generate Flashcards',
                style: TextStyle(
                  color: AppTheme.textMain,
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                _errorMessage!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: AppTheme.textMuted, fontSize: 13),
              ),
              const SizedBox(height: 24),
              ElevatedButton.icon(
                onPressed: _generateCards,
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Retry'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primary,
                  foregroundColor: Colors.white,
                  minimumSize: const Size(140, 48),
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (_cards.isEmpty || _showSetup) {
      return _buildSetupView();
    }

    if (_showResults) {
      return _buildResultsView();
    }

    return _buildDeckView(reduceMotion);
  }

  Widget _buildSetupView() {
    return SingleChildScrollView(
      key: const ValueKey('setup_deck'),
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Column(
              children: [
                Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: AppTheme.surface,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: AppTheme.secondary.withValues(alpha: 0.35),
                    ),
                  ),
                  child: const Icon(
                    Icons.style_rounded,
                    color: AppTheme.secondary,
                    size: 46,
                  ),
                ),
                const SizedBox(height: 18),
                const Text(
                  'Active Recall Flashcards',
                  style: TextStyle(
                    color: AppTheme.textMain,
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Generate front/back revision cards from this PDF and track what you have mastered.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: AppTheme.textMuted,
                    fontSize: 13,
                    height: 1.45,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 28),
          LmQuantitySelector(
            title: 'Deck Size',
            unitSingular: 'Card',
            unitPlural: 'Cards',
            selectedCount: _selectedCount,
            isCustomSelected: _isCustomCount,
            customController: _customCountController,
            customError: _customCountError,
            enabled: !_isGenerating,
            onPresetSelected: (count) {
              setState(() {
                _isCustomCount = false;
                _selectedCount = count;
                _customCountError = null;
              });
            },
            onCustomSelected: () {
              setState(() {
                _isCustomCount = true;
                if (_customCountController.text.trim().isEmpty) {
                  _customCountController.text = _selectedCount.toString();
                }
                _customCountError =
                    validateQuantityInput(_customCountController.text);
              });
            },
            onCustomChanged: (value) {
              final err = validateQuantityInput(value);
              setState(() {
                _customCountError = err;
                if (err == null) {
                  _selectedCount = int.parse(value.trim());
                }
              });
            },
          ),
          const SizedBox(height: 28),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _isGenerating ? null : _generateCards,
              icon: const Icon(Icons.auto_awesome),
              label: const Text('Generate Flashcards'),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primary,
                foregroundColor: Colors.white,
                minimumSize: const Size(double.infinity, 50),
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
            ),
          ),
          if (_cards.isNotEmpty) ...[
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton(
                onPressed: () => setState(() => _showSetup = false),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppTheme.textMain,
                  minimumSize: const Size(double.infinity, 48),
                  side: const BorderSide(color: AppTheme.borderSubtle),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                child: const Text('Resume Current Deck'),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildDeckView(bool reduceMotion) {
    final card = _cards[_currentIndex];
    final masteredCount = _cards.where((c) => c.isMastered).length;
    final progress = (_currentIndex + 1) / _cards.length;

    return Column(
      key: const ValueKey('active_deck'),
      children: [
        if (_isGenerating)
          const LinearProgressIndicator(
            color: AppTheme.primary,
            backgroundColor: AppTheme.surface,
          ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              children: [
                if (_partialWarning != null)
                  Container(
                    width: double.infinity,
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppTheme.pastelAmber,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppTheme.pastelAmberBorder),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.info_outline_rounded,
                          color: AppTheme.warning,
                          size: 18,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _partialWarning!,
                            style: const TextStyle(
                              color: AppTheme.textMain,
                              fontSize: 12,
                              height: 1.35,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Card ${_currentIndex + 1} of ${_cards.length}',
                      style: const TextStyle(
                        color: AppTheme.secondary,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Text(
                      'Mastered $masteredCount / ${_cards.length}',
                      style: const TextStyle(
                        color: Color(0xFF22C55E),
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Semantics(
                  label: 'Deck progress',
                  value:
                      'Card ${_currentIndex + 1} of ${_cards.length}, $masteredCount mastered',
                  child: LinearProgressIndicator(
                    value: progress,
                    backgroundColor: AppTheme.surface,
                    color: AppTheme.primary,
                    minHeight: 6,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                const SizedBox(height: 24),
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onHorizontalDragEnd: (details) {
                      final velocity = details.primaryVelocity ?? 0;
                      if (velocity < -250 && _currentIndex + 1 < _cards.length) {
                        _goToCard(_currentIndex + 1);
                      } else if (velocity > 250 && _currentIndex > 0) {
                        _goToCard(_currentIndex - 1);
                      }
                    },
                    child: Semantics(
                      button: true,
                      label: _showBack
                          ? 'Flashcard answer: ${card.back}'
                          : 'Flashcard prompt: ${card.front}',
                      hint: 'Activate to flip flashcard',
                      child: Material(
                        color: Colors.transparent,
                        child: InkWell(
                          onTap: () => setState(() => _showBack = !_showBack),
                          onFocusChange: (focused) =>
                              setState(() => _cardFocused = focused),
                          borderRadius: BorderRadius.circular(22),
                          child: AnimatedSwitcher(
                            duration: reduceMotion
                                ? Duration.zero
                                : const Duration(milliseconds: 220),
                            child: Container(
                              key: ValueKey('${card.id}_$_showBack'),
                              width: double.infinity,
                              padding: const EdgeInsets.all(24),
                              decoration: BoxDecoration(
                                color: _showBack
                                    ? AppTheme.surfaceElevated
                                    : AppTheme.surface,
                                borderRadius: BorderRadius.circular(22),
                                border: Border.all(
                                  color: _cardFocused
                                      ? AppTheme.secondary
                                      : (_showBack
                                              ? AppTheme.secondary
                                              : AppTheme.primary)
                                          .withValues(alpha: 0.45),
                                  width: _cardFocused ? 2.0 : 1.5,
                                ),
                              ),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text(
                                    _showBack ? 'ANSWER' : 'QUESTION / TERM',
                                    style: TextStyle(
                                      color: _showBack
                                          ? AppTheme.secondary
                                          : AppTheme.primary,
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold,
                                      letterSpacing: 1.2,
                                    ),
                                  ),
                                  const SizedBox(height: 20),
                                  Flexible(
                                    child: SingleChildScrollView(
                                      child: Text(
                                        _showBack ? card.back : card.front,
                                        textAlign: TextAlign.center,
                                        style: const TextStyle(
                                          color: AppTheme.textMain,
                                          fontSize: 19,
                                          fontWeight: FontWeight.w600,
                                          height: 1.45,
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 20),
                                  const Text(
                                    'Tap card to flip · Swipe or use buttons below',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      color: AppTheme.textSubtle,
                                      fontSize: 12,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: _toggleMastered,
                    icon: Icon(
                      card.isMastered
                          ? Icons.check_circle_rounded
                          : Icons.check_circle_outline_rounded,
                      color: card.isMastered
                          ? const Color(0xFF22C55E)
                          : AppTheme.textMuted,
                    ),
                    label: Text(
                      card.isMastered ? 'Mastered' : 'Mark as Mastered',
                    ),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: card.isMastered
                          ? const Color(0xFF22C55E)
                          : AppTheme.textMain,
                      minimumSize: const Size(double.infinity, 48),
                      side: BorderSide(
                        color: card.isMastered
                            ? AppTheme.success
                            : AppTheme.border,
                      ),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _currentIndex > 0
                            ? () => _goToCard(_currentIndex - 1)
                            : null,
                        icon: const Icon(Icons.arrow_back_rounded),
                        label: const Text('Previous'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppTheme.textMain,
                          disabledForegroundColor: AppTheme.textSubtle,
                          minimumSize: const Size(0, 48),
                          side: const BorderSide(color: AppTheme.borderSubtle),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: _isLastCard
                            ? (_isCompleting ? null : _completeSession)
                            : () => _goToCard(_currentIndex + 1),
                        icon: Icon(
                          _isLastCard
                              ? Icons.check_circle_outline_rounded
                              : Icons.arrow_forward_rounded,
                        ),
                        label: Text(_isLastCard ? 'Finish' : 'Next'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppTheme.primary,
                          disabledBackgroundColor:
                              AppTheme.primary.withValues(alpha: 0.25),
                          foregroundColor: Colors.white,
                          disabledForegroundColor: AppTheme.textMuted,
                          minimumSize: const Size(0, 48),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildResultsView() {
    final totalCount = _cards.length;
    final masteredCount = _cards.where((c) => c.isMastered).length;
    final remainingCount = totalCount - masteredCount;
    final pct =
        totalCount == 0 ? 0 : ((masteredCount / totalCount) * 100).round();

    return SingleChildScrollView(
      key: const ValueKey('results_deck'),
      padding: const EdgeInsets.all(24),
      child: Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: AppTheme.surfaceElevated,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: AppTheme.primary.withValues(alpha: 0.35),
              ),
            ),
            child: Column(
              children: [
                Icon(
                  remainingCount == 0
                      ? Icons.emoji_events_rounded
                      : Icons.style_rounded,
                  color: remainingCount == 0
                      ? const Color(0xFFFBBF24)
                      : AppTheme.secondary,
                  size: 52,
                ),
                const SizedBox(height: 12),
                const Text(
                  'Session Complete',
                  style: TextStyle(
                    color: AppTheme.textMuted,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '$masteredCount / $totalCount Mastered',
                  style: const TextStyle(
                    color: AppTheme.textMain,
                    fontSize: 24,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Mastery: $pct%',
                  style: const TextStyle(
                    color: AppTheme.secondary,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: AppTheme.surface,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: AppTheme.borderSubtle),
                        ),
                        child: Text(
                          'Mastered: $masteredCount',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Color(0xFF22C55E),
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: AppTheme.surface,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: AppTheme.borderSubtle),
                        ),
                        child: Text(
                          'Remaining: $remainingCount',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: remainingCount == 0
                                ? AppTheme.textMuted
                                : AppTheme.warning,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () {
                    setState(() {
                      _currentIndex = 0;
                      _showBack = false;
                      _showResults = false;
                      _sessionLogged = false;
                    });
                  },
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppTheme.textMain,
                    side: const BorderSide(color: AppTheme.primary),
                    minimumSize: const Size(0, 48),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  child: const Text('Review Again'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: ElevatedButton(
                  onPressed: () {
                    setState(() {
                      _showSetup = true;
                      _showResults = false;
                    });
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.primary,
                    foregroundColor: Colors.white,
                    minimumSize: const Size(0, 48),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  child: const Text('New Deck'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),
          for (var i = 0; i < _cards.length; i++)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppTheme.surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppTheme.borderSubtle),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Card ${i + 1}: ${_cards[i].front}',
                    style: const TextStyle(
                      color: AppTheme.textMain,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _cards[i].isMastered ? 'Mastered' : 'Remaining',
                    style: TextStyle(
                      color: _cards[i].isMastered
                          ? const Color(0xFF22C55E)
                          : AppTheme.warning,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
