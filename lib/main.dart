import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:http/http.dart' as http;
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:speech_to_text/speech_to_text.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const JiApp());
}

class JiApp extends StatelessWidget {
  const JiApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Ji AI Agent',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF070913),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFF00D4FF),
          secondary: Color(0xFFFF1E56),
        ),
      ),
      home: const JiHomeScreen(),
    );
  }
}

class JiHomeScreen extends StatefulWidget {
  const JiHomeScreen({super.key});

  @override
  State<JiHomeScreen> createState() => _JiHomeScreenState();
}

class _JiHomeScreenState extends State<JiHomeScreen> with SingleTickerProviderStateMixin {
  static const MethodChannel _channel = MethodChannel('com.example.ji_agent/control');

  final TextEditingController _goalController = TextEditingController();
  final TextEditingController _apiKeyController = TextEditingController();
  final TextEditingController _bridgeUrlController = TextEditingController(text: 'http://127.0.0.1:8765');
  final TextEditingController _baseUrlController = TextEditingController(text: 'https://integrate.api.nvidia.com/v1/chat/completions');
  final FlutterTts _tts = FlutterTts();
  final SpeechToText _stt = SpeechToText();
  http.Client _httpClient = http.Client();

  late AnimationController _animController;
  bool _serviceEnabled = false;
  bool _sttReady = false;
  bool _isRunning = false;
  bool _isListening = false;
  bool _isSpeaking = false;
  bool _showGridOverlay = false;
  int _stepCount = 0;
  String _statusLabel = 'IDLE — READY';
  final List<String> _logs = <String>[];
  final List<Map<String, dynamic>> _history = <Map<String, dynamic>>[];

