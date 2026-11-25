import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../models/course.dart';
import 'firestore_refs.dart';
import 'legacy_ai_backend.dart';

class CourseApiService {
  /// users/{uid}/courses
  Future<List<Course>> fetchCourses({
    CourseTab tab = CourseTab.all,
    CourseSort sort = CourseSort.recent,
    String search = '',
  }) async {
    final snap = await FirestoreRefs.courses.get();
    var courses = snap.docs
        .map((d) => Course.fromJson({'id': d.id, ...d.data()}))
        .toList();

    courses = switch (tab) {
      CourseTab.all => courses,
      CourseTab.mine => courses.where((c) => c.isMine).toList(),
      CourseTab.saved => courses.where((c) => c.isSaved).toList(),
    };

    final query = search.trim().toLowerCase();
    if (query.isNotEmpty) {
      courses = courses
          .where((c) => c.title.toLowerCase().contains(query))
          .toList();
    }

    courses.sort((a, b) {
      switch (sort) {
        case CourseSort.alpha:
          return a.title.toLowerCase().compareTo(b.title.toLowerCase());
        case CourseSort.favorite:
          if (a.isFavorite != b.isFavorite) return a.isFavorite ? -1 : 1;
          return b.updatedAt.compareTo(a.updatedAt);
        case CourseSort.recent:
          return b.updatedAt.compareTo(a.updatedAt);
      }
    });

    return courses;
  }

  Future<Map<String, dynamic>> createCourse({
    required String title,
    String? description,
    String? color,
    String? icon,
    String visibility = 'private',
  }) async {
    try {
      final ref = FirestoreRefs.courses.doc();
      final now = DateTime.now();
      final ownerName =
          FirebaseAuth.instance.currentUser?.displayName ?? '';
      final data = <String, dynamic>{
        'title': title,
        'description': description,
        'color': color,
        'icon': icon,
        'visibility': visibility,
        'is_favorite': false,
        'is_saved': false,
        'is_mine': true,
        'owner_name': ownerName,
        'legacy_id': null,
        'created_at': now,
        'updated_at': now,
      };
      await ref.set(data);

      // Mirror to the Laravel backend so AI generation has course context.
      unawaited(
        LegacyAiBackend.createCourse(
          title: title,
          description: description,
          color: color,
          icon: icon,
          visibility: visibility,
        ).then((legacyId) {
          if (legacyId != null) {
            ref.update({'legacy_id': legacyId});
          }
        }),
      );

      return {
        'success': true,
        'data': {'id': ref.id, ...data},
      };
    } catch (_) {
      return {'success': false, 'message': 'Failed to create'};
    }
  }

  Future<Map<String, dynamic>> updateCourse(
    String id, {
    String? title,
    String? description,
    String? color,
    String? icon,
    String? visibility,
  }) async {
    try {
      final updates = <String, dynamic>{
        'updated_at': DateTime.now(),
        if (title != null) 'title': title,
        if (description != null) 'description': description,
        if (color != null) 'color': color,
        if (icon != null) 'icon': icon,
        if (visibility != null) 'visibility': visibility,
      };
      await FirestoreRefs.courses.doc(id).update(updates);
      return {'success': true};
    } catch (_) {
      return {'success': false, 'message': 'Failed to update'};
    }
  }

  Future<Map<String, dynamic>> deleteCourse(String id) async {
    try {
      final ref = FirestoreRefs.courses.doc(id);
      final snap = await ref.get();
      final legacyId = snap.data()?['legacy_id'] as String?;
      unawaited(LegacyAiBackend.deleteCourse(legacyId));

      await _deleteAll(FirestoreRefs.courseSources(id));
      await _deleteAll(FirestoreRefs.courseAi(id));
      await ref.delete();
      return {'success': true};
    } catch (_) {
      return {'success': false, 'message': 'Failed to delete'};
    }
  }

  Future<Map<String, dynamic>> toggleFavorite(String id) async {
    try {
      final ref = FirestoreRefs.courses.doc(id);
      final snap = await ref.get();
      final next = snap.data()?['is_favorite'] != true;
      await ref.update({'is_favorite': next});
      return {'success': true, 'is_favorite': next};
    } catch (_) {
      return {'success': false};
    }
  }

  Future<Map<String, dynamic>> toggleSave(String id) async {
    try {
      final ref = FirestoreRefs.courses.doc(id);
      final snap = await ref.get();
      final next = snap.data()?['is_saved'] != true;
      await ref.update({'is_saved': next});
      return {'success': true, 'is_saved': next};
    } catch (_) {
      return {'success': false};
    }
  }

  Future<void> _deleteAll(
    CollectionReference<Map<String, dynamic>> collection,
  ) async {
    while (true) {
      final snap = await collection.limit(100).get();
      if (snap.docs.isEmpty) return;
      final batch = FirestoreRefs.db.batch();
      for (final doc in snap.docs) {
        batch.delete(doc.reference);
      }
      await batch.commit();
    }
  }
}
