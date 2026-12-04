import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:private_agent/models/agent_tools.dart';
import 'package:private_agent/services/ai_service.dart';

void main() {
  test('recognizes only the NVIDIA hosted API URL', () {
    expect(
      AiService.isNvidiaBaseUrl('https://integrate.api.nvidia.com/v1'),
      isTrue,
    );
    expect(AiService.isNvidiaBaseUrl('https://api.deepseek.com'), isFalse);
  });

  test('NVIDIA model picker keeps only verified free chat models', () {
    final models = AiService.filterNvidiaFreeModels([
      'paid/partner-model',
      'nvidia/nemotron-3-super-120b-a12b',
      'nvidia/embed-qa-4',
      'openai/gpt-oss-20b',
    ]);

    expect(models, ['nvidia/nemotron-3-super-120b-a12b', 'openai/gpt-oss-20b']);
  });

  test('GLM is the default NVIDIA model', () {
    expect(AiService.nvidiaDefaultModel, 'z-ai/glm-5.2');
    expect(AiService.nvidiaFreeChatModels.first, 'z-ai/glm-5.2');
  });

  test('converts an OpenAI tool call into an action JSON', () {
    final encoded = AiService.actionJsonFromToolCalls([
      {
        'id': 'call_1',
        'type': 'function',
        'function': {'name': 'open_app', 'arguments': '{"app_name":"YouTube"}'},
      },
    ], allowedActions: AgentTools.chatActionNames);

    final action = jsonDecode(encoded!) as Map<String, dynamic>;
    expect(action['action'], 'open_app');
    expect(action['params'], {'app_name': 'YouTube'});
  });

  test('ignores tool calls that are not PrivateAgent actions', () {
    final encoded = AiService.actionJsonFromToolCalls([
      {
        'function': {'name': 'read', 'arguments': '{"filePath":"a.txt"}'},
      },
    ], allowedActions: AgentTools.chatActionNames);

    expect(encoded, isNull);
  });

  test('marks the task done tool as complete', () {
    final encoded = AiService.actionJsonFromToolCalls([
      {
        'function': {'name': 'done', 'arguments': '{"reasoning":"Finished"}'},
      },
    ], allowedActions: AgentTools.taskActionNames);

    final action = jsonDecode(encoded!) as Map<String, dynamic>;
    expect(action['action'], 'done');
    expect(action['is_complete'], isTrue);
    expect(action['reasoning'], 'Finished');
    expect(action['params'], isEmpty);
  });

  test('extracts action JSON from prose and code fences', () {
    expect(
      AiService.extractActionJson(
        'Sure.\n```json\n{"action":"wait","params":{}}\n```',
      ),
      '{"action":"wait","params":{}}',
    );
    expect(
      AiService.extractActionJson(
        'Opening now: {"action":"open_app","params":{"app_name":"Maps"}} done',
      ),
      '{"action":"open_app","params":{"app_name":"Maps"}}',
    );
    expect(AiService.extractActionJson('Just a normal answer.'), isNull);
  });
}
