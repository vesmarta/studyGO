import 'ai_key.dart';

/// AI provider settings — OpenAI-compatible endpoint
/// (Authorization: Bearer <key>, POST {baseUrl}/chat/completions).
///
/// The key itself lives in ai_key.dart so it can be rotated in one place.
class AiConfig {
  AiConfig._();

  static const String apiKey = aiApiKey;
  static const String baseUrl = 'https://api-cdn.deploy.com/api/v1';
  static const String model = 'zai-org/glm-5.3-flash';

  static Uri get chatCompletions => Uri.parse('$baseUrl/chat/completions');
}
