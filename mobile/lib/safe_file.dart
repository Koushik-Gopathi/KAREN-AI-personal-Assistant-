import 'dart:convert';
import 'dart:io';

import 'diag.dart';

/// Reads a saved list one entry at a time: an entry that can't be read goes to [onBad], and the others stay.
List<T> readEach<T>(Object? saved, T Function(Map entry) read, [void Function()? onBad]) {
  final good = <T>[];
  if (saved is! List?) onBad?.call();
  for (final entry in saved is List ? saved : const []) {
    try {
      good.add(read(entry as Map));
    } catch (_) {
      onBad?.call();
    }
  }
  return good;
}

/// A JSON file that survives a crash and damage. It is replaced whole, with a second copy written beside it. When
/// it can't be read, it is set aside and the copy is used. Writes and reads of one file must not overlap.
class SafeFile {
  final File _file;
  SafeFile(String path) : _file = File(path);

  File get _copy => File('${_file.path}.bak');
  final _damaged = <File>{}; // couldn't be read, and still has to be moved out of the way

  bool _keepOriginal = false;

  /// Some of the file couldn't be read: before it is next written, what is in it now is kept beside it.
  void keepOriginal() => _keepOriginal = true;

  /// What [parse] makes of the file, or of its copy when the file is damaged or gone; null when neither can be read.
  Future<T?> read<T extends Object>(T Function(Object? json) parse) async {
    final (value, _) = await _parsed(_file, parse);
    if (value != null) return value;
    final (saved, words) = await _parsed(_copy, parse);
    if (saved == null) return null;
    Diag.error('saved data: the copy of ${_name(_file)} was used');
    try {
      await _setAside();
      await replace(_file, words);
    } catch (_) {
      // no room to repair it now: the next save does
    }
    return saved;
  }

  Future<(T?, String)> _parsed<T extends Object>(File file, T Function(Object? json) parse) async {
    if (!await file.exists()) return (null, '');
    try {
      final words = await file.readAsString();
      return (parse(jsonDecode(words)), words);
    } catch (_) {
      Diag.error('saved data: ${_name(file)} was damaged');
      _damaged.add(file);
      try {
        await _setAside();
      } catch (_) {
        // tried again before anything is written
      }
      return (null, '');
    }
  }

  /// Throws when it couldn't be saved; what was saved before is then still there.
  Future<void> write(String words) async {
    await _setAside();
    await replace(_file, words);
    try {
      await replace(_copy, words);
    } catch (e) {
      Diag.error('saved data: no copy of ${_name(_file)}: $e'); // the file itself is saved
    }
  }

  Future<void> _setAside() async {
    for (final file in _damaged.toList()) {
      if (await file.exists()) await file.rename((await _freeName()).path);
      _damaged.remove(file);
    }
    if (_keepOriginal && await _file.exists()) await _file.copy((await _freeName()).path);
    _keepOriginal = false;
  }

  Future<File> _freeName() async {
    var at = DateTime.now().millisecondsSinceEpoch;
    while (await File('${_file.path}.damaged-$at').exists()) {
      at++;
    }
    return File('${_file.path}.damaged-$at');
  }

  /// Deletes what was set aside: it may hold words the user wants gone.
  Future<void> forgetDamaged() async {
    await for (final file in _file.parent.list()) {
      if (file is File && _name(file).startsWith('${_name(_file)}.damaged-')) await file.delete();
    }
  }

  /// Deletes it for good, with its copy and what was set aside.
  Future<void> delete() async {
    for (final file in [_copy, File('${_file.path}.tmp'), File('${_copy.path}.tmp'), _file]) {
      if (await file.exists()) await file.delete();
    }
    await forgetDamaged();
  }

  /// Writes [file] whole or not at all, without a copy.
  static Future<void> replace(File file, String words) async {
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(words, flush: true);
    await tmp.rename(file.path);
  }

  static String _name(File file) => file.uri.pathSegments.last;
}