  @override
  void initState() {
    super.initState();
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 3),
    )..repeat();
    _initAll();
  }

  Future<void> _initAll() async {
    try {
      await Permission.microphone.request();
      await Permission.notification.request();
      await _tts.setLanguage('hi-IN');
      _tts.setStartHandler(() {
        if (mounted) setState(() => _isSpeaking = true);
      });
      _tts.setCompletionHandler(() {
        if (mounted) setState(() => _isSpeaking = false);
      });
      _sttReady = await _stt.initialize();
    } catch (_) {}

    final prefs = await SharedPreferences.getInstance();
    _apiKeyController.text = prefs.getString('nv_api_key') ?? '';
    _bridgeUrlController.text = prefs.getString('bridge_url') ?? 'http://127.0.0.1:8765';
    _baseUrlController.text = prefs.getString('nv_base_url') ?? 'https://integrate.api.nvidia.com/v1/chat/completions';
    _goalController.text = prefs.getString('saved_goal') ?? '';
    _stepCount = prefs.getInt('saved_step') ?? 0;

    await _refreshServiceStatus();
  }

  Future<void> _refreshServiceStatus() async {
    try {
      final enabled = await _channel.invokeMethod<bool>('isServiceEnabled') ?? false;
      if (mounted) setState(() => _serviceEnabled = enabled);
    } catch (_) {}
  }

  void _addLog(String msg) {
    if (!mounted) return;
    final ts = DateTime.now().toIso8601String().substring(11, 19);
    setState(() {
      _logs.insert(0, '[$ts] $msg');
      if (_logs.length > 80) _logs.removeLast();
    });
  }

  void _speakAsync(String text) {
    if (text.trim().isEmpty) return;
    unawaited(_tts.speak(text));
  }

  Future<void> _saveCheckpoint() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('nv_api_key', _apiKeyController.text.trim());
    await prefs.setString('bridge_url', _bridgeUrlController.text.trim());
    await prefs.setString('nv_base_url', _baseUrlController.text.trim());
    await prefs.setString('saved_goal', _goalController.text.trim());
    await prefs.setInt('saved_step', _stepCount);
  }

  Future<void> _toggleVoiceInput() async {
    if (!_sttReady) {
      _sttReady = await _stt.initialize();
      if (!_sttReady) {
        _addLog('Speech service unavailable on device.');
        return;
      }
    }
    if (_isListening) {
      await _stt.stop();
      setState(() => _isListening = false);
      return;
    }
    setState(() => _isListening = true);
    await _stt.listen(
      onResult: (res) {
        setState(() {
          _goalController.text = res.recognizedWords;
        });
        if (res.finalResult) {
          setState(() => _isListening = false);
          if (_goalController.text.trim().isNotEmpty && !_isRunning) {
            _startAutonomousLoop();
          }
        }
      },
    );
  }

  Future<void> _startAutonomousLoop() async {
    final goal = _goalController.text.trim();
    final apiKey = _apiKeyController.text.trim();
    if (goal.isEmpty) {
      _addLog('Please enter or speak a goal first.');
      return;
    }
    if (apiKey.isEmpty) {
      _addLog('Please enter your Nvidia NIM API key (nvapi-...).');
      return;
    }

    await _saveCheckpoint();
    await _refreshServiceStatus();
    if (!_serviceEnabled) _addLog('Warning: Accessibility Service OFF (UI tap/type disabled).');
    try {
      await _channel.invokeMethod('startKeepAlive', {'status': 'Working: $goal'});
    } catch (_) {}

    setState(() {
      _isRunning = true;
      _statusLabel = 'AUTONOMOUS LOOP ACTIVE';
    });
    _addLog('Started autonomous task: $goal');
    _speakAsync('Ji shuru ho gaya hai.');

    const models = <String>[
      'meta/llama-3.3-70b-instruct',
      'qwen/qwen2.5-72b-instruct',
    ];
    int modelIdx = 0;

    while (_isRunning) {
      _stepCount++;
      await _saveCheckpoint();
      try {
        await _channel.invokeMethod('startKeepAlive', {'status': 'Step $_stepCount: $goal'});
      } catch (_) {}

      String screenJson = '[]';
      try {
        screenJson = await _channel.invokeMethod<String>('getScreenElements') ?? '[]';
      } catch (_) {}
      if (screenJson == '[]') {
        _addLog('Waiting for active screen content...');
        await Future.delayed(const Duration(seconds: 3));
        continue;
      }

      const systemPrompt = '''You are Ji, an autonomous Android AI agent operating a 10x24 screen dot grid (dots 1..240).
Respond ONLY with a valid compact JSON object (no markdown):
{"thought":"short reason","action":"tap_dot|input_text|enter|swipe|back|home|launch_app|bridge_cmd|wait|done","dot":120,"text":"","direction":"up","package":"","speak":""}
Rules:
- Keep "thought" under 12 words.
- To type into a search/text field: first tap_dot on the editable field, then on the next step use input_text, then enter.
- Use bridge_cmd with "text" holding a shell command if Termux bridge is active.
- Keep working step by step until the goal is completely finished, then use action "done".''';

      final userPrompt = 'Goal: $goal\nStep: $_stepCount\nVisible Screen Elements: $screenJson';
      final recentHistory = _history.sublist(max(0, _history.length - 6));

      final List<Map<String, dynamic>> messages = <Map<String, dynamic>>[
        {'role': 'system', 'content': systemPrompt},
        ...recentHistory,
        {'role': 'user', 'content': userPrompt},
      ];

      Map<String, dynamic> decision;
      try {
        final resp = await _httpClient
            .post(
              Uri.parse(_baseUrlController.text.trim().isEmpty ? 'https://integrate.api.nvidia.com/v1/chat/completions' : _baseUrlController.text.trim()),
              headers: {
                'Authorization': 'Bearer $apiKey',
                'Content-Type': 'application/json',
              },
              body: jsonEncode({
                'model': models[modelIdx % models.length],
                'messages': messages,
                'temperature': 0.2,
                'max_tokens': 700,
              }),
            )
            .timeout(const Duration(seconds: 25));

        if (resp.statusCode == 200) {
          final data = jsonDecode(resp.body) as Map<String, dynamic>;
          final raw = (data['choices'][0]['message']['content'] as String).trim();
          final stripped = raw.replaceAll('```json', '').replaceAll('```', '').trim();
          final sIdx = stripped.indexOf('{');
          final eIdx = stripped.lastIndexOf('}');
          final clean = (sIdx != -1 && eIdx > sIdx) ? stripped.substring(sIdx, eIdx + 1) : stripped;
          decision = jsonDecode(clean) as Map<String, dynamic>;
          _history.add({'role': 'user', 'content': 'Step $_stepCount screen'});
          _history.add({'role': 'assistant', 'content': clean});
          if (_history.length > 16) {
            _history.removeRange(0, 2);
          }
        } else if (resp.statusCode == 410 || resp.statusCode == 404 || resp.statusCode == 429 || resp.statusCode >= 500) {
          final snippet = resp.body.replaceAll('\n', ' ').trim();
          final shortMsg = snippet.length > 120 ? snippet.substring(0, 120) : snippet;
          _addLog('API ${resp.statusCode} (${models[modelIdx % models.length]}): $shortMsg');
          modelIdx++;
          await Future.delayed(Duration(seconds: resp.statusCode == 410 ? 3 : 10));
          continue;
        } else {
          final snippet = resp.body.replaceAll('\n', ' ').trim();
          final shortMsg = snippet.length > 120 ? snippet.substring(0, 120) : snippet;
          _addLog('API Error ${resp.statusCode}: $shortMsg');
          await Future.delayed(const Duration(seconds: 8));
          continue;
        }
      } catch (e) {
        _addLog('Network/Parse retry: $e');
        await Future.delayed(const Duration(seconds: 6));
        continue;
      }

      if (!_isRunning) break;

      final action = (decision['action'] ?? 'wait').toString();
      final thought = (decision['thought'] ?? '').toString();
      final speak = (decision['speak'] ?? '').toString();
      setState(() => _statusLabel = 'STEP $_stepCount: ${action.toUpperCase()}');
      _addLog('Step $_stepCount [$action]: $thought');

      if (speak.isNotEmpty) {
        _speakAsync(speak);
      }

      if (action == 'tap_dot') {
        final dot = (decision['dot'] is num) ? (decision['dot'] as num).toInt() : 120;
        await _channel.invokeMethod('tapDot', {'dot': dot});
      } else if (action == 'input_text') {
        await _channel.invokeMethod('inputText', {'text': (decision['text'] ?? '').toString()});
      } else if (action == 'enter') {
        await _channel.invokeMethod('pressEnter');
      } else if (action == 'swipe') {
        await _channel.invokeMethod('swipe', {'direction': (decision['direction'] ?? 'up').toString()});
      } else if (action == 'back' || action == 'home') {
        await _channel.invokeMethod('globalAction', {'action': action});
      } else if (action == 'launch_app') {
        await _channel.invokeMethod('launchApp', {'package': (decision['package'] ?? '').toString()});
      } else if (action == 'bridge_cmd') {
        await _runBridgeCommand((decision['text'] ?? '').toString());
      } else if (action == 'done') {
        _addLog('Goal completed at step $_stepCount!');
        _speakAsync('Kaam poora ho gaya hai.');
        break;
      }

      await Future.delayed(const Duration(milliseconds: 1600));
    }

    await _stopAutonomousLoop();
  }

  Future<void> _runBridgeCommand(String cmd) async {
    if (cmd.isEmpty) return;
    try {
      final url = Uri.parse('${_bridgeUrlController.text.trim()}/run');
      final r = await _httpClient
          .post(
            url,
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'cmd': cmd}),
          )
          .timeout(const Duration(seconds: 30));
      final preview = r.body.runes.take(100).map((c) => String.fromCharCode(c)).join();
      _addLog('Bridge [${r.statusCode}]: $preview');
    } catch (e) {
      _addLog('Bridge offline: $e');
    }
  }

  Future<void> _stopAutonomousLoop() async {
    try {
      _httpClient.close();
      _httpClient = http.Client();
      await _channel.invokeMethod('stopKeepAlive');
    } catch (_) {}
    if (mounted) {
      setState(() {
        _isRunning = false;
        _statusLabel = 'STOPPED AT STEP $_stepCount';
      });
    }
    _addLog('Agent stopped.');
  }

  @override
  void dispose() {
    _animController.dispose();
    _goalController.dispose();
    _apiKeyController.dispose();
    _bridgeUrlController.dispose();
    _baseUrlController.dispose();
    _httpClient.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        children: [
          SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'JI // AUTONOMOUS CORE',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 1.5,
                          color: Color(0xFF00D4FF),
                        ),
                      ),
                      Row(
                        children: [
                          IconButton(
                            icon: Icon(
                              Icons.grid_on,
                              color: _showGridOverlay ? const Color(0xFFFF1E56) : Colors.white54,
                            ),
                            onPressed: () => setState(() => _showGridOverlay = !_showGridOverlay),
                            tooltip: 'Toggle 240-Dot Grid',
                          ),
                          IconButton(
                            icon: const Icon(Icons.battery_charging_full, color: Color(0xFF00D4FF)),
                            onPressed: () => _channel.invokeMethod('requestBatteryUnrestricted'),
                            tooltip: 'Disable Battery Kill',
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    height: 170,
                    child: AnimatedBuilder(
                      animation: _animController,
                      builder: (_, __) => CustomPaint(
                        painter: JiFacePainter(
                          progress: _animController.value,
                          isRunning: _isRunning,
                          isSpeaking: _isSpeaking || _isListening,
                        ),
                      ),
                    ),
                  ),
                  Center(
                    child: Text(
                      _statusLabel,
                      style: TextStyle(
                        color: _isRunning ? const Color(0xFFFF1E56) : const Color(0xFF00D4FF),
                        fontWeight: FontWeight.bold,
                        letterSpacing: 1.2,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (!_serviceEnabled)
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFFF1E56)),
                      onPressed: () async {
                        await _channel.invokeMethod('openAccessibilitySettings');
                        await Future.delayed(const Duration(seconds: 2));
                        await _refreshServiceStatus();
                      },
                      icon: const Icon(Icons.accessibility_new, color: Colors.white),
                      label: const Text('ENABLE JI ACCESSIBILITY SERVICE', style: TextStyle(color: Colors.white)),
                    ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _apiKeyController,
                    obscureText: true,
                    decoration: const InputDecoration(
                      labelText: 'Nvidia NIM API Key (nvapi-...)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _bridgeUrlController,
                    decoration: const InputDecoration(
                      labelText: 'Local Termux Bridge URL',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _baseUrlController,
                    decoration: const InputDecoration(
                      labelText: 'Chat Completions Endpoint',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _goalController,
                    maxLines: 2,
                    decoration: InputDecoration(
                      labelText: 'Task / Goal for Ji',
                      border: const OutlineInputBorder(),
                      suffixIcon: IconButton(
                        icon: Icon(_isListening ? Icons.mic : Icons.mic_none, color: const Color(0xFFFF1E56)),
                        onPressed: _toggleVoiceInput,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF00D4FF),
                            foregroundColor: Colors.black,
                            padding: const EdgeInsets.symmetric(vertical: 14),
                          ),
                          onPressed: _isRunning ? null : _startAutonomousLoop,
                          icon: const Icon(Icons.play_arrow),
                          label: const Text('START JI', style: TextStyle(fontWeight: FontWeight.bold)),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFFFF1E56),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 14),
                          ),
                          onPressed: _isRunning ? _stopAutonomousLoop : null,
                          icon: const Icon(Icons.stop),
                          label: const Text('STOP', style: TextStyle(fontWeight: FontWeight.bold)),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Container(
                    height: 190,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0D1122),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFF00D4FF).withValues(alpha: 0.3)),
                    ),
                    child: ListView.builder(
                      itemCount: _logs.length,
                      itemBuilder: (_, i) => Text(
                        _logs[i],
                        style: const TextStyle(fontSize: 12, fontFamily: 'monospace', color: Colors.white70),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (_showGridOverlay)
            IgnorePointer(
              child: CustomPaint(
                size: Size.infinite,
                painter: DotGridPainter(),
              ),
            ),
        ],
      ),
    );
  }
}

