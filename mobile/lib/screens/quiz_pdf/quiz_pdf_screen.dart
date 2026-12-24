import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import '../../models/quiz_question.dart';
import '../../services/ai_quiz_service.dart';
import '../../services/quiz_storage_service.dart';
import '../../services/study_history_service.dart';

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
  final PdfQuizGenerator generateQuiz;

  const QuizPdfScreen({
    super.key,
    required this.documentId,
    required this.filePath,
    required this.fileName,
    this.generateQuiz = AiQuizService.generateQuiz,
  });

  @override
  State<QuizPdfScreen> createState() => _QuizPdfScreenState();
}

class _QuizPdfScreenState extends State<QuizPdfScreen> {
  List<QuizQuestion> _questions = [];
  List<QuizAttempt> _attempts = [];
  bool _isLoadingSaved = true;
  bool _isGenerating = false;
  String? _errorMessage;

  String _selectedDifficulty = 'medium';
  int _selectedCount = 5;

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

  Future<void> _generateNewQuiz() async {
    if (_isGenerating) return;

    setState(() {
      _isGenerating = true;
      _errorMessage = null;
    });

    try {
      final questions = await widget.generateQuiz(
        filePath: widget.filePath,
        numQuestions: _selectedCount,
        difficulty: _selectedDifficulty,
      );

      if (questions.isEmpty) {
        throw Exception('No quiz questions were generated. Please try again.');
      }

      await QuizStorageService.saveQuiz(widget.documentId, questions);

      if (!mounted) return;
      setState(() {
        _questions = questions;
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
    return Scaffold(
      backgroundColor: AppTheme.background,
      appBar: AppBar(
        backgroundColor: AppTheme.surface,
        foregroundColor: Colors.white,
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
                color: Color(0xFF94A3B8),
              ),
            ),
          ],
        ),
        actions: _questions.isNotEmpty && !_isGenerating
            ? [
                IconButton(
                  tooltip: 'Generate New Quiz',
                  onPressed: _generateNewQuiz,
                  icon: const Icon(
                    Icons.refresh_rounded,
                    color: AppTheme.secondary,
                  ),
                ),
              ]
            : null,
      ),
      body: SafeArea(child: _buildBody()),
    );
  }

  Widget _buildBody() {
    if (_isLoadingSaved) {
      return const Center(
        child: CircularProgressIndicator(color: AppTheme.primary),
      );
    }

    if (_isGenerating) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(color: AppTheme.primary),
              SizedBox(height: 20),
              Text(
                'Creating practice questions from your PDF...',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Color(0xFFF8FAFC),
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
                  color: Color(0xFFF8FAFC),
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                _errorMessage!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
              ),
              const SizedBox(height: 24),
              ElevatedButton.icon(
                onPressed: _generateNewQuiz,
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Retry'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primary,
                  foregroundColor: Colors.white,
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (_questions.isEmpty) {
      return _buildSetupView();
    }

    if (_isCompleted) {
      return _buildResultsView();
    }

    return _buildQuestionView();
  }

  Widget _buildSetupView() {
    return SingleChildScrollView(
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
                    color: Color(0xFFF8FAFC),
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Generate multiple-choice questions with instant explanations from this PDF.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
                ),
              ],
            ),
          ),
          const SizedBox(height: 28),
          const Text(
            'Difficulty',
            style: TextStyle(
              color: Color(0xFFF8FAFC),
              fontSize: 15,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 10,
            children: ['easy', 'medium', 'hard'].map((level) {
              final selected = _selectedDifficulty == level;
              return ChoiceChip(
                label: Text(level[0].toUpperCase() + level.substring(1)),
                selected: selected,
                selectedColor: AppTheme.primary,
                backgroundColor: AppTheme.surface,
                labelStyle: TextStyle(
                  color: selected ? Colors.white : const Color(0xFF94A3B8),
                ),
                onSelected: (_) {
                  setState(() => _selectedDifficulty = level);
                },
              );
            }).toList(),
          ),
          const SizedBox(height: 20),
          const Text(
            'Questions',
            style: TextStyle(
              color: Color(0xFFF8FAFC),
              fontSize: 15,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 10,
            children: [5, 10].map((count) {
              final selected = _selectedCount == count;
              return ChoiceChip(
                label: Text('$count Questions'),
                selected: selected,
                selectedColor: AppTheme.primary,
                backgroundColor: AppTheme.surface,
                labelStyle: TextStyle(
                  color: selected ? Colors.white : const Color(0xFF94A3B8),
                ),
                onSelected: (_) {
                  setState(() => _selectedCount = count);
                },
              );
            }).toList(),
          ),
          const SizedBox(height: 28),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _generateNewQuiz,
              icon: const Icon(Icons.auto_awesome),
              label: const Text('Generate Quiz'),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primary,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 16),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
            ),
          ),
          if (_attempts.isNotEmpty) ...[
            const SizedBox(height: 28),
            const Text(
              'Previous Attempts',
              style: TextStyle(
                color: Color(0xFFF8FAFC),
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
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      '${attempt.difficulty.toUpperCase()} · ${attempt.score}/${attempt.totalQuestions}',
                      style: const TextStyle(color: Color(0xFFE2E8F0)),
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

  Widget _buildQuestionView() {
    final question = _questions[_currentIndex];
    final progress = (_currentIndex + 1) / _questions.length;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_errorMessage != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                _errorMessage!,
                style: const TextStyle(color: Colors.redAccent, fontSize: 12),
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
                style: const TextStyle(color: Color(0xFF94A3B8)),
              ),
            ],
          ),
          const SizedBox(height: 8),
          LinearProgressIndicator(
            value: progress,
            backgroundColor: AppTheme.surface,
            color: AppTheme.primary,
            minHeight: 6,
            borderRadius: BorderRadius.circular(4),
          ),
          const SizedBox(height: 20),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: AppTheme.surface,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Text(
              question.question,
              style: const TextStyle(
                color: Color(0xFFF8FAFC),
                fontSize: 16,
                fontWeight: FontWeight.w600,
                height: 1.45,
              ),
            ),
          ),
          const SizedBox(height: 16),
          for (var i = 0; i < question.options.length; i++)
            _buildOptionCard(question, i),
          if (_answerChecked) ...[
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppTheme.surface,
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
                      color: Color(0xFFE2E8F0),
                      fontSize: 13,
                      height: 1.45,
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: _selectedOption == null
                  ? null
                  : (_answerChecked ? _nextOrFinish : _checkAnswer),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primary,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 15),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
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
      ),
    );
  }

  Widget _buildOptionCard(QuizQuestion question, int index) {
    final isSelected = _selectedOption == index;
    final isCorrect = question.correctIndex == index;

    Color borderColor = Colors.white.withValues(alpha: 0.08);
    Color fillColor = AppTheme.surface;

    if (_answerChecked) {
      if (isCorrect) {
        borderColor = const Color(0xFF22C55E);
        fillColor = const Color(0xFF22C55E).withValues(alpha: 0.14);
      } else if (isSelected) {
        borderColor = Colors.redAccent;
        fillColor = Colors.redAccent.withValues(alpha: 0.14);
      }
    } else if (isSelected) {
      borderColor = AppTheme.primary;
      fillColor = AppTheme.primary.withValues(alpha: 0.18);
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: InkWell(
        onTap: _answerChecked
            ? null
            : () {
                setState(() => _selectedOption = index);
              },
        borderRadius: BorderRadius.circular(14),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(15),
          decoration: BoxDecoration(
            color: fillColor,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: borderColor, width: 1.3),
          ),
          child: Text(
            question.options[index],
            style: const TextStyle(color: Color(0xFFE2E8F0), fontSize: 14),
          ),
        ),
      ),
    );
  }

  Widget _buildResultsView() {
    final latest = _attempts.isNotEmpty ? _attempts.first : null;
    final score = latest?.score ?? 0;
    final total = latest?.totalQuestions ?? _questions.length;
    final pct = latest?.percentage ?? 0;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: AppTheme.surface,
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
                    color: Colors.white,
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
                    foregroundColor: Colors.white,
                    side: const BorderSide(color: AppTheme.primary),
                    padding: const EdgeInsets.symmetric(vertical: 14),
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
                    padding: const EdgeInsets.symmetric(vertical: 14),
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
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Q${i + 1}: ${_questions[i].question}',
                    style: const TextStyle(
                      color: Colors.white,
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
