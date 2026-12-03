import 'dart:ui';

import 'package:flutter/widgets.dart';
import 'package:workmanager/workmanager.dart';

import 'app_state.dart';
import 'notify/notifier.dart';

const backgroundTaskName = 'lm-poll';

/// Entry point for Android's periodic background check. Runs in its own isolate
/// with no UI: load the data, look up undelivered packages, and let the watcher
/// notify about anything that changed.
@pragma('vm:entry-point')
void backgroundDispatcher() {
  Workmanager().executeTask((task, input) async {
    try {
      WidgetsFlutterBinding.ensureInitialized();
      DartPluginRegistrant.ensureInitialized();
      final core = await loadCore();
      if (!core.settings.notifyEnabled) return true;
      final notifier = await LocalNotifier.create();
      final watcher = StatusWatcher(core.store, core.settings, notifier);
      await core.tracking.refreshActive(
        maxAge: Duration(minutes: core.settings.pollMinutes) * 0.9,
      );
      watcher.dispose();
      return true;
    } catch (_) {
      return false;
    }
  });
}
