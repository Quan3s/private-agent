import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:private_agent/models/agent_action.dart';
import 'package:private_agent/models/agent_tools.dart';
import 'package:private_agent/services/ai_service.dart';
import 'package:private_agent/services/screen_capture_service.dart';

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

  test('declares get_image and get_ocr for chat and task modes', () {
    final chatNames = AgentTools.chatTools
        .map((tool) => tool['function']['name'])
        .toSet();
    final taskNames = AgentTools.taskTools
        .map((tool) => tool['function']['name'])
        .toSet();
    expect(chatNames, containsAll(['get_image', 'get_ocr']));
    expect(taskNames, containsAll(['get_image', 'get_ocr']));
    expect(AgentTools.chatActionNames, containsAll(['get_image', 'get_ocr']));
    expect(AgentTools.taskActionNames, containsAll(['get_image', 'get_ocr']));
  });

  test('parses a region from a list or a JSON string', () {
    final fromList = AgentAction.fromJson({
      'action': 'get_ocr',
      'params': {
        'region': [10, 20, 300, 400],
      },
    });
    final fromString = AgentAction.fromJson({
      'action': 'get_image',
      'params': {'region': '[10, 20, 300, 400]', 'with_marks': true},
    });
    expect(fromList.region, [10, 20, 300, 400]);
    expect(fromString.region, [10, 20, 300, 400]);
    expect(fromString.withMarks, isTrue);
  });

  test('keeps only the newest screenshot in the LLM history', () {
    final service = AiService()
      ..addToolResultMessage(
        'first capture',
        imageDataUrl: 'data:image/jpeg;base64,AAA',
      )
      ..addToolResultMessage(
        'second capture',
        imageDataUrl: 'data:image/jpeg;base64,BBB',
      );

    final images = service.conversationHistory.expand((message) {
      final content = message['content'];
      if (content is! List) return const <dynamic>[];
      return content.where(
        (part) => part is Map && part['type'] == 'image_url',
      );
    }).toList();

    expect(images, hasLength(1));
    expect((images.single as Map)['image_url']['url'], contains('BBB'));
  });

  test('formats OCR lines without inventing text', () {
    const empty = ScreenCaptureResult(
      ok: true,
      note: 'Không tìm thấy chữ nào trên màn hình.',
    );
    expect(empty.formatOcr(), startsWith('[]'));

    final withLines = ScreenCaptureResult.fromMap({
      'ok': true,
      'lines': [
        {
          'text': 'Đăng nhập',
          'bounds': [320, 1480, 760, 1560],
        },
      ],
    });
    expect(withLines.formatOcr(), contains('"text":"Đăng nhập"'));
    expect(withLines.formatOcr(), contains('[320,1480,760,1560]'));
  });
}