class JiFacePainter extends CustomPainter {
  final double progress;
  final bool isRunning;
  final bool isSpeaking;

  JiFacePainter({required this.progress, required this.isRunning, required this.isSpeaking});

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2;
    final cyan = Paint()
      ..color = const Color(0xFF00D4FF)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5;
    final crimson = Paint()
      ..color = const Color(0xFFFF1E56)
      ..style = PaintingStyle.fill;

    for (int i = 0; i < 3; i++) {
      final t = (progress + i * 0.33) % 1.0;
      final smokePaint = Paint()
        ..color = (isRunning ? const Color(0xFFFF1E56) : const Color(0xFF00D4FF)).withValues(alpha: (1 - t) * 0.28)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2;
      canvas.drawCircle(Offset(cx, cy), 45 + t * 42, smokePaint);
    }

    canvas.drawCircle(Offset(cx, cy), 56, cyan);

    final eyePaint = isRunning ? crimson : (Paint()..color = const Color(0xFF00D4FF));
    final blink = (sin(progress * 2 * pi) > 0.96) ? 2.0 : 9.0;
    canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromCenter(center: Offset(cx - 20, cy - 10), width: 18, height: blink), const Radius.circular(4)),
      eyePaint,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromCenter(center: Offset(cx + 20, cy - 10), width: 18, height: blink), const Radius.circular(4)),
      eyePaint,
    );

    final mouthH = isSpeaking ? (6 + 10 * sin(progress * 12 * pi).abs()) : 4.0;
    canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromCenter(center: Offset(cx, cy + 20), width: 28, height: mouthH), const Radius.circular(4)),
      eyePaint,
    );
  }

  @override
  bool shouldRepaint(covariant JiFacePainter oldDelegate) => true;
}

class DotGridPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = const Color(0xFFFF1E56).withValues(alpha: 0.55);
    for (int r = 0; r < 24; r++) {
      for (int c = 0; c < 10; c++) {
        final x = ((c + 0.5) / 10.0) * size.width;
        final y = ((r + 0.5) / 24.0) * size.height;
        canvas.drawCircle(Offset(x, y), 2.5, paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
