import '../models/json_utils.dart';
import 'firestore_refs.dart';

DateTime _dayOnly(DateTime d) => DateTime(d.year, d.month, d.day);
String _dayKey(DateTime d) => '${d.year}-${d.month}-${d.day}';

class StatsData {
  final Map<String, dynamic> courses;
  final Map<String, dynamic> sources;
  final Map<String, dynamic> ai;
  final Map<String, dynamic> social;
  final List<Map<String, dynamic>> activity;
  final List<Map<String, dynamic>> recentActivity;

  const StatsData({
    required this.courses,
    required this.sources,
    required this.ai,
    required this.social,
    required this.activity,
    required this.recentActivity,
  });

  factory StatsData.fromJson(Map<String, dynamic> json) {
    return StatsData(
      courses: Map<String, dynamic>.from(json['courses'] as Map),
      sources: Map<String, dynamic>.from(json['sources'] as Map),
      ai: Map<String, dynamic>.from(json['ai'] as Map),
      social: Map<String, dynamic>.from(json['social'] as Map),
      activity: (json['activity'] as List)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList(),
      recentActivity: (json['recent_activity'] as List)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList(),
    );
  }
}

/// Aggregates everything the stats screen shows directly from Firestore.
class StatsApiService {
  static const _weekdayLabels = [
    'Mon',
    'Tue',
    'Wed',
    'Thu',
    'Fri',
    'Sat',
    'Sun',
  ];
  static const _monthLabels = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  Future<StatsData?> fetchStats() async {
    try {
      final coursesSnap = await FirestoreRefs.courses.get();

      var sourcesTotal = 0;
      var pdf = 0;
      var docx = 0;
      var image = 0;
      var aiTotal = 0;
      var flashcardSets = 0;
      var summaries = 0;
      var quizSets = 0;
      var flashcardItems = 0;
      var quizQuestions = 0;

      final events = <DateTime>[];
      final recent = <Map<String, dynamic>>[];

      for (final course in coursesSnap.docs) {
        events.add(jsonDate(course.data()['created_at']));

        final sources = await FirestoreRefs.courseSources(course.id).get();
        for (final doc in sources.docs) {
          final data = doc.data();
          sourcesTotal++;
          switch (data['type']) {
            case 'pdf':
              pdf++;
            case 'docx':
              docx++;
            case 'image':
              image++;
          }
          events.add(jsonDate(data['created_at']));
        }

        final aiDocs = await FirestoreRefs.courseAi(course.id).get();
        for (final doc in aiDocs.docs) {
          final data = doc.data();
          aiTotal++;
          final tool = data['tool'] as String? ?? 'qcm';
          final content = data['content'];
          switch (tool) {
            case 'flashcards':
              flashcardSets++;
              if (content is Map && content['flashcards'] is List) {
                flashcardItems += (content['flashcards'] as List).length;
              }
            case 'summary':
              summaries++;
            default:
              quizSets++;
              if (content is Map && content['questions'] is List) {
                quizQuestions += (content['questions'] as List).length;
              }
          }

          final created = jsonDate(data['created_at']);
          events.add(created);
          recent.add({
            'tool': tool,
            'title': data['title'] ?? '',
            'created_at': _formatDay(created),
            '_ts': created,
          });
        }
      }

      final today = _dayOnly(DateTime.now());
      final countsByDay = <String, int>{};
      for (final event in events) {
        final key = _dayKey(event);
        countsByDay[key] = (countsByDay[key] ?? 0) + 1;
      }
      final activity = List.generate(7, (i) {
        final day = today.subtract(Duration(days: 6 - i));
        return {
          'date': _weekdayLabels[day.weekday - 1],
          'count': countsByDay[_dayKey(day)] ?? 0,
        };
      });

      recent.sort(
        (a, b) => (b['_ts'] as DateTime).compareTo(a['_ts'] as DateTime),
      );
      final recentActivity = recent.take(5).map((item) {
        return {
          'tool': item['tool'],
          'title': item['title'],
          'created_at': item['created_at'],
        };
      }).toList();

      return StatsData(
        courses: {'total': coursesSnap.docs.length},
        sources: {
          'total': sourcesTotal,
          'pdf': pdf,
          'docx': docx,
          'image': image,
        },
        ai: {
          'total_generations': aiTotal,
          'flashcard_sets': flashcardSets,
          'summaries': summaries,
          'quiz_sets': quizSets,
          'flashcard_items': flashcardItems,
          'quiz_questions': quizQuestions,
        },
        social: const {},
        activity: activity,
        recentActivity: recentActivity,
      );
    } catch (_) {
      return null;
    }
  }

  String _formatDay(DateTime d) => '${_monthLabels[d.month - 1]} ${d.day}';
}
