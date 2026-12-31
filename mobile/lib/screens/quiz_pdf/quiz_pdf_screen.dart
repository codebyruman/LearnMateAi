import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import '../../models/quiz_question.dart';
import '../../services/ai_quiz_service.dart';
import '../../services/quiz_storage_service.dart';
import '../../services/study_history_service.dart';
import '../../widgets/lm_components.dart';

typedef PdfQuizGenerator = Future<List<QuizQuestion>> Function({
  required String filePath,
  int numQuestions,
  String difficulty,
});

/// Interactive AI Quiz screen linked to a saved PDF document.
class QuizPdfScreen extends StatefulWidget {
  final String documentId;
  final String filePath;
  final String fileName;
  final PdfQuizGenerator? generateQuiz;

  const QuizPdfScreen({
    super.key,
    required this.documentId,
    required this.filePath,
    required this.fileName,
    this.generateQuiz,
  });

  @override
  State<QuizPdfScreen> createState() => _QuizPdfScreenState();
}

class _QuizPdfScreenState extends State<QuizPdfScreen> {
  final TextEditingController _customCountController = TextEditingController();

  List<QuizQuestion> _questions = [];
  List<QuizAttempt> _attempts = [];
  bool _isLoadingSaved = true;
  bool _isGenerating = false;
  String? _errorMessage;
  String? _partialWarning;

  String _selectedDifficulty = 'medium';
  int _selectedCount = 5;
  bool _isCustomCount = false;
  String? _customCountError;
  bool _showSetup = false;

  // Active quiz session state
  int _currentIndex = 0;
  int? _selectedOption;
  bool _answerChecked = false;
  final Map<int, int> _userAnswers = {};
  bool _isCompleted = false;

  @override
  void initState() {
    super.initState();
    _loadSavedData();
  }

  @override
  void dispose() {
    _customCountController.dispose();
    super.dispose();
  }

