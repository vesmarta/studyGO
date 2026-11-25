import 'package:firebase_auth/firebase_auth.dart';

import '../models/deck.dart';
import '../models/subject.dart';
import '../models/user_model.dart';
import 'firestore_refs.dart';

class HomeApiService {
  /// users/{uid} — fetch the authenticated user's profile
  Future<UserModel> fetchUser() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) throw StateError('Not authenticated');

    final snap = await FirestoreRefs.userDoc.get();
    if (!snap.exists) {
      final data = {
        'name': user.displayName ?? '',
        'email': user.email ?? '',
        'phone': null,
        'avatar': null,
        'created_at': DateTime.now(),
      };
      await FirestoreRefs.userDoc.set(data);
      return UserModel.fromJson({'id': user.uid, ...data});
    }

    final data = snap.data() ?? {};
    return UserModel.fromJson({
      'id': user.uid,
      'name': data['name'] ?? user.displayName ?? '',
      'email': data['email'] ?? user.email ?? '',
      'phone': data['phone'],
      'avatar': data['avatar'],
    });
  }

  /// users/{uid}/subjects
  Future<List<Subject>> fetchSubjects() async {
    final snap = await FirestoreRefs.subjects.orderBy('created_at').get();
    return snap.docs
        .map((d) => Subject.fromJson({'id': d.id, ...d.data()}))
        .toList();
  }

  Future<Subject> createSubject(String name) async {
    final ref = FirestoreRefs.subjects.doc();
    final data = <String, dynamic>{
      'name': name,
      'color': null,
      'chapters_count': 0,
      'documents_count': 0,
      'created_at': DateTime.now(),
    };
    await ref.set(data);
    return Subject.fromJson({'id': ref.id, ...data});
  }

  Future<Subject> updateSubject(String id, String name) async {
    final ref = FirestoreRefs.subjects.doc(id);
    await ref.update({'name': name});
    final snap = await ref.get();
    return Subject.fromJson({'id': snap.id, ...?snap.data()});
  }

  Future<void> deleteSubject(String id) async {
    await FirestoreRefs.subjects.doc(id).delete();
  }

  /// users/{uid}/decks
  Future<List<Deck>> fetchRecentDecks({int limit = 6}) async {
    final snap = await FirestoreRefs.decks
        .orderBy('created_at', descending: true)
        .limit(limit)
        .get();
    return snap.docs
        .map((d) => Deck.fromJson({'id': d.id, ...d.data()}))
        .toList();
  }
}
