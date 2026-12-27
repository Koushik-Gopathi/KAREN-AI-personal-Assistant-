/// Greetings that ask for nothing: "hello", "hey Karen", "hi there".
library;

/// Whether [text] is only a greeting to Karen, called [name].
bool isBareGreeting(String text, String name) {
  final words = [for (final m in RegExp(r'[\p{L}\p{M}\p{N}]+', unicode: true).allMatches(text.toLowerCase())) m.group(0)!];
  final hers = {...name.toLowerCase().split(RegExp(r'\s+')), 'there'};
  return words.any(_greeting.hasMatch) &&
      words.every((w) => _greeting.hasMatch(w) || hers.contains(w) || RegExp(r'^[kc](?:a|e|ae|ai)r+(?:e|a|i|y)n+$').hasMatch(w));
}

final _greeting = RegExp(r'^(?:hey+|hello+|helo|hallo|hi+|hai|namaste|namaskaram|హలో|హాయ్|నమస్తే|నమస్కారం|हेलो|हैलो|हाय|नमस्ते)$');
