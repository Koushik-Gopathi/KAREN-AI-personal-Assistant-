// A small app for checking, on a real Android, what Karen's app gets from the `:messages` process: the
// listener's state, kept messages, a reply, "read my notifications" and the phone's own voice. Each launch makes
// "Class group" a Chosen chat, logs what it reads, replies to the newest message it can, and says one line.
// See tool/messages_check.sh.
import 'package:anvi/messages.dart';
import 'package:anvi/phone_skills.dart';
import 'package:anvi/voice.dart';
import 'package:flutter/material.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  void log(Object o) => debugPrint('[msg-loop] $o');
  final source = ChannelMessageSource();
  try {
    if (!(await source.chosenChats()).contains('Class group')) await source.setChosenChats(['Class group']);
    log('chosen: ${await source.chosenChats()}');
    log('working: ${await PhoneSkills.notificationsWorking()}');
    final kept = await source.newMessages(0);
    log('kept: ${kept.length} ${[for (final m in kept) '${m.chat}/${m.sender}: ${m.text}']}');
    final replyable = kept.where((m) => m.replyKey != null).toList();
    if (replyable.isNotEmpty) {
      final r = await source.sendReply(replyable.last.replyKey!, 'on my way');
      log('reply: ${r.sent ? 'sent' : r.error}');
    }
    final read = await PhoneSkills.readNotifications('');
    log('read: ${read['notifications'] ?? read['error']}');
    log('seen: ${await source.chatsSeen()}');
  } catch (e) {
    log('failed: $e');
  }
  try {
    await PhoneSpeaker(voiceIdle: const Duration(seconds: 3)).say('Hello from the phone voice.');
    log('voice: said');
  } catch (e) {
    log('voice: $e');
  }
  log('done');
  runApp(const MaterialApp(home: Scaffold(body: Center(child: Text('messages check')))));
}
