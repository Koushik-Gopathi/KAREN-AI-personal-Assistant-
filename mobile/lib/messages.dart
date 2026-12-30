/// Messages Karen kept from Chosen chats and email senders (specs 3 and 4, see GLOSSARY.md).
///
/// The phone's notification listener (Kotlin) keeps them; Dart reads them through [MessageSource],
/// whose channel-backed version follows the `karen/messages` contract.
library;

import 'package:flutter/services.dart';

import 'people.dart';

/// A tool result that repeats words from the user's messages or notifications lists them under this key. The
/// Brain takes it out, and from then on the conversation only goes to Brains that may see such words.
const messageWords = '_message_words';

/// A message kept from a Chosen chat, or an email from a chosen sender.
class SavedMessage {
  final int id; // grows with every message kept, so "after id" means "newer than"
  final String app; // whatsapp | gmail | outlook
  final String chat; // the chat's name; for email, the sender
  final String sender;
  final String text;
  final DateTime postedAt;
  final bool isGroup;
  final bool mentionsUser;
  final String? replyKey; // set while the notification can still be replied to

  const SavedMessage({
    required this.id,
    required this.app,
    required this.chat,
    required this.sender,
    required this.text,
    required this.postedAt,
    this.isGroup = false,
    this.mentionsUser = false,
    this.replyKey,
  });

  bool get isEmail => app == 'gmail' || app == 'outlook';

  /// One item of `newMessages`: `{id, app, chat, sender, text, postedAt, isGroup, mentionsUser, replyKey?}`,
  /// with `postedAt` in milliseconds since the epoch (or an ISO date).
  factory SavedMessage.fromMap(Map<Object?, Object?> m) {
    final at = m['postedAt'];
    return SavedMessage(
      id: (m['id'] as num).toInt(),
      app: '${m['app'] ?? ''}',
      chat: '${m['chat'] ?? ''}',
      sender: '${m['sender'] ?? ''}',
      text: '${m['text'] ?? ''}',
      postedAt: at is num ? DateTime.fromMillisecondsSinceEpoch(at.toInt()) : DateTime.tryParse('$at') ?? DateTime(2000),
      isGroup: m['isGroup'] == true,
      mentionsUser: m['mentionsUser'] == true,
      replyKey: m['replyKey'] == null || '${m['replyKey']}'.isEmpty ? null : '${m['replyKey']}',
    );
  }
}

/// What came of sending a reply: sent, or an error such as the notification having been cleared.
class ReplyOutcome {
  final bool sent;
  final String? error;
  const ReplyOutcome({this.sent = false, this.error});
}

/// Where saved messages come from, and how Chosen chats are changed.
abstract class MessageSource {
  /// Messages kept after [afterId], oldest first.
  Future<List<SavedMessage>> newMessages(int afterId);

  /// Names of chats and email senders seen in notifications (names only).
  Future<List<String>> chatsSeen();

  /// The people the user has a WhatsApp chat with, seen in notifications in the last 7 days: names only, no groups.
  Future<List<RecentPerson>> peopleSeen();

  Future<List<String>> chosenChats();
  Future<void> setChosenChats(List<String> chats);

  /// Deletes every saved message at once.
  Future<void> forgetMessages();

  /// Replies through the notification's reply action, while it still exists.
  Future<ReplyOutcome> sendReply(String replyKey, String text);

  /// The names the user goes by, for noticing when a Chosen group mentions them.
  Future<void> setUserNames(List<String> names);
}

/// [MessageSource] over the `karen/messages` channel to the Kotlin listener.
class ChannelMessageSource implements MessageSource {
  static const _channel = MethodChannel('karen/messages');

  @override
  Future<List<SavedMessage>> newMessages(int afterId) async {
    final list = await _channel.invokeListMethod<Object?>('newMessages', {'afterId': afterId}) ?? [];
    return [for (final m in list) if (m is Map) SavedMessage.fromMap(m)];
  }

  @override
  Future<List<String>> chatsSeen() async => [for (final c in await _channel.invokeListMethod<Object?>('chatsSeen') ?? []) '$c'];

  @override
  Future<List<RecentPerson>> peopleSeen() async => [
        for (final p in await _channel.invokeListMethod<Object?>('peopleSeen') ?? [])
          if (p case {'name': final String name, 'at': final num at})
            RecentPerson(name, DateTime.fromMillisecondsSinceEpoch(at.toInt())),
      ];

  @override
  Future<List<String>> chosenChats() async =>
      [for (final c in await _channel.invokeListMethod<Object?>('chosenChats') ?? []) '$c'];

  @override
  Future<void> setChosenChats(List<String> chats) => _channel.invokeMethod('setChosenChats', {'chats': chats});

  @override
  Future<void> forgetMessages() => _channel.invokeMethod('forgetMessages');

  @override
  Future<ReplyOutcome> sendReply(String replyKey, String text) async {
    final r = await _channel.invokeMapMethod<String, Object?>('sendReply', {'replyKey': replyKey, 'text': text}) ?? {};
    return ReplyOutcome(sent: r['sent'] == true, error: r['error'] == null ? null : '${r['error']}');
  }

  @override
  Future<void> setUserNames(List<String> names) => _channel.invokeMethod('setUserNames', {'names': names});
}
