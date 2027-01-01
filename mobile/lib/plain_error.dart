import 'dart:async';
import 'dart:io' show IOException;

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import 'voice.dart' show AnviError;

/// [e] as the user sees or hears it: what is wrong and what to do, never a code or the text of an exception.
String plainError(Object e) => switch (e) {
      AnviError(:final message) => message,
      TimeoutException() || http.ClientException() || IOException() =>
        "I can't reach the internet right now. Please check the connection and try again.",
      _ => 'Something went wrong on my side. Please try again.',
    };

/// [e] for Diagnostics: what kind it was and its code, without addresses or words that may be the user's.
String errorDetail(Object e) {
  final text = switch (e) {
    AnviError(:final message, :final detail) => detail ?? message,
    PlatformException(:final code) => 'PlatformException ($code)',
    http.ClientException(:final message) => 'ClientException: $message',
    FormatException(:final message) => 'FormatException: $message',
    _ => '${e.runtimeType}: ${'$e'.split('\n').first}',
  };
  return text.length > 160 ? '${text.substring(0, 160)}…' : text;
}
