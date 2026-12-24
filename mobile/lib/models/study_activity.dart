/// Represents a persisted learning action performed by the student.
class StudyActivity {
  final String id;
  final String documentId;
  final String documentTitle;
  final String activityType; // read | summary | chat | quiz | flashcards
  final String detail;
  final DateTime createdAt;

  const StudyActivity({
    required this.id,
    required this.documentId,
    required this.documentTitle,
    required this.activityType,
    required this.detail,
    required this.createdAt,
  });

  String get typeLabel {
    switch (activityType) {
      case 'summary':
        return 'AI Study Notes';
      case 'chat':
        return 'Chat with PDF';
      case 'quiz':
        return 'AI Quiz';
      case 'flashcards':
        return 'AI Flashcards';
      case 'read':
      default:
        return 'PDF Reader';
    }
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'documentId': documentId,
      'documentTitle': documentTitle,
      'activityType': activityType,
      'detail': detail,
      'createdAt': createdAt.toIso8601String(),
    };
  }

  factory StudyActivity.fromJson(Map<String, dynamic> json) {
    return StudyActivity(
      id: json['id']?.toString() ?? '',
      documentId: json['documentId']?.toString() ?? '',
      documentTitle: json['documentTitle']?.toString() ?? 'Untitled PDF',
      activityType: json['activityType']?.toString() ?? 'read',
      detail: json['detail']?.toString() ?? '',
      createdAt: DateTime.tryParse(json['createdAt'] as String? ?? '') ??
          DateTime.now().toUtc(),
    );
  }
}
