import 'json_utils.dart';

class Deck {
  final String id;
  final String? subjectId;
  final String title;
  final int flashcardsCount;
  final DateTime createdAt;

  const Deck({
    required this.id,
    this.subjectId,
    required this.title,
    this.flashcardsCount = 0,
    required this.createdAt,
  });

  factory Deck.fromJson(Map<String, dynamic> json) {
    return Deck(
      id: json['id'].toString(),
      subjectId: jsonString(json['subject_id']),
      title: json['title'] as String,
      flashcardsCount: jsonInt(json['flashcards_count']),
      createdAt: jsonDate(json['created_at']),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    if (subjectId != null) 'subject_id': subjectId,
    'title': title,
    'flashcards_count': flashcardsCount,
    'created_at': createdAt.toIso8601String(),
  };
}
