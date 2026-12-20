import 'dart:convert';
import 'package:http/http.dart' as http;

class NimResponse {
  final int statusCode;
  final Map<String, dynamic>? decision;
  final String rawError;
  final String modelUsed;
  const NimResponse({
    required this.statusCode,
    required this.decision,
    required this.rawError,
    required this.modelUsed,
  });
}

class NimClient {
  static const List<String> defaultModels = [
    'meta/llama-3.3-70b-instruct',
    'qwen/qwen2.5-72b-instruct',
  ];

  final Map<String, DateTime> _modelCooldowns = {};
  int _cursor = 0;

  String pickModel({List<String> models = defaultModels}) {
    final now = DateTime.now();
    for (int i = 0; i < models.length; i++) {
      final candidate = models[(_cursor + i) % models.length];
      final until = _modelCooldowns[candidate];
      if (until == null || now.isAfter(until)) {
        _cursor = (_cursor + i + 1) % models.length;
        return candidate;
      }
    }
    final fallback = models[_cursor % models.length];
    _cursor++;
    return fallback;
  }

  void quarantineModel(String model, int statusCode) {
    final secs = statusCode == 410 ? 180 : (statusCode == 429 ? 45 : 90);
    _modelCooldowns[model] = DateTime.now().add(Duration(seconds: secs));
  }

  Future<NimResponse> decide({
    required http.Client client,
    required String endpoint,
    required String apiKey,
    required List> messages,
    List<String> models = defaultModels,
  }) async {
    final model = pickModel(models: models);
    final resp = await client
        .post(
          Uri.parse(endpoint),
          headers: {
            'Authorization': 'Bearer $apiKey',
            'Content-Type': 'application/json',
          },
          body: jsonEncode({
            'model': model,
            'messages': messages,
            'temperature': 0.2,
            'max_tokens': 700,
          }),
        )
        .timeout(const Duration(seconds: 25));

    if (resp.statusCode != 200) {
      if (resp.statusCode == 410 || resp.statusCode == 404 || resp.statusCode == 429 || resp.statusCode >= 500) {
        quarantineModel(model, resp.statusCode);
      }
      final snippet = resp.body.replaceAll('\n', ' ').trim();
      return NimResponse(
        statusCode: resp.statusCode,
        decision: null,
        rawError: snippet.length > 140 ? snippet.substring(0, 140) : snippet,
        modelUsed: model,
      );
    }

    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    final raw = (data['choices'][0]['message']['content'] as String).trim();
    final stripped = raw.replaceAll('```json', '').replaceAll('```', '').trim();
    final sIdx = stripped.indexOf('{');
    final eIdx = stripped.lastIndexOf('}');
    final clean = (sIdx != -1 && eIdx > sIdx) ? stripped.substring(sIdx, eIdx + 1) : stripped;
    final parsed = jsonDecode(clean) as Map<String, dynamic>;
    const allowedActions = {
      'tap_dot', 'input_text', 'enter', 'swipe', 'back', 'home', 'launch_app', 'bridge_cmd', 'wait', 'done',
    };
    final action = (parsed['action'] ?? 'wait').toString();
    if (!allowedActions.contains(action)) {
      parsed['action'] = 'wait';
    }
    return NimResponse(statusCode: 200, decision: parsed, rawError: clean, modelUsed: model);
  }
}
