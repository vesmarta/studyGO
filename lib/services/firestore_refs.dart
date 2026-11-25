import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

/// Per-user Firestore layout:
/// users/{uid}
///   courses/{courseId}
///     sources/{sourceId}
///     ai/{contentId}
///   subjects/{subjectId}
///   decks/{deckId}
class FirestoreRefs {
  FirestoreRefs._();

  static FirebaseFirestore get db => FirebaseFirestore.instance;

  static String get uid {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) throw StateError('Not authenticated');
    return user.uid;
  }

  static DocumentReference<Map<String, dynamic>> get userDoc =>
      db.collection('users').doc(uid);

  static CollectionReference<Map<String, dynamic>> get subjects =>
      userDoc.collection('subjects');

  static CollectionReference<Map<String, dynamic>> get courses =>
      userDoc.collection('courses');

  static CollectionReference<Map<String, dynamic>> get decks =>
      userDoc.collection('decks');

  static CollectionReference<Map<String, dynamic>> courseSources(
    String courseId,
  ) => courses.doc(courseId).collection('sources');

  static CollectionReference<Map<String, dynamic>> courseAi(String courseId) =>
      courses.doc(courseId).collection('ai');
}
