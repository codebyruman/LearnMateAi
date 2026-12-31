/// Represents a cited PDF chunk returned by `/rag/ask`.
class RagSourceReference {
  final String documentId;
  final int pageNumber;
  final int? pageEnd;
  final int chunkIndex;
  final String excerpt;
  final double similarity;

  const RagSourceReference({
    required this.documentId,
    required this.pageNumber,
    this.pageEnd,
    required this.chunkIndex,
    required this.excerpt,
    required this.similarity,
  });

  String get pageLabel {
    if (pageEnd != null && pageEnd! > pageNumber) {
      return 'Pages $pageNumber-$pageEnd';
    }
    return 'Page $pageNumber';
  }

  Map<String, dynamic> toJson() {
    return {
      'document_id': documentId,
      'page_number': pageNumber,
      if (pageEnd != null) 'page_end': pageEnd,
      'chunk_index': chunkIndex,
      'excerpt': excerpt,
      'similarity': similarity,
    };
  }

  factory RagSourceReference.fromJson(
    Map<String, dynamic> json, {
    String fallbackDocumentId = '',
  }) {
    final page = (json['page_number'] as num?)?.toInt() ?? 1;
    final end = (json['page_end'] as num?)?.toInt();
    return RagSourceReference(
      documentId: (json['document_id'] ?? fallbackDocumentId).toString(),
      pageNumber: page < 1 ? 1 : page,
      pageEnd: end != null && end >= 1 ? end : null,
      chunkIndex: (json['chunk_index'] as num?)?.toInt() ?? 0,
      excerpt: json['excerpt']?.toString() ?? '',
      similarity: (json['similarity'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

/// Represents a single message in a PDF-grounded AI chat session.
class ChatMessage {
  final String id;
  final String documentId;
  final String role; // 'user' | 'assistant'
  final String text;
  final bool grounded;
  final List<RagSourceReference> sources;
  final DateTime createdAt;

  const ChatMessage({
    required this.id,
    required this.documentId,
    required this.role,
    required this.text,
    this.grounded = true,
    this.sources = const [],
    required this.createdAt,
  });

  bool get isUser => role == 'user';

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'documentId': documentId,
      'role': role,
      'text': text,
      'grounded': grounded,
      if (sources.isNotEmpty)
        'sources': sources.map((s) => s.toJson()).toList(),
      'createdAt': createdAt.toIso8601String(),
    };
  }

  factory ChatMessage.fromJson(Map<String, dynamic> json) {
    final docId = json['documentId'] as String;
    final rawSources = json['sources'];
    final parsedSources = rawSources is List
        ? rawSources
            .whereType<Map>()
            .map(
              (s) => RagSourceReference.fromJson(
                Map<String, dynamic>.from(s),
                fallbackDocumentId: docId,
              ),
            )
            .toList()
        : const <RagSourceReference>[];

    return ChatMessage(
      id: json['id'] as String,
      documentId: docId,
      role: json['role'] as String,
      text: json['text'] as String,
      grounded: json['grounded'] as bool? ?? true,
      sources: parsedSources,
      createdAt: DateTime.tryParse(json['createdAt'] as String? ?? '') ??
          DateTime.now().toUtc(),
    );
  }
}
