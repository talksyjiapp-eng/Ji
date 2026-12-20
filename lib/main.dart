import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
  ));
  runApp(const JiApp());
}

class JiApp extends StatelessWidget {
  const JiApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Ji',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF04050C),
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

class _JiHomeScreenState extends State<JiHomeScreen>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  static const MethodChannel _channel = MethodChannel('com.example.ji_agent/control');

  final TextEditingController _chatController = TextEditingController();
  final TextEditingController _apiKeyController = TextEditingController();
  final FlutterTts _tts = FlutterTts();
  final stt.SpeechToText _speech = stt.SpeechToText();
  bool _isListening = false;
  bool _isLiveCallActive = false;
  String _liveGoal = '';

  String _nvidiaApiKey = '';
  String _selectedModel = 'meta/llama-3.3-70b-instruct';
  final String _visionModel = 'meta/llama-3.2-90b-vision-instruct';
  bool _serviceActive = false;
  bool _overlayActive = false;
  bool _micActive = false;
  bool _isTeaching = false;
  bool _isAgentRunning = false;
  bool _isSpeaking = false;
  String _currentStatusBanner = 'Ready hoon Boss • Ji logo tap karke API key daalein';

  final List<String> _logs = [
    'Ji Core Online. Swagat hai Boss!',
  ];
  final List<String> _actionHistory = [];
  Map<String, String> _savedSkills = {};

