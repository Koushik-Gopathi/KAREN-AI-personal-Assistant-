// A small app for checking Karen's icon on a real Android: the real icon, the real screen reader and the real
// microphone, with a scripted Brain and a speaker that only logs. It turns the icon on as "stay on screen"
// does, and logs everything the icon, the mic, the reader and the Brain see. Each tap on the icon goes:
//   1st: the mic opens, "explain this" is heard after 4 s, and the answer is spoken
//   2nd: the same, but the Brain is slow, so a tap while thinking finishes quietly ("Response is ready")
//   3rd: the same as the 1st (tool/screen_icon.sh shows a bank's website by then)
//   4th and later: nothing is said, so the mic closes by itself
// Driven by tool/screen_icon.sh.
import 'dart:async';
import 'dart:convert';

import 'package:anvi/assistant.dart';
import 'package:anvi/config.dart';
import 'package:anvi/screen.dart';
import 'package:anvi/screen_tools.dart';
import 'package:anvi/store.dart';
import 'package:anvi/voice.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void log(Object o) => debugPrint('[screen-loop] $o');

/// The real microphone; after a tap it "hears" a question a few seconds after opening, until the 4th tap.
class CheckedMic extends MicListener {
  int taps = 0;
  @override
  Future<bool> start() async {
    final opened = await super.start();
    if (!asleep) {
      taps++;
      log('mic opened: $opened (tap $taps)');
      if (taps < 4) {
        Timer(const Duration(seconds: 4), () {
          log('mic still running: $running; heard "explain this"');
          if (running) onUtterance?.call(Uint8List(0));
        });
      }
    }
    return opened;
  }

  @override
  Future<void> stop() async {
    if (running && !asleep) log('mic closed');
    await super.stop();
  }
}

class LoggedScreen implements ScreenReader, KarenIcon {
  final real = AndroidScreen.instance;
  @override
  set onEvent(void Function(String event) handler) => real.onEvent = (e) {
        log('icon event: $e');
        handler(e);
      };
  @override
  Future<ScreenText> read() async {
    final seen = await real.read();
    log(seen.problem != null
        ? 'read: problem ${seen.problem}'
        : 'read: ${seen.text.length} chars, cut ${seen.cut}: ${jsonEncode(seen.text.substring(0, seen.text.length.clamp(0, 300)))}');
    return seen;
  }

  @override
  Future<bool> show() async {
    final shown = await real.show();
    log('icon shown: $shown');
    return shown;
  }

  @override
  Future<void> hide() async {
    log('icon hidden');
    await real.hide();
  }

  @override
  Future<void> state(String mode, {required bool ready}) async {
    log('icon state: $mode${ready ? ', Response is ready' : ''}');
    await real.state(mode, ready: ready);
  }

  @override
  Future<bool> inCall() => real.inCall();
  @override
  Future<ScreenAccess> access() async {
    final can = await real.access();
    log('access: $can');
    return can;
  }

  @override
  Future<bool> openSettings(String page) => real.openSettings(page);

  @override
  Future<void> pressEnded() async {
    log('press ended');
    await real.pressEnded();
  }
}

class LoggedSpeaker implements Speaker {
  @override
  Future<bool> play(Uint8List mp3) async => true;
  @override
  Future<void> say(String text) async => log('said: $text');
  @override
  Future<void> stop() async {}
  @override
  void duck(bool on) {}
  @override
  Future<bool> get silenced async => false;
}

String _sse(Map<String, dynamic> delta) =>
    'data: ${jsonEncode({'choices': [{'delta': delta}]})}\n\ndata: [DONE]\n\n';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Store.instance.load();
  Store.instance
    ..sounds = false
    ..brain = 'groq'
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
      return answer(_sse({'content': "I don't read bank apps or pages."}));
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
    if (asked == 2) {
      log('brain thinking slowly');
      await Future<void>.delayed(const Duration(seconds: 12));
    }
    return answer(_sse({'content': 'Answer $asked: this page is about normal forms.'}));
  });
  final screen = LoggedScreen();
  ScreenTools.device = screen;
  final anvi = Assistant(AnviConfig()..groqKey = 'g'..deepgramKey = 'd',
      client: client, mic: CheckedMic(), speaker: LoggedSpeaker(), screen: screen, icon: screen);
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
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      log('stay on screen: ${await ScreenTools.run({'action': 'stay'})}');
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    log('app $state');
    if (state == AppLifecycleState.paused) widget.anvi.pause();
    if (state == AppLifecycleState.resumed) widget.anvi.resume();
  }

  @override
  Widget build(BuildContext context) => const Scaffold(body: Center(child: Text('Karen icon check')));
}
