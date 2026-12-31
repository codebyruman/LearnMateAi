/// Key concept pair inside a structured Study Companion summary.
class StudyConcept {
  final String title;
  final String explanation;

  const StudyConcept({
    required this.title,
    required this.explanation,
  });

  Map<String, dynamic> toJson() => {
        'title': title,
        'explanation': explanation,
      };

  factory StudyConcept.fromJson(Map<String, dynamic> json) {
    return StudyConcept(
      title: json['title']?.toString() ?? '',
      explanation: json['explanation']?.toString() ?? '',
    );
  }
}

/// Term and definition pair extracted from the PDF.
class StudyDefinition {
  final String term;
  final String definition;

  const StudyDefinition({
    required this.term,
    required this.definition,
  });

  Map<String, dynamic> toJson() => {
        'term': term,
        'definition': definition,
      };

  factory StudyDefinition.fromJson(Map<String, dynamic> json) {
    return StudyDefinition(
      term: json['term']?.toString() ?? '',
      definition: json['definition']?.toString() ?? '',
    );
  }
}

/// Learning topic and safe YouTube educational search query extracted by Gemini.
class StudyTopic {
  final String name;
  final String description;
  final String searchQuery;
  final String level; // Beginner | Intermediate | Advanced
  final List<int> pageNumbers;

  const StudyTopic({
    required this.name,
    required this.description,
    required this.searchQuery,
    this.level = 'Intermediate',
    this.pageNumbers = const [],
  });

  Uri get youtubeSearchUri {
    final query = searchQuery.trim().isNotEmpty ? searchQuery.trim() : name;
    return Uri.https('www.youtube.com', '/results', {'search_query': query});
  }

  Map<String, dynamic> toJson() => {
        'name': name,
        'description': description,
        'search_query': searchQuery,
        'level': level,
        if (pageNumbers.isNotEmpty) 'page_numbers': pageNumbers,
      };

  factory StudyTopic.fromJson(Map<String, dynamic> json) {
    final name = json['name']?.toString().trim() ?? '';
    final rawPages = json['page_numbers'];
    final parsedPages = rawPages is List
        ? rawPages
            .map((e) => (e as num?)?.toInt())
            .whereType<int>()
            .where((p) => p >= 1)
            .toList()
        : const <int>[];
    return StudyTopic(
      name: name,
      description: json['description']?.toString().trim() ?? '',
      searchQuery: (json['search_query'] ?? json['searchQuery'])
              ?.toString()
              .trim() ??
          name,
      level: json['level']?.toString().trim().isNotEmpty == true
          ? json['level'].toString().trim()
          : 'Intermediate',
      pageNumbers: parsedPages,
    );
  }
}

/// Structured multi-section explanation returned by `/study-companion`.
class StudyCompanionSummary {
  final String title;
  final String overview;
  final String introduction;
  final List<StudyConcept> importantConcepts;
  final List<String> keyPoints;
  final List<StudyDefinition> definitions;
  final List<String> examples;
  final List<String> formulasOrTerms;
  final List<String> revisionNotes;
  final String markdown;

  const StudyCompanionSummary({
    required this.title,
    required this.overview,
    required this.introduction,
    this.importantConcepts = const [],
    this.keyPoints = const [],
    this.definitions = const [],
    this.examples = const [],
    this.formulasOrTerms = const [],
    this.revisionNotes = const [],
    this.markdown = '',
  });

  Map<String, dynamic> toJson() => {
        'title': title,
        'overview': overview,
        'introduction': introduction,
        'important_concepts':
            importantConcepts.map((item) => item.toJson()).toList(),
        'key_points': keyPoints,
        'definitions': definitions.map((item) => item.toJson()).toList(),
        'examples': examples,
        'formulas_or_terms': formulasOrTerms,
        'revision_notes': revisionNotes,
        'markdown': markdown,
      };

  factory StudyCompanionSummary.fromJson(Map<String, dynamic> json) {
    List<String> stringList(dynamic raw) {
      if (raw is! List) return const [];
      return raw
          .map((e) => e.toString().trim())
          .where((e) => e.isNotEmpty)
          .toList();
    }

    final rawConcepts = json['important_concepts'];
    final concepts = rawConcepts is List
        ? rawConcepts
            .whereType<Map>()
            .map((e) => StudyConcept.fromJson(Map<String, dynamic>.from(e)))
            .where((c) => c.title.isNotEmpty || c.explanation.isNotEmpty)
            .toList()
        : const <StudyConcept>[];

    final rawDefs = json['definitions'];
    final definitions = rawDefs is List
        ? rawDefs
            .whereType<Map>()
            .map((e) => StudyDefinition.fromJson(Map<String, dynamic>.from(e)))
            .where((d) => d.term.isNotEmpty || d.definition.isNotEmpty)
            .toList()
        : const <StudyDefinition>[];

    return StudyCompanionSummary(
      title: json['title']?.toString().trim() ?? 'Study Companion',
      overview: json['overview']?.toString().trim() ?? '',
      introduction: json['introduction']?.toString().trim() ?? '',
      importantConcepts: concepts,
      keyPoints: stringList(json['key_points']),
      definitions: definitions,
      examples: stringList(json['examples']),
      formulasOrTerms: stringList(json['formulas_or_terms']),
      revisionNotes: stringList(json['revision_notes']),
      markdown: json['markdown']?.toString().trim() ?? '',
    );
  }
}

/// Represents AI-generated study notes (and optional Study Companion topics)
/// linked to a saved PDF document.
class StudyNote {
  final String id;
  final String documentId;
  final String? userId;
  final String title;
  final String contentMarkdown;
  final StudyCompanionSummary? structuredSummary;
  final List<StudyTopic> topics;
  final DateTime createdAt;
  final DateTime updatedAt;

  const StudyNote({
    required this.id,
    required this.documentId,
    this.userId,
    required this.title,
    required this.contentMarkdown,
    this.structuredSummary,
    this.topics = const [],
    required this.createdAt,
    required this.updatedAt,
  });

  bool get hasCompanionData =>
      structuredSummary != null || topics.isNotEmpty;

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'documentId': documentId,
      'userId': userId,
      'title': title,
      'contentMarkdown': contentMarkdown,
      if (structuredSummary != null)
        'structuredSummary': structuredSummary!.toJson(),
      if (topics.isNotEmpty)
        'topics': topics.map((t) => t.toJson()).toList(),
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

    final rawSummary = json['structuredSummary'];
    final parsedSummary = rawSummary is Map
        ? StudyCompanionSummary.fromJson(Map<String, dynamic>.from(rawSummary))
        : null;

    final rawTopics = json['topics'];
    final parsedTopics = rawTopics is List
        ? rawTopics
            .whereType<Map>()
            .map((t) => StudyTopic.fromJson(Map<String, dynamic>.from(t)))
            .where((t) => t.name.isNotEmpty)
            .toList()
        : const <StudyTopic>[];

    return StudyNote(
      id: json['id'] as String,
      documentId: json['documentId'] as String,
      userId: json['userId'] as String?,
      title: json['title'] as String,
      contentMarkdown: json['contentMarkdown'] as String,
      structuredSummary: parsedSummary,
      topics: parsedTopics,
      createdAt: createdAt,
      updatedAt: updatedAt,
    );
  }
}
