import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';


import '../models/course_details_models.dart';
import 'ai_service.dart';
import 'firestore_file_store.dart';
import 'firestore_refs.dart';
import 'legacy_ai_backend.dart';
import 'source_text_extractor.dart';

class CourseDetailApiService {
  /// users/{uid}/courses/{courseId}/sources
  Future<List<CourseSource>> fetchSources(String courseId) async {
    try {
      final snap = await FirestoreRefs.courseSources(
        courseId,
      ).orderBy('created_at').get();
      return snap.docs
          .map(
            (d) => CourseSource.fromJson({
              'id': d.id,
              'course_id': courseId,
              ...d.data(),
            }),
          )
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<Map<String, dynamic>> uploadSource({
    required String courseId,
    required String filePath,
    required String fileName,
  }) async {
    try {
      final file = File(filePath);
      final ext = fileName.contains('.')
          ? fileName.split('.').last.toLowerCase()
          : '';
      final bytes = await file.readAsBytes();

      // Firebase Storage needs the Blaze plan, so the file bytes live in
      // Firestore chunks under the source document instead.
      final docRef = FirestoreRefs.courseSources(courseId).doc();
      final chunkCount = await FirestoreFileStore.save(docRef, bytes);

      final data = <String, dynamic>{
        'name': fileName,
        'type': _typeFor(ext),
        'mime_type': _mimeFor(ext),
        'size': bytes.length,
        'url': 'firestore://${docRef.path}',
        'storage': 'firestore',
        'chunk_count': chunkCount,
        'legacy_source_id': null,
        'created_at': DateTime.now(),
      };
      await docRef.set(data);

      // Mirror to Laravel so AI generation can read the source text.
      final courseDoc = await FirestoreRefs.courses.doc(courseId).get();
      final legacyCourseId = courseDoc.data()?['legacy_id'] as String?;
      unawaited(
        LegacyAiBackend.uploadSource(
          legacyCourseId: legacyCourseId,
          filePath: filePath,
          fileName: fileName,
        ).then((legacySourceId) {
          if (legacySourceId != null) {
            docRef.update({'legacy_source_id': legacySourceId});
          }
        }),
      );

      return {
        'success': true,
        'data': {'id': docRef.id, 'course_id': courseId, ...data},
      };
    } catch (_) {
      return {'success': false, 'message': 'Upload failed'};
    }
  }

  Future<Map<String, dynamic>> deleteSource(
    String courseId,
    String sourceId,
  ) async {
    try {
      final docRef = FirestoreRefs.courseSources(courseId).doc(sourceId);
      final snap = await docRef.get();
      final data = snap.data() ?? {};

      await FirestoreFileStore.delete(docRef);

      final courseDoc = await FirestoreRefs.courses.doc(courseId).get();
      final legacyCourseId = courseDoc.data()?['legacy_id'] as String?;
      unawaited(
        LegacyAiBackend.deleteSource(
          legacyCourseId: legacyCourseId,
          legacySourceId: data['legacy_source_id']?.toString(),
        ),
      );

      await docRef.delete();
      return {'success': true};
    } catch (_) {
      return {'success': false, 'message': 'Delete failed'};
    }
  }

  /// Generates study material with the configured AI API; the result is stored
  /// in users/{uid}/courses/{courseId}/ai.
  Future<Map<String, dynamic>> generateAi({
    required String courseId,
    required AiTool tool,
    int count = 10,
    String difficulty = 'medium',
    List<String>? sourceIds,
  }) async {
    try {
      final courseData =
          (await FirestoreRefs.courses.doc(courseId).get()).data() ?? {};
      final courseTitle = courseData['title'] as String? ?? 'Course';
      final description = courseData['description'] as String? ?? '';

      final materials = await _loadMaterials(courseId, sourceIds ?? const []);
      if (materials.every((m) => m.text.trim().isEmpty && m.image == null)) {
        return {
          'success': false,
          'message': 'No readable text found in the selected sources. '
              'If the PDF is a scan, try a DOCX or an image instead.',
        };
      }

      final reply = await AiService.chat(
        _buildMessages(
          tool: tool,
          count: count,
          difficulty: difficulty,
          courseTitle: courseTitle,
          description: description,
          materials: materials,
        ),
        temperature: 0.6,
        maxTokens: tool == AiTool.qcm ? 4000 : 3000,
      );
      final data = AiService.parseJsonObject(reply);

      final ref = FirestoreRefs.courseAi(courseId).doc();
      final docData = <String, dynamic>{
        'tool': tool.name,
        'title': data['title'] as String? ?? '${tool.label} — $courseTitle',
        'content': data['content'] ?? <String, dynamic>{},
        'options': data['options'],
        'created_at': DateTime.now(),
      };
      await ref.set(docData);

      return {
        'success': true,
        'data': {'id': ref.id, 'course_id': courseId, ...docData},
      };
    } on AiException catch (e) {
      return {'success': false, 'message': e.message};
    } catch (e) {
      return {'success': false, 'message': 'Generation failed: $e'};
    }
  }

  static const int _maxTextPerSource = 18000;
  static const int _maxTotalText = 30000;
  static const int _maxImageBytes = 4 * 1024 * 1024;

  Future<List<_SourceMaterial>> _loadMaterials(
    String courseId,
    List<String> sourceIds,
  ) async {
    final materials = <_SourceMaterial>[];
    for (final id in sourceIds) {
      final doc = FirestoreRefs.courseSources(courseId).doc(id);
      final data = (await doc.get()).data();
      if (data == null) continue;

      final Uint8List bytes;
      try {
        bytes = await FirestoreFileStore.read(doc);
      } catch (_) {
        continue;
      }
      if (bytes.isEmpty) continue;

      final name = data['name'] as String? ?? 'source';
      final type = data['type'] as String? ?? 'other';
      if (type == 'image') {
        materials.add(
          _SourceMaterial(
            name: name,
            text: '',
            image: bytes.length <= _maxImageBytes ? bytes : null,
            mime: data['mime_type'] as String? ?? 'image/jpeg',
          ),
        );
      } else {
        materials.add(
          _SourceMaterial(
            name: name,
            text: SourceTextExtractor.extract(bytes, type),
          ),
        );
      }
    }
    return materials;
  }

  List<Map<String, dynamic>> _buildMessages({
    required AiTool tool,
    required int count,
    required String difficulty,
    required String courseTitle,
    required String description,
    required List<_SourceMaterial> materials,
  }) {
    final prompt = StringBuffer()..writeln('Course: $courseTitle');
    if (description.trim().isNotEmpty) {
      prompt.writeln('Course description: ${description.trim()}');
    }

    var budget = _maxTotalText;
    final images = <_SourceMaterial>[];
    for (final material in materials) {
      final text = material.text.trim();
      if (text.isEmpty) {
        if (material.image != null && images.length < 3) images.add(material);
        continue;
      }
      if (budget <= 0) continue;
      var slice = text.length > _maxTextPerSource
          ? text.substring(0, _maxTextPerSource)
          : text;
      if (slice.length > budget) slice = slice.substring(0, budget);
      budget -= slice.length;
      prompt
        ..writeln()
        ..writeln('--- Source: ${material.name} ---')
        ..writeln(slice);
    }

    final content = <Map<String, dynamic>>[
      {'type': 'text', 'text': prompt.toString()},
      for (final image in images)
        {
          'type': 'image_url',
          'image_url': {
            'url': 'data:${image.mime};base64,${base64Encode(image.image!)}',
          },
        },
    ];

    return [
      {'role': 'system', 'content': _systemPrompt(tool, count, difficulty)},
      {'role': 'user', 'content': content},
    ];
  }

  String _systemPrompt(AiTool tool, int count, String difficulty) {
    final schema = switch (tool) {
      AiTool.flashcards =>
        '{"title": string, "content": {"flashcards": [{"id": int, '
            '"front": string, "back": string}]}}',
      AiTool.summary =>
        '{"title": string, "content": {"summary": {"title": string, '
            '"overview": string, "key_points": [string], "sections": '
            '[{"heading": string, "content": string}], "conclusion": string}}}',
      AiTool.qcm =>
        '{"title": string, "content": {"questions": [{"id": int, '
            '"question": string, "options": [string, string, string, string], '
            '"correct_index": int, "explanation": string}]}}',
    };
    final task = switch (tool) {
      AiTool.flashcards =>
        'Create exactly $count study flashcards covering the key facts.',
      AiTool.summary =>
        'Write a structured study summary with 5-8 key points and 3-6 sections.',
      AiTool.qcm =>
        'Create exactly $count multiple-choice questions at $difficulty '
            'difficulty, each with 4 options and one correct_index (0-3).',
    };
    return 'You are a study assistant that turns course material into revision '
        'content.\n$task\nUse the same language as the course material.\n'
        'Reply with ONLY a JSON object, no markdown fences, matching exactly '
        'this schema:\n$schema';
  }

  Future<List<GeneratedContent>> fetchHistory(String courseId) async {
    try {
      final snap = await FirestoreRefs.courseAi(
        courseId,
      ).orderBy('created_at', descending: true).get();
      return snap.docs
          .map(
            (d) => GeneratedContent.fromJson({
              'id': d.id,
              'course_id': courseId,
              ...d.data(),
            }),
          )
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<bool> deleteGeneratedContent(
    String courseId,
    String contentId,
  ) async {
    try {
      await FirestoreRefs.courseAi(courseId).doc(contentId).delete();
      return true;
    } catch (_) {
      return false;
    }
  }

  String _typeFor(String ext) => switch (ext) {
    'pdf' => 'pdf',
    'doc' || 'docx' => 'docx',
    'png' || 'jpg' || 'jpeg' || 'gif' || 'webp' => 'image',
    _ => 'other',
  };

  String _mimeFor(String ext) => switch (ext) {
    'pdf' => 'application/pdf',
    'doc' => 'application/msword',
    'docx' =>
      'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'png' => 'image/png',
    'jpg' || 'jpeg' => 'image/jpeg',
    'gif' => 'image/gif',
    'webp' => 'image/webp',
    _ => 'application/octet-stream',
  };
}

class _SourceMaterial {
  final String name;
  final String text;
  final Uint8List? image;
  final String mime;

  const _SourceMaterial({
    required this.name,
    required this.text,
    this.image,
    this.mime = '',
  });
}
