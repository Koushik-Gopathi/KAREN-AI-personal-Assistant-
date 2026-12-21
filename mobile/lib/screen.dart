/// Karen over other apps (see GLOSSARY.md): her icon, and the text on the screen for a Screen question.
///
/// The Android side is the `karen/screen` channel (ScreenChannel.kt). Tests use fakes of [ScreenReader] and
/// [KarenIcon].
library;

import 'package:flutter/services.dart';

/// What is on the screen: the cleaned text, or why there is none.
class ScreenText {
  final String text;

  /// The screen had more text than this.
  final bool cut;

  /// Why there is no text: `off` (not allowed), `private` (a bank or password app), `empty`, or `locked` (Karen never
  /// reads the screen from the lock screen).
  final String? problem;
  const ScreenText(this.text, {this.cut = false}) : problem = null;
  const ScreenText.none(String this.problem)
      : text = '',
        cut = false;
}

abstract class ScreenReader {
  /// The text on the screen right now.
  Future<ScreenText> read();
}

/// What the phone and the user allow.
typedef ScreenAccess = ({bool supported, bool overlay, bool reading});

/// Karen's icon on top of other apps.
abstract class KarenIcon {
  /// `tapped`, `readyTapped` (on "Response is ready"), `removed`, or `pressed`: the assistant gesture, such as a
  /// long-press, while Karen is the Phone's assistant. It goes through the same flow as a tap.
  set onEvent(void Function(String event) handler);

  /// False when Android doesn't allow it.
  Future<bool> show();
  Future<void> hide();

  /// [mode] is waiting, listening, thinking or speaking; [ready] shows "Response is ready" above the icon.
  Future<void> state(String mode, {required bool ready});

  /// In a phone or video call, where Karen must not speak.
  Future<bool> inCall();

  Future<ScreenAccess> access();

  /// Opens a settings page: `overlay`, `reading`, or `app` for "Allow restricted settings".
  Future<bool> openSettings(String page);

  /// Karen is done with a long-press: Android's part of it is closed, and the screen text it brought forgotten.
  Future<void> pressEnded();
}

class AndroidScreen implements ScreenReader, KarenIcon {
  static const _channel = MethodChannel('karen/screen');
  static final instance = AndroidScreen._();
  AndroidScreen._();

  @override
  set onEvent(void Function(String event) handler) => _channel.setMethodCallHandler((call) async {
        if (call.method == 'icon') handler('${call.arguments}');
      });

  @override
  Future<ScreenText> read() async {
    try {
      final r = await _channel.invokeMapMethod<String, Object?>('read') ?? {};
      if (r['problem'] != null) return ScreenText.none('${r['problem']}');
      return ScreenText('${r['text'] ?? ''}', cut: r['cut'] == true);
    } on Exception {
      return const ScreenText.none('off');
    }
  }

  @override
  Future<bool> show() => _yes('show');
  @override
  Future<bool> inCall() => _yes('inCall');
  @override
  Future<bool> openSettings(String page) => _yes('openSettings', page);

  static Future<bool> _yes(String method, [Object? arguments]) async {
    try {
      return await _channel.invokeMethod<bool>(method, arguments) == true;
    } on Exception {
      return false;
    }
  }

  @override
  Future<void> hide() => _yes('hide');
  @override
  Future<void> pressEnded() => _yes('pressEnded');
  @override
  Future<void> state(String mode, {required bool ready}) => _yes('state', {'mode': mode, 'ready': ready});

  @override
  Future<ScreenAccess> access() async {
    try {
      final r = await _channel.invokeMapMethod<String, Object?>('status') ?? {};
      return (supported: r['supported'] == true, overlay: r['overlay'] == true, reading: r['reading'] == true);
    } on Exception {
      return (supported: false, overlay: false, reading: false);
    }
  }
}
