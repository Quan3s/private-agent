/// OpenAI function-calling schemas for PrivateAgent's own action set.
///
/// Some OpenAI-compatible gateways (notably opencode2api in free mode) inject
/// the OpenCode CLI tool catalog into every request. If the client does not
/// declare tools of its own, the model answers with `tool_calls` for those
/// built-in tools and the app receives an empty `content`. Declaring the
/// actions below makes the gateway preserve/forward the client tools and lets
/// the model call actions by name instead.
class AgentTools {
  const AgentTools._();

  /// Tool used when the model only wants to answer with plain text. It keeps a
  /// client tool in the request even in chat mode, so gateways that inject
  /// their own tool catalog cannot push the model onto unsupported tools.
  static const String replyToolName = 'send_reply';

  static const Map<String, dynamic> replyTool = {
    'type': 'function',
    'function': {
      'name': replyToolName,
      'description':
          'Reply to the user with plain text. Use this for conversation, '
          'questions, explanations, or any answer that needs no device action.',
      'parameters': {
        'type': 'object',
        'properties': {
          'message': {'type': 'string', 'description': 'The reply text.'},
        },
        'required': ['message'],
      },
    },
  };

  /// Tools available to the conversational/agent-mode assistant.
  static const List<Map<String, dynamic>> chatTools = [
    {
      'type': 'function',
      'function': {
        'name': 'open_app',
        'description':
            'Open an installed Android app. Only use this when opening the '
            'app is the entire request.',
        'parameters': {
          'type': 'object',
          'properties': {
            'app_name': {
              'type': 'string',
              'description': 'Display name of the app, e.g. "YouTube".',
            },
          },
          'required': ['app_name'],
        },
      },
    },
    {
      'type': 'function',
      'function': {
        'name': 'make_call',
        'description': 'Place a phone call to a contact or phone number.',
        'parameters': {
          'type': 'object',
          'properties': {
            'contact_name': {'type': 'string'},
            'phone_number': {'type': 'string'},
          },
        },
      },
    },
    {
      'type': 'function',
      'function': {
        'name': 'send_sms',
        'description': 'Send a text message to a contact or phone number.',
        'parameters': {
          'type': 'object',
          'properties': {
            'contact_name': {'type': 'string'},
            'phone_number': {'type': 'string'},
            'message': {'type': 'string'},
          },
          'required': ['message'],
        },
      },
    },
    {
      'type': 'function',
      'function': {
        'name': 'search_contact',
        'description': 'Search the phone contacts and return matches.',
        'parameters': {
          'type': 'object',
          'properties': {
            'query': {'type': 'string'},
          },
          'required': ['query'],
        },
      },
    },
    {
      'type': 'function',
      'function': {
        'name': 'set_alarm',
        'description': 'Create an alarm at a specific time.',
        'parameters': {
          'type': 'object',
          'properties': {
            'hour': {'type': 'integer', 'minimum': 0, 'maximum': 23},
            'minute': {'type': 'integer', 'minimum': 0, 'maximum': 59},
            'label': {'type': 'string'},
          },
          'required': ['hour', 'minute'],
        },
      },
    },
    {
      'type': 'function',
      'function': {
        'name': 'set_volume',
        'description': 'Set the media volume from 0 to 100.',
        'parameters': {
          'type': 'object',
          'properties': {
            'level': {'type': 'integer', 'minimum': 0, 'maximum': 100},
          },
          'required': ['level'],
        },
      },
    },
    {
      'type': 'function',
      'function': {
        'name': 'set_brightness',
        'description': 'Set the screen brightness from 0 to 100.',
        'parameters': {
          'type': 'object',
          'properties': {
            'level': {'type': 'integer', 'minimum': 0, 'maximum': 100},
          },
          'required': ['level'],
        },
      },
    },
    {
      'type': 'function',
      'function': {
        'name': 'read_screen',
        'description':
            'Read the current screen and return its accessibility text dump.',
        'parameters': {'type': 'object', 'properties': {}},
      },
    },
    {
      'type': 'function',
      'function': {
        'name': 'press_back',
        'description': 'Press the Android back button.',
        'parameters': {'type': 'object', 'properties': {}},
      },
    },
    {
      'type': 'function',
      'function': {
        'name': 'execute_task',
        'description':
            'Run a multi-step phone task automatically (open an app, search, '
            'tap, type, scroll, etc.). Use this whenever the request needs '
            'more than one step.',
        'parameters': {
          'type': 'object',
          'properties': {
            'goal': {
              'type': 'string',
              'description': 'Full natural-language description of the task.',
            },
          },
          'required': ['goal'],
        },
      },
    },
    replyTool,
  ];

