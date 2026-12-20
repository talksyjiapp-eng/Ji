import 'dart:convert';

class AppContextMap {
  static const Map<String, String> knownPackages = {
    'termux': 'com.termux',
    'instagram': 'com.instagram.android',
    'insta': 'com.instagram.android',
    'whatsapp': 'com.whatsapp',
    'youtube': 'com.google.android.youtube',
    'chrome': 'com.android.chrome',
  };

  final Map<String, String> _learnedIcons = <String, String>{};

  String? detectPackageFromGoal(String goal) {
    final g = goal.toLowerCase();
    for (final entry in knownPackages.entries) {
      if (g.contains(entry.key)) return entry.value;
    }
    return null;
  }

  void teachIcon(String iconKey, String meaning) {
    if (iconKey.trim().isEmpty || meaning.trim().isEmpty) return;
    _learnedIcons[iconKey.trim()] = meaning.trim();
  }

  String? lookupIcon(String iconKey) => _learnedIcons[iconKey.trim()];

  double scrollFraction(String depth) {
    switch (depth.toLowerCase()) {
      case 'light':
        return 0.25;
      case 'deep':
        return 0.85;
      case 'medium':
      default:
        return 0.55;
    }
  }

  String classifyZone(double yRatio) {
    if (yRatio < 0.14) return 'top_bar';
    if (yRatio > 0.86) return 'bottom_nav';
    if (yRatio > 0.72) return 'composer';
    return 'feed_body';
  }

  String summarizeSnapshot(String rawJson, {int maxItems = 18}) {
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map<String, dynamic>) return rawJson;
      final pkg = (decoded['package'] ?? '').toString();
      final elements = decoded['elements'];
      if (elements is! List) return rawJson;
      final compact = >[];
      for (final item in elements.take(maxItems)) {
        if (item is Map) {
          final key = (item['viewId'] ?? item['contentDesc'] ?? item['text'] ?? '').toString();
          final learned = key.isNotEmpty ? lookupIcon(key) : null;
          compact.add({
            'text': item['text'] ?? '',
            'desc': item['contentDesc'] ?? '',
            'id': item['viewId'] ?? '',
            'zone': item['zone'] ?? 'feed_body',
            'learnedRole': learned ?? '',
            'bounds': item['bounds'] ?? '',
          });
        }
      }
      return jsonEncode({'package': pkg, 'elements': compact, 'learnedIcons': _learnedIcons});
    } catch (_) {
      return rawJson;
    }
  }
}
