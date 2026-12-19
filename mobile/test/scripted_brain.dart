// A Brain with scripted answers: every chat request is kept, and answered with the next line of the script.
import 'dart:convert';

import 'package:anvi/brain.dart';
import 'package:anvi/config.dart';
import 'package:anvi/tools.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// One request the Brain sent.
class Sent {
  final String host;
  final Map<String, dynamic> body;
  final String raw;
  Sent(this.host, this.raw) : body = jsonDecode(raw) as Map<String, dynamic>;

  String get model => '${body['model']}';
  List<Map<String, dynamic>> get messages => (body['messages'] as List).cast<Map<String, dynamic>>();
  String get system => '${messages.first['content']}';

  /// What the user said, oldest first, ending with the question being asked.
  List<String> get userSaid => [for (final m in messages) if (m['role'] == 'user') '${m['content']}'];
  List<String> get karenSaid =>
      [for (final m in messages) if (m['role'] == 'assistant' && m['tool_calls'] == null) '${m['content']}'];
}

/// A scripted answer: words, a tool call, or an HTTP error.
class Say {
  final String text;
  final (String, Map<String, dynamic>)? call;
  final int status;
  final double? cost; // dollars, as OpenRouter reports it
  const Say(this.text, {this.cost})
      : call = null,
        status = 200;
  Say.tool(String name, [Map<String, dynamic> args = const {}])
      : text = '',
        call = (name, args),
        cost = null,
        status = 200;
  const Say.error(this.status)
      : text = '',
        call = null,
        cost = null;
}

class ScriptedBrain {
  final sent = <Sent>[];
  final script = <Say>[];

  /// Answers requests that aren't streamed (the summary of a long Chat).
  Say Function(Sent request) plain = (_) => const Say('');
  final plainSent = <Sent>[];

  late final client = MockClient.streaming((request, body) async {
    final raw = utf8.decode(await body.toBytes());
    if (!request.url.path.endsWith('/chat/completions')) return http.StreamedResponse(const Stream.empty(), 404);
    final asked = Sent(request.url.host, raw);
    if (asked.body['stream'] != true) {
      plainSent.add(asked);
      final say = plain(asked);
      return http.StreamedResponse(
          Stream.value(utf8.encode(jsonEncode({
            'choices': [
              {
                'message': {'content': say.text}
              }
            ]
          }))),
          say.status);
    }
    sent.add(asked);
    final say = script.isEmpty ? const Say('Okay.') : script.removeAt(0);
    if (say.status != 200) {
      return http.StreamedResponse(Stream.value(utf8.encode('busy')), say.status, headers: {'retry-after': '0.5'});
    }
    final delta = say.call == null
        ? {'content': say.text}
        : {
            'tool_calls': [
              {
                'index': 0,
                'id': 'call_1',
                'function': {'name': say.call!.$1, 'arguments': jsonEncode(say.call!.$2)},
              }
            ]
          };
    final chunks = [
      {
        'choices': [
          {'delta': delta}
        ]
      },
      if (say.cost != null) {'choices': [], 'usage': {'cost': say.cost}},
    ];
    return http.StreamedResponse(
        Stream.value(utf8.encode('${chunks.map((c) => 'data: ${jsonEncode(c)}\n\n').join()}data: [DONE]\n\n')), 200);
  });

  Brain brain({String openrouterKey = 'o'}) {
    final cfg = AnviConfig()
      ..groqKey = 'g'
      ..deepgramKey = 'd'
      ..openrouterKey = openrouterKey;
    return Brain(cfg, client, Tools(cfg, client));
  }
}

/// Asks, and returns everything Karen answered.
Future<String> say(Brain brain, String text) async {
  final out = StringBuffer();
  await for (final e in brain.ask(text)) {
    if (e is TextDelta) out.write(e.text);
  }
  return '$out';
}
