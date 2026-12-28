// Karen herself, whole and unchanged, with every service she calls answered by a small server on the computer
// (tool/scripted_services.py) instead of the real ones: no keys, no internet. The emulator reaches the computer as
// 10.0.2.2, over its real network, so Android's rules for apps in the background apply as on a phone.
// Used by tool/finish_after_leaving.sh. A test entry point: it is never part of the release app.
import 'dart:io';

import 'package:anvi/config.dart';
import 'package:anvi/main.dart' as karen;
import 'package:flutter/widgets.dart';

class _ToTheComputer extends HttpOverrides {
  static const _port = int.fromEnvironment('SERVICES_PORT', defaultValue: 8766);

  /// Every address goes to the server, unencrypted; it still gets the real host name in each request.
  @override
  HttpClient createHttpClient(SecurityContext? context) => super.createHttpClient(context)
    ..connectionFactory = (uri, proxyHost, proxyPort) => Socket.startConnect('10.0.2.2', _port);
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = _ToTheComputer();
  await (AnviConfig()
        ..groqKey = 'not-a-key'
        ..deepgramKey = 'not-a-key')
      .save();
  await karen.main();
}
