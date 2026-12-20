import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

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
      theme: ThemeData.dark().copyWith(scaffoldBackgroundColor: const Color(0xFF04050C)),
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

  String _nvidiaApiKey = '';
  String _selectedModel = 'meta/llama-3.3-70b-instruct';
  final String _visionModel = 'meta/llama-3.2-90b-vision-instruct';
  bool _serviceActive = false;
  bool _overlayActive = false;
  bool _isListening = false;
  bool _isTeaching = false;
  bool _isAgentRunning = false;
  bool _isLiveCallActive = false;
  bool _isSpeaking = false;
  String _liveGoal = '';
  String _lastSpokenByAi = '';
  String _currentStatusBanner = 'Ready hoon Boss • Mic ya Live Call dabayein';

  final List<String> _logs = ['Ji Core v1.2 Audit-Clean Online. Swagat hai Boss!'];
  final List<String> _actionHistory = [];
  Map<String, String> _savedSkills = {};

  late AnimationController _smokeController;
  late AnimationController _mouthController;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _smokeController = AnimationController(vsync: this, duration: const Duration(seconds: 4))..repeat();
    _mouthController = AnimationController(vsync: this, duration: const Duration(milliseconds: 170))..repeat(reverse: true);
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
        Future.delayed(const Duration(milliseconds: 450), _keepMicListeningInCall);
      }
    });
    _tts.setCancelHandler(() {
      if (mounted) setState(() => _isSpeaking = false);
    });
  }

  Future<void> _speakBoss(String text) async {
    if (text.trim().isEmpty) return;
    _lastSpokenByAi = text.trim().toLowerCase();
    if (_isListening) {
      await _speech.stop();
      if (mounted) setState(() => _isListening = false);
    }
    if (mounted) {
      setState(() {
        _currentStatusBanner = text;
        _isSpeaking = true;
      });
    }
    await _tts.stop();
    await _tts.speak(text);
  }

  Future<void> _toggleSingleMic() async {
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
          : 'Boss ki live screen dekho, baat suno aur autonomous action lo';
      _logs.insert(0, 'Live Call Connected Boss!');
    });

    await _speakBoss('Haan Boss, Live Call chalu hai. Main screen dekh raha hoon aur sun raha hoon, boliye.');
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
            Future.delayed(const Duration(milliseconds: 400), _keepMicListeningInCall);
          }
        }
      },
      onError: (_) async {
        await _speech.cancel();
        if (mounted) setState(() => _isListening = false);
        if (_isLiveCallActive && !_isSpeaking) {
          Future.delayed(const Duration(milliseconds: 600), _keepMicListeningInCall);
        }
      },
    );
    if (!ok || !_isLiveCallActive || _isSpeaking) return;

    if (mounted) setState(() => _isListening = true);
    await _speech.listen(
      localeId: 'hi_IN',
      listenFor: const Duration(seconds: 30),
      pauseFor: const Duration(seconds: 3),
      onResult: (r) async {
        final spoken = r.recognizedWords.trim();
        // Echo guard: ignore if mic picked up AI's own last sentence
        if (spoken.isEmpty || _lastSpokenByAi.contains(spoken.toLowerCase())) return;

        if (mounted) setState(() => _currentStatusBanner = 'Boss: "$spoken"');
        if (r.finalResult) {
          if (mounted) setState(() => _isListening = false);
          if (spoken.toLowerCase().contains('ruko') || spoken.toLowerCase().contains('stop')) {
            await _stopLiveCall();
            return;
          }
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

  Future<void> _refreshAllPermissions({required bool autoPrompt}) async {
    try {
      await _channel.invokeMethod('requestRuntimePermissions');
      final Map perms = await _channel.invokeMethod('checkAllPermissions');
      final bool acc = perms['accessibility'] == true;
      final bool ovl = perms['overlay'] == true;
      if (mounted) {
        setState(() {
          _serviceActive = acc;
          _overlayActive = ovl;
        });
      }
      if (acc && ovl) await _channel.invokeMethod('showBubble');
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
          await _speakBoss('Ji ready hai Boss! Mic dabayein ya Live Call shuru karein.');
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
    _speech.stop();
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
      if (skillsRaw != null) _savedSkills = Map<String, String>.from(jsonDecode(skillsRaw));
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
      return jsonDecode(raw.substring(start, end + 1)) as Map<String, dynamic>;
    }
    throw const FormatException('No valid JSON object found');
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
      await _speakBoss('Recording poori ho gayi Boss, skill ka naam save kijiye.');
      _showSaveSkillDialog(recordedJson);
    }
  }

  void _showSaveSkillDialog(String recordedJson) {
    final nameCtrl = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF0E1122),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: const BorderSide(color: Color(0xFF2979FF), width: 1.2)),
        title: const Text('Boss, Skill Save Karein', style: TextStyle(color: Colors.white)),
        content: TextField(
          controller: nameCtrl,
          style: const TextStyle(color: Colors.white),
          decoration: const InputDecoration(hintText: 'Skill ka naam (e.g. insta_scroll)', hintStyle: TextStyle(color: Colors.white38)),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel', style: TextStyle(color: Colors.redAccent))),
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

  void _showSkillsManagerSheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF0A0C18),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Boss ki Sikhayi Hui Skills', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white)),
              const SizedBox(height: 12),
              if (_savedSkills.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(20),
                  child: Text('Abhi koi skill save nahi hai Boss. "+" dabakar sikhayein.', style: TextStyle(color: Colors.white54)),
                )
              else
                ..._savedSkills.keys.map((skill) => ListTile(
                      title: Text(skill, style: const TextStyle(color: Colors.cyanAccent)),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            icon: const Icon(Icons.play_arrow, color: Colors.greenAccent),
                            onPressed: () {
                              Navigator.pop(ctx);
                              _startContinuousLoop(skill);
                            },
                          ),
                          IconButton(
                            icon: const Icon(Icons.delete, color: Colors.redAccent),
                            onPressed: () async {
                              _savedSkills.remove(skill);
                              final prefs = await SharedPreferences.getInstance();
                              await prefs.setString('ji_saved_skills', jsonEncode(_savedSkills));
                              setSheetState(() {});
                              setState(() {});
                            },
                          ),
                        ],
                      ),
                    )),
            ],
          ),
        ),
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
      if ((step['action'] ?? 'tap') == 'tap') {
        final String targetText = step['text'] ?? '';
        final String targetDesc = step['desc'] ?? '';
        final String targetId = step['viewId'] ?? '';
        double targetX = (step['x'] as num).toDouble();
        double targetY = (step['y'] as num).toDouble();
        final Map<String, dynamic> liveMap = jsonDecode(await _channel.invokeMethod('dumpScreenMap'));
        for (final el in (liveMap['elements'] ?? [])) {
          if ((targetText.isNotEmpty && el['text'] == targetText) ||
              (targetDesc.isNotEmpty && el['desc'] == targetDesc) ||
              (targetId.isNotEmpty && el['vid'] == targetId)) {
            targetX = (el['x'] as num).toDouble();
            targetY = (el['y'] as num).toDouble();
            break;
          }
        }
        await _channel.invokeMethod('executePathGesture', {'points': [[targetX, targetY]], 'duration': 90});
      } else if (step['action'] == 'type') {
        await _channel.invokeMethod('smartType', {'text': step['text'] ?? '', 'clear': false, 'enter': true});
      }
      await Future.delayed(const Duration(milliseconds: 1100));
    }
  }

  Future<void> _startContinuousLoop(String initialGoal) async {
    await _refreshAllPermissions(autoPrompt: false);
    if (!_serviceActive) {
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
      _liveGoal = initialGoal;
      _actionHistory.clear();
      _logs.insert(0, 'Mission Started Boss: "$initialGoal"');
    });

    if (!_isLiveCallActive) {
      await _speakBoss('Ji Boss! Mission shuru kar raha hoon: $initialGoal');
    }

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
        String? base64Image = useVision ? await _channel.invokeMethod('captureScreenBase64') : null;
        final recentHistory = _actionHistory.length > 6 ? _actionHistory.sublist(_actionHistory.length - 6) : _actionHistory;

        const String systemPrompt =
            'You are Ji, a fully autonomous, proactive Android AI agent who always calls the user "Boss". '
            'Take real multi-step actions on the phone screen by yourself without asking permission. '
            'Output ONLY a single raw JSON object with a short Hinglish "voice" message:\n'
            '1. Open app: {"action":"open_app","app":"WhatsApp","voice":"Boss, WhatsApp khol raha hoon"}\n'
            '2. Tap or Long-Press: {"action":"gesture","points":[[x,y]],"duration":90,"voice":"Boss, tap kar raha hoon"}\n'
            '3. Smart Scroll (up/down/left/right): {"action":"scroll","dir":"down","voice":"Boss, neeche scroll kar raha hoon"}\n'
            '4. Multi-Stroke Drawing/Sketching: {"action":"draw_strokes","strokes":[[[200,800],[800,800]],[[500,500],[500,1100]]],"duration":300,"voice":"Boss, screen par draw kar raha hoon"}\n'
            '5. Two-Finger Pinch Zoom: {"action":"pinch","x":540,"y":1200,"zoomIn":true,"voice":"Boss, zoom kar raha hoon"}\n'
            '6. Tap 240-dot grid (1-240): {"action":"dot","dot":125,"voice":"Boss, dot 125 tap kar raha hoon"}\n'
            '7. Universal Smart Type: {"action":"type","text":"hello","clear":false,"enter":true,"voice":"Boss, type kar raha hoon"}\n'
            '8. Copy clipboard: {"action":"clipboard","text":"copied","voice":"Boss, clipboard mein copy kar diya"}\n'
            '9. System key (back/home/recents): {"action":"system","key":"back","voice":"Boss, peeche ja raha hoon"}\n'
            '10. Task finished: {"action":"done","voice":"Boss, kaam poora ho gaya hai"}';

        final String activeGoal = _liveGoal.isNotEmpty ? _liveGoal : initialGoal;
        final String userTextPrompt =
            'Boss Goal: $activeGoal\nCycle: $cycle | StuckCount: $stuckCount\nRecent Actions: $recentHistory\nLive Screen UI: $screenMapRaw';

        final List<Map<String, dynamic>> messages = [{'role': 'system', 'content': systemPrompt}];
        if (useVision && base64Image != null) {
          messages.add({
            'role': 'user',
            'content': [
              {'type': 'text', 'text': '$userTextPrompt\n[Vision Screenshot Attached]'},
              {'type': 'image_url', 'image_url': {'url': 'data:image/jpeg;base64,$base64Image'}}
            ]
          });
        } else {
          messages.add({'role': 'user', 'content': userTextPrompt});
        }

        final response = await http.post(
          Uri.parse('https://integrate.api.nvidia.com/v1/chat/completions'),
          headers: {'Authorization': 'Bearer $_nvidiaApiKey', 'Content-Type': 'application/json'},
          body: jsonEncode({
            'model': (useVision && base64Image != null) ? _visionModel : _selectedModel,
            'temperature': 0.2,
            'max_tokens': 320,
            'messages': messages,
          }),
        );

        if (!_isAgentRunning) break;
        if (response.statusCode != 200) {
          await Future.delayed(const Duration(seconds: 2));
          continue;
        }

        final data = jsonDecode(response.body);
        final Map<String, dynamic> actionJson = _extractJsonObject(data['choices'][0]['message']['content'].toString());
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
            setState(() => _isAgentRunning = false);
            break;
          }
        } else if (action == 'open_app') {
          await _channel.invokeMethod('launchApp', {'appName': actionJson['app'] ?? ''});
        } else if (action == 'dot') {
          await _channel.invokeMethod('tapDot', {'dot': (actionJson['dot'] as num?)?.toInt() ?? 120});
        } else if (action == 'clipboard') {
          await _channel.invokeMethod('setClipboard', {'text': actionJson['text'] ?? ''});
        } else if (action == 'gesture') {
          await _channel.invokeMethod('executePathGesture', {
            'points': actionJson['points'] ?? [],
            'duration': (actionJson['duration'] as num?)?.toInt() ?? 300,
          });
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
        } else if (action == 'type') {
          await _channel.invokeMethod('smartType', {
            'text': actionJson['text'] ?? '',
            'clear': actionJson['clear'] ?? false,
            'enter': actionJson['enter'] ?? true,
          });
        } else if (action == 'scroll') {
          await _channel.invokeMethod('smartScroll', {'direction': actionJson['dir'] ?? 'down'});
        } else if (action == 'system') {
          await _channel.invokeMethod('systemAction', {'action': actionJson['key'] ?? 'back'});
        }

        await Future.delayed(const Duration(milliseconds: 1500));
      } catch (e) {
        setState(() => _logs.insert(0, 'Cycle $cycle Recover: $e'));
        await Future.delayed(const Duration(seconds: 2));
      }
    }

    if (mounted && !_isLiveCallActive) {
      setState(() {
        _currentStatusBanner = 'Ready • Agle hukum ke liye taiyar hoon Boss';
        _isSpeaking = false;
      });
    }
  }

  void _showApiSetupSheet() {
    _apiKeyController.text = _nvidiaApiKey;
    final modelCtrl = TextEditingController(text: _selectedModel);
    final quickModels = [
      'meta/llama-3.3-70b-instruct',
      'qwen/qwen2.5-72b-instruct',
      'deepseek-ai/deepseek-v3.2',
    ];

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF0A0C18),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(left: 20, right: 20, top: 24, bottom: MediaQuery.of(ctx).viewInsets.bottom + 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Boss, Nvidia NIM API Setup', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white)),
            const SizedBox(height: 12),
            TextField(
              controller: _apiKeyController,
              style: const TextStyle(color: Colors.white),
              decoration: InputDecoration(
                labelText: 'Nvidia API Key (nvapi-...)',
                labelStyle: const TextStyle(color: Colors.cyanAccent),
                enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: Color(0xFFFF1744))),
                focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: Color(0xFF2979FF))),
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              children: quickModels.map((m) => ActionChip(
                label: Text(m.split('/').last, style: const TextStyle(fontSize: 11)),
                onPressed: () => modelCtrl.text = m,
              )).toList(),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: modelCtrl,
              style: const TextStyle(color: Colors.white),
              decoration: InputDecoration(
                labelText: 'Selected Model ID',
                enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: Colors.white24)),
              ),
            ),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF2979FF), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
                onPressed: () { _saveApiKey(_apiKeyController.text, modelCtrl.text); Navigator.pop(ctx); },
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
              Positioned.fill(child: CustomPaint(painter: _NeonSmokePainter(phase: smokePhase, isActive: _isAgentRunning || _isSpeaking || _serviceActive))),
              SafeArea(
                child: Container(
                  margin: const EdgeInsets.all(8),
                  decoration: BoxDecoration(borderRadius: BorderRadius.circular(36), border: Border.all(width: 1.6, color: const Color(0x88536DFE))),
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
                            border: Border.all(color: _isSpeaking ? const Color(0xFF00E5FF) : const Color(0xAAFF1744), width: 1.6),
                          ),
                          child: Row(
                            children: [
                              IconButton(
                                icon: const Icon(Icons.auto_awesome, color: Colors.cyanAccent),
                                tooltip: 'Saved Skills',
                                onPressed: _showSkillsManagerSheet,
                              ),
                              const Spacer(),
                              Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Row(
                                    children: [
                                      _buildAnimatedEye(smokePhase),
                                      const SizedBox(width: 18),
                                      CustomPaint(size: const Size(30, 16), painter: _AnimatedMouthPainter(openRatio: mouthOpen, isSpeaking: _isSpeaking)),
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
                                  width: 52,
                                  height: 52,
                                  decoration: const BoxDecoration(
                                    shape: BoxShape.circle,
                                    gradient: SweepGradient(colors: [Color(0xFFFF1744), Color(0xFF2979FF), Color(0xFF00E5FF), Color(0xFFFF1744)]),
                                  ),
                                  child: Container(
                                    margin: const EdgeInsets.all(2.5),
                                    decoration: const BoxDecoration(shape: BoxShape.circle, color: Color(0xFF090D24)),
                                    alignment: Alignment.center,
                                    child: const Text('Ji', style: TextStyle(fontSize: 21, fontWeight: FontWeight.bold, color: Colors.white)),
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
                            border: Border.all(color: _isLiveCallActive || _isAgentRunning ? const Color(0xFF00E5FF) : Colors.white12),
                          ),
                          child: Row(
                            children: [
                              Icon(_isLiveCallActive ? Icons.wifi_calling_3 : (_isAgentRunning ? Icons.autorenew : Icons.bolt), color: _isLiveCallActive || _isAgentRunning ? Colors.cyanAccent : Colors.redAccent, size: 18),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(_currentStatusBanner, style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600), maxLines: 1, overflow: TextOverflow.ellipsis),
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
                                  _statusChip(_serviceActive ? 'Accessibility: ON' : 'Accessibility: OFF', _serviceActive ? Colors.greenAccent : Colors.redAccent, onTap: () => _channel.invokeMethod('openAccessibilitySettings')),
                                  _statusChip(_overlayActive ? 'Overlay: ON' : 'Overlay: OFF', _overlayActive ? Colors.greenAccent : Colors.orangeAccent, onTap: () => _channel.invokeMethod('openOverlaySettings')),
                                  _statusChip('Skills: ${_savedSkills.length}', Colors.cyanAccent, onTap: _showSkillsManagerSheet),
                                ],
                              ),
                              const SizedBox(height: 10),
                              Expanded(
                                child: ListView.builder(
                                  reverse: true,
                                  itemCount: _logs.length,
                                  itemBuilder: (ctx, i) => Padding(
                                    padding: const EdgeInsets.symmetric(vertical: 4),
                                    child: Text('• ${_logs[i]}', style: const TextStyle(color: Colors.white70, fontSize: 13)),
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
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(34),
                            gradient: const LinearGradient(colors: [Color(0x88FF1744), Color(0x88651FFF), Color(0x882979FF)]),
                            border: Border.all(color: const Color(0xCC40C4FF), width: 1.5),
                          ),
                          child: Row(
                            children: [
                              GestureDetector(
                                onTap: _toggleTeachingMode,
                                child: Container(
                                  width: 44,
                                  height: 44,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: _isTeaching ? Colors.redAccent : const Color(0x881A0510),
                                    border: Border.all(color: const Color(0xFFFF5252), width: 1.4),
                                  ),
                                  child: Icon(_isTeaching ? Icons.stop : Icons.add, color: Colors.white, size: 22),
                                ),
                              ),
                              const SizedBox(width: 6),
                              GestureDetector(
                                onTap: _toggleSingleMic,
                                child: Container(
                                  width: 44,
                                  height: 44,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: _isListening ? Colors.cyanAccent : const Color(0x8808142E),
                                    border: Border.all(color: Colors.cyanAccent, width: 1.4),
                                  ),
                                  child: Icon(_isListening ? Icons.graphic_eq : Icons.mic, color: _isListening ? Colors.black : Colors.white, size: 22),
                                ),
                              ),
                              Expanded(
                                child: TextField(
                                  controller: _chatController,
                                  style: const TextStyle(color: Colors.white, fontSize: 15),
                                  textAlign: TextAlign.center,
                                  onSubmitted: (val) {
                                    if (val.trim().isNotEmpty) {
                                      _startContinuousLoop(val.trim());
                                      _chatController.clear();
                                    }
                                  },
                                  decoration: const InputDecoration(
                                    hintText: 'Ji Chat',
                                    hintStyle: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w500),
                                    border: InputBorder.none,
                                  ),
                                ),
                              ),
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
                                  width: 46,
                                  height: 46,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: (_isLiveCallActive || _isAgentRunning) ? const Color(0xAAFF1744) : const Color(0x88061A3A),
                                    border: Border.all(color: (_isLiveCallActive || _isAgentRunning) ? Colors.redAccent : const Color(0xFF40C4FF), width: 1.5),
                                  ),
                                  child: Icon((_isLiveCallActive || _isAgentRunning) ? Icons.call_end : Icons.call, color: Colors.white, size: 22),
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
            ],
          );
        },
      ),
    );
  }

  Widget _buildAnimatedEye(double phase) {
    final double lookX = (_isAgentRunning || _isLiveCallActive) ? 2.5 * sin(phase * 2) : 0.0;
    return Container(
      width: 18,
      height: 18,
      decoration: const BoxDecoration(shape: BoxShape.circle, color: Color(0xFF2979FF), boxShadow: [BoxShadow(color: Color(0xFF00E5FF), blurRadius: 14, spreadRadius: 2)]),
      child: Transform.translate(offset: Offset(lookX, 0), child: Center(child: Container(width: 7, height: 7, decoration: const BoxDecoration(shape: BoxShape.circle, color: Colors.white)))),
    );
  }

  Widget _buildLiveSoundWave(double phase) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: List.generate(12, (i) {
        final double wave = _isSpeaking ? (4.0 + 10.0 * ((sin(phase * 4 + i * 0.8) + 1) / 2)) : (3.0 + 2.0 * ((sin(phase + i) + 1) / 2));
        final Color barColor = i < 4 ? const Color(0xFFFF1744) : (i < 8 ? const Color(0xFFD500F9) : const Color(0xFF00E5FF));
        return Container(margin: const EdgeInsets.symmetric(horizontal: 1.8), width: 2.4, height: wave, decoration: BoxDecoration(color: barColor, borderRadius: BorderRadius.circular(2)));
      }),
    );
  }

  Widget _statusChip(String label, Color color, {VoidCallback? onTap}) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(color: const Color(0xAA0D1021), borderRadius: BorderRadius.circular(20), border: Border.all(color: color.withOpacity(0.6))),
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
    final shader = const LinearGradient(colors: [Color(0xFFFF1744), Color(0xFFD500F9), Color(0xFF00E5FF)]).createShader(Rect.fromLTWH(0, 0, size.width, size.height));
    final strokePaint = Paint()..shader = shader..style = PaintingStyle.stroke..strokeWidth = 2.4..strokeCap = StrokeCap.round;
    if (isSpeaking) {
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromCenter(center: Offset(size.width / 2, size.height / 2), width: size.width * 0.85, height: max(4.0, size.height * openRatio)), const Radius.circular(8)), strokePaint);
    } else {
      canvas.drawPath(Path()..moveTo(0, 2)..quadraticBezierTo(size.width / 2, size.height + 3, size.width, 2), strokePaint);
    }
  }

  @override
  bool shouldRepaint(covariant _AnimatedMouthPainter old) => old.openRatio != openRatio || old.isSpeaking != isSpeaking;
}

