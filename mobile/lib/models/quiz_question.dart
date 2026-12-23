/// A single multiple-choice question generated from a PDF document.
class QuizQuestion {
  final String id;
  final String question;
  final List<String> options;
  final int correctIndex;
  final String explanation;

  const QuizQuestion({
    required this.id,
    required this.question,
    required this.options,
    required this.correctIndex,
    required this.explanation,
  });

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'question': question,
      'options': options,
      'correct_index': correctIndex,
      'explanation': explanation,
    };
  }

  factory QuizQuestion.fromJson(Map<String, dynamic> json) {
    final rawOptions = (json['options'] as List<dynamic>? ?? [])
        .map((e) => e.toString())
        .toList();
    return QuizQuestion(
      id: json['id']?.toString() ?? '',
      question: json['question']?.toString() ?? '',
      options: rawOptions,
      correctIndex: (json['correct_index'] as num?)?.toInt() ?? 0,
      explanation: json['explanation']?.toString() ?? '',
    );
  }
}

/// Records a completed quiz attempt for a document.
class QuizAttempt {
  final String id;
  final String documentId;
  final String difficulty;
  final int score;
  final int totalQuestions;
  final DateTime completedAt;

  const QuizAttempt({
    required this.id,
    required this.documentId,
    required this.difficulty,
    required this.score,
    required this.totalQuestions,
    required this.completedAt,
  });

  int get percentage =>
      totalQuestions == 0 ? 0 : ((score / totalQuestions) * 100).round();

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'documentId': documentId,
      'difficulty': difficulty,
      'score': score,
      'totalQuestions': totalQuestions,
      'completedAt': completedAt.toIso8601String(),
    };
  }

  factory QuizAttempt.fromJson(Map<String, dynamic> json) {
    return QuizAttempt(
      id: json['id'] as String,
      documentId: json['documentId'] as String,
      difficulty: json['difficulty'] as String? ?? 'medium',
      score: (json['score'] as num).toInt(),
      totalQuestions: (json['totalQuestions'] as num).toInt(),
      completedAt: DateTime.tryParse(json['completedAt'] as String? ?? '') ??
          DateTime.now().toUtc(),
    );
  }
}
