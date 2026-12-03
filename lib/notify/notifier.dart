import 'dart:io';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../data/package_store.dart';
import '../data/settings.dart';
import '../models/package.dart';

/// Shows a notification. Kept behind an interface so the change detection can be
/// tested without a platform.
abstract class Notifier {
  Future<void> show(int id, String title, String body);
}

class LocalNotifier implements Notifier {
  LocalNotifier._(this._plugin);
  final FlutterLocalNotificationsPlugin _plugin;

  /// [onTap] runs when a notification is tapped while the app is running
  /// (used on Windows to bring the window back from the tray).
  static Future<LocalNotifier> create({void Function()? onTap}) async {
    final plugin = FlutterLocalNotificationsPlugin();
    await plugin.initialize(
      settings: InitializationSettings(
        android: const AndroidInitializationSettings('@mipmap/ic_launcher'),
        windows: WindowsInitializationSettings(
          appName: 'Logistics Manager',
          appUserModelId: 'ca.wallacenet.LogisticsManager',
          guid: '6f1d3a4e-52b7-4c0e-9a55-3b2c9d8e7f10',
        ),
      ),
      onDidReceiveNotificationResponse: (_) => onTap?.call(),
    );
    return LocalNotifier._(plugin);
  }

  /// Android 13+ asks the user before an app may post notifications.
  Future<bool> requestPermission() async {
    if (!Platform.isAndroid) return true;
    final android = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    return (await android?.requestNotificationsPermission()) ?? true;
  }

  @override
  Future<void> show(int id, String title, String body) {
    return _plugin.show(
      id: id,
      title: title,
      body: body,
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails(
          'package_updates',
          'Package updates',
          channelDescription: 'When a package changes state, e.g. out for delivery or delivered',
          importance: Importance.high,
          priority: Priority.high,
        ),
        windows: WindowsNotificationDetails(),
      ),
    );
  }
}

/// Watches the package store and notifies when a package's state changes,
/// whether the change came from this device's own lookup, the Android
/// background check, or a sync from another device.
class StatusWatcher {
  StatusWatcher(this.store, this.settings, this.notifier) {
    for (final p in store.visible) {
      _last[p.id] = _Seen(p.status, p.lastChecked != null);
    }
    store.addListener(_check);
  }

  final PackageStore store;
  final AppSettings settings;
  final Notifier notifier;
  final Map<String, _Seen> _last = {};
  bool _muted = false;

  /// Runs [action] (a merge of data that was already notified about elsewhere,
  /// e.g. results the Android background check saved to disk) without
  /// notifying for the changes it brings in.
  Future<void> silently(Future<void> Function() action) async {
    _muted = true;
    try {
      await action();
    } finally {
      _muted = false;
      _check();
    }
  }

  void dispose() => store.removeListener(_check);

  void _check() {
    final current = {for (final p in store.visible) p.id: p};
    _last.removeWhere((id, _) => !current.containsKey(id));
    for (final p in current.values) {
      final prev = _last[p.id];
      final now = _Seen(p.status, p.lastChecked != null);
      _last[p.id] = now;
      // Not notified: a package we have only just heard of, one that had never
      // been looked up (its first real status is not a "change"), no change, or
      // a lookup that came back unknown.
      if (_muted ||
          prev == null ||
          !prev.checked ||
          prev.status == now.status ||
          now.status == PackageStatus.unknown) {
        continue;
      }
      if (settings.notifyEnabled) {
        notifier.show(notificationId(p.id), p.title, describe(p));
      }
    }
  }

  static String describe(TrackedPackage p) {
    final detail = p.statusText;
    if (detail.isEmpty ||
        detail.toLowerCase() == p.status.label.toLowerCase()) {
      return p.status.label;
    }
    return '${p.status.label} — $detail';
  }

  /// Stable per package, so a newer update replaces the older notification.
  static int notificationId(String packageId) {
    var h = 0;
    for (final c in packageId.codeUnits) {
      h = (h * 31 + c) & 0x7fffffff;
    }
    return h;
  }
}

class _Seen {
  _Seen(this.status, this.checked);
  final PackageStatus status;
  final bool checked;
}
