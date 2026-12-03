import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:workmanager/workmanager.dart';

import 'background.dart';
import 'data/json_file.dart';
import 'data/package_store.dart';
import 'data/settings.dart';
import 'data/tracking_service.dart';
import 'notify/notifier.dart';
import 'sync/sync_service.dart';
import 'update/updater.dart';

/// Version stamped in by CI via --dart-define (e.g. v0.1.1002-dev); "dev" for local builds.
const appVersion = String.fromEnvironment('APP_VERSION', defaultValue: 'dev');
const appChannel = String.fromEnvironment('APP_CHANNEL', defaultValue: 'dev');

/// Settings, package data and lookups. Shared by the app and the Android
/// background worker, which has no UI and must not start sync or timers.
Future<({AppSettings settings, PackageStore store, TrackingService tracking})>
loadCore() async {
  final dir = await getApplicationSupportDirectory();
  final settings = AppSettings(JsonFile(File('${dir.path}/settings.json')));
  final store = PackageStore(JsonFile(File('${dir.path}/packages.json')));
  await settings.load();
  await store.load();
  return (
    settings: settings,
    store: store,
    tracking: TrackingService(store, settings),
  );
}

/// Wires the pieces together and owns the periodic work.
class AppState with WidgetsBindingObserver {
  AppState._(this.settings, this.store, this.tracking, this.sync, this.updates);

  final AppSettings settings;
  final PackageStore store;
  final TrackingService tracking;
  final SyncService sync;
  final UpdateService updates;

  Notifier? notifier;
  StatusWatcher? _watcher;

  /// Set by the Windows shell so tapping a notification restores the window.
  VoidCallback? onNotificationTap;

  Timer? _pollTimer;
  int? _pollApplied;
  bool? _notifyApplied;

  static Future<AppState> create() async {
    final core = await loadCore();
    final app = AppState._(
      core.settings,
      core.store,
      core.tracking,
      SyncService(core.store, core.settings),
      UpdateService(currentTag: appVersion, channel: appChannel),
    );
    await app._start();
    return app;
  }

  Future<void> _start() async {
    try {
      notifier = await LocalNotifier.create(
        onTap: () => onNotificationTap?.call(),
      );
    } catch (_) {
      // Notifications are a nicety; never stop the app from starting over them.
    }
    if (notifier != null) _watcher = StatusWatcher(store, settings, notifier!);

    if (Platform.isAndroid) {
      await Workmanager().initialize(backgroundDispatcher);
      WidgetsBinding.instance.addObserver(this);
    }

    settings.addListener(_onSettings);
    await _onSettings();

    unawaited(tracking.refreshActive(maxAge: _pollAge));
    if (settings.autoCheckUpdates) unawaited(updates.check());
    Timer.periodic(const Duration(hours: 6), (_) {
      if (settings.autoCheckUpdates) updates.check();
    });
  }

  Duration get _pollAge => Duration(minutes: settings.pollMinutes) * 0.9;

  /// Applies whatever settings changed. Settings change often for unrelated
  /// reasons (typing an API key), so each piece only acts when its own inputs moved.
  Future<void> _onSettings() async {
    await sync.apply();

    if (settings.pollMinutes != _pollApplied) {
      _pollApplied = settings.pollMinutes;
      _pollTimer?.cancel();
      _pollTimer = Timer.periodic(Duration(minutes: settings.pollMinutes), (_) {
        tracking.refreshActive(maxAge: _pollAge);
      });
    }

    final notifyChanged = settings.notifyEnabled != _notifyApplied;
    _notifyApplied = settings.notifyEnabled;
    if (notifyChanged && settings.notifyEnabled) {
      final n = notifier;
      if (n is LocalNotifier) unawaited(n.requestPermission());
    }

    if (Platform.isAndroid) await _scheduleBackground();
  }

  /// Android only runs this app's code in the background through WorkManager,
  /// which never goes below 15 minutes and may delay runs to save battery.
  Future<void> _scheduleBackground() async {
    try {
      if (settings.notifyEnabled) {
        await Workmanager().registerPeriodicTask(
          backgroundTaskName,
          backgroundTaskName,
          frequency: Duration(minutes: max(15, settings.pollMinutes)),
          existingWorkPolicy: ExistingPeriodicWorkPolicy.update,
          constraints: Constraints(networkType: NetworkType.connected),
        );
      } else {
        await Workmanager().cancelByUniqueName(backgroundTaskName);
      }
    } catch (_) {}
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    // The background worker may have saved newer results; pick them up without
    // notifying a second time for changes it already announced.
    final w = _watcher;
    final load = store.mergeFromDisk;
    unawaited(
      (w == null ? load() : w.silently(load)).then(
        (_) => tracking.refreshActive(maxAge: _pollAge),
      ),
    );
  }
}