class _NeonSmokePainter extends CustomPainter {
  final double phase;
  final bool isActive;
  _NeonSmokePainter({required this.phase, required this.isActive});

  @override
  void paint(Canvas canvas, Size size) {
    final double boost = isActive ? 1.35 : 1.0;
    void drawPlume(Offset c, double r, Color col) {
      canvas.drawCircle(c, r, Paint()..shader = RadialGradient(colors: [col, col.withOpacity(0.0)]).createShader(Rect.fromCircle(center: c, radius: r))..maskFilter = const MaskFilter.blur(BlurStyle.normal, 45));
    }
    drawPlume(Offset(size.width * 0.12 + 25 * sin(phase), size.height * 0.22 + 20 * cos(phase)), 160 * boost, const Color(0x55FF1744));
    drawPlume(Offset(size.width * 0.15 + 30 * cos(phase), size.height * 0.85 + 20 * sin(phase)), 180 * boost, const Color(0x66FF1744));
    drawPlume(Offset(size.width * 0.88 + 25 * cos(phase), size.height * 0.20 + 25 * sin(phase)), 170 * boost, const Color(0x662979FF));
    drawPlume(Offset(size.width * 0.85 + 30 * sin(phase), size.height * 0.86 + 20 * cos(phase)), 185 * boost, const Color(0x6600E5FF));
    drawPlume(Offset(size.width * 0.5 + 35 * sin(phase), size.height * 0.90), 150 * boost, const Color(0x55D500F9));
  }

  @override
  bool shouldRepaint(covariant _NeonSmokePainter old) => true;
}
