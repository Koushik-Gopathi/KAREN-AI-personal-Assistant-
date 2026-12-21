import 'dart:async';
import 'dart:typed_data';

import 'package:anvi/voice.dart';

/// A phone speaker that logs what could be heard, and can let Karen down.
class FakeSpeaker implements Speaker {
  final log = <String>[];
  int refuse = 0; // clips Android won't start
  int taken = 0; // clips another app cuts short
  Object? voiceError;
  bool volumeIsZero = false;
  Completer<void>? hold; // clips keep playing until this completes
  bool holdSay = false; // the phone's own voice waits for it too

  @override
  Future<bool> play(Uint8List mp3) async {
    if (refuse > 0) {
      refuse--;
      throw AnviError('refused');
    }
    if (taken > 0) {
      taken--;
      return false;
    }
    log.add('play');
    await hold?.future;
    return true;
  }

  @override
  Future<void> say(String text) async {
    if (voiceError != null) throw voiceError!;
    log.add('say $text');
    if (holdSay) await hold?.future;
  }

  @override
  Future<void> stop() async {}
  @override
  void duck(bool on) {}
  @override
  Future<bool> get silenced async => volumeIsZero;
}
