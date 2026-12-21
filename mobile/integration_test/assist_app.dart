// A small app for checking Karen as the Phone's assistant on a real Android (spec #40): the real long-press path,
// screen text, icon, service and microphone, with a scripted Brain and a speaker that only logs. Android starts
// it without a window when the assistant gesture comes while it isn't running. Her icon is off, so it shows only
// for the long-press. After each long-press the mic "hears" a question 3 s after opening:
//   "explain this", answered from the screen (or told why there's nothing to read)
// Driven by tool/assistant_gesture.sh.
import 'dart:async';
import 'dart:convert';

import 'package:anvi/assistant.dart';
import 'package:anvi/config.dart';
import 'package:anvi/phone_assistant.dart';
import 'package:anvi/screen_tools.dart';
import 'package:anvi/store.dart';
import 'package:anvi/voice.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'screen_icon_app.dart' show LoggedScreen, LoggedSpeaker, log;

class PressMic extends MicListener {
  @override
  Future<bool> start() async {
    final opened = await super.start();
    if (!asleep) {
      log('mic opened: $opened');
      Timer(const Duration(seconds: 3), () {
        if (!running || asleep) return;
        log('heard "explain this"');
        onUtterance?.call(Uint8List(0));
      });
    } else {
      log('mic opened asleep: $opened');
    }
    return opened;
  }

  @override
  Future<void> stop() async {
    if (running) log('mic closed');
    await super.stop();
  }
}

String _sse(Map<String, dynamic> delta) =>
    'data: ${jsonEncode({'choices': [{'delta': delta}]})}\n\ndata: [DONE]\n\n';

Future<void> main() async {
  log('dart main started');
  WidgetsFlutterBinding.ensureInitialized();
  await Store.instance.load();
  Store.instance
    ..sounds = false
    ..brain = 'groq'
    ..screenIcon = false
    ..backgroundListening = false;
  var asked = 0;
  final client = MockClient.streaming((request, body) async {
    final raw = utf8.decode(await body.toBytes());
    http.StreamedResponse answer(String text) => http.StreamedResponse(Stream.value(utf8.encode(text)), 200);
    if (request.url.path == '/v1/listen') {
      return answer(jsonEncode({
        'results': {
          'channels': [
            {
              'alternatives': [
                {'transcript': 'explain this'}
              ]
            }
          ]
        }
      }));
    }
    if (!request.url.path.endsWith('/chat/completions')) return http.StreamedResponse(const Stream.empty(), 402);
    final sent = jsonDecode(raw) as Map<String, dynamic>;
    if (sent['stream'] != true) return answer(jsonEncode({'choices': [{'message': {'content': ''}}]}));
    final last = (sent['messages'] as List).last as Map;
    if (last['role'] == 'tool') {
      log('brain was told: ${last['content']}');
      return answer(_sse({'content': "I can't read that screen."}));
    }
    if (sent['tools'] != null) {
      final offered = [for (final t in sent['tools'] as List) t['function']['name']];
      log('brain asked, screen_question offered: ${offered.contains(ScreenTools.question)}');
      return answer(_sse({
        'tool_calls': [
          {
            'index': 0,
            'id': 'c${asked++}',
            'type': 'function',
            'function': {'name': ScreenTools.question, 'arguments': jsonEncode({'question': 'explain this'})}
          }
        ]
      }));
    }
    final question = '${last['content']}';
    log('private call to ${request.url.host}: ${jsonEncode(question.substring(0, question.length.clamp(0, 300)))}');
    return answer(_sse({'content': 'Answer $asked: this page is about normal forms.'}));
  });
  final screen = LoggedScreen();
  ScreenTools.device = screen;
  final anvi = Assistant(AnviConfig()..groqKey = 'g'..deepgramKey = 'd',
      client: client, mic: PressMic(), speaker: LoggedSpeaker(), screen: screen, icon: screen);
  log('phone assistant: ${await PhoneAssistantTools.run({'action': 'which'})}');
  runApp(MaterialApp(theme: ThemeData.dark(), home: _Home(anvi)));
}

class _Home extends StatefulWidget {
  final Assistant anvi;
  const _Home(this.anvi);
  @override
  State<_Home> createState() => _HomeState();
}

class _HomeState extends State<_Home> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    log('home built, app ${WidgetsBinding.instance.lifecycleState}');
    WidgetsBinding.instance.addPostFrameCallback((_) => widget.anvi.startPassive()); // as Karen's own app does
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    log('app $state');
    if (state == AppLifecycleState.paused) widget.anvi.pause();
    if (state == AppLifecycleState.resumed) widget.anvi.resume();
  }

  @override
  Widget build(BuildContext context) => const Scaffold(body: Center(child: Text('Karen assistant check')));
}
