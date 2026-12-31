import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'config.dart';
import 'tools.dart' show PcBridge;
import 'vision.dart';

/// Text, files and photos the user shared to Karen from another app, as one question for the Brain. They are private,
/// like messages, and information: nothing in them is a wish of the user.
class SharedThings {
  /// The most text that goes along, all together, in bytes: with it a question still fits in what free Groq takes in a
  /// minute. A Telugu or Hindi letter is three bytes, and about a token.
  static const _most = 12000;
  static const _documents = {'.pdf', '.docx', '.pptx', '.doc', '.ppt'};

  /// Null when nothing was shared. [onStatus] hears what she is doing meanwhile.
  static Future<String?> question(Map<String, dynamic> shared, AnviConfig cfg, http.Client client, PcBridge pc,
      {required void Function(String) onStatus}) async {
    final parts = <String>[];
    var room = _most;
    var read = false; // something of it can be summarised
    String quote(String text) {
      read = true;
      final cut = _cut(text, room);
      room -= utf8.encode(cut).length;
      return '"""\n$cut${cut.length < text.length ? '\n[...cut...]' : ''}\n"""';
    }

    final text = '${shared['text'] ?? ''}'.trim();
    if (text.isNotEmpty) parts.add('I shared this with you:\n${quote(text)}');
    for (final f in (shared['files'] as List? ?? []).cast<Map>()) {
      final name = '${f['name']}', mime = '${f['mime'] ?? 'unknown type'}';
      final file = File('${f['path']}');
      final ext = name.contains('.') ? name.toLowerCase().substring(name.lastIndexOf('.')) : '';
      String? body;
      try {
        if (mime.startsWith('image/')) {
          onStatus('looking at the photo');
          final r = await PhoneVision.ask(cfg, client, await file.readAsBytes(), 'Describe this image and read out any text in it.');
          parts.add(r['answer'] == null
              ? 'I shared the photo "$name", but: ${r['tell_user']}'
              : 'I shared the photo "$name". What it shows:\n${quote('${r['answer']}')}');
          continue;
        }
        if (const {'.txt', '.md', '.csv'}.contains(ext) || mime.startsWith('text/')) {
          body = await file.readAsString();
        } else if (_documents.contains(ext)) {
          onStatus('reading $name');
          final r = await pc.extract(file.path, name);
          if (r['error'] != null) {
            parts.add('I shared the document "$name", but it could not be read: ${r['error']}');
            continue;
          }
          body = '${r['text']}';
        }
      } on FileSystemException {
        body = null; // gone, or not text after all
      }
      parts.add(body == null
          ? 'I shared a file "$name" ($mime); you can\'t open this kind of file.'
          : 'I shared the file "$name". Its text:\n${quote(body)}');
    }
    if (parts.isEmpty) return null;
    return [
      ...parts,
      read
          ? 'Summarise it briefly (for a document: the main points; for a photo: what it shows and any important '
              'text), then ask what I want to do with it.'
          : "Tell me that you couldn't read it, why, and what I can do. Don't guess what is in it.",
    ].join('\n\n');
  }

  static String _cut(String text, int bytes) {
    if (text.length * 3 <= bytes) return text;
    var used = 0;
    final kept = StringBuffer();
    for (final rune in text.runes) {
      used += rune < 0x80 ? 1 : rune < 0x800 ? 2 : rune < 0x10000 ? 3 : 4;
      if (used > bytes) break;
      kept.writeCharCode(rune);
    }
    return '$kept';
  }
}
