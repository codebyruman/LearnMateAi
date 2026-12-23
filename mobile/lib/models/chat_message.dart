/// Represents a single message in a PDF-grounded AI chat session.
class ChatMessage {
  final String id;
  final String documentId;
  final String role; // 'user' | 'assistant'
  final String text;
  final DateTime createdAt;

  const ChatMessage({
    required this.id,
    required this.documentId,
    required this.role,
    required this.text,
    required this.createdAt,
  });

  bool get isUser => role == 'user';

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'documentId': documentId,
      'role': role,
      'text': text,
      'createdAt': createdAt.toIso8601String(),
    };
  }

  factory ChatMessage.fromJson(Map<String, dynamic> json) {
    return ChatMessage(
      id: json['id'] as String,
      documentId: json['documentId'] as String,
      role: json['role'] as String,
      text: json['text'] as String,
      createdAt: DateTime.tryParse(json['createdAt'] as String? ?? '') ??
          DateTime.now().toUtc(),
    );
  }
}