  Future<void> _loadSavedData() async {
    try {
      final savedQuestions = await QuizStorageService.getSavedQuiz(
        widget.documentId,
      );
      final savedAttempts = await QuizStorageService.getAttempts(
        widget.documentId,
      );
      if (!mounted) return;
      setState(() {
        _questions = savedQuestions;
        _attempts = savedAttempts;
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

  Future<void> _generateNewQuiz() async {
    if (_isGenerating) return;
    final targetCount = _resolveValidatedCount();
    if (targetCount == null) return;

    setState(() {
      _isGenerating = true;
      _errorMessage = null;
      _partialWarning = null;
    });

    try {
      final List<QuizQuestion> questions;
      int requestedCount = targetCount;
      bool complete;

      if (widget.generateQuiz != null) {
        questions = await widget.generateQuiz!(
          filePath: widget.filePath,
          numQuestions: targetCount,
          difficulty: _selectedDifficulty,
        );
        complete = questions.length >= targetCount;
      } else {
        final result = await AiQuizService.generateQuizWithMeta(
          filePath: widget.filePath,
          documentId: widget.documentId,
          numQuestions: targetCount,
          difficulty: _selectedDifficulty,
        );
        questions = result.questions;
        requestedCount = result.requestedCount;
        complete = result.complete;
      }

      if (questions.isEmpty) {
        throw Exception('No quiz questions were generated. Please try again.');
      }

      await QuizStorageService.saveQuiz(widget.documentId, questions);

      if (!mounted) return;
      setState(() {
        _questions = questions;
        _showSetup = false;
        _partialWarning = !complete && questions.length < requestedCount
            ? 'Generated ${questions.length} of $requestedCount requested questions. Showing all distinct verified questions.'
            : null;
        _resetSessionState();
        _isGenerating = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _isGenerating = false;
        _errorMessage = _formatError(error);
      });
    }
  }

  void _resetSessionState() {
    _currentIndex = 0;
    _selectedOption = null;
    _answerChecked = false;
    _userAnswers.clear();
    _isCompleted = false;
  }

  void _checkAnswer() {
    if (_selectedOption == null || _answerChecked) return;
    setState(() {
      _userAnswers[_currentIndex] = _selectedOption!;
      _answerChecked = true;
    });
  }

  Future<void> _nextOrFinish() async {
    if (_currentIndex + 1 < _questions.length) {
      setState(() {
        _currentIndex++;
        _selectedOption = null;
        _answerChecked = false;
      });
      return;
    }

    int score = 0;
    for (var i = 0; i < _questions.length; i++) {
      if (_userAnswers[i] == _questions[i].correctIndex) {
        score++;
      }
    }

    final attempt = QuizAttempt(
      id: 'attempt_${DateTime.now().microsecondsSinceEpoch}',
      documentId: widget.documentId,
      difficulty: _selectedDifficulty,
      score: score,
      totalQuestions: _questions.length,
      completedAt: DateTime.now().toUtc(),
    );

    await QuizStorageService.addAttempt(attempt);
    await StudyHistoryService.logActivity(
      documentId: widget.documentId,
      documentTitle: widget.fileName,
      activityType: 'quiz',
      detail: 'Scored $score/${_questions.length} (${attempt.percentage}%)',
    );
    final updatedAttempts = await QuizStorageService.getAttempts(
      widget.documentId,
    );

    if (!mounted) return;
    setState(() {
      _attempts = updatedAttempts;
      _isCompleted = true;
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
              'AI Quiz',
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
        actions: _questions.isNotEmpty && !_isGenerating && !_showSetup
            ? [
                IconButton(
                  tooltip: 'Quiz Setup',
                  constraints:
                      const BoxConstraints(minWidth: 48, minHeight: 48),
                  onPressed: () => setState(() => _showSetup = true),
                  icon: const Icon(
                    Icons.tune_rounded,
                    color: AppTheme.textMuted,
                  ),
                ),
                IconButton(
                  tooltip: 'Generate New Quiz',
                  constraints:
                      const BoxConstraints(minWidth: 48, minHeight: 48),
                  onPressed: _generateNewQuiz,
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
        key: ValueKey('loading_quiz'),
        child: CircularProgressIndicator(color: AppTheme.primary),
      );
    }

    if (_isGenerating) {
      return Center(
        key: const ValueKey('generating_quiz'),
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(color: AppTheme.primary),
              const SizedBox(height: 20),
              Text(
                'Creating $_selectedCount practice ${_selectedCount == 1 ? 'question' : 'questions'} from your PDF...',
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

    if (_errorMessage != null && _questions.isEmpty) {
      return Center(
        key: const ValueKey('error_quiz'),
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
                'Could Not Generate Quiz',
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
                onPressed: _generateNewQuiz,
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

    if (_questions.isEmpty || _showSetup) {
      return _buildSetupView();
    }

    if (_isCompleted) {
      return _buildResultsView();
    }

    return _buildQuestionView(reduceMotion);
  }

  Widget _buildSetupView() {
    return SingleChildScrollView(
      key: const ValueKey('setup_quiz'),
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
                      color: const Color(0xFFFBBF24).withValues(alpha: 0.35),
                    ),
                  ),
                  child: const Icon(
                    Icons.quiz_rounded,
                    color: Color(0xFFFBBF24),
                    size: 46,
                  ),
                ),
                const SizedBox(height: 18),
                const Text(
                  'Test Your Understanding',
                  style: TextStyle(
                    color: AppTheme.textMain,
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Generate multiple-choice questions with instant explanations from this PDF.',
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
          const Text(
            'Difficulty',
            style: TextStyle(
              color: AppTheme.textMain,
              fontSize: 15,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: ['easy', 'medium', 'hard'].map((level) {
              final selected = _selectedDifficulty == level;
              return ChoiceChip(
                label: Text(level[0].toUpperCase() + level.substring(1)),
                selected: selected,
                selectedColor: AppTheme.primary,
                backgroundColor: AppTheme.surface,
                side: BorderSide(
                  color: selected ? AppTheme.primary : AppTheme.borderSubtle,
                ),
                labelStyle: TextStyle(
                  color: selected ? Colors.white : AppTheme.textMuted,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
                ),
                onSelected: (_) {
                  setState(() => _selectedDifficulty = level);
                },
              );
            }).toList(),
          ),
          const SizedBox(height: 20),
          LmQuantitySelector(
            title: 'Questions',
            unitSingular: 'Question',
            unitPlural: 'Questions',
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
              onPressed: _isGenerating ? null : _generateNewQuiz,
              icon: const Icon(Icons.auto_awesome),
              label: const Text('Generate Quiz'),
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
          if (_questions.isNotEmpty) ...[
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
                child: const Text('Resume Current Quiz'),
              ),
            ),
          ],
          if (_attempts.isNotEmpty) ...[
            const SizedBox(height: 28),
            const Text(
              'Previous Attempts',
              style: TextStyle(
                color: AppTheme.textMain,
                fontSize: 15,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 10),
            for (final attempt in _attempts.take(3))
              Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: AppTheme.surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppTheme.borderSubtle),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      '${attempt.difficulty.toUpperCase()} · ${attempt.score}/${attempt.totalQuestions}',
                      style: const TextStyle(color: AppTheme.textMain),
                    ),
                    Text(
                      '${attempt.percentage}%',
                      style: const TextStyle(
                        color: AppTheme.secondary,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _buildQuestionView(bool reduceMotion) {
    final question = _questions[_currentIndex];
    final progress = (_currentIndex + 1) / _questions.length;

    return Column(
      key: const ValueKey('question_quiz'),
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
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
                if (_errorMessage != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text(
                      _errorMessage!,
                      style: const TextStyle(
                        color: Colors.redAccent,
                        fontSize: 12,
                      ),
                    ),
                  ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Question ${_currentIndex + 1} of ${_questions.length}',
                      style: const TextStyle(
                        color: AppTheme.secondary,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Text(
                      '${(progress * 100).round()}%',
                      style: const TextStyle(color: AppTheme.textMuted),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Semantics(
                  label: 'Quiz progress',
                  value: '${(progress * 100).round()}%',
                  child: LinearProgressIndicator(
                    value: progress,
                    backgroundColor: AppTheme.surface,
                    color: AppTheme.primary,
                    minHeight: 6,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                const SizedBox(height: 20),
                AnimatedSwitcher(
                  duration: reduceMotion
                      ? Duration.zero
                      : const Duration(milliseconds: 180),
                  child: Column(
                    key: ValueKey('question_$_currentIndex'),
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(18),
                        decoration: BoxDecoration(
                          color: AppTheme.surface,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: AppTheme.borderSubtle),
                        ),
                        child: Text(
                          question.question,
                          style: const TextStyle(
                            color: AppTheme.textMain,
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            height: 1.45,
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      for (var i = 0; i < question.options.length; i++)
                        _QuizOptionCard(
                          letter: String.fromCharCode(65 + i),
                          text: question.options[i],
                          isSelected: _selectedOption == i,
                          isCorrect: question.correctIndex == i,
                          answerChecked: _answerChecked,
                          onTap: _answerChecked
                              ? null
                              : () {
                                  setState(() => _selectedOption = i);
                                },
                        ),
                      if (_answerChecked) ...[
                        const SizedBox(height: 12),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: AppTheme.surfaceElevated,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: AppTheme.secondary.withValues(alpha: 0.35),
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Explanation',
                                style: TextStyle(
                                  color: AppTheme.secondary,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 13,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                question.explanation,
                                style: const TextStyle(
                                  color: AppTheme.textBody,
                                  fontSize: 13,
                                  height: 1.45,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
          decoration: const BoxDecoration(
            color: AppTheme.surface,
            border: Border(top: BorderSide(color: AppTheme.borderSubtle)),
          ),
          child: ElevatedButton(
            onPressed: _selectedOption == null
                ? null
                : (_answerChecked ? _nextOrFinish : _checkAnswer),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primary,
              disabledBackgroundColor:
                  AppTheme.primary.withValues(alpha: 0.25),
              foregroundColor: Colors.white,
              disabledForegroundColor: AppTheme.textMuted,
              minimumSize: const Size(double.infinity, 50),
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            child: Text(
              _answerChecked
                  ? (_currentIndex + 1 < _questions.length
                      ? 'Next Question'
                      : 'Finish Quiz')
                  : 'Check Answer',
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildResultsView() {
    final latest = _attempts.isNotEmpty ? _attempts.first : null;
    final score = latest?.score ?? 0;
    final total = latest?.totalQuestions ?? _questions.length;
    final pct = latest?.percentage ?? 0;

    return SingleChildScrollView(
      key: const ValueKey('results_quiz'),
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
                const Icon(
                  Icons.emoji_events_rounded,
                  color: Color(0xFFFBBF24),
                  size: 52,
                ),
                const SizedBox(height: 12),
                Text(
                  '$score / $total Correct',
                  style: const TextStyle(
                    color: AppTheme.textMain,
                    fontSize: 24,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Accuracy: $pct%',
                  style: const TextStyle(
                    color: AppTheme.secondary,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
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
                    setState(_resetSessionState);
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
                  child: const Text('Retake Quiz'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: ElevatedButton(
                  onPressed: _generateNewQuiz,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.primary,
                    foregroundColor: Colors.white,
                    minimumSize: const Size(0, 48),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  child: const Text('New Quiz'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),
          for (var i = 0; i < _questions.length; i++)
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
                    'Q${i + 1}: ${_questions[i].question}',
                    style: const TextStyle(
                      color: AppTheme.textMain,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Correct: ${_questions[i].options[_questions[i].correctIndex]}',
                    style: const TextStyle(
                      color: Color(0xFF22C55E),
                      fontSize: 13,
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

class _QuizOptionCard extends StatefulWidget {
  final String letter;
  final String text;
  final bool isSelected;
  final bool isCorrect;
  final bool answerChecked;
  final VoidCallback? onTap;

  const _QuizOptionCard({
    required this.letter,
    required this.text,
    required this.isSelected,
    required this.isCorrect,
    required this.answerChecked,
    required this.onTap,
  });

  @override
  State<_QuizOptionCard> createState() => _QuizOptionCardState();
}

class _QuizOptionCardState extends State<_QuizOptionCard> {
  bool _isFocused = false;

  @override
  Widget build(BuildContext context) {
    Color borderColor =
        _isFocused ? AppTheme.secondary : AppTheme.borderSubtle;
    Color fillColor = AppTheme.surface;
    Color badgeColor = AppTheme.surfaceElevated;
    Color badgeTextColor = AppTheme.textMuted;
    IconData? trailingIcon;
    Color? trailingColor;

    if (widget.answerChecked) {
      if (widget.isCorrect) {
        borderColor = const Color(0xFF22C55E);
        fillColor = const Color(0xFF22C55E).withValues(alpha: 0.14);
        badgeColor = const Color(0xFF22C55E).withValues(alpha: 0.25);
        badgeTextColor = const Color(0xFF22C55E);
        trailingIcon = Icons.check_circle_rounded;
        trailingColor = const Color(0xFF22C55E);
      } else if (widget.isSelected) {
        borderColor = Colors.redAccent;
        fillColor = Colors.redAccent.withValues(alpha: 0.14);
        badgeColor = Colors.redAccent.withValues(alpha: 0.25);
        badgeTextColor = Colors.redAccent;
        trailingIcon = Icons.cancel_rounded;
        trailingColor = Colors.redAccent;
      }
    } else if (widget.isSelected) {
      borderColor = _isFocused ? AppTheme.secondary : AppTheme.primary;
      fillColor = AppTheme.primary.withValues(alpha: 0.18);
      badgeColor = AppTheme.primary;
      badgeTextColor = Colors.white;
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Semantics(
        button: true,
        selected: widget.isSelected,
        enabled: !widget.answerChecked,
        label: 'Option ${widget.letter}: ${widget.text}',
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 52),
          child: InkWell(
            onTap: widget.onTap,
            onFocusChange: (focused) => setState(() => _isFocused = focused),
            borderRadius: BorderRadius.circular(14),
            child: Ink(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
              decoration: BoxDecoration(
                color: fillColor,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: borderColor,
                  width: _isFocused || widget.isSelected ? 1.6 : 1.2,
                ),
              ),
              child: Row(
                children: [
                  Container(
                    width: 28,
                    height: 28,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: badgeColor,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      widget.letter,
                      style: TextStyle(
                        color: badgeTextColor,
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      widget.text,
                      style: const TextStyle(
                        color: AppTheme.textMain,
                        fontSize: 14,
                        height: 1.35,
                      ),
                    ),
                  ),
                  if (trailingIcon != null) ...[
                    const SizedBox(width: 8),
                    Icon(trailingIcon, color: trailingColor, size: 20),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
