import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

/// The Laravel API is kept only as the AI generation backend.
/// Everything else lives in Firestore. A Sanctum token is kept in secure
/// storage under the legacy 'token' key so the AI endpoints keep working.
class LegacyAiBackend {
  LegacyAiBackend._();

  static const String baseUrl =
      'https://kasandra-unmeddled-heriberto.ngrok-free.dev/api';
  static const Duration _timeout = Duration(seconds: 8);
  static const _storage = FlutterSecureStorage();

  static Future<String?> get token => _storage.read(key: 'token');

  static Map<String, String> get _baseHeaders => const {
    'Accept': 'application/json',
    'Content-Type': 'application/json',
    'ngrok-skip-browser-warning': 'true',
  };

  static Map<String, String> _authHeaders(String token) => {
    ..._baseHeaders,
    'Authorization': 'Bearer $token',
  };

  /// Obtains a Sanctum token right after Firebase sign-in.
  /// Tries login first (existing Laravel account), then register.
  static Future<void> syncSession({
    required String name,
    required String email,
    required String password,
    String? phone,
  }) async {
    try {
      final login = await http
          .post(
            Uri.parse('$baseUrl/login'),
            headers: _baseHeaders,
            body: jsonEncode({'email': email, 'password': password}),
          )
          .timeout(_timeout);
      final loginBody = _decode(login.body);
      if (login.statusCode == 200 && loginBody['token'] != null) {
        await _storage.write(
          key: 'token',
          value: loginBody['token'] as String,
        );
        return;
      }
    } catch (_) {
      // fall through to register
    }

    try {
      final register = await http
          .post(
            Uri.parse('$baseUrl/register'),
            headers: _baseHeaders,
            body: jsonEncode({
              'name': name,
              'phone': phone ?? '',
              'email': email,
              'password': password,
              'password_confirmation': password,
            }),
          )
          .timeout(_timeout);
      final registerBody = _decode(register.body);
      if ((register.statusCode == 200 || register.statusCode == 201) &&
          registerBody['token'] != null) {
        await _storage.write(
          key: 'token',
          value: registerBody['token'] as String,
        );
      }
    } catch (_) {
      // AI stays unavailable until a legacy session can be established
    }
  }

  static Future<void> clearSession() => _storage.delete(key: 'token');

  /// Mirrors a Firestore course into Laravel so AI generation has context.
  /// Returns the legacy course id, or null when the mirror fails.
  static Future<String?> createCourse({
    required String title,
    String? description,
    String? color,
    String? icon,
    String visibility = 'private',
  }) async {
    final token = await LegacyAiBackend.token;
    if (token == null) return null;
    try {
      final res = await http
          .post(
            Uri.parse('$baseUrl/courses'),
            headers: _authHeaders(token),
            body: jsonEncode({
              'title': title,
              'description': description,
              'color': color,
              'icon': icon,
              'visibility': visibility,
            }),
          )
          .timeout(_timeout);
      if (res.statusCode != 201 && res.statusCode != 200) return null;
      return _extractId(_decode(res.body));
    } catch (_) {
      return null;
    }
  }

  static Future<void> deleteCourse(String? legacyCourseId) async {
    final token = await LegacyAiBackend.token;
    if (token == null || legacyCourseId == null) return;
    try {
      await http
          .delete(
            Uri.parse('$baseUrl/courses/$legacyCourseId'),
            headers: _authHeaders(token),
          )
          .timeout(_timeout);
    } catch (_) {}
  }

  static Future<String?> uploadSource({
    required String? legacyCourseId,
    required String filePath,
    required String fileName,
  }) async {
    final token = await LegacyAiBackend.token;
    if (token == null || legacyCourseId == null) return null;
    try {
      final request = http.MultipartRequest(
        'POST',
        Uri.parse('$baseUrl/courses/$legacyCourseId/sources'),
      );
      request.headers['Authorization'] = 'Bearer $token';
      request.headers['Accept'] = 'application/json';
      request.headers['ngrok-skip-browser-warning'] = 'true';
      request.fields['name'] = fileName;
      request.files.add(await http.MultipartFile.fromPath('file', filePath));
      final streamed = await request.send().timeout(_timeout);
      final res = await http.Response.fromStream(streamed);
      if (res.statusCode != 201 && res.statusCode != 200) return null;
      return _extractId(_decode(res.body));
    } catch (_) {
      return null;
    }
  }

  static Future<void> deleteSource({
    required String? legacyCourseId,
    required String? legacySourceId,
  }) async {
    final token = await LegacyAiBackend.token;
    if (token == null || legacyCourseId == null || legacySourceId == null) {
      return;
    }
    try {
      await http
          .delete(
            Uri.parse('$baseUrl/courses/$legacyCourseId/sources/$legacySourceId'),
            headers: _authHeaders(token),
          )
          .timeout(_timeout);
    } catch (_) {}
  }

  static Future<Map<String, dynamic>> generateAi({
    required String? legacyCourseId,
    required String tool,
    int count = 10,
    String difficulty = 'medium',
    List<int>? legacySourceIds,
  }) async {
    final token = await LegacyAiBackend.token;
    if (token == null) {
      return {
        'success': false,
        'message': 'AI is unavailable: no study backend session',
      };
    }
    if (legacyCourseId == null) {
      return {
        'success': false,
        'message': 'AI is unavailable: course was not synced to the backend',
      };
    }
    try {
      final res = await http
          .post(
            Uri.parse('$baseUrl/courses/$legacyCourseId/ai/generate'),
            headers: _authHeaders(token),
            body: jsonEncode({
              'tool': tool,
              'count': count,
              'difficulty': difficulty,
              if (legacySourceIds != null && legacySourceIds.isNotEmpty)
                'source_ids': legacySourceIds,
            }),
          )
          .timeout(const Duration(seconds: 60));
      final body = _decode(res.body);
      if (res.statusCode == 200) return {'success': true, ...body};
      return {
        'success': false,
        'message': body['message'] ?? 'Generation failed',
      };
    } on SocketException {
      return {'success': false, 'message': 'No internet connection'};
    } catch (e) {
      return {'success': false, 'message': 'Error: $e'};
    }
  }

  static Map<String, dynamic> _decode(String body) {
    if (body.isEmpty) return <String, dynamic>{};
    try {
      final decoded = jsonDecode(body);
      return decoded is Map<String, dynamic> ? decoded : <String, dynamic>{};
    } catch (_) {
      return <String, dynamic>{};
    }
  }

  static String? _extractId(Map<String, dynamic> body) {
    final data = body['data'];
    final id = data is Map ? data['id'] : body['id'];
    return id?.toString();
  }
}
