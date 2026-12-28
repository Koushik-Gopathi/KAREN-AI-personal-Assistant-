import 'package:flutter/services.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';

import 'diag.dart';
import 'planner.dart' show count;
import 'store.dart';

/// Keeps Karen running until something the user asked for is done, even when they leave her app or swipe it away.
///
/// Hold it while she is on screen; it costs nothing until she leaves. Then a foreground service of its own runs
/// (StayOnService.kt), without the microphone, unless [BackgroundListening] has its service running anyway. After
/// the last [release] the service stops, and if her window is gone, her engine closes too.
class StayOn {
  static const channel = MethodChannel('karen/stay_on');
  static final _holds = <String>{};

  static bool get held => _holds.isNotEmpty;

  /// Her notification meanwhile.
  static String get title => '${Store.instance.wakeWord} is still working';

  /// [what] names the work, such as `turn`: each is held once, and released by the same name.
  static Future<void> hold(String what) async {
    if (!_holds.add(what) || _holds.length > 1) return;
    channel.setMethodCallHandler((call) async => Diag.error('${call.arguments}')); // only problems come back
    await _tell('hold', {'title': title, 'text': BackgroundListening.untilDone});
  }

  static Future<void> release(String what) async {
    if (!_holds.remove(what) || held) return;
    if (BackgroundListening.stopLater) await BackgroundListening.refresh();
    if (!held) await _tell('release');
  }

  static Future<void> _tell(String method, [Object? arguments]) async {
    try {
      await channel.invokeMethod(method, arguments);
    } catch (e) {
      if (e is! MissingPluginException) Diag.error('staying on: $e');
    }
  }
}

/// Keeps Karen alive while the app is in Recents or the screen is off, using an Android foreground service with
/// a notification: for background listening, where the microphone stays on, for her icon over other apps,
/// where it is only opened by a tap, and for a long-press while she is the Phone's assistant, until she is done.
/// Android lets a microphone service start only while Karen is on screen, or as the Phone's assistant.
class BackgroundListening {
  static bool _initialized = false;
  static const untilDone = 'Until she has answered you.';

  /// Set by the Assistant from a long-press until it is done with it.
  static bool forPress = false;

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
    final store = Store.instance;
    final before = store.backgroundListening;
    store.backgroundListening = on;
    if (!await refresh()) {
      store.backgroundListening = before;
      return false;
    }
    if (on && !await batteryUnrestricted) await askBatteryUnrestricted(); // or Android stops it after a while
    await store.save();
    return true;
  }

  /// Runs or stops the service to match what is turned on; false when Android didn't allow it.
  static Future<bool> refresh() async {
    final store = Store.instance;
    stopLater = false;
    if (!_wanted) {
      if (StayOn.held && await _running) {
        stopLater = true;
        await _update();
      } else {
        await stop();
      }
      return true;
    }
    try {
      if (await FlutterForegroundTask.isRunningService) {
        await _keepAlive(true);
        await _update();
        return true;
      }
      return await start(store.wakeWord);
    } catch (_) {
      return false;
    }
  }

  static bool get _wanted => Store.instance.backgroundListening || Store.instance.screenIcon || forPress;

  /// Turned off while Karen still works on something: her service goes on until then, because off screen Android
  /// wouldn't let another one start.
  static bool stopLater = false;

  static Future<bool> get _running async {
    try {
      return await FlutterForegroundTask.isRunningService;
    } catch (_) {
      return false;
    }
  }

  static Future<void> _update() {
    final store = Store.instance;
    return FlutterForegroundTask.updateService(
        notificationTitle: _title(store.wakeWord), notificationText: _text(store.wakeWord, store.planner.waiting().length));
  }

  static String _title(String name) => !_wanted
      ? StayOn.title
      : Store.instance.backgroundListening || !Store.instance.screenIcon
          ? '$name is listening'
          : '$name is on your screen';

  /// Must be called while the app is on screen (Android only allows starting a
  /// microphone service from the foreground).
  static Future<bool> start(String name) async {
    _init();
    // asking needs her window, which a long-press doesn't open
    if (!forPress && await FlutterForegroundTask.checkNotificationPermission() != NotificationPermission.granted) {
      await FlutterForegroundTask.requestNotificationPermission();
    }
    if (await FlutterForegroundTask.isRunningService) return _keepAlive(true).then((_) => true);
    final result = await FlutterForegroundTask.startService(
      serviceId: 7,
      serviceTypes: [ForegroundServiceTypes.microphone],
      notificationTitle: _title(name),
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

  static String _text(String name, int waiting) {
    final store = Store.instance;
    final what = store.backgroundListening
        ? 'Say "$name" any time. Turn this off in settings.'
        : store.screenIcon
            ? 'Tap the icon and ask. The mic is off until you do.'
            : untilDone;
    return '$what${waiting > 0 ? ' · ${count(waiting, 'thing')} waiting' : ''}';
  }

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
