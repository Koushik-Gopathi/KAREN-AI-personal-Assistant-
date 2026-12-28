// The real triage Brain over HTTP (#31), with a fake HTTP client: what it asks OpenRouter for, and what it
// reports back for the ₹1-a-day cap.
import 'dart:convert';

import 'package:anvi/config.dart';
import 'package:anvi/triage.dart';
import 'package:anvi/triage_brain.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const haiku = TriageRoute('openrouter', 'anthropic/claude-haiku-5.5', rupeesPerMillionIn: 9, rupeesPerMillionOut: 45);

/// An OpenRouter answer with usage figures, shaped like its chat completions response.
String answer(Map<String, Object?> usage) => jsonEncode({
      'choices': [
        {'message': {'role': 'assistant', 'content': '{"items":[]}'}}
      ],
      'usage': usage,
    });

void main() {
  final cfg = AnviConfig()..openrouterKey = 'test-key';

  test('OpenRouter is asked for the cost of each call, and the cost it returns is reported in rupees', () async {
    Map<String, dynamic>? sent;
    final brain = HttpTriageBrain(cfg, MockClient((request) async {
      sent = jsonDecode(request.body) as Map<String, dynamic>;
      return http.Response(answer({'prompt_tokens': 1200, 'completion_tokens': 80, 'cost': 0.0002}), 200);
    }));

    final reply = await brain.complete(haiku, system: 's', user: 'u', maxTokens: 100);

    expect(sent!['usage'], {'include': true});
    expect(sent!['reasoning'], {'effort': 'none'}, reason: 'thinking would use up the room for the answer');
    expect(sent!.containsKey('temperature'), isFalse);
    expect(reply.cost, closeTo(0.0002 * rupeesPerDollar, 1e-12));
  });

  test('without a cost in the answer, no cost is reported and the assumed price is used instead', () async {
    final brain = HttpTriageBrain(cfg, MockClient((_) async =>
        http.Response(answer({'prompt_tokens': 1200, 'completion_tokens': 80}), 200)));

    final reply = await brain.complete(haiku, system: 's', user: 'u', maxTokens: 100);

    expect(reply.cost, isNull);
    expect((reply.inputTokens, reply.outputTokens), (1200, 80));
  });
}
