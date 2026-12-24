/// Represents an active-recall flashcard generated from a PDF document.
class Flashcard {
  final String id;
  final String documentId;
  final String front;
  final String back;
  final bool isMastered;
  final DateTime createdAt;

  const Flashcard({
    required this.id,
    required this.documentId,
    required this.front,
    required this.back,
    this.isMastered = false,
    required this.createdAt,
  });

  Flashcard copyWith({bool? isMastered}) {
    return Flashcard(
      id: id,
      documentId: documentId,
      front: front,
      back: back,
      isMastered: isMastered ?? this.isMastered,
      createdAt: createdAt,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'documentId': documentId,
      'front': front,
      'back': back,
      'isMastered': isMastered,
      'createdAt': createdAt.toIso8601String(),
    };
  }

  factory Flashcard.fromJson(
    Map<String, dynamic> json, {
    String fallbackDocumentId = '',
  }) {
    return Flashcard(
      id: json['id']?.toString() ?? '',
      documentId: json['documentId']?.toString() ?? fallbackDocumentId,
      front: json['front']?.toString() ?? '',
      back: json['back']?.toString() ?? '',
      isMastered: json['isMastered'] as bool? ?? false,
      createdAt: DateTime.tryParse(json['createdAt'] as String? ?? '') ??
          DateTime.now().toUtc(),
    );
  }
}
