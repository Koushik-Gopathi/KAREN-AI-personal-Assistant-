import 'package:flutter/services.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';

import 'planner.dart' show count;
import 'store.dart';

/// Keeps Karen's microphone alive while the app is in Recents or the screen is off,
/// using an Android foreground service (shows a "Karen is listening" notification).
class BackgroundListening {
  static bool _initialized = false;

  static void _init() {
    if (_initialized) return;
    _initialized = true;
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'karen_listening',
        channelName: 'Karen listening',
        channelDescription: 'Shown while Karen listens for her name in the background',
      ),
      iosNotificationOptions: const IOSNotificationOptions(showNotification: false),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.nothing(),
        // Needed with the screen off: the open mic keeps the phone awake by itself, but it is closed while
        // Karen fetches and speaks a reply.
        allowWakeLock: true,
        allowWifiLock: false, // it only made Wi-Fi faster, at the cost of never letting it rest
      ),
    );
  }

  /// Turns background listening on or off and saves the choice; false when Android didn't allow it.
  static Future<bool> set(bool on) async {
    if (on) {
      if (!await start(Store.instance.wakeWord)) return false;
      if (!await batteryUnrestricted) await askBatteryUnrestricted(); // or Android stops it after a while
    } else {
      await stop();
    }
    Store.instance.backgroundListening = on;
    await Store.instance.save();
    return true;
  }

  /// Must be called while the app is on screen (Android only allows starting a
  /// microphone service from the foreground).
  static Future<bool> start(String name) async {
    _init();
    if (await FlutterForegroundTask.checkNotificationPermission() != NotificationPermission.granted) {
      await FlutterForegroundTask.requestNotificationPermission();
    }
    if (await FlutterForegroundTask.isRunningService) return _keepAlive(true).then((_) => true);
    final result = await FlutterForegroundTask.startService(
      serviceId: 7,
      serviceTypes: [ForegroundServiceTypes.microphone],
      notificationTitle: '$name is listening',
      notificationText: _text(name, Store.instance.planner.waiting().length),
      notificationInitialRoute: '/',
    );
    final ok = result is ServiceRequestSuccess;
    await _keepAlive(ok);
    return ok;
  }

  /// The silent hint for Offers: the count goes into the text of the listening notification only.
  static Future<void> showWaiting(int count) async {
    try {
      if (!await FlutterForegroundTask.isRunningService) return;
      await FlutterForegroundTask.updateService(notificationText: _text(Store.instance.wakeWord, count));
    } catch (_) {}
  }

  static String _text(String name, int waiting) =>
      'Say "$name" any time. Turn this off in settings.${waiting > 0 ? ' · ${count(waiting, 'thing')} waiting' : ''}';

  static Future<void> stop() async {
    _init();
    await _keepAlive(false);
    if (await FlutterForegroundTask.isRunningService) await FlutterForegroundTask.stopService();
  }

  /// Keep Karen's engine running when the app is swiped away (see MainActivity).
  static Future<void> _keepAlive(bool on) async {
    try {
      await const MethodChannel('karen/share').invokeMethod('keepAlive', on);
    } catch (_) {}
  }

  static Future<bool> get batteryUnrestricted => FlutterForegroundTask.isIgnoringBatteryOptimizations;
  static Future<bool> askBatteryUnrestricted() => FlutterForegroundTask.requestIgnoreBatteryOptimization();
}
