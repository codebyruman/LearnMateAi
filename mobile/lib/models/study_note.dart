/// Represents AI-generated study notes linked to a saved PDF document.
class StudyNote {
  final String id;
  final String documentId;
  final String? userId;
  final String title;
  final String contentMarkdown;
  final DateTime createdAt;
  final DateTime updatedAt;

  const StudyNote({
    required this.id,
    required this.documentId,
    this.userId,
    required this.title,
    required this.contentMarkdown,
    required this.createdAt,
    required this.updatedAt,
  });

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'documentId': documentId,
      'userId': userId,
      'title': title,
      'contentMarkdown': contentMarkdown,
      'createdAt': createdAt.toIso8601String(),
      'updatedAt': updatedAt.toIso8601String(),
    };
  }

  factory StudyNote.fromJson(Map<String, dynamic> json) {
    final createdAt =
        DateTime.tryParse(json['createdAt'] as String? ?? '') ??
            DateTime.now().toUtc();
    final updatedAt =
        DateTime.tryParse(json['updatedAt'] as String? ?? '') ?? createdAt;

    return StudyNote(
      id: json['id'] as String,
      documentId: json['documentId'] as String,
      userId: json['userId'] as String?,
      title: json['title'] as String,
      contentMarkdown: json['contentMarkdown'] as String,
      createdAt: createdAt,
      updatedAt: updatedAt,
    );
  }
}
