/// Represents a scheduled study task or exam revision reminder.
class StudyTask {
  final String id;
  final String title;
  final String? documentId;
  final String? documentTitle;
  final DateTime dueDate;
  final bool isCompleted;
  final DateTime createdAt;

  const StudyTask({
    required this.id,
    required this.title,
    this.documentId,
    this.documentTitle,
    required this.dueDate,
    this.isCompleted = false,
    required this.createdAt,
  });

  StudyTask copyWith({bool? isCompleted}) {
    return StudyTask(
      id: id,
      title: title,
      documentId: documentId,
      documentTitle: documentTitle,
      dueDate: dueDate,
      isCompleted: isCompleted ?? this.isCompleted,
      createdAt: createdAt,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'title': title,
      'documentId': documentId,
      'documentTitle': documentTitle,
      'dueDate': dueDate.toIso8601String(),
      'isCompleted': isCompleted,
      'createdAt': createdAt.toIso8601String(),
    };
  }

  factory StudyTask.fromJson(Map<String, dynamic> json) {
    return StudyTask(
      id: json['id']?.toString() ?? '',
      title: json['title']?.toString() ?? '',
      documentId: json['documentId'] as String?,
      documentTitle: json['documentTitle'] as String?,
      dueDate: DateTime.tryParse(json['dueDate'] as String? ?? '') ??
          DateTime.now().toUtc(),
      isCompleted: json['isCompleted'] as bool? ?? false,
      createdAt: DateTime.tryParse(json['createdAt'] as String? ?? '') ??
          DateTime.now().toUtc(),
    );
  }
}
