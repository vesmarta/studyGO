import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';

/// Stores file bytes as base64 chunks in a Firestore subcollection.
///
/// Firebase Storage requires the Blaze plan, so files are kept inside
/// Firestore instead: each chunk stays under the 1 MiB document limit.
class FirestoreFileStore {
  static const int _chunkBytes = 700 * 1000;
  static const int _batchLimit = 400;

  static CollectionReference<Map<String, dynamic>> _chunks(
    DocumentReference<Map<String, dynamic>> container,
  ) => container.collection('chunks');

  static String _chunkId(int index) => index.toString().padLeft(6, '0');

  /// Writes [bytes] under [container] and returns the number of chunks.
  static Future<int> save(
    DocumentReference<Map<String, dynamic>> container,
    Uint8List bytes,
  ) async {
    await delete(container);
    final chunks = _chunks(container);
    var batch = FirebaseFirestore.instance.batch();
    var pending = 0;
    var count = 0;
    for (var offset = 0; offset < bytes.length; offset += _chunkBytes) {
      final end = math.min(offset + _chunkBytes, bytes.length);
      batch.set(chunks.doc(_chunkId(count)), {
        'data': base64Encode(bytes.sublist(offset, end)),
      });
      count++;
      pending++;
      if (pending == _batchLimit) {
        await batch.commit();
        batch = FirebaseFirestore.instance.batch();
        pending = 0;
      }
    }
    if (pending > 0) await batch.commit();
    return count;
  }

  static Future<Uint8List> read(
    DocumentReference<Map<String, dynamic>> container,
  ) async {
    final snap = await _chunks(container).orderBy(FieldPath.documentId).get();
    final builder = BytesBuilder(copy: false);
    for (final doc in snap.docs) {
      final data = doc.data()['data'] as String?;
      if (data != null) builder.add(base64Decode(data));
    }
    return builder.takeBytes();
  }

  static Future<void> delete(
    DocumentReference<Map<String, dynamic>> container,
  ) async {
    final snap = await _chunks(container).get();
    if (snap.docs.isEmpty) return;
    var batch = FirebaseFirestore.instance.batch();
    var pending = 0;
    for (final doc in snap.docs) {
      batch.delete(doc.reference);
      pending++;
      if (pending == _batchLimit) {
        await batch.commit();
        batch = FirebaseFirestore.instance.batch();
        pending = 0;
      }
    }
    if (pending > 0) await batch.commit();
  }
}
