import 'dart:async';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'data/json_file.dart';
import 'data/package_store.dart';
import 'data/settings.dart';
import 'data/tracking_service.dart';
import 'sync/sync_service.dart';

/// Version stamped in by CI via --dart-define; "dev" for local builds.
const appVersion = String.fromEnvironment('APP_VERSION', defaultValue: 'dev');
const appChannel = String.fromEnvironment('APP_CHANNEL', defaultValue: 'dev');

/// Wires the pieces together and owns the periodic refresh.
class AppState {
  AppState._(this.settings, this.store, this.tracking, this.sync);

  final AppSettings settings;
  final PackageStore store;
  final TrackingService tracking;
  final SyncService sync;

  static Future<AppState> create() async {
    final dir = await getApplicationSupportDirectory();
    final settings = AppSettings(JsonFile(File('${dir.path}/settings.json')));
    final store = PackageStore(JsonFile(File('${dir.path}/packages.json')));
    await settings.load();
    await store.load();
    final tracking = TrackingService(store, settings);
    final sync = SyncService(store, settings);
    final app = AppState._(settings, store, tracking, sync);
    settings.addListener(() => unawaited(sync.apply()));
    await sync.apply();
    // Refresh on launch, then every 30 minutes while the app is open.
    unawaited(tracking.refreshActive());
    Timer.periodic(
      const Duration(minutes: 30),
      (_) => tracking.refreshActive(),
    );
    return app;
  }
}
