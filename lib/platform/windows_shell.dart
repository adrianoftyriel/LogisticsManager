import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

import '../app_state.dart';

/// Windows-only integration: a system tray icon, hiding the window to the tray
/// instead of closing, and starting with Windows.
class WindowsShell with TrayListener, WindowListener {
  WindowsShell._(this.app);
  final AppState app;

  static const _runKey = r'HKCU\Software\Microsoft\Windows\CurrentVersion\Run';
  static String get _runValue =>
      appChannel == 'production' ? 'LogisticsManager' : 'LogisticsManagerDev';

  /// [startHidden] is true when Windows launched us at sign-in (`--minimized`).
  static Future<WindowsShell> start(
    AppState app, {
    required bool startHidden,
  }) async {
    final shell = WindowsShell._(app);
    await windowManager.ensureInitialized();
    await windowManager.setPreventClose(true);
    windowManager.addListener(shell);
    await windowManager.waitUntilReadyToShow(
      const WindowOptions(
        title: 'Logistics Manager',
        size: Size(520, 780),
        minimumSize: Size(380, 500),
        center: true,
      ),
      () async {
        // The runner no longer shows the window by itself, so a start-with-Windows
        // launch stays hidden in the tray until opened.
        if (!startHidden) await shell.show();
      },
    );

    trayManager.addListener(shell);
    await trayManager.setIcon('assets/tray_icon.ico');
    await trayManager.setToolTip('Logistics Manager');
    await trayManager.setContextMenu(
      Menu(
        items: [
          MenuItem(key: 'open', label: 'Open Logistics Manager'),
          MenuItem(key: 'refresh', label: 'Check packages now'),
          MenuItem.separator(),
          MenuItem(key: 'quit', label: 'Quit'),
        ],
      ),
    );

    app.onNotificationTap = shell.show;
    app.settings.addListener(shell._syncAutostart);
    await shell._syncAutostart();
    return shell;
  }

  Future<void> show() async {
    await windowManager.show();
    await windowManager.restore();
    await windowManager.focus();
  }

  Future<void> quit() async {
    await trayManager.destroy();
    await windowManager.setPreventClose(false);
    await windowManager.destroy();
    exit(0);
  }

  // ---- window events ----

  @override
  void onWindowClose() {
    if (app.settings.minimizeToTray) {
      windowManager.hide();
    } else {
      quit();
    }
  }

  @override
  void onWindowMinimize() {
    if (app.settings.minimizeToTray) windowManager.hide();
  }

  // ---- tray events ----

  @override
  void onTrayIconMouseDown() => show();

  @override
  void onTrayIconRightMouseDown() => trayManager.popUpContextMenu();

  @override
  void onTrayMenuItemClick(MenuItem menuItem) {
    switch (menuItem.key) {
      case 'open':
        show();
      case 'refresh':
        app.tracking.refreshActive(force: true);
      case 'quit':
        quit();
    }
  }

  // ---- start with Windows ----

  bool? _autostartApplied;

  /// Writes or removes the per-user Run registry entry (no admin rights needed).
  /// Also rewrites it on every launch so it follows the app if it was moved or updated.
  Future<void> _syncAutostart() async {
    final want = app.settings.startWithWindows;
    if (want == _autostartApplied) return;
    _autostartApplied = want;
    try {
      if (want) {
        await Process.run('reg', [
          'add',
          _runKey,
          '/v',
          _runValue,
          '/t',
          'REG_SZ',
          '/d',
          '"${Platform.resolvedExecutable}" --minimized',
          '/f',
        ]);
      } else {
        await Process.run('reg', ['delete', _runKey, '/v', _runValue, '/f']);
      }
    } catch (e) {
      debugPrint('Could not update start-with-Windows: $e');
    }
  }
}
