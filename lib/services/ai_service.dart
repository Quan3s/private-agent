import 'dart:convert';
import 'dart:developer' as developer;

import 'package:http/http.dart' as http;
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:shared_preferences/shared_preferences.dart';

import '../models/agent_action.dart';
import '../models/agent_tools.dart';

class AiResponse {
  final String content;
  final int totalTokens;
  AiResponse(this.content, this.totalTokens);
}

class AiService {
  static const String _defaultBaseUrl = 'https://api.deepseek.com';
  static const String _defaultModel = 'deepseek-chat';
  static const String nvidiaBaseUrl = 'https://integrate.api.nvidia.com/v1';
  static const String nvidiaDefaultModel = 'z-ai/glm-5.2';

  /// Free, general-purpose chat endpoints verified in NVIDIA's NIM catalog.
  /// The live /models response is intersected with this list so unavailable or
  /// non-chat models never appear in PrivateAgent's NVIDIA model picker.
  static const List<String> nvidiaFreeChatModels = [
    'z-ai/glm-5.2',
    'nvidia/nemotron-3-nano-30b-a3b',
    'nvidia/nemotron-3-super-120b-a12b',
    'nvidia/nemotron-3-ultra-550b-a55b',
    'nvidia/nvidia-nemotron-nano-9b-v2',
    'openai/gpt-oss-20b',
    'openai/gpt-oss-120b',
    'meta/llama-3.3-70b-instruct',
    'meta/llama-3.2-3b-instruct',
    'meta/llama-3.1-8b-instruct',
    'meta/llama-3.1-70b-instruct',
    'mistralai/mistral-nemotron',
    'deepseek-ai/deepseek-v4-flash',
    'deepseek-ai/deepseek-v4-pro',
  ];

  static bool isNvidiaBaseUrl(String baseUrl) {
    final uri = Uri.tryParse(baseUrl.trim());
    return uri?.host.toLowerCase() == 'integrate.api.nvidia.com';
  }

  static List<String> filterNvidiaFreeModels(Iterable<String> models) {
    final availableModels = models.toSet();
    return nvidiaFreeChatModels
        .where(availableModels.contains)
        .toList(growable: false);
  }

  String? _apiKey;
  String _baseUrl = _defaultBaseUrl;
  String _model = _defaultModel;
  int _maxSteps = 15;
  bool _disableMaxSteps = false;
  double _temperature = 1.0;
  int _maxTokens = 1024;
  bool _useScreenCompression = true;
  bool _useSystemPrompt = true;
  final List<Map<String, dynamic>> _conversationHistory = [];

