import 'dart:async';
import 'dart:convert';
import 'dart:io' show SocketException;
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';

import 'config.dart';
import 'store.dart';
import 'triage.dart' show rupeesPerDollar;

/// Karen's eyes on the phone: one photo (camera or gallery), one question, one answer.
/// The photo is sent to the vision model for this question and not kept anywhere.
class PhoneVision {
  static const _prompt = 'You are the eyes of a voice assistant. Answer the question about the image in a few short, '
      'plain sentences that can be read aloud. Copy important text, numbers, amounts, dates and names exactly. If '
      "you can't see or read something clearly, say so instead of guessing.";

  /// True while the camera or gallery is on screen: Karen's app going to the background then is expected.
  static bool busy = false;

  static Future<Map<String, dynamic>> look(AnviConfig cfg, http.Client client, String question, String source,
      {bool private = false}) async {
    final fromGallery = source == 'gallery';
    if (!fromGallery && !(await Permission.camera.request()).isGranted) {
      return {'error': 'camera permission is not allowed; allow it in the app settings'};
    }
    XFile? photo;
    busy = true;
    try {
      photo = await ImagePicker().pickImage(
        source: fromGallery ? ImageSource.gallery : ImageSource.camera,
        maxWidth: 1600,
        maxHeight: 1600,
        imageQuality: 82,
      );
    } finally {
      // the app's "resumed" event can arrive just after the picker returns
      Future.delayed(const Duration(seconds: 2), () => busy = false);
    }
    if (photo == null) return {'cancelled': 'the user closed the camera without choosing a photo'};
    return ask(cfg, client, await photo.readAsBytes(), question, private: private);
  }

  /// In a [private] Chat the question may repeat words from messages, so it goes to Groq whichever Brain is chosen.
  static Future<Map<String, dynamic>> ask(AnviConfig cfg, http.Client client, Uint8List image, String question,
      {bool private = false}) async {
    final (url, key, model) = private
        ? (cfg.urlFor('groq'), cfg.keyFor('groq'), '${AnviConfig.brains['groq']!['vision']}')
        : (cfg.brainUrl, cfg.brainKey, cfg.visionModel);
    final paid = url != cfg.urlFor('groq') && !model.endsWith(':free'); // only when the user chose the paid Brain
    final mime = image.length > 4 && image[0] == 0x89 && image[1] == 0x50
        ? 'image/png'
        : image.length > 12 && image[8] == 0x57 && image[9] == 0x45
            ? 'image/webp'
            : 'image/jpeg';
    final body = jsonEncode({
      'model': model,
      'max_tokens': 700,
      'temperature': 0.2,
      if (paid) 'usage': {'include': true},
      'messages': [
        {'role': 'system', 'content': _prompt},
        {
          'role': 'user',
          'content': [
            {'type': 'text', 'text': question.trim().isEmpty ? 'What is in this image? Read out any important text.' : question},
            {
              'type': 'image_url',
              'image_url': {'url': 'data:$mime;base64,${base64Encode(image)}'}
            },
          ],
        },
      ],
    });
    for (var attempt = 1;; attempt++) {
      try {
        final r = await client
            .post(Uri.parse(url),
                headers: {
                  'Authorization': 'Bearer $key',
                  'Content-Type': 'application/json',
                  'X-Title': 'Karen',
                },
                body: body)
            .timeout(const Duration(seconds: 90));
        final data = jsonDecode(utf8.decode(r.bodyBytes));
        if (r.statusCode != 200) {
          return {'error': 'vision model failed (${r.statusCode}): ${data['error']?['message'] ?? ''}'};
        }
        if (paid && data['usage'] is Map && data['usage']['cost'] is num) {
          Store.instance.triage.choseToSpend(data['usage']['cost'] * rupeesPerDollar, DateTime.now());
          unawaited(Store.instance.save());
        }
        final answer = '${data['choices'][0]['message']['content'] ?? ''}'.trim();
        return answer.isEmpty ? {'error': 'the vision model returned nothing'} : {'answer': answer};
      } on Exception catch (e) {
        final network = e is TimeoutException || e is SocketException || e is http.ClientException;
        if (!network || attempt >= 3) {
          return {'error': network ? 'The internet is slow right now; the photo could not be sent.' : '$e'};
        }
        await Future.delayed(Duration(seconds: attempt));
      }
    }
  }
}