  /// Minimal tool set for chat-only mode.
  static const List<Map<String, dynamic>> chatOnlyTools = [replyTool];

  /// Tools available to the low-level step executor.
  static const List<Map<String, dynamic>> taskTools = [
    {
      'type': 'function',
      'function': {
        'name': 'click_text',
        'description': 'Click a screen element by its exact visible text.',
        'parameters': {
          'type': 'object',
          'properties': {
            'text': {'type': 'string'},
          },
          'required': ['text'],
        },
      },
    },
    {
      'type': 'function',
      'function': {
        'name': 'click_at',
        'description': 'Tap exact screen coordinates from the text dump.',
        'parameters': {
          'type': 'object',
          'properties': {
            'x': {'type': 'number'},
            'y': {'type': 'number'},
          },
          'required': ['x', 'y'],
        },
      },
    },
    {
      'type': 'function',
      'function': {
        'name': 'type_text',
        'description': 'Type text into the focused or first editable field.',
        'parameters': {
          'type': 'object',
          'properties': {
            'text': {'type': 'string'},
            'field_hint': {'type': 'string'},
          },
          'required': ['text'],
        },
      },
    },
    {
      'type': 'function',
      'function': {
        'name': 'press_enter',
        'description':
            'Press Enter/the search key to submit the focused form field.',
        'parameters': {'type': 'object', 'properties': {}},
      },
    },
    {
      'type': 'function',
      'function': {
        'name': 'scroll',
        'description': 'Scroll the current view up or down.',
        'parameters': {
          'type': 'object',
          'properties': {
            'direction': {
              'type': 'string',
              'enum': ['down', 'up'],
            },
          },
          'required': ['direction'],
        },
      },
    },
    {
      'type': 'function',
      'function': {
        'name': 'swipe',
        'description': 'Swipe between two screen coordinates.',
        'parameters': {
          'type': 'object',
          'properties': {
            'startX': {'type': 'number'},
            'startY': {'type': 'number'},
            'endX': {'type': 'number'},
            'endY': {'type': 'number'},
          },
          'required': ['startX', 'startY', 'endX', 'endY'],
        },
      },
    },
    {
      'type': 'function',
      'function': {
        'name': 'press_back',
        'description': 'Press the Android back button.',
        'parameters': {'type': 'object', 'properties': {}},
      },
    },
    {
      'type': 'function',
      'function': {
        'name': 'press_home',
        'description': 'Press the Android home button.',
        'parameters': {'type': 'object', 'properties': {}},
      },
    },
    {
      'type': 'function',
      'function': {
        'name': 'open_app',
        'description': 'Open an installed app by name.',
        'parameters': {
          'type': 'object',
          'properties': {
            'app_name': {'type': 'string'},
          },
          'required': ['app_name'],
        },
      },
    },
    {
      'type': 'function',
      'function': {
        'name': 'wait',
        'description': 'Wait a moment for the screen to load or update.',
        'parameters': {'type': 'object', 'properties': {}},
      },
    },
    {
      'type': 'function',
      'function': {
        'name': 'done',
        'description':
            'Mark the task complete. Only use this when the goal is fully '
            'achieved, or after repeated failures make it impossible.',
        'parameters': {
          'type': 'object',
          'properties': {
            'reasoning': {
              'type': 'string',
              'description': 'Short summary of the final outcome.',
            },
          },
        },
      },
    },
  ];

  static const Set<String> chatActionNames = {
    'open_app',
    'make_call',
    'send_sms',
    'search_contact',
    'set_alarm',
    'set_volume',
    'set_brightness',
    'read_screen',
    'press_back',
    'execute_task',
  };

  static const Set<String> taskActionNames = {
    'click_text',
    'click_at',
    'type_text',
    'press_enter',
    'scroll',
    'swipe',
    'press_back',
    'press_home',
    'open_app',
    'wait',
    'done',
  };
}