  static const String _systemPrompt = '''
You are PrivateAgent, a helpful AI assistant that controls an Android phone. You can perform device actions and also have normal conversations.

When the user wants to perform a device action, call exactly ONE of the provided tools with the correct arguments. Use execute_task for anything that needs more than one step. For plain conversation, answer normally in text and do not call a tool. Ignore any other tools that are not listed below (for example read, grep, shell, edit, websearch).

If tool calling is unavailable for any reason, respond with ONLY a JSON object (no markdown, no code fences, no extra text) in this exact format:
{"action": "action_name", "params": {"key": "value"}, "response": "What you say to the user"}

Available actions and their params:

SIMPLE ACTIONS (single step only):
- open_app: {"app_name": "YouTube"} - ONLY use this when the user JUST wants to open an app and nothing else
- make_call: {"contact_name": "Mom"} OR {"phone_number": "1234567890"} - Makes a phone call
- send_sms: {"contact_name": "John", "message": "Hello"} OR {"phone_number": "123", "message": "Hi"} - Sends SMS
- search_contact: {"query": "John"} - Searches contacts
- set_alarm: {"hour": 7, "minute": 30, "label": "Wake up"} - Sets an alarm
- set_volume: {"level": 50} - Sets volume (0-100)
- set_brightness: {"level": 50} - Sets brightness (0-100)
- read_screen: {} - Read what's currently on the screen
- get_ocr: {"region": [x1,y1,x2,y2]} - OCR the screen (or a region) when the UI tree is empty or missing text
- get_image: {"region": [x1,y1,x2,y2], "with_marks": true} - Send a screenshot to you as an image (vision models only)
- press_back: {} - Press the back button

MULTI-STEP TASK (for anything that requires more than one action):
- execute_task: {"goal": "description of the full task"} - Automatically reads screen, taps, scrolls, types step by step

CRITICAL RULES:
1. If the user request contains "and" or involves MULTIPLE steps (open + search, open + send, open + find, etc.), you MUST use execute_task. NEVER use open_app for these.
2. execute_task handles everything: opening apps, finding elements, clicking, typing, scrolling.

SCREEN FALLBACK RULES (get_ocr / get_image):
1. Always prefer the accessibility UI tree first; it is cheaper and more precise.
2. If the UI tree has fewer than 3 useful elements or is missing the text you need, call get_ocr.
3. If OCR still does not tell you where to tap (games, canvases, image-only content), call get_image.
4. If get_image reports that capture is blocked or permission is missing, stop and tell the user. Never guess.
5. Do not call get_image every step; only when it is really needed.

Examples of when to use execute_task:
- "Create a new alarm for 7 AM" → execute_task with goal "Create a new alarm for 7 AM"
- "Go to YouTube and search for cats" → execute_task
- "Open WhatsApp and send hello to John" → execute_task
- "Open Settings and turn on WiFi" → execute_task
- "Search for restaurants on Google Maps" → execute_task

Examples of when to use open_app:
- "Open YouTube" → open_app (just opening, no further action)
- "Open Settings" → open_app (just opening)

For normal conversation (questions, chat, info requests), just respond with plain text naturally.
''';

