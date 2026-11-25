import 'dart:convert';

import 'package:http/http.dart' as http;

import '../config/ai_config.dart';

class AiException implements Exception {
  final String message;
  AiException(this.message);

  @override
  String toString() => message;
}

/// Minimal OpenAI-compatible chat client (`POST {base}/chat/completions`).
class AiService {
  AiService._();

  static const Duration _timeout = Duration(seconds: 120);

  /// [messages] use the OpenAI format:
  /// `{'role': 'system'|'user'|'assistant', 'content': String | List}`.
  static Future<String> chat(
    List<Map<String, dynamic>> messages, {
    double temperature = 0.7,
    int maxTokens = 1500,
  }) async {
    final http.Response res;
    try {
      res = await http
          .post(
            AiConfig.chatCompletions,
            headers: {
              'Authorization': 'Bearer ${AiConfig.apiKey}',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({
              'model': AiConfig.model,
              'messages': messages,
              'temperature': temperature,
              'max_tokens': maxTokens,
            }),
          )
          .timeout(_timeout);
    } on Exception {
      throw AiException('No internet connection or the AI request timed out');
    }

    if (res.statusCode != 200) {
      throw AiException('AI error ${res.statusCode}: ${_shortBody(res.body)}');
    }

    final body = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
    String? content;
    final choices = body['choices'];
    if (choices is List && choices.isNotEmpty) {
      final message = (choices.first as Map)['message'];
      if (message is Map) content = message['content'] as String?;
    }
    if (content == null || content.trim().isEmpty) {
      throw AiException('The AI returned an empty response');
    }
    return content.trim();
  }

  /// Reads the first JSON object from a reply that may be wrapped in
  /// markdown fences or surrounded by prose.
  static Map<String, dynamic> parseJsonObject(String reply) {
    var text = reply.trim();
    final fenced = RegExp(r'```(?:json)?\s*([\s\S]*?)```').firstMatch(text);
    if (fenced != null) text = fenced.group(1)!.trim();
    final start = text.indexOf('{');
    final end = text.lastIndexOf('}');
    if (start == -1 || end <= start) {
      throw AiException('The AI did not return valid JSON');
    }
    final decoded = jsonDecode(text.substring(start, end + 1));
    if (decoded is! Map<String, dynamic>) {
      throw AiException('The AI did not return a JSON object');
    }
    return decoded;
  }

  static String _shortBody(String body) =>
      body.length > 300 ? body.substring(0, 300) : body;
}
