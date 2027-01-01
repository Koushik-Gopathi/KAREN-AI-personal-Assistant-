import 'dart:async';
import 'dart:convert';
import 'dart:io' show IOException;
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';

import 'brain_routes.dart';
import 'chat_tools.dart';
import 'config.dart';
import 'diag.dart';
import 'store.dart';
import 'triage.dart' show privatePaidRoute, rupeesPerDollar;

/// Karen's eyes on the phone: one photo (camera or gallery), one question, one answer.
/// The photo is sent for this question and not kept anywhere. Whichever Brain is chosen it goes to Groq's picture model,
/// or else to paid Haiku with zero retention within the daily limit: never to a free OpenRouter model.
class PhoneVision {
  static const _prompt = 'You are the eyes of a voice assistant. Answer the question about the image in a few short, '
      'plain sentences that can be read aloud. Copy important text, numbers, amounts, dates and names exactly. If '
      "you can't see or read something clearly, say so instead of guessing.";

  /// True while the camera or gallery is on screen: Karen's app going to the background then is expected.
  static bool busy = false;

  static Future<Map<String, dynamic>> look(AnviConfig cfg, http.Client client, String question, String source) async {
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
    return ask(cfg, client, await photo.readAsBytes(), question);
  }

  /// Groq's only picture model for everyone (console.groq.com/docs/vision, 31 Dec 2026).
  static const _groq = BrainRoute('groq', 'qwen/qwen3.8-27b');
  static final _haiku = BrainRoute(privatePaidRoute.provider, privatePaidRoute.model);

  static const _reply = 700; // tokens
  static const _mostPhoto = 4784; // tokens, the most Haiku counts for one image

  /// What [image] shows, marked as private; or why nobody could look at it, in words for the user.
  static Future<Map<String, dynamic>> ask(AnviConfig cfg, http.Client client, Uint8List image, String question) async {
    final asked = question.trim().isEmpty ? 'What is in this image? Read out any important text.' : question;
    final triage = Store.instance.triage;
    final most = privatePaidRoute.cost(_mostPhoto + utf8.encode('$_prompt$asked').length ~/ 3, _reply);
    for (var attempt = 1;; attempt++) {
      final reasons = <String>[];
      String? advice;
      var dropped = true; // the connection, at every service
      var late = false;
      for (final route in [_groq, if (cfg.openrouterKey.isNotEmpty) _haiku]) {
        if (route.paid && !triage.canSpend(most, DateTime.now())) {
          reasons.add("I've reached today's one rupee limit for paid answers");
          continue;
        }
        if (cfg.keyFor(route.provider).isEmpty) {
          dropped = false;
          reasons.add('there is no ${route.service} key on this phone');
          advice ??= Trouble.key.advice(route.service);
          continue;
        }
        Trouble trouble;
        try {
          final answer = await _look(cfg, client, route, image, asked, most);
          if (answer.isNotEmpty) return {'answer': answer, ChatTools.privateResult: true};
          Diag.error('photo: $route, empty answer');
          trouble = Trouble.refused;
        } on RouteFailure catch (e) {
          Diag.error('photo: $route, ${e.trouble.name} (${e.status})');
          trouble = e.trouble;
        } on Exception catch (e) {
          Diag.error('photo: $route, ${e.runtimeType}');
          if (e is TimeoutException) late = true;
          trouble = e is TimeoutException || e is IOException || e is http.ClientException ? Trouble.unreachable : Trouble.down;
        }
        if (trouble != Trouble.unreachable) dropped = false;
        reasons.add(trouble == Trouble.refused ? "${route.service} couldn't take that photo" : trouble.at(route.service));
        advice ??= trouble == Trouble.refused ? 'Try with another photo.' : trouble.advice(route.service);
      }
      if (dropped && !late && attempt < 3) {
        await Future.delayed(Duration(seconds: attempt));
        continue;
      }
      return {
        'error': 'nobody could look at the photo; tell the user why, and never guess what is on it',
        'tell_user': "I couldn't look at the photo: ${dropped ? 'the internet is slow right now' : reasons.join(', and ')}. "
            '${dropped ? 'Please try again.' : advice}',
      };
    }
  }

  static Future<String> _look(AnviConfig cfg, http.Client client, BrainRoute route, Uint8List image, String question,
      double most) async {
    final mime = image.length > 4 && image[0] == 0x89 && image[1] == 0x50
        ? 'image/png'
        : image.length > 12 && image[8] == 0x57 && image[9] == 0x45
            ? 'image/webp'
            : 'image/jpeg';
    final triage = Store.instance.triage;
    var cost = 0.0; // rupees
    if (route.paid) triage.hold(most);
    try {
      final r = await client
          .post(Uri.parse(cfg.urlFor(route.provider)),
              headers: {
                'Authorization': 'Bearer ${cfg.keyFor(route.provider)}',
                'Content-Type': 'application/json',
                if (!route.onGroq) 'X-Title': 'Karen',
              },
              body: jsonEncode({
                'model': route.model,
                'max_tokens': _reply,
                ...route.settings(0.2),
                if (route.paid) 'usage': {'include': true}, // it says what the call cost
                if (!route.onGroq) 'provider': {'zdr': true, 'data_collection': 'deny'},
                'messages': [
                  {'role': 'system', 'content': _prompt},
                  {
                    'role': 'user',
                    'content': [
                      {'type': 'text', 'text': question},
                      {
                        'type': 'image_url',
                        'image_url': {'url': 'data:$mime;base64,${base64Encode(image)}'}
                      },
                    ],
                  },
                ],
              }))
          .timeout(const Duration(seconds: 60));
      final body = utf8.decode(r.bodyBytes);
      if (r.statusCode != 200) throw RouteFailure.of(r.statusCode, r.headers, body, DateTime.now());
      if (route.paid) cost = most;
      final data = jsonDecode(body) as Map;
      if (data['error'] != null) throw RouteFailure.inStream(data['error'], DateTime.now());
      if (route.paid) {
        if (data['usage'] case {'cost': final num dollars}) cost = dollars * rupeesPerDollar;
      }
      return '${data['choices']?[0]?['message']?['content'] ?? ''}'.trim();
    } finally {
      if (route.paid) {
        triage.settle(most, cost, DateTime.now());
        unawaited(Store.instance.save());
      }
    }
  }
}
