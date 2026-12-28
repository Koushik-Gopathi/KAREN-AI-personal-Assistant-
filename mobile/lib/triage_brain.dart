// The real Brain for message triage (#31): one stateless chat completion over HTTP, with no tools and
// no history, asking for strict JSON. Groq and OpenRouter speak the same OpenAI-style API.
import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'brain_routes.dart';
import 'config.dart';
import 'triage.dart';

/// The JSON triage asks for. Strict mode needs every field required and nothing extra.
const triageSchema = {
  'type': 'object',
  'additionalProperties': false,
  'required': ['items'],
  'properties': {
    'items': {
      'type': 'array',
      'items': {
        'type': 'object',
        'additionalProperties': false,
        'required': ['id', 'kind', 'title', 'deadline_kind', 'subject', 'due', 'deadline', 'draft'],
        'properties': {
          'id': {'type': 'integer'},
          'kind': {'type': 'string', 'enum': ['deadline', 'date_change', 'reply', 'ignore']},
          'title': {'type': 'string'},
          'deadline_kind': {'type': 'string', 'enum': ['exam', 'assignment', 'submission', 'fee', 'other']},
          'subject': {'type': 'string'},
          'due': {'type': 'string'},
          'deadline': {'type': 'string'},
          'draft': {'type': 'string'},
        },
      },
    },
  },
};

class HttpTriageBrain implements TriageBrain {
  final AnviConfig cfg;
  final http.Client client;
  HttpTriageBrain(this.cfg, this.client);

  @override
  Future<TriageReply> complete(TriageRoute route,
      {required String system, required String user, required int maxTokens}) async {
    if (route.model.endsWith(':free')) throw BrainUnavailable('free models never see message text');
    final key = cfg.keyFor(route.provider);
    if (key.isEmpty) throw BrainUnavailable('no ${route.provider} key');
    final onGroq = route.provider == 'groq';
    final http.Response response;
    try {
      response = await client
          .post(Uri.parse(cfg.urlFor(route.provider)),
              headers: {
                'Authorization': 'Bearer $key',
                'Content-Type': 'application/json',
                if (!onGroq) 'X-Title': 'Karen',
              },
              body: jsonEncode({
                'model': route.model,
                'messages': [
                  {'role': 'system', 'content': system},
                  {'role': 'user', 'content': user},
                ],
                ...BrainRoute(route.provider, route.model).settings(0),
                // gpt-oss reasons before answering, and that counts towards the limit
                if (onGroq) 'max_completion_tokens': maxTokens + 400 else 'max_tokens': maxTokens,
                if (onGroq && route.model.startsWith('openai/gpt-oss')) 'reasoning_effort': 'low',
                'response_format': {
                  'type': 'json_schema',
                  'json_schema': {'name': 'triage', 'strict': true, 'schema': triageSchema},
                },
                // Message text only goes to OpenRouter providers that keep nothing.
                if (!onGroq) 'provider': {'zdr': true, 'data_collection': 'deny'},
                // OpenRouter then says what the call cost (in dollars), for the daily cap.
                if (!onGroq) 'usage': {'include': true},
              }))
          .timeout(const Duration(seconds: 30));
    } on TimeoutException {
      throw const BrainUnavailable('timed out');
    } on http.ClientException catch (e) {
      throw BrainUnavailable('network: ${e.message}');
    } on Exception catch (e) {
      throw BrainUnavailable('network: $e');
    }
    if (response.statusCode != 200) throw BrainUnavailable('${route.provider} answered ${response.statusCode}');
    try {
      final json = jsonDecode(response.body) as Map<String, dynamic>;
      final usage = json['usage'] as Map? ?? {};
      return TriageReply(
        '${(json['choices'] as List).first['message']['content'] ?? ''}',
        // without usage figures, count the worst case so the daily cap still holds
        inputTokens: (usage['prompt_tokens'] as num?)?.toInt() ?? (system.length + user.length) ~/ 3,
        outputTokens: (usage['completion_tokens'] as num?)?.toInt() ?? maxTokens,
        cost: usage['cost'] is num ? (usage['cost'] as num).toDouble() * rupeesPerDollar : null,
      );
    } catch (_) {
      throw BrainUnavailable('${route.provider} sent an answer Karen could not read');
    }
  }
}
