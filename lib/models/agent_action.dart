import 'dart:convert';

class AgentAction {
  final String action;
  final Map<String, dynamic> params;
  final String response;

  AgentAction({
    required this.action,
    required this.params,
    required this.response,
  });

  factory AgentAction.fromJson(Map<String, dynamic> json) {
    return AgentAction(
      action: json['action'] as String? ?? 'general_query',
      params: json['params'] as Map<String, dynamic>? ?? {},
      response: json['response'] as String? ?? '',
    );
  }

  /// Optional `[x1,y1,x2,y2]` screen region, tolerant of strings and numbers.
  List<int>? get region {
    dynamic value = params['region'];
    if (value == null) return null;
    if (value is String) {
      try {
        value = jsonDecode(value);
      } catch (_) {
        return null;
      }
    }
    if (value is! List || value.length != 4) return null;
    final result = <int>[];
    for (final item in value) {
      if (item is num) {
        result.add(item.toInt());
      } else {
        final parsed = int.tryParse(item.toString());
        if (parsed == null) return null;
        result.add(parsed);
      }
    }
    return result;
  }

  bool get withMarks =>
      params['with_marks'] == true ||
      params['with_marks']?.toString() == 'true';

  static const List<String> availableActions = [
    'open_app',
    'make_call',
    'send_sms',
    'search_contact',
    'set_alarm',
    'set_volume',
    'set_brightness',
    'read_notifications',
    'read_screen',
    'run_adb_command',
    'general_query',
  ];
}