  late AnimationController _smokeController;
  late AnimationController _mouthController;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    _smokeController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 4),
    )..repeat();

    _mouthController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 170),
    )..repeat(reverse: true);

    _bootstrapAgent();
  }

  Future<void> _bootstrapAgent() async {
    await _initTts();
    await _loadConfig();
    await _refreshAllPermissions(autoPrompt: true);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshAllPermissions(autoPrompt: false);
    }
  }

  Future<void> _initTts() async {
    await _tts.setLanguage('hi-IN');
    await _tts.setSpeechRate(0.49);
    await _tts.setPitch(0.98);
    await _tts.setVolume(1.0);

    _tts.setStartHandler(() {
      if (mounted) setState(() => _isSpeaking = true);
    });
    _tts.setCompletionHandler(() {
      if (mounted) setState(() => _isSpeaking = false);
      if (_isLiveCallActive) {
        Future.delayed(const Duration(milliseconds: 250), _keepMicListeningInCall);
      }
    });
    _tts.setCancelHandler(() {
      if (mounted) setState(() => _isSpeaking = false);
    });
  }

  Future<void> _toggleMic() async {
    if (_isListening) {
      await _speech.stop();
      if (mounted) setState(() => _isListening = false);
      return;
    }
    final ok = await _speech.initialize(
      onStatus: (s) {
        if ((s == 'done' || s == 'notListening') && mounted) {
          setState(() => _isListening = false);
        }
      },
      onError: (_) {
        if (mounted) setState(() => _isListening = false);
      },
    );
    if (!ok) {
      await _speakBoss('Boss, mic permission allow kijiye.');
      return;
    }
    if (mounted) {
      setState(() {
        _isListening = true;
        _currentStatusBanner = 'Sun raha hoon Boss... boliye';
      });
    }
    await _speech.listen(
      localeId: 'hi_IN',
      onResult: (r) {
        if (mounted) setState(() => _chatController.text = r.recognizedWords);
        if (r.finalResult && r.recognizedWords.trim().isNotEmpty) {
          if (mounted) setState(() => _isListening = false);
          _startContinuousLoop(r.recognizedWords.trim());
          _chatController.clear();
        }
      },
    );
  }

  Future<void> _startLiveCall([String? initialPrompt]) async {
    await _refreshAllPermissions(autoPrompt: false);
    if (!_serviceActive) {
      await _speakBoss('Boss, pehle accessibility permission on kar dijiye.');
      await _channel.invokeMethod('openAccessibilitySettings');
      return;
    }
    if (_nvidiaApiKey.isEmpty) {
      await _speakBoss('Boss, pehle Ji logo par tap karke Nvidia API key save kijiye.');
      _showApiSetupSheet();
      return;
    }

    await _channel.invokeMethod('setCallAudioMode', {'active': true});
    setState(() {
      _isLiveCallActive = true;
      _liveGoal = (initialPrompt != null && initialPrompt.trim().isNotEmpty)
          ? initialPrompt.trim()
          : 'Boss ki screen dekho, baat suno aur live madad karo';
      _logs.insert(0, 'Live Call Connected Boss!');
    });

    await _speakBoss('Haan Boss, Live Call chalu hai. Main screen dekh raha hoon aur sun raha hoon, boliye.');
    _keepMicListeningInCall();
    if (!_isAgentRunning) {
      _startContinuousLoop(_liveGoal);
    }
  }

  Future<void> _keepMicListeningInCall() async {
    if (!_isLiveCallActive || _isListening || _isSpeaking) return;
    final ok = await _speech.initialize(
      onStatus: (s) {
        if ((s == 'done' || s == 'notListening') && mounted) {
          setState(() => _isListening = false);
          if (_isLiveCallActive && !_isSpeaking) {
            Future.delayed(const Duration(milliseconds: 350), _keepMicListeningInCall);
          }
        }
      },
      onError: (_) {
        if (mounted) setState(() => _isListening = false);
        if (_isLiveCallActive && !_isSpeaking) {
          Future.delayed(const Duration(milliseconds: 700), _keepMicListeningInCall);
        }
      },
    );
    if (!ok || !_isLiveCallActive) return;

    if (mounted) setState(() => _isListening = true);
    await _speech.listen(
      localeId: 'hi_IN',
      listenFor: const Duration(seconds: 30),
      pauseFor: const Duration(seconds: 3),
      onResult: (r) async {
        final spoken = r.recognizedWords.trim();
        if (spoken.isNotEmpty && mounted) {
          setState(() => _currentStatusBanner = 'Boss: "$spoken"');
        }
        if (r.finalResult && spoken.isNotEmpty) {
          if (mounted) setState(() => _isListening = false);
          if (spoken.toLowerCase().contains('ruko') || spoken.toLowerCase().contains('stop')) {
            await _stopLiveCall();
            return;
          }
          // Barge-in: Boss ki nayi baat par turant goal update
          await _tts.stop();
          setState(() {
            _liveGoal = spoken;
            _actionHistory.clear();
            _logs.insert(0, 'Boss (Live Hukum): $spoken');
          });
          if (!_isAgentRunning) {
            _startContinuousLoop(spoken);
          } else {
            Future.delayed(const Duration(milliseconds: 350), _keepMicListeningInCall);
          }
        }
      },
    );
  }

  Future<void> _stopLiveCall() async {
    await _speech.stop();
    await _tts.stop();
    await _channel.invokeMethod('setCallAudioMode', {'active': false});
    if (mounted) {
      setState(() {
        _isLiveCallActive = false;
        _isListening = false;
        _isAgentRunning = false;
        _isSpeaking = false;
        _currentStatusBanner = 'Live Call Ended • Ready Boss';
        _logs.insert(0, 'Live Call samapt Boss.');
      });
    }
  }

  Future<void> _speakBoss(String text) async {
    if (text.trim().isEmpty) return;
    if (mounted) {
      setState(() {
        _currentStatusBanner = text;
        _isSpeaking = true;
      });
    }
    await _tts.stop();
    await _tts.speak(text);
  }

  Future<void> _refreshAllPermissions({required bool autoPrompt}) async {
    try {
      await _channel.invokeMethod('requestRuntimePermissions');
      final Map perms = await _channel.invokeMethod('checkAllPermissions');
      final bool acc = perms['accessibility'] == true;
      final bool ovl = perms['overlay'] == true;
      final bool mic = perms['mic'] == true;

      if (mounted) {
        setState(() {
          _serviceActive = acc;
          _overlayActive = ovl;
          _micActive = mic;
        });
      }

      if (autoPrompt) {
        if (!acc) {
          await _speakBoss('Boss, pehle accessibility permission on kar dijiye.');
          await _channel.invokeMethod('openAccessibilitySettings');
        } else if (!ovl) {
          await _speakBoss('Boss, overlay permission bhi allow kar dijiye.');
          await _channel.invokeMethod('openOverlaySettings');
        } else if (_nvidiaApiKey.isEmpty) {
          await _speakBoss('Boss, upar Ji logo par tap karke apni Nvidia API key save kar dijiye.');
        } else {
          await _speakBoss('Ji ready hai Boss! Bataiye aaj kya kaam karna hai?');
        }
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _smokeController.dispose();
    _mouthController.dispose();
    _chatController.dispose();
    _apiKeyController.dispose();
    _tts.stop();
    super.dispose();
  }

  Future<void> _loadConfig() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _nvidiaApiKey = prefs.getString('nvidia_api_key') ?? '';
      _selectedModel = prefs.getString('nvidia_model') ?? 'meta/llama-3.3-70b-instruct';
      final skillsRaw = prefs.getString('ji_saved_skills');
      if (skillsRaw != null) {
        _savedSkills = Map<String, String>.from(jsonDecode(skillsRaw));
      }
    });
  }

  Future<void> _saveApiKey(String key, String model) async {
    final cleanKey = key.trim();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('nvidia_api_key', cleanKey);
    await prefs.setString('nvidia_model', model.trim());
    setState(() {
      _nvidiaApiKey = cleanKey;
      _selectedModel = model.trim();
      _logs.insert(0, 'Nvidia API updated Boss ($_selectedModel)');
    });
    await _speakBoss('Nvidia API key save ho gayi hai Boss.');
  }

  Map<String, dynamic> _extractJsonObject(String raw) {
    final start = raw.indexOf('{');
    final end = raw.lastIndexOf('}');
    if (start != -1 && end != -1 && end > start) {
      final clean = raw.substring(start, end + 1);
      return jsonDecode(clean) as Map<String, dynamic>;
    }
    throw const FormatException('No valid JSON object found in LLM output');
  }

  Future<void> _toggleTeachingMode() async {
    await _refreshAllPermissions(autoPrompt: false);
    if (!_serviceActive) {
      await _speakBoss('Boss, pehle accessibility service on kijiye.');
      await _channel.invokeMethod('openAccessibilitySettings');
      return;
    }

    if (!_isTeaching) {
      await _channel.invokeMethod('startTeaching');
      setState(() {
        _isTeaching = true;
        _logs.insert(0, 'Teaching Mode ON Boss: Screen par actions karein...');
      });
      await _speakBoss('Teaching mode chalu hai Boss, aap karke dikhaiye main seekh raha hoon.');
    } else {
      final String recordedJson = await _channel.invokeMethod('stopTeaching');
      setState(() => _isTeaching = false);
      await _speakBoss('Recording poori ho gayi Boss, ab skill ka naam save kar dijiye.');
      _showSaveSkillDialog(recordedJson);
    }
  }

  void _showSaveSkillDialog(String recordedJson) {
    final nameCtrl = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF0E1122),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: const BorderSide(color: Color(0xFF2979FF), width: 1.2),
        ),
        title: const Text('Boss, Skill Save Karein', style: TextStyle(color: Colors.white)),
        content: TextField(
          controller: nameCtrl,
          style: const TextStyle(color: Colors.white),
          decoration: const InputDecoration(
            hintText: 'Skill ka naam (e.g. insta_scroll)',
            hintStyle: TextStyle(color: Colors.white38),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel', style: TextStyle(color: Colors.redAccent)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF2979FF)),
            onPressed: () async {
              final skillName = nameCtrl.text.trim();
              if (skillName.isNotEmpty) {
                _savedSkills[skillName] = recordedJson;
                final prefs = await SharedPreferences.getInstance();
                await prefs.setString('ji_saved_skills', jsonEncode(_savedSkills));
                setState(() => _logs.insert(0, 'Skill "$skillName" saved Boss!'));
                _speakBoss('Skill $skillName yaad kar li hai Boss.');
              }
              if (mounted) Navigator.pop(ctx);
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  Future<void> _replaySmartSkill(String skillName) async {
    final rawSteps = _savedSkills[skillName];
    if (rawSteps == null) return;

    final List steps = jsonDecode(rawSteps);
    await _speakBoss('Boss, sikhayi hui skill $skillName chala raha hoon.');

    for (int i = 0; i < steps.length; i++) {
      if (!_isAgentRunning) break;
      final step = steps[i];
      final String action = step['action'] ?? 'tap';

      if (action == 'tap') {
        final String targetText = step['text'] ?? '';
        final String targetDesc = step['desc'] ?? '';
        final String targetId = step['viewId'] ?? '';
        double targetX = (step['x'] as num).toDouble();
        double targetY = (step['y'] as num).toDouble();

        final String liveMapRaw = await _channel.invokeMethod('dumpScreenMap');
        final Map<String, dynamic> liveMap = jsonDecode(liveMapRaw);
        final List liveElements = liveMap['elements'] ?? [];

        for (final el in liveElements) {
          final bool matchText = targetText.isNotEmpty && el['text'] == targetText;
          final bool matchDesc = targetDesc.isNotEmpty && el['desc'] == targetDesc;
          final bool matchId = targetId.isNotEmpty && el['vid'] == targetId;
          if (matchText || matchDesc || matchId) {
            targetX = (el['x'] as num).toDouble();
            targetY = (el['y'] as num).toDouble();
            break;
          }
        }

        setState(() => _logs.insert(0, 'Smart Tap ($targetText) -> [$targetX, $targetY]'));
        await _channel.invokeMethod('executePathGesture', {
          'points': [[targetX, targetY]],
          'duration': 90,
        });
      } else if (action == 'type') {
        final String text = step['text'] ?? '';
        await _channel.invokeMethod('inputText', {'text': text, 'enter': true});
      }

      await Future.delayed(const Duration(milliseconds: 1200));
    }
  }

  Future<void> _startContinuousLoop(String initialGoal) async {
    await _refreshAllPermissions(autoPrompt: false);
    if (!_serviceActive) {
      setState(() => _logs.insert(0, 'Boss, pehle Accessibility ON karein!'));
      await _speakBoss('Boss, pehle accessibility permission on kar dijiye.');
      await _channel.invokeMethod('openAccessibilitySettings');
      return;
    }

    if (_nvidiaApiKey.isEmpty) {
      await _speakBoss('Boss, pehle Ji logo par tap karke apni Nvidia API key daalein.');
      _showApiSetupSheet();
      return;
    }

    if (_isAgentRunning) return;

    setState(() {
      _isAgentRunning = true;
      _actionHistory.clear();
      _logs.insert(0, 'Mission Started Boss: "$initialGoal"');
    });

    await _speakBoss('Ji Boss! Mission shuru kar raha hoon: $initialGoal');

    for (final skillKey in _savedSkills.keys) {
      if (initialGoal.toLowerCase().contains(skillKey.toLowerCase())) {
        await _replaySmartSkill(skillKey);
      }
    }

    int cycle = 0;
    String lastScreenSignature = '';
    int stuckCount = 0;

    while (_isAgentRunning) {
      cycle++;
      try {
        setState(() => _currentStatusBanner = 'Boss, Cycle $cycle: Screen samajh raha hoon...');
        final String screenMapRaw = await _channel.invokeMethod('dumpScreenMap');
        final Map<String, dynamic> screenObj = jsonDecode(screenMapRaw);
        final List elements = screenObj['elements'] ?? [];

        if (screenMapRaw == lastScreenSignature) {
          stuckCount++;
        } else {
          stuckCount = 0;
          lastScreenSignature = screenMapRaw;
        }

        final bool useVision = elements.length < 3 || stuckCount >= 2;
        String? base64Image;
        if (useVision) {
          base64Image = await _channel.invokeMethod('captureScreenBase64');
        }

        final recentHistory = _actionHistory.length > 6
            ? _actionHistory.sublist(_actionHistory.length - 6)
            : _actionHistory;

        const String systemPrompt =
            'You are Ji, a fully autonomous, proactive Android AI agent who always calls the user "Boss". When in Live Call mode, continuously take real multi-step actions on the phone screen by yourself without waiting for permission at every step. '
            'Screen resolution is roughly 1080x2400. '
            'Analyze the screen and output ONLY a single raw JSON object (no markdown, no explanation) with a short Hinglish "voice" message for Boss:\n'
            '1) Open any app directly: {"action":"open_app","app":"WhatsApp","voice":"Boss, WhatsApp khol raha hoon"}\n'
            '2) Tap or Long-Press (duration 90 for tap, 900 for long-press): {"action":"gesture","points":[[x,y]],"duration":90,"voice":"Boss, button par tap kar raha hoon"}\n'
            '3) Smooth Swipe / Scroll / Curve: {"action":"gesture","points":[[540,1700],[540,500]],"duration":350,"voice":"Boss, neeche scroll kar raha hoon"}\n'
            '5) Universal Smart Type (supports clear_first & auto-paste fallback): {"action":"type","text":"hello","clear":false,"enter":true,"voice":"Boss, type kar raha hoon"}\n6) Multi-Stroke Drawing / Sketching (draw shapes/lines/signatures with multiple strokes): {"action":"draw_strokes","strokes":[[[200,800],[800,800]],[[500,500],[500,1100]]],"duration":300,"voice":"Boss, screen par draw kar raha hoon"}\n7) Two-Finger Pinch Zoom: {"action":"pinch","x":540,"y":1200,"zoomIn":true,"voice":"Boss, zoom kar raha hoon"}\n'
            '5) System button (back/home/recents): {"action":"system","key":"back","voice":"Boss, peeche ja raha hoon"}\n'
            '6) Tap 240-dot grid (1-240 for games/canvas/unlabeled icons): {"action":"dot","dot":125,"voice":"Boss, dot 125 par tap kar raha hoon"}\n7) Copy text to clipboard: {"action":"clipboard","text":"copied text","voice":"Boss, clipboard mein copy kar diya"}\n8) Wait 2 seconds: {"action":"wait","voice":"Boss, load hone ka intezar kar raha hoon"}\n9) Mission complete (stop loop): {"action":"done","voice":"Boss, kaam poora ho gaya hai"}';

        final String userTextPrompt =
            'Boss Goal: ${_liveGoal.isNotEmpty ? _liveGoal : initialGoal}\n'
            'Cycle: $cycle | StuckCount: $stuckCount\n'
            'Recent Actions: $recentHistory\n'
            'Saved Skills: ${_savedSkills.keys.toList()}\n'
            'Live Screen UI: $screenMapRaw';

        final List> messages = [
          {'role': 'system', 'content': systemPrompt},
        ];

        if (useVision && base64Image != null) {
          messages.add({
            'role': 'user',
            'content': [
              {'type': 'text', 'text': '$userTextPrompt\n[Vision Screenshot Attached - inspect visually]'},
              {
                'type': 'image_url',
                'image_url': {'url': 'data:image/jpeg;base64,$base64Image'}
              }
            ]
          });
        } else {
          messages.add({'role': 'user', 'content': userTextPrompt});
        }

        final response = await http.post(
          Uri.parse('https://integrate.api.nvidia.com/v1/chat/completions'),
          headers: {
            'Authorization': 'Bearer $_nvidiaApiKey',
            'Content-Type': 'application/json',
          },
          body: jsonEncode({
            'model': (useVision && base64Image != null) ? _visionModel : _selectedModel,
            'temperature': 0.2,
            'max_tokens': 300,
            'messages': messages,
          }),
        );

        if (!_isAgentRunning) break;

        if (response.statusCode != 200) {
          setState(() => _logs.insert(0, 'Cycle $cycle API Retry (${response.statusCode})...'));
          await Future.delayed(const Duration(seconds: 2));
          continue;
        }

        final data = jsonDecode(response.body);
        final String rawContent = data['choices'][0]['message']['content'].toString();
        final Map<String, dynamic> actionJson = _extractJsonObject(rawContent);

        final String action = actionJson['action'] ?? 'wait';
        final String voiceMsg = actionJson['voice'] ?? 'Boss, agla step le raha hoon';

        setState(() {
          _logs.insert(0, '[$cycle] $voiceMsg');
          _actionHistory.add('C$cycle: $action -> $voiceMsg');
        });

        await _speakBoss(voiceMsg);

        if (!_isAgentRunning) break;

        if (action == 'done') {
          if (_isLiveCallActive) {
            setState(() {
              _liveGoal = 'Boss ki live screen dekho, baat suno aur agla zaroori kaam khud karo';
              _actionHistory.clear();
              _logs.insert(0, 'Mission Done! Live Call mein agle action ke liye active hoon Boss.');
            });
            await Future.delayed(const Duration(seconds: 2));
            continue;
          } else {
            if (mounted) setState(() => _isAgentRunning = false);
            break;
          }
        } else if (action == 'dot') {
          final int dotNum = (actionJson['dot'] as num?)?.toInt() ?? 120;
          await _channel.invokeMethod('tapDot', {'dot': dotNum});
        } else if (action == 'clipboard') {
          final String clipTxt = actionJson['text'] ?? '';
          await _channel.invokeMethod('setClipboard', {'text': clipTxt});
        } else if (action == 'open_app') {
          final String appName = actionJson['app'] ?? '';
          await _channel.invokeMethod('launchApp', {'appName': appName});
        } else if (action == 'gesture') {
          final List points = actionJson['points'] ?? [];
          final int duration = (actionJson['duration'] as num?)?.toInt() ?? 300;
          await _channel.invokeMethod('executePathGesture', {
            'points': points,
            'duration': duration,
          });
        } else if (action == 'type') {
          final String txt = actionJson['text'] ?? '';
          final bool enter = actionJson['enter'] ?? true;
          await _channel.invokeMethod('smartType', {'text': txt, 'clear': actionJson['clear'] ?? false, 'enter': enter});
        } else if (action == 'draw_strokes') {
          await _channel.invokeMethod('drawStrokes', {
            'strokes': actionJson['strokes'] ?? [],
            'duration': (actionJson['duration'] as num?)?.toInt() ?? 300,
          });
        } else if (action == 'pinch') {
          await _channel.invokeMethod('pinch', {
            'x': actionJson['x'] ?? 540,
            'y': actionJson['y'] ?? 1200,
            'zoomIn': actionJson['zoomIn'] ?? true,
          });
        } else if (action == 'system') {
          final String key = actionJson['key'] ?? 'back';
          await _channel.invokeMethod('systemAction', {'action': key});
        }

        await Future.delayed(const Duration(milliseconds: 1600));
      } catch (e) {
        setState(() => _logs.insert(0, 'Cycle $cycle Recover: $e'));
        await Future.delayed(const Duration(seconds: 2));
      }
    }

    if (mounted) {
      setState(() {
        _currentStatusBanner = 'Stopped • Agle hukum ke liye ready hoon Boss';
        _isSpeaking = false;
      });
    }
  }

  Future<void> _stopAgentLoop() async {
    setState(() {
      _isAgentRunning = false;
      _isSpeaking = false;
      _logs.insert(0, 'Agent rok diya gaya hai Boss.');
    });
    await _tts.stop();
    await _speakBoss('Theek hai Boss, main ruk gaya hoon.');
  }

  void _showApiSetupSheet() {
    _apiKeyController.text = _nvidiaApiKey;
    final modelCtrl = TextEditingController(text: _selectedModel);

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF0A0C18),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(
          left: 20,
          right: 20,
          top: 24,
          bottom: MediaQuery.of(ctx).viewInsets.bottom + 24,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Boss, Nvidia NIM API Setup',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _apiKeyController,
              style: const TextStyle(color: Colors.white),
              decoration: InputDecoration(
                labelText: 'Nvidia API Key (nvapi-...)',
                labelStyle: const TextStyle(color: Colors.cyanAccent),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: const BorderSide(color: Color(0xFFFF1744)),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: const BorderSide(color: Color(0xFF2979FF)),
                ),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: modelCtrl,
              style: const TextStyle(color: Colors.white),
              decoration: InputDecoration(
                labelText: 'Nvidia Model ID',
                labelStyle: const TextStyle(color: Colors.white70),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: const BorderSide(color: Colors.white24),
                ),
              ),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF2979FF),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                onPressed: () {
                  _saveApiKey(_apiKeyController.text, modelCtrl.text);
                  Navigator.pop(ctx);
                },
                child: const Text('Save Nvidia API', style: TextStyle(fontSize: 16, color: Colors.white)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: AnimatedBuilder(
        animation: Listenable.merge([_smokeController, _mouthController]),
        builder: (context, _) {
          final double smokePhase = _smokeController.value * 2 * pi;
          final double mouthOpen = _isSpeaking ? (0.3 + 0.7 * _mouthController.value) : 0.12;

          return Stack(
            children: [
              Positioned.fill(
                child: CustomPaint(
                  painter: _NeonSmokePainter(
                    phase: smokePhase,
                    isActive: _isAgentRunning || _isSpeaking || _serviceActive,
                  ),
                ),
              ),
              SafeArea(
                child: Container(
                  margin: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(36),
                    border: Border.all(width: 1.6, color: const Color(0x88536DFE)),
                  ),
                  child: Column(
                    children: [
                      const SizedBox(height: 10),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        child: Container(
                          height: 92,
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          decoration: BoxDecoration(
                            color: const Color(0xBB080B18),
                            borderRadius: BorderRadius.circular(34),
                            border: Border.all(
                              color: _isSpeaking ? const Color(0xFF00E5FF) : const Color(0xAAFF1744),
                              width: 1.6,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: const Color(0x66FF1744),
                                blurRadius: 20 + 6 * sin(smokePhase),
                                offset: const Offset(-5, 0),
                              ),
                              BoxShadow(
                                color: const Color(0x662979FF),
                                blurRadius: 20 + 6 * cos(smokePhase),
                                offset: const Offset(5, 0),
                              ),
                            ],
                          ),
                          child: Row(
                            children: [
                              const Spacer(),
                              Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Row(
                                    children: [
                                      _buildAnimatedEye(smokePhase),
                                      const SizedBox(width: 18),
                                      CustomPaint(
                                        size: const Size(30, 16),
                                        painter: _AnimatedMouthPainter(
                                          openRatio: mouthOpen,
                                          isSpeaking: _isSpeaking,
                                        ),
                                      ),
                                      const SizedBox(width: 18),
                                      _buildAnimatedEye(smokePhase),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  _buildLiveSoundWave(smokePhase),
                                ],
                              ),
                              const Spacer(),
                              GestureDetector(
                                onTap: _showApiSetupSheet,
                                child: Container(
                                  width: 56,
                                  height: 56,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    gradient: const SweepGradient(
                                      colors: [
                                        Color(0xFFFF1744),
                                        Color(0xFF2979FF),
                                        Color(0xFF00E5FF),
                                        Color(0xFFFF1744),
                                      ],
                                    ),
                                    boxShadow: [
                                      BoxShadow(
                                        color: const Color(0x992979FF),
                                        blurRadius: 16 + 4 * sin(smokePhase),
                                      ),
                                    ],
                                  ),
                                  child: Container(
                                    margin: const EdgeInsets.all(2.5),
                                    decoration: const BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: Color(0xFF090D24),
                                    ),
                                    alignment: Alignment.center,
                                    child: const Text(
                                      'Ji',
                                      style: TextStyle(
                                        fontSize: 22,
                                        fontWeight: FontWeight.bold,
                                        color: Colors.white,
                                        shadows: [Shadow(color: Colors.cyanAccent, blurRadius: 12)],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
                        child: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                          decoration: BoxDecoration(
                            color: const Color(0xAA0C1024),
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(
                              color: _isAgentRunning ? const Color(0xFF00E5FF) : Colors.white12,
                            ),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                _isAgentRunning ? Icons.autorenew : Icons.bolt,
                                color: _isAgentRunning ? Colors.cyanAccent : Colors.redAccent,
                                size: 18,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  _currentStatusBanner,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                          child: Column(
                            children: [
                              Wrap(
                                spacing: 8,
                                runSpacing: 6,
                                alignment: WrapAlignment.center,
                                children: [
                                  _statusChip(
                                    _serviceActive ? 'Accessibility: ON' : 'Accessibility: OFF',
                                    _serviceActive ? Colors.greenAccent : Colors.redAccent,
                                    onTap: () => _channel.invokeMethod('openAccessibilitySettings'),
                                  ),
                                  _statusChip(
                                    _overlayActive ? 'Overlay: ON' : 'Overlay: OFF',
                                    _overlayActive ? Colors.greenAccent : Colors.orangeAccent,
                                    onTap: () => _channel.invokeMethod('openOverlaySettings'),
                                  ),
                                  _statusChip(
                                    _micActive ? 'Mic: ON' : 'Mic: OFF',
                                    _micActive ? Colors.cyanAccent : Colors.redAccent,
                                    onTap: () => _channel.invokeMethod('requestRuntimePermissions'),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              Expanded(
                                child: ListView.builder(
                                  reverse: true,
                                  itemCount: _logs.length,
                                  itemBuilder: (ctx, i) => Padding(
                                    padding: const EdgeInsets.symmetric(vertical: 4),
                                    child: Text(
                                      '• ${_logs[i]}',
                                      style: const TextStyle(color: Colors.white70, fontSize: 13),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                        child: Container(
                          height: 68,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(34),
                            gradient: const LinearGradient(
                              colors: [Color(0x88FF1744), Color(0x88651FFF), Color(0x882979FF)],
                            ),
                            border: Border.all(color: const Color(0xCC40C4FF), width: 1.5),
                            boxShadow: [
                              BoxShadow(
                                color: const Color(0x77FF1744),
                                blurRadius: 22 + 5 * sin(smokePhase),
                                offset: const Offset(-6, 0),
                              ),
                              BoxShadow(
                                color: const Color(0x772979FF),
                                blurRadius: 22 + 5 * cos(smokePhase),
                                offset: const Offset(6, 0),
                              ),
                            ],
                          ),
                          child: Row(
                            children: [
                              GestureDetector(
                                onTap: _toggleTeachingMode,
                                child: Container(
                                  width: 48,
                                  height: 48,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: _isTeaching ? Colors.redAccent : const Color(0x881A0510),
                                    border: Border.all(color: const Color(0xFFFF5252), width: 1.5),
                                    boxShadow: const [
                                      BoxShadow(color: Color(0x88FF1744), blurRadius: 12),
                                    ],
                                  ),
                                  child: Icon(
                                    _isTeaching ? Icons.stop : Icons.add,
                                    color: Colors.white,
                                    size: 26,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              GestureDetector(
                                onTap: _toggleMic,
                                child: Container(
                                  width: 44,
                                  height: 44,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: _isListening ? Colors.cyanAccent : const Color(0x8808142E),
                                    border: Border.all(color: Colors.cyanAccent, width: 1.4),
                                  ),
                                  child: Icon(
                                    _isListening ? Icons.graphic_eq : Icons.mic,
                                    color: _isListening ? Colors.black : Colors.white,
                                    size: 20,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: TextField(
                                  controller: _chatController,
                                  style: const TextStyle(color: Colors.white, fontSize: 16),
                                  textAlign: TextAlign.center,
                                  onSubmitted: (val) {
                                    if (val.trim().isNotEmpty) {
                                      _startContinuousLoop(val.trim());
                                      _chatController.clear();
                                    }
                                  },
                                  decoration: const InputDecoration(
                                    hintText: 'Ji Chat',
                                    hintStyle: TextStyle(
                                      color: Colors.white,
                                      fontSize: 20,
                                      fontWeight: FontWeight.w500,
                                      letterSpacing: 0.8,
                                    ),
                                    border: InputBorder.none,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              GestureDetector(
                                onTap: () {
                                  if (_isLiveCallActive || _isAgentRunning) {
                                    _stopLiveCall();
                                  } else {
                                    final txt = _chatController.text.trim();
                                    _chatController.clear();
                                    _startLiveCall(txt);
                                  }
                                },
                                child: Container(
                                  width: 48,
                                  height: 48,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: _isAgentRunning
                                        ? const Color(0xAAFF1744)
                                        : const Color(0x88061A3A),
                                    border: Border.all(
                                      color: _isAgentRunning
                                          ? Colors.redAccent
                                          : const Color(0xFF40C4FF),
                                      width: 1.5,
                                    ),
                                    boxShadow: const [
                                      BoxShadow(color: Color(0x882979FF), blurRadius: 12),
                                    ],
                                  ),
                                  child: Icon(
                                    _isAgentRunning ? Icons.call_end : Icons.call,
                                    color: Colors.white,
                                    size: 24,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Positioned(
                right: 4,
                top: 122,
                child: GestureDetector(
                  onTap: () => _channel.invokeMethod('openAccessibilitySettings'),
                  child: Container(
                    width: 52,
                    height: 52,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: const SweepGradient(
                        colors: [
                          Color(0xFFFF1744),
                          Color(0xFF00E5FF),
                          Color(0xFFD500F9),
                          Color(0xFFFF1744),
                        ],
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: _serviceActive
                              ? const Color(0xCC00E5FF)
                              : const Color(0x99FF1744),
                          blurRadius: 14 + 6 * sin(smokePhase),
                        ),
                      ],
                    ),
                    child: Container(
                      margin: const EdgeInsets.all(2.5),
                      decoration: const BoxDecoration(
                        shape: BoxShape.circle,
                        color: Color(0xFF080B1A),
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              _miniEye(),
                              const SizedBox(width: 8),
                              _miniEye(),
                            ],
                          ),
                          const SizedBox(height: 3),
                          CustomPaint(
                            size: const Size(16, 8),
                            painter: _AnimatedMouthPainter(
                              openRatio: mouthOpen,
                              isSpeaking: _isSpeaking,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildAnimatedEye(double phase) {
    final double lookX = _isAgentRunning ? 2.5 * sin(phase * 2) : 0.0;
    return Container(
      width: 18,
      height: 18,
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        color: Color(0xFF2979FF),
        boxShadow: [BoxShadow(color: Color(0xFF00E5FF), blurRadius: 14, spreadRadius: 2)],
      ),
      child: Transform.translate(
        offset: Offset(lookX, 0),
        child: Center(
          child: Container(
            width: 7,
            height: 7,
            decoration: const BoxDecoration(shape: BoxShape.circle, color: Colors.white),
          ),
        ),
      ),
    );
  }

  Widget _miniEye() {
    return Container(
      width: 7,
      height: 7,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: _serviceActive ? const Color(0xFF00E5FF) : const Color(0xFFFF5252),
      ),
    );
  }

  Widget _buildLiveSoundWave(double phase) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: List.generate(12, (i) {
        final double wave = _isSpeaking
            ? (4.0 + 10.0 * ((sin(phase * 4 + i * 0.8) + 1) / 2))
            : (3.0 + 2.0 * ((sin(phase + i) + 1) / 2));
        final Color barColor = i < 4
            ? const Color(0xFFFF1744)
            : (i < 8 ? const Color(0xFFD500F9) : const Color(0xFF00E5FF));
        return Container(
          margin: const EdgeInsets.symmetric(horizontal: 1.8),
          width: 2.4,
          height: wave,
          decoration: BoxDecoration(
            color: barColor,
            borderRadius: BorderRadius.circular(2),
          ),
        );
      }),
    );
  }

  Widget _statusChip(String label, Color color, {VoidCallback? onTap}) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: const Color(0xAA0D1021),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: color.withOpacity(0.6)),
        ),
        child: Text(label, style: TextStyle(color: color, fontSize: 11.5, fontWeight: FontWeight.w600)),
      ),
    );
  }
}

class _AnimatedMouthPainter extends CustomPainter {
  final double openRatio;
  final bool isSpeaking;

  _AnimatedMouthPainter({required this.openRatio, required this.isSpeaking});

  @override
  void paint(Canvas canvas, Size size) {
    final shader = const LinearGradient(
      colors: [Color(0xFFFF1744), Color(0xFFD500F9), Color(0xFF00E5FF)],
    ).createShader(Rect.fromLTWH(0, 0, size.width, size.height));

    final strokePaint = Paint()
      ..shader = shader
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round;

    if (isSpeaking) {
      final rect = Rect.fromCenter(
        center: Offset(size.width / 2, size.height / 2),
        width: size.width * 0.85,
        height: max(4.0, size.height * openRatio),
      );
      canvas.drawRRect(RRect.fromRectAndRadius(rect, const Radius.circular(8)), strokePaint);
    } else {
      final path = Path()
        ..moveTo(0, 2)
        ..quadraticBezierTo(size.width / 2, size.height + 3, size.width, 2);
      canvas.drawPath(path, strokePaint);
    }
  }

  @override
  bool shouldRepaint(covariant _AnimatedMouthPainter oldDelegate) =>
      oldDelegate.openRatio != openRatio || oldDelegate.isSpeaking != isSpeaking;
}

class _NeonSmokePainter extends CustomPainter {
  final double phase;
  final bool isActive;

  _NeonSmokePainter({required this.phase, required this.isActive});

  @override
  void paint(Canvas canvas, Size size) {
    final double boost = isActive ? 1.35 : 1.0;

    void drawPlume(Offset center, double radius, Color color) {
      final paint = Paint()
        ..shader = RadialGradient(
          colors: [color, color.withOpacity(0.0)],
        ).createShader(Rect.fromCircle(center: center, radius: radius))
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 45);
      canvas.drawCircle(center, radius, paint);
    }

    drawPlume(
      Offset(size.width * 0.12 + 25 * sin(phase), size.height * 0.22 + 20 * cos(phase)),
      160 * boost,
      const Color(0x55FF1744),
    );
    drawPlume(
      Offset(size.width * 0.15 + 30 * cos(phase), size.height * 0.85 + 20 * sin(phase)),
      180 * boost,
      const Color(0x66FF1744),
    );
    drawPlume(
      Offset(size.width * 0.88 + 25 * cos(phase), size.height * 0.20 + 25 * sin(phase)),
      170 * boost,
      const Color(0x662979FF),
    );
    drawPlume(
      Offset(size.width * 0.85 + 30 * sin(phase), size.height * 0.86 + 20 * cos(phase)),
      185 * boost,
      const Color(0x6600E5FF),
    );
    drawPlume(
      Offset(size.width * 0.5 + 35 * sin(phase), size.height * 0.90),
      150 * boost,
      const Color(0x55D500F9),
    );
  }

  @override
  bool shouldRepaint(covariant _NeonSmokePainter oldDelegate) => true;
}