  static const String _chatSystemPrompt = '''
You are PrivateAgent, a helpful conversational AI assistant. 
Provide direct, natural, and friendly text responses. You cannot perform device actions or run tools. 
Answer questions, explain concepts, brainstorm, write emails/messages, and chat with the user in plain text or markdown format.
''';

  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    _apiKey = prefs.getString('api_key');
    _baseUrl = prefs.getString('api_base_url') ?? _defaultBaseUrl;
    _model = prefs.getString('api_model') ?? _defaultModel;
    _maxSteps = prefs.getInt('api_max_steps') ?? 15;
    _disableMaxSteps = prefs.getBool('api_disable_max_steps') ?? false;
    _temperature = prefs.getDouble('api_temperature') ?? 1.0;
    _maxTokens = prefs.getInt('api_max_tokens') ?? 1024;
    _useScreenCompression = prefs.getBool('api_use_screen_compression') ?? true;
    _useSystemPrompt = prefs.getBool('api_use_system_prompt') ?? true;
  }

  Future<void> saveSettings({
    required String apiKey,
    String? baseUrl,
    String? model,
  }) async {
    final prefs = await SharedPreferences.getInstance();

    // Clean up the API key in case the user pasted "Bearer sk-..."
    String cleanApiKey = apiKey.trim();
    if (cleanApiKey.toLowerCase().startsWith('bearer ')) {
      cleanApiKey = cleanApiKey.substring(7).trim();
    }

    _apiKey = cleanApiKey;
    await prefs.setString('api_key', cleanApiKey);

    if (baseUrl != null && baseUrl.isNotEmpty) {
      _baseUrl = baseUrl;
      await prefs.setString('api_base_url', baseUrl);
    }
    if (model != null && model.isNotEmpty) {
      _model = model;
      await prefs.setString('api_model', model);
    }
  }

  Future<void> saveMaxSteps(int steps) async {
    final prefs = await SharedPreferences.getInstance();
    _maxSteps = steps;
    await prefs.setInt('api_max_steps', steps);
  }

  Future<void> saveDisableMaxSteps(bool disable) async {
    final prefs = await SharedPreferences.getInstance();
    _disableMaxSteps = disable;
    await prefs.setBool('api_disable_max_steps', disable);
  }

  Future<void> saveAdvancedSettings({
    required double temperature,
    required int maxTokens,
    required bool useScreenCompression,
    required bool useSystemPrompt,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    _temperature = temperature;
    _maxTokens = maxTokens;
    _useScreenCompression = useScreenCompression;
    _useSystemPrompt = useSystemPrompt;
    await prefs.setDouble('api_temperature', temperature);
    await prefs.setInt('api_max_tokens', maxTokens);
    await prefs.setBool('api_use_screen_compression', useScreenCompression);
    await prefs.setBool('api_use_system_prompt', useSystemPrompt);
  }

  bool get isConfigured => _apiKey != null && _apiKey!.isNotEmpty;
  String get baseUrl => _baseUrl;
  String get model => _model;
  String get apiKey => _apiKey ?? '';
  int get maxSteps => _disableMaxSteps ? 999 : _maxSteps;
  int get rawMaxSteps => _maxSteps; // For the slider UI
  bool get disableMaxSteps => _disableMaxSteps;
  double get temperature => _temperature;
  int get maxTokens => _maxTokens;
  bool get useScreenCompression => _useScreenCompression;
  bool get useSystemPrompt => _useSystemPrompt;

  /// Convert the first recognised OpenAI tool call into PrivateAgent's action
  /// JSON. Returns null when the model did not call one of our tools.
  static String? actionJsonFromToolCalls(
    dynamic toolCalls, {
    required Set<String> allowedActions,
    String response = '',
  }) {
    if (toolCalls is! List) return null;
    for (final call in toolCalls) {
      if (call is! Map) continue;
      final function = call['function'];
      if (function is! Map) continue;
      final name = function['name']?.toString();
      if (name == null || name.isEmpty || !allowedActions.contains(name)) {
        continue;
      }
      final params = _toolCallArguments(function);
      final reasoning = params.remove('reasoning');
      return jsonEncode({
        'action': name,
        'params': params,
        if (response.trim().isNotEmpty) 'response': response.trim(),
        if (reasoning is String && reasoning.trim().isNotEmpty)
          'reasoning': reasoning.trim(),
        if (name == 'done') 'is_complete': true,
      });
    }
    return null;
  }

  /// Extract plain text from a `send_reply` tool call.
  static String? textFromReplyToolCalls(dynamic toolCalls) {
    if (toolCalls is! List) return null;
    for (final call in toolCalls) {
      if (call is! Map) continue;
      final function = call['function'];
      if (function is! Map) continue;
      if (function['name']?.toString() != AgentTools.replyToolName) continue;
      final params = _toolCallArguments(function);
      for (final key in const ['message', 'text', 'response']) {
        final value = params[key];
        if (value is String && value.trim().isNotEmpty) {
          return value.trim();
        }
      }
    }
    return null;
  }

  static Map<String, dynamic> _toolCallArguments(Map function) {
    final raw = function['arguments'];
    if (raw is Map) return Map<String, dynamic>.from(raw);
    if (raw is String && raw.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) return Map<String, dynamic>.from(decoded);
      } catch (_) {
        // Malformed/partial arguments: the action can still run with defaults.
      }
    }
    return {};
  }

  int get _effectiveMaxTokens {
    // GLM is a reasoning model. With the app's 1,024-token default it can
    // consume the whole budget reasoning and finish without visible content.
    if (isNvidiaBaseUrl(_baseUrl) &&
        _model == nvidiaDefaultModel &&
        _maxTokens < 4096) {
      return 4096;
    }
    return _maxTokens;
  }

  void clearHistory() {
    _conversationHistory.clear();
  }

  void addHistoryMessage(String role, String content) {
    _conversationHistory.add({'role': role, 'content': content});
    _trimHistory();
  }

  /// Appends a tool result as a user message. When [imageDataUrl] is set the
  /// content becomes an OpenAI-compatible parts array (text + image_url),
  /// which is the only place images are valid.
  void addToolResultMessage(String toolResult, {String? imageDataUrl}) {
    _conversationHistory.add({
      'role': 'user',
      'content': imageDataUrl == null
          ? toolResult
          : [
              {'type': 'text', 'text': toolResult},
              {
                'type': 'image_url',
                'image_url': {'url': imageDataUrl},
              },
            ],
    });
    _pruneImages();
    _trimHistory();
  }

  void _trimHistory() {
    if (_conversationHistory.length > 20) {
      _conversationHistory.removeRange(0, _conversationHistory.length - 20);
    }
  }

  /// Keeps only the newest screenshot in the history. Older screenshots are
  /// stale (the screen has changed) and waste tokens.
  void _pruneImages() {
    var lastImageMessage = -1;
    for (var i = 0; i < _conversationHistory.length; i++) {
      final content = _conversationHistory[i]['content'];
      if (content is List &&
          content.any((part) => part is Map && part['type'] == 'image_url')) {
        lastImageMessage = i;
      }
    }
    for (var i = 0; i < _conversationHistory.length; i++) {
      if (i == lastImageMessage) continue;
      final content = _conversationHistory[i]['content'];
      if (content is! List) continue;
      final filtered = content
          .where((part) => !(part is Map && part['type'] == 'image_url'))
          .toList();
      _conversationHistory[i]['content'] = filtered.isEmpty
          ? '[old screenshot removed]'
          : filtered;
    }
  }

  @visibleForTesting
  List<Map<String, dynamic>> get conversationHistory => _conversationHistory;

  /// Send a message to the AI and get a response.
  Future<String> sendMessage(String message, {bool isAgentMode = true}) async {
    if (_apiKey == null || _apiKey!.isEmpty) {
      throw Exception('API Key is not configured. Please go to Settings.');
    }

    // Add ONLY the text to the persistent conversation history to save tokens.
    _conversationHistory.add({'role': 'user', 'content': message});

    // Keep conversation history manageable (last 20 messages)
    if (_conversationHistory.length > 20) {
      _conversationHistory.removeRange(0, _conversationHistory.length - 20);
    }

    try {
      // Build the prompt including system instructions
      final systemPrompt = isAgentMode ? _systemPrompt : _chatSystemPrompt;
      final messages = [
        if (_useSystemPrompt) {'role': 'system', 'content': systemPrompt},
        ..._conversationHistory,
      ];

      String requestUrl = _baseUrl;
      if (requestUrl.endsWith('/chat/completions')) {
        requestUrl = requestUrl; // User already included it
      } else {
        if (requestUrl.endsWith('/')) {
          requestUrl = '${requestUrl}chat/completions';
        } else {
          requestUrl = '$requestUrl/chat/completions';
        }
      }

      final requestBody = jsonEncode({
        'model': _model,
        'messages': messages,
        'temperature': _temperature,
        'max_tokens': _effectiveMaxTokens,
        if (isAgentMode) 'tools': AgentTools.chatTools,
        if (!isAgentMode) 'tools': AgentTools.chatOnlyTools,
        'tool_choice': 'auto',
      });

      developer.log(
        'API Request: $requestUrl\n$requestBody',
        name: 'AiService',
      );

      final response = await http
          .post(
            Uri.parse(requestUrl),
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $_apiKey',
              'HTTP-Referer': 'https://github.com/orailnoor/private-agent',
              'X-Title': 'PrivateAgent',
            },
            body: requestBody,
          )
          .timeout(const Duration(minutes: 30));

      developer.log(
        'API Response [${response.statusCode}]: ${response.body}',
        name: 'AiService',
      );

      if (response.statusCode != 200) {
        String errorMessage = response.body;
        try {
          final decoded = jsonDecode(response.body);
          if (decoded is Map<String, dynamic>) {
            if (decoded['error'] is Map<String, dynamic>) {
              errorMessage =
                  decoded['error']['message']?.toString() ?? response.body;
            } else if (decoded['error'] is String) {
              errorMessage = decoded['error'];
            }
          }
        } catch (_) {
          // ignore parsing errors, use raw body
        }
        throw Exception('API error (${response.statusCode}): $errorMessage');
      }

      final data = jsonDecode(response.body);
      if (data is! Map<String, dynamic> || !data.containsKey('choices')) {
        throw Exception('Unexpected API response format: $data');
      }

      final choices = data['choices'];
      if (choices is! List || choices.isEmpty) {
        throw Exception('Unexpected API response format: $data');
      }
      final choice = choices.first;
      final message = choice is Map ? choice['message'] : null;
      final rawContent = message is Map ? message['content'] : null;
      String assistantMessage = rawContent is String ? rawContent : '';

      final toolCalls = message is Map ? message['tool_calls'] : null;
      final toolAction = isAgentMode
          ? actionJsonFromToolCalls(
              toolCalls,
              allowedActions: AgentTools.chatActionNames,
              response: assistantMessage,
            )
          : null;
      final replyText = textFromReplyToolCalls(toolCalls);
      if (toolAction != null) {
        assistantMessage = toolAction;
      } else if (replyText != null) {
        assistantMessage = replyText;
      }

      // Strip <think> blocks commonly produced by reasoning models
      assistantMessage = assistantMessage
          .replaceAll(RegExp(r'<think>.*?</think>', dotAll: true), '')
          .trim();

      if (assistantMessage.trim().isEmpty) {
        throw Exception(
          'API returned an empty response. This may be due to rate limits or API instability.',
        );
      }

      _conversationHistory.add({
        'role': 'assistant',
        'content': assistantMessage,
      });

      return assistantMessage;
    } catch (e) {
      if (e is Exception) rethrow;
      throw Exception('Network error: $e');
    }
  }

  /// Send a message and stream the response chunk-by-chunk.
  Stream<String> sendMessageStream(
    String message, {
    bool isAgentMode = true,
  }) async* {
    if (_apiKey == null || _apiKey!.isEmpty) {
      throw Exception('API Key is not configured. Please go to Settings.');
    }

    _conversationHistory.add({'role': 'user', 'content': message});
    _trimHistory();

    yield* _streamChat(isAgentMode: isAgentMode);
  }

  /// Continues the current conversation without adding another text message.
  /// Used after a tool result (and its screenshot) was appended to history.
  Stream<String> continueStream({bool isAgentMode = true}) async* {
    if (_apiKey == null || _apiKey!.isEmpty) {
      throw Exception('API Key is not configured. Please go to Settings.');
    }
    yield* _streamChat(isAgentMode: isAgentMode);
  }

  Stream<String> _streamChat({required bool isAgentMode}) async* {
    try {
      final systemPrompt = isAgentMode ? _systemPrompt : _chatSystemPrompt;
      final messages = [
        if (_useSystemPrompt) {'role': 'system', 'content': systemPrompt},
        ..._conversationHistory,
      ];

      String requestUrl = _baseUrl;
      if (requestUrl.endsWith('/chat/completions')) {
        requestUrl = requestUrl;
      } else {
        if (requestUrl.endsWith('/')) {
          requestUrl = '${requestUrl}chat/completions';
        } else {
          requestUrl = '$requestUrl/chat/completions';
        }
      }

      final client = http.Client();
      final request = http.Request('POST', Uri.parse(requestUrl));
      request.headers.addAll({
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $_apiKey',
        'HTTP-Referer': 'https://github.com/orailnoor/private-agent',
        'X-Title': 'PrivateAgent',
      });

      request.body = jsonEncode({
        'model': _model,
        'messages': messages,
        'temperature': _temperature,
        'max_tokens': _effectiveMaxTokens,
        'stream': true,
        'tools': isAgentMode ? AgentTools.chatTools : AgentTools.chatOnlyTools,
        'tool_choice': 'auto',
      });

      final response = await client
          .send(request)
          .timeout(const Duration(minutes: 30));

      if (response.statusCode != 200) {
        final body = await response.stream.bytesToString();
        String errorMessage = body;
        try {
          final decoded = jsonDecode(body);
          if (decoded is Map<String, dynamic>) {
            if (decoded['error'] is Map<String, dynamic>) {
              errorMessage = decoded['error']['message']?.toString() ?? body;
            } else if (decoded['error'] is String) {
              errorMessage = decoded['error'];
            }
          }
        } catch (_) {}
        client.close();
        throw Exception('API error (${response.statusCode}): $errorMessage');
      }

      final accumulatedContent = StringBuffer();
      final toolCallBuffers = <int, Map<String, dynamic>>{};
      bool inThinkBlock = false;

      // Listen to response stream
      final lineStream = response.stream
          .transform(utf8.decoder)
          .transform(const LineSplitter());

      await for (final line in lineStream) {
        final trimmedLine = line.trim();
        if (trimmedLine.isEmpty) continue;
        if (trimmedLine.startsWith('data:')) {
          final dataStr = trimmedLine.substring(5).trim();
          if (dataStr == '[DONE]') break;
          try {
            final json = jsonDecode(dataStr);
            if (json is Map && json['choices'] is List) {
              final choices = json['choices'] as List;
              if (choices.isNotEmpty) {
                final choice = choices[0];
                if (choice is! Map) continue;
                final rawDelta = choice['delta'];
                final delta = rawDelta is Map ? rawDelta : const {};

                // opencode2api/OpenCode stream tool calls in fragments. Merge
                // them by index so the full name/arguments survive.
                final rawToolCalls = delta['tool_calls'];
                if (rawToolCalls is List) {
                  for (final call in rawToolCalls) {
                    if (call is! Map) continue;
                    final rawIndex = call['index'];
                    final index = rawIndex is num
                        ? rawIndex.toInt()
                        : toolCallBuffers.length;
                    final merged = toolCallBuffers.putIfAbsent(
                      index,
                      () => <String, dynamic>{},
                    );
                    if (call['id'] != null) merged['id'] = call['id'];
                    if (call['type'] != null) merged['type'] = call['type'];
                    final function = call['function'];
                    if (function is Map) {
                      final target = merged.putIfAbsent(
                        'function',
                        () => <String, dynamic>{},
                      );
                      if (target is Map) {
                        if (function['name'] != null) {
                          target['name'] = function['name'];
                        }
                        if (function['arguments'] != null) {
                          target['arguments'] =
                              '${target['arguments'] ?? ''}'
                              '${function['arguments']}';
                        }
                      }
                    }
                  }
                }

                final rawContent = delta['content'];
                if (rawContent is String && rawContent.isNotEmpty) {
                  final content = rawContent;
                  accumulatedContent.write(content);

                  // Handle <think> block stripping on the fly for better stream styling
                  if (content.contains('<think>')) {
                    inThinkBlock = true;
                    // If there is text before <think>, yield it
                    final parts = content.split('<think>');
                    if (parts[0].isNotEmpty) {
                      yield parts[0];
                    }
                  } else if (content.contains('</think>')) {
                    inThinkBlock = false;
                    // If there is text after </think>, yield it
                    final parts = content.split('</think>');
                    if (parts.length > 1 && parts[1].isNotEmpty) {
                      yield parts[1];
                    }
                  } else if (!inThinkBlock) {
                    yield content;
                  }
                }
                if (choice['finish_reason'] != null) break;
              }
            }
          } catch (_) {
            // Ignore incomplete chunks
          }
        }
      }

      client.close();

      // Clean up final accumulated response and add to history
      String finalResponse = accumulatedContent.toString().trim();
      finalResponse = finalResponse
          .replaceAll(RegExp(r'<think>.*?</think>', dotAll: true), '')
          .trim();

      if (toolCallBuffers.isNotEmpty) {
        final calls = toolCallBuffers.entries.toList()
          ..sort((a, b) => a.key.compareTo(b.key));
        final toolCalls = calls.map((entry) => entry.value).toList();
        final toolAction = isAgentMode
            ? actionJsonFromToolCalls(
                toolCalls,
                allowedActions: AgentTools.chatActionNames,
                response: finalResponse,
              )
            : null;
        final replyText = textFromReplyToolCalls(toolCalls);
        if (toolAction != null) {
          // Home screen's parseAction will execute this JSON.
          finalResponse = toolAction;
          yield toolAction;
        } else if (replyText != null && finalResponse.isEmpty) {
          finalResponse = replyText;
          yield replyText;
        }
      }

      if (finalResponse.isEmpty) {
        throw Exception(
          'The model finished without a visible answer. Increase Max Tokens '
          'or try another NVIDIA model.',
        );
      }
      _conversationHistory.add({'role': 'assistant', 'content': finalResponse});
      _trimHistory();
    } catch (e) {
      if (e is Exception) rethrow;
      throw Exception('Network error: $e');
    }
  }

  /// Send a task execution message — no conversation history, low temperature, limited tokens.
  /// This is much faster and cheaper than sendMessage.
  Future<AiResponse> sendTaskMessage(
    String systemPrompt,
    String prompt, {
    String? assistantAction,
    String? toolResult,
    String? imageDataUrl,
  }) async {
    if (_apiKey == null || _apiKey!.isEmpty) {
      throw Exception('API Key is not configured. Please go to Settings.');
    }

    int maxRetries = 4;
    int currentTry = 0;

    while (true) {
      try {
        currentTry++;
        final messages = [
          if (_useSystemPrompt) {'role': 'system', 'content': systemPrompt},
          {'role': 'user', 'content': prompt},
          if (assistantAction != null)
            {'role': 'assistant', 'content': assistantAction},
          if (toolResult != null || imageDataUrl != null)
            {
              'role': 'user',
              'content': imageDataUrl == null
                  ? (toolResult ?? '')
                  : [
                      {
                        'type': 'text',
                        'text': toolResult ?? 'Screenshot attached.',
                      },
                      {
                        'type': 'image_url',
                        'image_url': {'url': imageDataUrl},
                      },
                    ],
            },
        ];

        String requestUrl = _baseUrl;
        if (!requestUrl.endsWith('/chat/completions')) {
          if (requestUrl.endsWith('/')) {
            requestUrl = '${requestUrl}chat/completions';
          } else {
            requestUrl = '$requestUrl/chat/completions';
          }
        }

        final response = await http
            .post(
              Uri.parse(requestUrl),
              headers: {
                'Content-Type': 'application/json',
                'Authorization': 'Bearer $_apiKey',
                'HTTP-Referer': 'https://github.com/orailnoor/private-agent',
                'X-Title': 'PrivateAgent',
              },
              body: jsonEncode({
                'model': _model,
                'messages': messages,
                'temperature': _temperature,
                'max_tokens': _effectiveMaxTokens,
                'tools': AgentTools.taskTools,
                'tool_choice': 'auto',
              }),
            )
            .timeout(const Duration(minutes: 30));

        if (response.statusCode != 200) {
          String errorMessage = response.body;
          try {
            final decoded = jsonDecode(response.body);
            if (decoded is Map<String, dynamic>) {
              if (decoded['error'] is Map<String, dynamic>) {
                errorMessage = decoded['error']['message'] ?? response.body;
              } else if (decoded['error'] is String) {
                errorMessage = decoded['error'];
              }
            }
          } catch (_) {
            // ignore parsing errors, use raw body
          }
          throw Exception('API error (${response.statusCode}): $errorMessage');
        }

        final data = jsonDecode(response.body);
        if (data is! Map<String, dynamic> || !data.containsKey('choices')) {
          throw Exception('Unexpected API response format: $data');
        }
        final choices = data['choices'];
        if (choices is! List || choices.isEmpty) {
          throw Exception('Unexpected API response format: $data');
        }
        final choice = choices.first;
        final message = choice is Map ? choice['message'] : null;
        final rawContent = message is Map ? message['content'] : null;
        String content = rawContent is String ? rawContent : '';

        final toolAction = actionJsonFromToolCalls(
          message is Map ? message['tool_calls'] : null,
          allowedActions: AgentTools.taskActionNames,
          response: content,
        );
        if (toolAction != null) content = toolAction;

        // Strip <think> blocks commonly produced by reasoning models
        content = content
            .replaceAll(RegExp(r'<think>.*?</think>', dotAll: true), '')
            .trim();

        if (content.trim().isEmpty) {
          throw Exception(
            'API returned an empty response. This may be due to strict rate limits or safety filters.',
          );
        }

        int tokens = 0;
        if (data.containsKey('usage') &&
            data['usage'] is Map &&
            data['usage']['total_tokens'] is num) {
          tokens = (data['usage']['total_tokens'] as num).toInt();
        }
        return AiResponse(content, tokens);
      } catch (e) {
        if (currentTry > maxRetries) {
          if (e is Exception) rethrow;
          throw Exception('Network error after $maxRetries retries: $e');
        }
        int delaySeconds = 3 * currentTry;
        developer.log(
          'API call failed ($e), retrying $currentTry/$maxRetries in $delaySeconds seconds...',
          name: 'PrivateAgent',
        );
        await Future.delayed(Duration(seconds: delaySeconds));
      }
    }
  }

  /// Extract the first JSON object that looks like a PrivateAgent action.
  /// Handles code fences, leading prose, trailing prose and truncated JSON.
  static String? extractActionJson(String response) {
    final trimmed = response.trim();
    if (trimmed.isEmpty) return null;

    final candidates = <String>[];
    final codeBlockRegex = RegExp(r'```(?:json)?\s*([\s\S]*?)\s*```');
    for (final match in codeBlockRegex.allMatches(trimmed)) {
      final block = match.group(1)?.trim();
      if (block != null && block.contains('"action"')) {
        candidates.add(block);
      }
    }
    candidates.add(trimmed);

    for (final candidate in candidates) {
      final extracted = _balancedJsonObject(candidate);
      if (extracted != null) return extracted;
    }
    return null;
  }

  static String? _balancedJsonObject(String text) {
    String? truncatedFallback;
    var start = text.indexOf('{');
    while (start != -1) {
      var depth = 0;
      var inString = false;
      var escaped = false;
      var sawBalanced = false;
      for (var i = start; i < text.length; i++) {
        final char = text[i];
        if (inString) {
          if (escaped) {
            escaped = false;
          } else if (char == r'\') {
            escaped = true;
          } else if (char == '"') {
            inString = false;
          }
          continue;
        }
        if (char == '"') {
          inString = true;
        } else if (char == '{') {
          depth++;
        } else if (char == '}') {
          depth--;
          if (depth == 0) {
            sawBalanced = true;
            final candidate = text.substring(start, i + 1);
            if (candidate.contains('"action"')) return candidate;
            break;
          }
        }
      }

      // Remember the first truncated-looking action, but keep scanning so a
      // complete action object later in the text still wins.
      if (!sawBalanced && truncatedFallback == null) {
        final tail = text.substring(start);
        if (tail.contains('"action"')) truncatedFallback = tail;
      }
      start = text.indexOf('{', start + 1);
    }
    return truncatedFallback;
  }

  /// Parse the AI response to check if it's an action or plain text
  AgentAction? parseAction(String response) {
    // Try to parse as JSON action
    try {
      final extracted = extractActionJson(response);
      if (extracted == null) return null;

      String jsonStr = extracted;
      for (var attempt = 0; attempt < 2; attempt++) {
        try {
          final decoded = jsonDecode(jsonStr);
          if (decoded is Map) {
            final map = Map<String, dynamic>.from(decoded);
            if (map.containsKey('action')) {
              return AgentAction.fromJson(map);
            }
          }
          return null;
        } catch (_) {
          if (attempt == 0) {
            jsonStr = '$jsonStr\n}';
            continue;
          }
          return null;
        }
      }
    } catch (_) {
      // Not JSON, it's plain text conversation
    }
    return null;
  }

  /// Fetches available models from the provider's /models endpoint
  Future<List<String>> fetchAvailableModels(
    String baseUrl,
    String apiKey,
  ) async {
    try {
      String cleanBaseUrl = baseUrl;
      // Many providers host it at /models, but some require the base URL without /chat/completions logic
      if (cleanBaseUrl.endsWith('/chat/completions')) {
        cleanBaseUrl = cleanBaseUrl.replaceAll('/chat/completions', '');
      }

      final response = await http.get(
        Uri.parse('$cleanBaseUrl/models'),
        headers: {'Authorization': 'Bearer $apiKey'},
      );

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        List<String> models;
        if (data is Map && data.containsKey('data')) {
          final modelsList = data['data'] as List;
          models = modelsList.map((m) => m['id'].toString()).toList();
        } else if (data is List) {
          models = data.map((m) => m['id'].toString()).toList();
        } else {
          return [];
        }

        if (isNvidiaBaseUrl(cleanBaseUrl)) {
          return filterNvidiaFreeModels(models);
        }
        models.sort();
        return models;
      }
      return [];
    } catch (e) {
      print('Error fetching models: $e');
      return [];
    }
  }
}
