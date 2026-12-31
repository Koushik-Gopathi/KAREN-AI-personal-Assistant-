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
  final String message; // what the service writes with an error
  final Map<String, String> headers;
  final bool breaks; // the stream reports an error after [text], as OpenRouter and Groq do once they answered 200
  final bool drops; // the connection is lost after [text]
  final bool unreachable; // no answer at all
  const Say(this.text, {this.cost})
      : call = null,
        status = 200,
        message = '',
        headers = const {},
        breaks = false,
        drops = false,
        unreachable = false;
  Say.tool(String name, [Map<String, dynamic> args = const {}])
      : text = '',
        call = (name, args),
        cost = null,
        status = 200,
        message = '',
        headers = const {},
        breaks = false,
        drops = false,
        unreachable = false;
  const Say.error(this.status, {this.message = 'busy', this.headers = const {'retry-after': '0.5'}})
      : text = '',
        call = null,
        cost = null,
        breaks = false,
        drops = false,
        unreachable = false;
  const Say.breaksAfter(this.text)
      : call = null,
        cost = null,
        status = 200,
        message = 'Provider disconnected',
        headers = const {},
        breaks = true,
        drops = false,
        unreachable = false;
  const Say.dropsAfter(this.text)
      : call = null,
        cost = null,
        status = 200,
        message = '',
        headers = const {},
        breaks = false,
        drops = true,
        unreachable = false;
  const Say.unreachable()
      : text = '',
        call = null,
        cost = null,
        status = 0,
        message = '',
        headers = const {},
        breaks = false,
        drops = false,
        unreachable = true;
}

class ScriptedBrain {
  final sent = <Sent>[];
  final script = <Say>[];

  /// Answers requests that aren't streamed (the summary of a long Chat).
  Say Function(Sent request) plain = (_) => const Say('');
  final plainSent = <Sent>[];

  /// Every other service on the internet: the location service, the weather, the web. Nothing is found unless a test says.
  Future<http.Response> Function(Uri address) web = (_) async => http.Response('', 404);

  /// What each answer from a paid model costs, in dollars, unless its line in the script says.
  double? paidCost;

  late final client = MockClient.streaming((request, body) async {
    final raw = utf8.decode(await body.toBytes());
    if (!request.url.path.endsWith('/chat/completions')) {
      final found = await web(request.url);
      return http.StreamedResponse(Stream.value(found.bodyBytes), found.statusCode);
    }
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
            ],
            if (say.cost != null) 'usage': {'cost': say.cost},
          }))),
          say.status);
    }
    sent.add(asked);
    final say = script.isEmpty ? const Say('Okay.') : script.removeAt(0);
    if (say.unreachable) throw http.ClientException('no route to host', request.url);
    if (say.status != 200) {
      return http.StreamedResponse(
          Stream.value(utf8.encode(jsonEncode({
            'error': {'message': say.message, 'code': say.status}
          }))),
          say.status,
          headers: say.headers);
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
    final paid = asked.host == 'openrouter.ai' && !asked.model.endsWith(':free');
    final cost = say.cost ?? (paid ? paidCost : null);
    final chunks = [
      {
        'choices': [
          {'delta': delta}
        ]
      },
      if (cost != null) {'choices': [], 'usage': {'cost': cost}},
      if (say.breaks)
        {
          'error': {'code': 502, 'message': say.message},
          'choices': [
            {
              'delta': {'content': ''},
              'finish_reason': 'error'
            }
          ]
        },
    ];
    if (say.drops) {
      Stream<List<int>> cut() async* {
        yield utf8.encode('data: ${jsonEncode(chunks.first)}\n\n');
        throw http.ClientException('connection closed', request.url);
      }

      return http.StreamedResponse(cut(), 200);
    }
    return http.StreamedResponse(
        Stream.value(utf8.encode('${chunks.map((c) => 'data: ${jsonEncode(c)}\n\n').join()}data: [DONE]\n\n')), 200);
  });

  /// The time as the Brain sees it; null for the real time.
  DateTime? now;

  Brain brain({String openrouterKey = 'o'}) {
    final cfg = AnviConfig()
      ..groqKey = 'g'
      ..deepgramKey = 'd'
      ..openrouterKey = openrouterKey;
    DateTime time() => now ?? DateTime.now();
    return Brain(cfg, client, Tools(cfg, client, now: time), now: time);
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
