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
        scaffoldBackgroundColor: const Color(0xFF060812),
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
  static const String _defaultEndpoint = 'https://integrate.api.nvidia.com/v1/chat/completions';
  static const String _defaultBridgeUrl = 'http://127.0.0.1:8765';
  static const List<String> _models = <String>[
    'meta/llama-3.3-70b-instruct',
    'qwen/qwen2.5-72b-instruct',
  ];

  final TextEditingController _goalController = TextEditingController();
  final TextEditingController _apiKeyController = TextEditingController();
  final TextEditingController _bridgeUrlController = TextEditingController(text: _defaultBridgeUrl);
  final TextEditingController _baseUrlController = TextEditingController(text: _defaultEndpoint);
  final FlutterTts _tts = FlutterTts();
  final SpeechToText _stt = SpeechToText();
  http.Client _httpClient = http.Client();

  late final AnimationController _animController;
  bool _serviceEnabled = false;
  bool _overlayEnabled = false;
  bool _sttReady = false;
  bool _isRunning = false;
  bool _isListening = false;
  bool _isSpeaking = false;
  bool _showGridOverlay = false;
  bool _callMode = false;
  int _stepCount = 0;
  int _stuckCount = 0;
  int _maxSteps = 50;
  String _authorityMode = 'AUTO';
  String _lastScreenSig = '';
  String _statusLabel = 'IDLE - READY';
  Offset _bubbleOffset = const Offset(0, 175);

  final List<String> _logs = <String>[];
  final List> _chatMessages = >[];
  final List> _history = >[];

  @override
  void initState() {
    super.initState();
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 3),
    )..repeat();
    unawaited(_initAll());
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
        if (_callMode && !_isListening && mounted) {
          unawaited(_startVoiceListen(autoLoop: true));
        }
      });
      _sttReady = await _stt.initialize();
    } catch (_) {}

    final prefs = await SharedPreferences.getInstance();
    _apiKeyController.text = prefs.getString('nv_api_key') ?? '';
    _bridgeUrlController.text = prefs.getString('bridge_url') ?? _defaultBridgeUrl;
    _baseUrlController.text = prefs.getString('nv_base_url') ?? _defaultEndpoint;
    _goalController.text = prefs.getString('saved_goal') ?? '';
    _stepCount = prefs.getInt('saved_step') ?? 0;
    _maxSteps = prefs.getInt('max_steps') ?? 50;
    _authorityMode = prefs.getString('authority_mode') ?? 'AUTO';

    await _refreshPermissions();
  }

  Future<void> _refreshPermissions() async {
    try {
      final enabled = await _channel.invokeMethod<bool>('isServiceEnabled') ?? false;
      final overlay = await _channel.invokeMethod<bool>('canDrawOverlays') ?? false;
      if (mounted) {
        setState(() {
          _serviceEnabled = enabled;
          _overlayEnabled = overlay;
        });
      }
    } catch (_) {}
  }

  void _addLog(String msg) {
    if (!mounted) return;
    final now = DateTime.now().toIso8601String();
    final ts = now.length >= 19 ? now.substring(11, 19) : now;
    setState(() {
      _logs.insert(0, '[$ts] $msg');
      if (_logs.length > 100) _logs.removeLast();
    });
  }

  void _addChat(String role, String text) {
    if (!mounted || text.trim().isEmpty) return;
    setState(() {
      _chatMessages.add(<String, String>{'role': role, 'text': text.trim()});
      if (_chatMessages.length > 80) _chatMessages.removeAt(0);
    });
  }

  void _speakAsync(String text) {
    if (text.trim().isEmpty) return;
    unawaited(_tts.speak(text));
    unawaited(_channel.invokeMethod('mascotSpeak', <String, dynamic>{'text': text}).catchError((_) => null));
  }

  Future<void> _saveCheckpoint() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('nv_api_key', _apiKeyController.text.trim());
    await prefs.setString('bridge_url', _bridgeUrlController.text.trim());
    await prefs.setString('nv_base_url', _baseUrlController.text.trim());
    await prefs.setString('saved_goal', _goalController.text.trim());
    await prefs.setInt('saved_step', _stepCount);
    await prefs.setInt('max_steps', _maxSteps);
    await prefs.setString('authority_mode', _authorityMode);
  }

  Future<void> _startVoiceListen({bool autoLoop = false}) async {
    if (!_sttReady) {
      _sttReady = await _stt.initialize();
      if (!_sttReady) {
        _addLog('Speech service unavailable on device.');
        return;
      }
    }
    if (_isListening) {
      await _stt.stop();
      if (mounted) setState(() => _isListening = false);
      return;
    }
    if (mounted) setState(() => _isListening = true);
    await _stt.listen(
      onResult: (res) {
        if (!mounted) return;
        setState(() => _goalController.text = res.recognizedWords);
        if (res.finalResult) {
          setState(() => _isListening = false);
          final spoken = _goalController.text.trim();
          if (spoken.isNotEmpty) {
            _addChat('user', spoken);
            if (!_isRunning) {
              unawaited(_startAutonomousLoop());
            }
          } else if (autoLoop && _callMode) {
            unawaited(_startVoiceListen(autoLoop: true));
          }
        }
      },
    );
  }

  Future<void> _toggleCallMode() async {
    setState(() => _callMode = !_callMode);
    if (_callMode) {
      _addLog('Live Voice Call Mode ON');
      _speakAsync('Ji sun raha hai, boliye.');
      await _startVoiceListen(autoLoop: true);
    } else {
      await _stt.stop();
      await _tts.stop();
      if (mounted) {
        setState(() {
          _isListening = false;
          _isSpeaking = false;
        });
      }
      _addLog('Live Voice Call Mode OFF');
    }
  }

  String? _detectTargetPackage(String goal) {
    final g = goal.toLowerCase();
    if (g.contains('termux')) return 'com.termux';
    if (g.contains('insta') || g.contains('instagram')) return 'com.instagram.android';
    if (g.contains('whatsapp')) return 'com.whatsapp';
    if (g.contains('youtube')) return 'com.google.android.youtube';
    if (g.contains('chrome') || g.contains('browser')) return 'com.android.chrome';
    return null;
  }

  bool _wantsExternalScreen(String goal) {
    final g = goal.toLowerCase();
    if (_detectTargetPackage(g) != null) return true;
    return g.contains('kholo') ||
        g.contains('open ') ||
        g.contains('app ') ||
        g.contains('screen') ||
        g.contains('scroll');
  }

  bool _isRiskyAction(String action, String text) {
    if (_authorityMode != 'GUIDED') return false;
    final hay = '${action.toLowerCase()} ${text.toLowerCase()}';
    const risky = <String>[
      'delete',
      'remove',
      'pay',
      'send',
      'post',
      'publish',
      'rm -rf',
      'reset --hard',
    ];
    return risky.any((k) => hay.contains(k));
  }

  double _scrollDepthFraction(String depth) {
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

  Future<void> _startAutonomousLoop() async {
    final goal = _goalController.text.trim();
    final apiKey = _apiKeyController.text.trim();
    if (goal.isEmpty) {
      _addLog('Please enter or speak a goal first.');
      return;
    }
    if (apiKey.isEmpty) {
      _addLog('Please enter your Nvidia NIM API key (nvapi-...).');
      _openConfigSheet();
      return;
    }

    _addChat('user', goal);
    await _saveCheckpoint();
    await _refreshPermissions();
    if (!_serviceEnabled) {
      _addLog('Warning: Accessibility Service OFF (UI tap/type disabled).');
    }

    try {
      await _channel.invokeMethod('startKeepAlive', <String, dynamic>{'status': 'Working: $goal'});
      if (_overlayEnabled) {
        await _channel.invokeMethod('startMascot');
      }
    } catch (_) {}

    if (mounted) {
      setState(() {
        _isRunning = true;
        _statusLabel = 'AUTONOMOUS LOOP ACTIVE';
      });
    }
    _addLog('Started autonomous task: $goal');
    _speakAsync('Ji shuru ho gaya hai.');

    final targetPkg = _detectTargetPackage(goal);
    if (targetPkg != null && _serviceEnabled && _authorityMode == 'AUTO') {
      final launched =
          await _channel.invokeMethod<bool>('launchApp', <String, dynamic>{'package': targetPkg}) ?? false;
      _addLog('Auto-exit Ji -> launchApp($targetPkg): $launched');
      if (launched) {
        await Future<void>.delayed(const Duration(milliseconds: 2200));
      }
    }

    int modelIdx = 0;
    int loopSteps = 0;
    _stuckCount = 0;
    _lastScreenSig = '';

    while (_isRunning && loopSteps < _maxSteps) {
      loopSteps++;
      _stepCount++;
      await _saveCheckpoint();
      try {
        await _channel.invokeMethod('startKeepAlive', <String, dynamic>{'status': 'Step $_stepCount: $goal'});
      } catch (_) {}

      String screenJson = '{"package":"","elements":[]}';
      try {
        screenJson = await _channel.invokeMethod<String>('getScreenSnapshot') ?? '{"package":"","elements":[]}';
      } catch (_) {}

      String activePkg = '';
      try {
        final decodedSnap = jsonDecode(screenJson);
        if (decodedSnap is Map<String, dynamic>) {
          activePkg = (decodedSnap['package'] ?? '').toString();
        }
      } catch (_) {}

      final sig = '$activePkg:${screenJson.length}:${screenJson.hashCode}';
      if (sig == _lastScreenSig && loopSteps > 1) {
        _stuckCount++;
      } else {
        _stuckCount = 0;
        _lastScreenSig = sig;
      }

      final isOwnScreen = activePkg == 'com.example.ji_agent';
      final wantsExt = _wantsExternalScreen(goal);
      final screenMode = (isOwnScreen && wantsExt)
          ? 'HOST_SCREEN_HIDDEN_LEAVE_APP_NOW'
          : (isOwnScreen ? 'JI_APP_SCREEN' : 'EXTERNAL_APP_SCREEN');
      final safeScreenPayload = (isOwnScreen && wantsExt)
          ? '{"package":"com.example.ji_agent","note":"Ji UI is open; leave it using launch_app or home."}'
          : screenJson;

      final recoveryHint = _stuckCount >= 2
          ? 'WARNING: Screen did not change for $_stuckCount steps. Try a different dot, scroll depth, back, or launch_app.'
          : 'OK';

      const systemPrompt = '''You are Ji, an autonomous Android AI agent operating a 10x24 screen dot grid (dots 1..240).
Respond ONLY with a valid compact JSON object (no markdown):
{"thought":"short reason","action":"tap_dot|input_text|enter|swipe|back|home|launch_app|bridge_cmd|wait|done","dot":120,"text":"","direction":"up","depth":"medium","package":"","speak":""}
Rules:
- Keep "thought" under 12 words.
- If ScreenMode is HOST_SCREEN_HIDDEN_LEAVE_APP_NOW, DO NOT stay on Ji; use launch_app or home immediately.
- Once inside the target external app, work only on that external app's elements until done.
- To type into a search/text field: first tap_dot on the editable field, then on the next step use input_text, then enter.
- Use "depth": "light" (list/item scan), "medium" (default feed), or "deep" (long page).
- Use bridge_cmd with "text" holding a shell command if Termux bridge is active.
- Keep working step by step until the goal is completely finished, then use action "done".''';

      final userPrompt =
          'Goal: $goal\nStep: $_stepCount\nMode: $_authorityMode\nScreenMode: $screenMode\nStuckCount: $_stuckCount\nGuard: $recoveryHint\nScreenSnapshot: $safeScreenPayload';
      final recentHistory = _history.sublist(max(0, _history.length - 6));

      final messages = >[
        <String, dynamic>{'role': 'system', 'content': systemPrompt},
        ...recentHistory,
        <String, dynamic>{'role': 'user', 'content': userPrompt},
      ];

      Map<String, dynamic> decision;
      try {
        final endpoint = _baseUrlController.text.trim().isEmpty
            ? _defaultEndpoint
            : _baseUrlController.text.trim();
        final modelName = _models[modelIdx % _models.length];
        final resp = await _httpClient
            .post(
              Uri.parse(endpoint),
              headers: <String, String>{
                'Authorization': 'Bearer $apiKey',
                'Content-Type': 'application/json',
              },
              body: jsonEncode(<String, dynamic>{
                'model': modelName,
                'messages': messages,
                'temperature': 0.2,
                'max_tokens': 700,
              }),
            )
            .timeout(const Duration(seconds: 25));

        if (resp.statusCode == 200) {
          final data = jsonDecode(resp.body) as Map<String, dynamic>;
          final choices = data['choices'] as List<dynamic>;
          final firstMsg = (choices.first as Map<String, dynamic>)['message'] as Map<String, dynamic>;
          final raw = (firstMsg['content'] as String).trim();
          final stripped = raw.replaceAll('```json', '').replaceAll('```', '').trim();
          final sIdx = stripped.indexOf('{');
          final eIdx = stripped.lastIndexOf('}');
          final clean = (sIdx != -1 && eIdx > sIdx) ? stripped.substring(sIdx, eIdx + 1) : stripped;
          decision = jsonDecode(clean) as Map<String, dynamic>;
          _history.add(<String, dynamic>{'role': 'user', 'content': 'Step $_stepCount screen'});
          _history.add(<String, dynamic>{'role': 'assistant', 'content': clean});
          if (_history.length > 16) {
            _history.removeRange(0, 2);
          }
        } else if (resp.statusCode == 410 ||
            resp.statusCode == 404 ||
            resp.statusCode == 429 ||
            resp.statusCode >= 500) {
          final snippet = resp.body.replaceAll('\n', ' ').trim();
          final shortMsg = snippet.length > 120 ? snippet.substring(0, 120) : snippet;
          _addLog('API ${resp.statusCode} ($modelName): $shortMsg');
          modelIdx++;
          await Future<void>.delayed(Duration(seconds: resp.statusCode == 410 ? 3 : 10));
          continue;
        } else {
          final snippet = resp.body.replaceAll('\n', ' ').trim();
          final shortMsg = snippet.length > 120 ? snippet.substring(0, 120) : snippet;
          _addLog('API Error ${resp.statusCode}: $shortMsg');
          await Future<void>.delayed(const Duration(seconds: 8));
          continue;
        }
      } catch (e) {
        _addLog('Network/Parse retry: $e');
        await Future<void>.delayed(const Duration(seconds: 6));
        continue;
      }

      if (!_isRunning) break;

      final action = (decision['action'] ?? 'wait').toString();
      final thought = (decision['thought'] ?? '').toString();
      final speak = (decision['speak'] ?? '').toString();
      final payloadText = (decision['text'] ?? '').toString();
      final depth = (decision['depth'] ?? 'medium').toString();

      if (mounted) {
        setState(() => _statusLabel = 'STEP $_stepCount: ${action.toUpperCase()}');
      }
      _addLog('Step $_stepCount [$action/$depth]: $thought');

      if (_isRiskyAction(action, payloadText)) {
        _addLog('GUIDED guard paused risky action: $action');
        _speakAsync('Risky action mila, confirm karein.');
        break;
      }

      if (speak.isNotEmpty) {
        _addChat('ji', speak);
        _speakAsync(speak);
      } else if (thought.isNotEmpty) {
        _addChat('ji', '[$action] $thought');
      }

      if (action == 'tap_dot') {
        final rawDot = decision['dot'];
        final dot = (rawDot is num ? rawDot.toInt() : 120).clamp(1, 240);
        if (_overlayEnabled) {
          await _channel.invokeMethod('mascotGlideAndTap', <String, dynamic>{'dot': dot, 'speak': speak});
        } else {
          await _channel.invokeMethod('tapDot', <String, dynamic>{'dot': dot});
        }
      } else if (action == 'input_text') {
        await _channel.invokeMethod('inputText', <String, dynamic>{'text': payloadText});
      } else if (action == 'enter') {
        await _channel.invokeMethod('pressEnter');
      } else if (action == 'swipe') {
        final dir = (decision['direction'] ?? 'up').toString();
        final ratio = _scrollDepthFraction(depth);
        if (_overlayEnabled) {
          await _channel.invokeMethod('mascotGlideAndSwipe', <String, dynamic>{
            'direction': dir,
            'depthRatio': ratio,
            'speak': speak,
          });
        } else {
          await _channel.invokeMethod('swipe', <String, dynamic>{'direction': dir, 'depthRatio': ratio});
        }
      } else if (action == 'back' || action == 'home') {
        await _channel.invokeMethod('globalAction', <String, dynamic>{'action': action});
      } else if (action == 'launch_app') {
        var pkg = (decision['package'] ?? '').toString().trim();
        final mapped = _detectTargetPackage(pkg);
        if (mapped != null) pkg = mapped;
        final ok = await _channel.invokeMethod<bool>('launchApp', <String, dynamic>{'package': pkg}) ?? false;
        _addLog('launchApp($pkg) -> $ok');
      } else if (action == 'bridge_cmd') {
        await _runBridgeCommand(payloadText);
      } else if (action == 'done') {
        _addLog('Goal completed at step $_stepCount!');
        if (speak.isEmpty) _speakAsync('Kaam poora ho gaya hai.');
        break;
      }

      await Future<void>.delayed(const Duration(milliseconds: 1500));
    }

    await _stopAutonomousLoop();
  }

  Future<void> _runBridgeCommand(String cmd) async {
    if (cmd.trim().isEmpty) return;
    try {
      final url = Uri.parse('${_bridgeUrlController.text.trim()}/run');
      final r = await _httpClient
          .post(
            url,
            headers: const <String, String>{'Content-Type': 'application/json'},
            body: jsonEncode(<String, dynamic>{'cmd': cmd}),
          )
          .timeout(const Duration(seconds: 30));
      final preview = r.body.runes.take(120).map(String.fromCharCode).join();
      _addLog('Bridge [${r.statusCode}]: $preview');
      _addChat('ji', 'Bridge: $preview');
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

  void _openConfigSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF0B0F1E),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => Padding(
          padding: EdgeInsets.only(
            left: 18,
            right: 18,
            top: 18,
            bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                const Text(
                  'JI // NEURAL & PERMISSION CORE',
                  style: TextStyle(color: Color(0xFF00D4FF), fontWeight: FontWeight.bold, letterSpacing: 1.3),
                ),
                const SizedBox(height: 12),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _serviceEnabled ? const Color(0xFF00D4FF) : const Color(0xFFFF1E56),
                    foregroundColor: _serviceEnabled ? Colors.black : Colors.white,
                  ),
                  onPressed: () async {
                    await _channel.invokeMethod('openAccessibilitySettings');
                    await Future<void>.delayed(const Duration(seconds: 2));
                    await _refreshPermissions();
                    if (ctx.mounted) Navigator.pop(ctx);
                  },
                  icon: const Icon(Icons.accessibility_new),
                  label: Text(_serviceEnabled ? 'ACCESSIBILITY ACTIVE' : 'ENABLE JI ACCESSIBILITY SERVICE'),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () async {
                    await _channel.invokeMethod('requestOverlayPermission');
                    await Future<void>.delayed(const Duration(seconds: 2));
                    await _refreshPermissions();
                  },
                  icon: const Icon(Icons.layers, color: Color(0xFF00D4FF)),
                  label: Text(_overlayEnabled ? 'OVERLAY PERMISSION ACTIVE' : 'ALLOW DISPLAY OVER OTHER APPS'),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () => _channel.invokeMethod('requestBatteryUnrestricted'),
                  icon: const Icon(Icons.battery_charging_full, color: Color(0xFF00D4FF)),
                  label: const Text('DISABLE BATTERY OPTIMIZATION'),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: _authorityMode,
                  decoration: const InputDecoration(
                    labelText: 'Control Authority Mode',
                    border: OutlineInputBorder(),
                  ),
                  items: const <DropdownMenuItem<String>>[
                    DropdownMenuItem(value: 'AUTO', child: Text('AUTO (Full Control)')),
                    DropdownMenuItem(value: 'GUIDED', child: Text('GUIDED (Confirm Risky Actions)')),
                  ],
                  onChanged: (v) {
                    if (v == null) return;
                    setState(() => _authorityMode = v);
                    setModalState(() {});
                  },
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
                  controller: _baseUrlController,
                  decoration: const InputDecoration(
                    labelText: 'Chat Completions Endpoint',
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
                const SizedBox(height: 12),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF00D4FF),
                    foregroundColor: Colors.black,
                  ),
                  onPressed: () async {
                    await _saveCheckpoint();
                    if (ctx.mounted) Navigator.pop(ctx);
                  },
                  child: const Text('SAVE SETTINGS', style: TextStyle(fontWeight: FontWeight.bold)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _openJiChatSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF090D1C),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => Padding(
          padding: EdgeInsets.only(
            left: 16,
            right: 16,
            top: 14,
            bottom: MediaQuery.of(ctx).viewInsets.bottom + 16,
          ),
          child: SizedBox(
            height: MediaQuery.of(ctx).size.height * 0.62,
            child: Column(
              children: <Widget>[
                Container(
                  width: 44,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: <Widget>[
                    const Text(
                      'Ji Chat & Task Command',
                      style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: Color(0xFF00D4FF)),
                    ),
                    TextButton.icon(
                      onPressed: () {
                        setState(() {
                          _chatMessages.clear();
                          _history.clear();
                        });
                        setModalState(() {});
                      },
                      icon: const Icon(Icons.delete_outline, size: 18, color: Color(0xFFFF1E56)),
                      label: const Text('Clear', style: TextStyle(color: Color(0xFFFF1E56))),
                    ),
                  ],
                ),
                Expanded(
                  child: ListView.builder(
                    itemCount: _chatMessages.length,
                    itemBuilder: (_, i) {
                      final m = _chatMessages[i];
                      final isUser = m['role'] == 'user';
                      return Align(
                        alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
                        child: Container(
                          margin: const EdgeInsets.symmetric(vertical: 4),
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          decoration: BoxDecoration(
                            color: isUser
                                ? const Color(0xFFFF1E56).withValues(alpha: 0.25)
                                : const Color(0xFF00D4FF).withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: isUser ? const Color(0xFFFF1E56) : const Color(0xFF00D4FF),
                              width: 0.8,
                            ),
                          ),
                          child: Text(m['text'] ?? '', style: const TextStyle(fontSize: 13.5)),
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: TextField(
                        controller: _goalController,
                        decoration: InputDecoration(
                          hintText: 'Ji ko task ya sawaal dein...',
                          filled: true,
                          fillColor: const Color(0xFF10162B),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(24)),
                          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    CircleAvatar(
                      backgroundColor: const Color(0xFF00D4FF),
                      child: IconButton(
                        icon: const Icon(Icons.send, color: Colors.black),
                        onPressed: () {
                          Navigator.pop(ctx);
                          if (!_isRunning) {
                            unawaited(_startAutonomousLoop());
                          }
                        },
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _animController.dispose();
    _goalController.dispose();
    _apiKeyController.dispose();
    _bridgeUrlController.dispose();
    _baseUrlController.dispose();
    _httpClient.close();
    unawaited(_tts.stop());
    unawaited(_stt.stop());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final screenW = MediaQuery.of(context).size.width;
    return Scaffold(
      body: Stack(
        children: <Widget>[
          Positioned.fill(
            child: AnimatedBuilder(
              animation: _animController,
              builder: (_, __) => CustomPaint(
                painter: NeonSmokeBackdropPainter(progress: _animController.value),
              ),
            ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
              child: Column(
                children: <Widget>[
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0A0E1D).withValues(alpha: 0.78),
                      borderRadius: BorderRadius.circular(28),
                      border: Border.all(color: const Color(0xFF00D4FF).withValues(alpha: 0.45), width: 1.2),
                      boxShadow: <BoxShadow>[
                        BoxShadow(
                          color: const Color(0xFFFF1E56).withValues(alpha: 0.25),
                          blurRadius: 18,
                          offset: const Offset(-6, 0),
                        ),
                        BoxShadow(
                          color: const Color(0xFF00D4FF).withValues(alpha: 0.25),
                          blurRadius: 18,
                          offset: const Offset(6, 0),
                        ),
                      ],
                    ),
                    child: Row(
                      children: <Widget>[
                        IconButton(
                          icon: Icon(
                            Icons.grid_on,
                            size: 20,
                            color: _showGridOverlay ? const Color(0xFFFF1E56) : const Color(0xFF00D4FF),
                          ),
                          onPressed: () => setState(() => _showGridOverlay = !_showGridOverlay),
                        ),
                        Expanded(
                          child: SizedBox(
                            height: 68,
                            child: AnimatedBuilder(
                              animation: _animController,
                              builder: (_, __) => CustomPaint(
                                painter: JiHeaderFaceWavePainter(
                                  progress: _animController.value,
                                  isRunning: _isRunning,
                                  isActiveAudio: _isSpeaking || _isListening || _callMode,
                                ),
                              ),
                            ),
                          ),
                        ),
                        GestureDetector(
                          onTap: _openConfigSheet,
                          child: Container(
                            width: 48,
                            height: 48,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              gradient: const LinearGradient(colors: <Color>[Color(0xFFFF1E56), Color(0xFF00D4FF)]),
                              boxShadow: <BoxShadow>[
                                BoxShadow(color: const Color(0xFF00D4FF).withValues(alpha: 0.5), blurRadius: 12),
                              ],
                            ),
                            child: Center(
                              child: Container(
                                width: 42,
                                height: 42,
                                decoration: const BoxDecoration(shape: BoxShape.circle, color: Color(0xFF090D1C)),
                                alignment: Alignment.center,
                                child: const Text(
                                  'Ji',
                                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Color(0xFF00D4FF)),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          '$_statusLabel · $_authorityMode',
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            letterSpacing: 1.0,
                            color: _isRunning ? const Color(0xFFFF1E56) : const Color(0xFF00D4FF),
                          ),
                        ),
                      ),
                      if (!_serviceEnabled || !_overlayEnabled)
                        GestureDetector(
                          onTap: _openConfigSheet,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFF1E56).withValues(alpha: 0.25),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: const Color(0xFFFF1E56)),
                            ),
                            child: const Text(
                              'PERMISSIONS',
                              style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.white),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFF080C1A).withValues(alpha: 0.55),
                        borderRadius: BorderRadius.circular(22),
                        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
                      ),
                      child: Column(
                        children: <Widget>[
                          Row(
                            children: <Widget>[
                              Expanded(
                                child: TextField(
                                  controller: _goalController,
                                  style: const TextStyle(fontSize: 13),
                                  decoration: InputDecoration(
                                    hintText: 'Goal likhein ya mic dabayein...',
                                    isDense: true,
                                    filled: true,
                                    fillColor: const Color(0xFF0D1326).withValues(alpha: 0.85),
                                    border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(16),
                                      borderSide: BorderSide.none,
                                    ),
                                    suffixIcon: IconButton(
                                      icon: Icon(
                                        _isListening ? Icons.mic : Icons.mic_none,
                                        color: const Color(0xFFFF1E56),
                                        size: 20,
                                      ),
                                      onPressed: () => unawaited(_startVoiceListen(autoLoop: false)),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              GestureDetector(
                                onTap: _isRunning
                                    ? () => unawaited(_stopAutonomousLoop())
                                    : () => unawaited(_startAutonomousLoop()),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(16),
                                    gradient: LinearGradient(
                                      colors: _isRunning
                                          ? const <Color>[Color(0xFFFF1E56), Color(0xFFB0003A)]
                                          : const <Color>[Color(0xFF00D4FF), Color(0xFF0077FF)],
                                    ),
                                  ),
                                  child: Text(
                                    _isRunning ? 'STOP' : 'RUN',
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 12,
                                      color: _isRunning ? Colors.white : Colors.black,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Expanded(
                            child: _logs.isEmpty
                                ? const Center(
                                    child: Text(
                                      'Ji ready hai. Niche Ji Chat ya Call dabayein.',
                                      style: TextStyle(color: Colors.white38, fontSize: 12),
                                    ),
                                  )
                                : ListView.builder(
                                    itemCount: _logs.length,
                                    itemBuilder: (_, i) => Padding(
                                      padding: const EdgeInsets.symmetric(vertical: 2),
                                      child: Text(
                                        _logs[i],
                                        style: const TextStyle(
                                          fontSize: 11.5,
                                          fontFamily: 'monospace',
                                          color: Colors.white70,
                                        ),
                                      ),
                                    ),
                                  ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Container(
                    height: 64,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(32),
                      gradient: LinearGradient(
                        colors: <Color>[
                          const Color(0xFFFF1E56).withValues(alpha: 0.28),
                          const Color(0xFF0B1022).withValues(alpha: 0.88),
                          const Color(0xFF00D4FF).withValues(alpha: 0.28),
                        ],
                      ),
                      border: Border.all(color: const Color(0xFF00D4FF).withValues(alpha: 0.5), width: 1.2),
                      boxShadow: <BoxShadow>[
                        BoxShadow(
                          color: const Color(0xFFFF1E56).withValues(alpha: 0.28),
                          blurRadius: 16,
                          offset: const Offset(-8, 2),
                        ),
                        BoxShadow(
                          color: const Color(0xFF00D4FF).withValues(alpha: 0.28),
                          blurRadius: 16,
                          offset: const Offset(8, 2),
                        ),
                      ],
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: <Widget>[
                        GestureDetector(
                          onTap: _openConfigSheet,
                          child: Container(
                            width: 46,
                            height: 46,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: const Color(0xFF130B1C),
                              border: Border.all(color: const Color(0xFFFF1E56), width: 1.5),
                              boxShadow: <BoxShadow>[
                                BoxShadow(color: const Color(0xFFFF1E56).withValues(alpha: 0.45), blurRadius: 10),
                              ],
                            ),
                            child: const Icon(Icons.add, color: Colors.white, size: 24),
                          ),
                        ),
                        GestureDetector(
                          onTap: _openJiChatSheet,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              ShaderMask(
                                shaderCallback: (bounds) => const LinearGradient(
                                  colors: <Color>[Color(0xFF00D4FF), Colors.white],
                                ).createShader(bounds),
                                child: const Text(
                                  'Ji',
                                  style: TextStyle(
                                    fontSize: 24,
                                    fontWeight: FontWeight.w900,
                                    fontStyle: FontStyle.italic,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              const Text('Chat', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w500, color: Colors.white)),
                            ],
                          ),
                        ),
                        GestureDetector(
                          onTap: () => unawaited(_toggleCallMode()),
                          child: Container(
                            width: 46,
                            height: 46,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: _callMode ? const Color(0xFFFF1E56) : const Color(0xFF0A1726),
                              border: Border.all(
                                color: _callMode ? Colors.white : const Color(0xFF00D4FF),
                                width: 1.5,
                              ),
                              boxShadow: <BoxShadow>[
                                BoxShadow(
                                  color: (_callMode ? const Color(0xFFFF1E56) : const Color(0xFF00D4FF))
                                      .withValues(alpha: 0.55),
                                  blurRadius: 12,
                                ),
                              ],
                            ),
                            child: Icon(_callMode ? Icons.call_end : Icons.call, color: Colors.white, size: 22),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          Positioned(
            left: (_bubbleOffset.dx == 0 ? screenW - 68 : _bubbleOffset.dx).clamp(8.0, screenW - 64),
            top: _bubbleOffset.dy.clamp(80.0, 520.0),
            child: GestureDetector(
              onPanUpdate: (d) {
                setState(() {
                  final curX = _bubbleOffset.dx == 0 ? screenW - 68 : _bubbleOffset.dx;
                  _bubbleOffset = Offset(curX + d.delta.dx, _bubbleOffset.dy + d.delta.dy);
                });
              },
              onTap: _openJiChatSheet,
              child: Container(
                width: 54,
                height: 54,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: const LinearGradient(colors: <Color>[Color(0xFFFF1E56), Color(0xFF00D4FF)]),
                  boxShadow: <BoxShadow>[
                    BoxShadow(color: const Color(0xFFFF1E56).withValues(alpha: 0.45), blurRadius: 14),
                  ],
                ),
                padding: const EdgeInsets.all(2.5),
                child: Container(
                  decoration: const BoxDecoration(shape: BoxShape.circle, color: Color(0xFF070B18)),
                  child: AnimatedBuilder(
                    animation: _animController,
                    builder: (_, __) => CustomPaint(
                      painter: MiniBubbleFacePainter(progress: _animController.value, isRunning: _isRunning),
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (_showGridOverlay) IgnorePointer(child: CustomPaint(size: Size.infinite, painter: DotGridPainter())),
        ],
      ),
    );
  }
}

class NeonSmokeBackdropPainter extends CustomPainter {
  final double progress;
  const NeonSmokeBackdropPainter({required this.progress});

  @override
  void paint(Canvas canvas, Size size) {
    final t = progress * 2 * pi;
    final puffs = <(Offset, double, Color, double)>[
      (
        Offset(size.width * 0.12 + sin(t) * 24, size.height * 0.25 + cos(t * 0.8) * 18),
        size.width * 0.42,
        const Color(0xFFFF1E56),
        0.16,
      ),
      (
        Offset(size.width * 0.22 + cos(t * 1.2) * 28, size.height * 0.68 + sin(t) * 22),
        size.width * 0.48,
        const Color(0xFFFF1E56),
        0.13,
      ),
      (
        Offset(size.width * 0.88 + cos(t) * 24, size.height * 0.30 + sin(t * 0.9) * 20),
        size.width * 0.44,
        const Color(0xFF00D4FF),
        0.16,
      ),
      (
        Offset(size.width * 0.78 + sin(t * 1.1) * 26, size.height * 0.72 + cos(t) * 24),
        size.width * 0.46,
        const Color(0xFF00D4FF),
        0.14,
      ),
      (
        Offset(size.width * 0.50 + sin(t * 2) * 18, size.height * 0.14 + cos(t) * 10),
        size.width * 0.36,
        const Color(0xFF7B2CBF),
        0.12,
      ),
    ];

    for (final (center, radius, color, alpha) in puffs) {
      final paint = Paint()
        ..shader = RadialGradient(
          colors: <Color>[color.withValues(alpha: alpha), color.withValues(alpha: alpha * 0.35), Colors.transparent],
          stops: const <double>[0.0, 0.55, 1.0],
        ).createShader(Rect.fromCircle(center: center, radius: radius));
      canvas.drawCircle(center, radius, paint);
    }
  }

  @override
  bool shouldRepaint(covariant NeonSmokeBackdropPainter oldDelegate) => oldDelegate.progress != progress;
}

class JiHeaderFaceWavePainter extends CustomPainter {
  final double progress;
  final bool isRunning;
  final bool isActiveAudio;

  const JiHeaderFaceWavePainter({
    required this.progress,
    required this.isRunning,
    required this.isActiveAudio,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final t = progress * 2 * pi;
    final cx = size.width / 2;
    final cy = size.height * 0.36;

    for (int i = 0; i < 6; i++) {
      final phase = (progress * 1.4 + i * 0.17) % 1.0;
      final sx = size.width * (0.12 + 0.76 * ((i / 5.0) + sin(t + i) * 0.06));
      final sy = cy + sin(t * 2 + i * 1.3) * 10 - phase * 6;
      final c = i.isEven ? const Color(0xFFFF1E56) : const Color(0xFF00D4FF);
      final smokePaint = Paint()
        ..shader = RadialGradient(
          colors: <Color>[c.withValues(alpha: 0.24 * (1.0 - phase * 0.5)), Colors.transparent],
        ).createShader(Rect.fromCircle(center: Offset(sx, sy), radius: 22 + phase * 12));
      canvas.drawCircle(Offset(sx, sy), 22 + phase * 12, smokePaint);
    }

    final gazeX = isRunning ? sin(t * 1.5) * 3.2 : sin(t * 0.7) * 1.6;
    final gazeY = isActiveAudio ? cos(t * 2.5) * 1.5 : 0.0;

    final blink = sin(t * 0.85) > 0.96;
    final eyeH = blink ? 2.0 : (isActiveAudio ? 11.5 : 9.5);
    const eyeW = 8.5;
    final lx = cx - 30;
    final rx = cx + 30;

    final irisPaint = Paint()
      ..color = isRunning ? const Color(0xFF38BDF8) : const Color(0xFF00D4FF)
      ..maskFilter = const MaskFilter.blur(BlurStyle.solid, 3);
    final pupilPaint = Paint()..color = const Color(0xFF050A18);
    final glintPaint = Paint()..color = Colors.white.withValues(alpha: 0.92);

    canvas.drawOval(Rect.fromCenter(center: Offset(lx, cy), width: eyeW * 2, height: eyeH), irisPaint);
    canvas.drawOval(Rect.fromCenter(center: Offset(rx, cy), width: eyeW * 2, height: eyeH), irisPaint);

    if (!blink) {
      canvas.drawCircle(Offset(lx + gazeX, cy + gazeY), 3.4, pupilPaint);
      canvas.drawCircle(Offset(rx + gazeX, cy + gazeY), 3.4, pupilPaint);
      canvas.drawCircle(Offset(lx - 3.2 + gazeX * 0.5, cy - 2.6), 2.0, glintPaint);
      canvas.drawCircle(Offset(rx - 3.2 + gazeX * 0.5, cy - 2.6), 2.0, glintPaint);
    }

    final mouthOpen = isActiveAudio ? (4.0 + (sin(t * 6.0).abs() * 8.0)) : 4.5;
    final mouthRect = Rect.fromCenter(center: Offset(cx, cy + 5), width: 24, height: mouthOpen + 5);
    final mouthPaint = Paint()
      ..style = isActiveAudio ? PaintingStyle.fill : PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..shader = const LinearGradient(colors: <Color>[Color(0xFFFF1E56), Color(0xFF00D4FF)]).createShader(mouthRect);
    if (isActiveAudio) {
      canvas.drawOval(Rect.fromCenter(center: Offset(cx, cy + 6), width: 16, height: mouthOpen), mouthPaint);
    } else {
      canvas.drawArc(mouthRect, 0.12 * pi, 0.76 * pi, false, mouthPaint);
    }

    const bars = 30;
    final barSpacing = (size.width * 0.78) / bars;
    final startX = cx - (bars * barSpacing) / 2;
    final baseY = size.height * 0.85;

    for (int i = 0; i < bars; i++) {
      final norm = i / bars;
      final env = sin(norm * pi);
      final amp = isActiveAudio
          ? (3.0 + 13.0 * env * sin(progress * 14 * pi + i * 0.55).abs())
          : (1.5 + 3.5 * env * sin(progress * 3 * pi + i * 0.45).abs());
      final c = Color.lerp(const Color(0xFFFF1E56), const Color(0xFF00D4FF), norm)!;
      final p = Paint()
        ..color = c
        ..strokeWidth = 2.2
        ..strokeCap = StrokeCap.round;
      final x = startX + i * barSpacing;
      canvas.drawLine(Offset(x, baseY - amp / 2), Offset(x, baseY + amp / 2), p);
    }
  }

  @override
  bool shouldRepaint(covariant JiHeaderFaceWavePainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.isRunning != isRunning ||
      oldDelegate.isActiveAudio != isActiveAudio;
}

class MiniBubbleFacePainter extends CustomPainter {
  final double progress;
  final bool isRunning;
  const MiniBubbleFacePainter({required this.progress, required this.isRunning});

  @override
  void paint(Canvas canvas, Size size) {
    final t = progress * 2 * pi;
    final cx = size.width / 2;
    final cy = size.height * 0.44;
    final gx = sin(t * 1.4) * 2.0;

    final iris = Paint()..color = isRunning ? const Color(0xFFFF1E56) : const Color(0xFF00D4FF);
    final pupil = Paint()..color = const Color(0xFF050A18);
    final glint = Paint()..color = Colors.white;

    canvas.drawCircle(Offset(cx - 8.5, cy), 5.2, iris);
    canvas.drawCircle(Offset(cx + 8.5, cy), 5.2, iris);
    canvas.drawCircle(Offset(cx - 8.5 + gx, cy), 2.1, pupil);
    canvas.drawCircle(Offset(cx + 8.5 + gx, cy), 2.1, pupil);
    canvas.drawCircle(Offset(cx - 10, cy - 2), 1.4, glint);
    canvas.drawCircle(Offset(cx + 7, cy - 2), 1.4, glint);

    final smile = Paint()
      ..color = const Color(0xFFFF2A6D)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2;
    canvas.drawArc(
      Rect.fromCenter(center: Offset(cx, cy + 6), width: 15, height: 9),
      0.1 * pi,
      0.8 * pi,
      false,
      smile,
    );
  }

  @override
  bool shouldRepaint(covariant MiniBubbleFacePainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.isRunning != isRunning;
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
