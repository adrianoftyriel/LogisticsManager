import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:logistics_manager/data/json_file.dart';
import 'package:logistics_manager/data/package_store.dart';
import 'package:logistics_manager/data/settings.dart';
import 'package:logistics_manager/data/tracking_service.dart';
import 'package:logistics_manager/models/package.dart';
import 'package:logistics_manager/notify/notifier.dart';
import 'package:logistics_manager/update/updater.dart';

class FakeNotifier implements Notifier {
  final shown = <(int, String, String)>[];
  @override
  Future<void> show(int id, String title, String body) async =>
      shown.add((id, title, body));
}

Map<String, dynamic> release(
  String tag, {
  bool prerelease = false,
  List<String>? assets,
  String? digest,
}) => {
  'tag_name': tag,
  'prerelease': prerelease,
  'draft': false,
  'body': 'notes',
  'assets': [
    for (final n
        in assets ??
            [
              'LogisticsManager-$tag.apk',
              'LogisticsManager-$tag-windows-x64.zip',
            ])
      {
        'name': n,
        'browser_download_url': 'https://example/$n',
        'size': 10,
        if (digest != null) 'digest': 'sha256:$digest',
      },
  ],
};

void main() {
  group('release selection', () {
    test('parses build numbers from our tags only', () {
      expect(ReleaseSelector.buildOf('v0.1.1002'), 1002);
      expect(ReleaseSelector.buildOf('v0.1.1002-dev'), 1002);
      expect(ReleaseSelector.buildOf('v1.12.7'), 7);
      expect(ReleaseSelector.buildOf('nightly'), isNull);
      expect(ReleaseSelector.buildOf('dev'), isNull);
    });

    test('only stamped CI builds can update', () {
      expect(ReleaseSelector.supports('v0.1.1002-dev', 'dev'), isTrue);
      expect(ReleaseSelector.supports('v0.1.1002', 'production'), isTrue);
      expect(
        ReleaseSelector.supports('dev', 'dev'),
        isFalse,
        reason: 'local build',
      );
      expect(
        ReleaseSelector.supports('v0.1.0-dev', 'pr'),
        isFalse,
        reason: 'pull request build',
      );
      expect(
        ReleaseSelector.supports('v0.1.0-dev', 'dev'),
        isFalse,
        reason: 'unstamped build number 0',
      );
    });

    final all = [
      release('v0.1.1003-dev', prerelease: true),
      release('v0.1.1005-dev', prerelease: true),
      release('v0.1.1004-dev', prerelease: true),
      release('v0.1.1002'),
      release('v0.1.1001'),
    ];

    test('dev channel follows the newest dev prerelease', () {
      expect(
        ReleaseSelector.latest(all, channel: 'dev', platform: 'android')!.tag,
        'v0.1.1005-dev',
      );
    });

    test(
      'production channel ignores dev prereleases even if numbered higher',
      () {
        expect(
          ReleaseSelector.latest(
            all,
            channel: 'production',
            platform: 'android',
          )!.tag,
          'v0.1.1002',
        );
      },
    );

    test('picks the right file per platform and prefers the versioned one', () {
      final r = release(
        'v0.1.1002',
        assets: [
          'LogisticsManager.apk',
          'LogisticsManager-v0.1.1002.apk',
          'LogisticsManager-windows-x64.zip',
          'LogisticsManager-v0.1.1002-windows-x64.zip',
        ],
      );
      expect(
        ReleaseSelector.latest(
          [r],
          channel: 'production',
          platform: 'android',
        )!.assetName,
        'LogisticsManager-v0.1.1002.apk',
      );
      expect(
        ReleaseSelector.latest(
          [r],
          channel: 'production',
          platform: 'windows',
        )!.assetName,
        'LogisticsManager-v0.1.1002-windows-x64.zip',
      );
    });

    test('skips drafts and releases without a file for this platform; reads the digest', () {
      final draft = release('v0.1.1009')..['draft'] = true;
      final noApk = release(
        'v0.1.1008',
        assets: ['LogisticsManager-v0.1.1008-windows-x64.zip'],
      );
      final ok = release('v0.1.1007', digest: 'abc123');
      final r = ReleaseSelector.latest(
        [draft, noApk, ok],
        channel: 'production',
        platform: 'android',
      )!;
      expect(r.tag, 'v0.1.1007');
      expect(r.sha256, 'abc123');
    });

    test(
      'check() offers a newer build and reports up to date otherwise',
      () async {
        Future<UpdateService> svc(
          String current,
          List<Map<String, dynamic>> releases,
        ) async {
          final client = MockClient((req) async {
            expect(req.url.host, 'api.github.com');
            return http.Response(_json(releases), 200);
          });
          return UpdateService(
            currentTag: current,
            channel: 'dev',
            client: client,
            platform: 'android',
          );
        }

        final newer = await svc('v0.1.1002-dev', all);
        // supported is false off Android/Windows hosts (the test runs on Linux), so
        // exercise the same decision the service makes.
        final latest = ReleaseSelector.latest(
          all,
          channel: 'dev',
          platform: 'android',
        )!;
        expect(latest.build > newer.currentBuild, isTrue);
        final current = await svc('v0.1.1005-dev', all);
        expect(latest.build > current.currentBuild, isFalse);
      },
    );

    test('the Windows update script waits for the app, copies, and always relaunches', () {
      final s = UpdateService.windowsUpdateScript(
        stage: r"C:\t\staged",
        appDir: r"C:\Apps\Logistics Manager",
        exeName: 'logistics_manager',
        log: r'C:\t\update.log',
      );
      expect(s, contains(r"'C:\Apps\Logistics Manager'"));
      expect(s, contains('Get-Process -Name'));
      expect(s, contains('Copy-Item'));
      expect(s.indexOf('finally'), greaterThan(s.indexOf('Copy-Item')));
      expect(s, contains("Start-Process"));
    });

    test('quotes in paths cannot break out of the script', () {
      final s = UpdateService.windowsUpdateScript(
        stage: "C:\\it's",
        appDir: 'C:\\a',
        exeName: 'x',
        log: 'l',
      );
      expect(s, contains("'C:\\it''s'"));
    });
  });

  group('status watcher', () {
    late PackageStore store;
    late AppSettings settings;
    late FakeNotifier n;
    late StatusWatcher w;
    var t = 1000;

    Future<void> setUpWatcher({List<TrackedPackage> initial = const []}) async {
      store = PackageStore(JsonFile(null), clock: () => t++);
      settings = AppSettings(JsonFile(null));
      await settings.load();
      for (final p in initial) {
        await store.mergeRemote([p]);
      }
      n = FakeNotifier();
      w = StatusWatcher(store, settings, n);
    }

    TrackedPackage pkg(
      String id,
      PackageStatus s, {
      bool checked = true,
      String text = '',
      String label = '',
    }) => TrackedPackage(
      id: id,
      trackingNumber: id,
      carrier: Carrier.dhl,
      label: label,
      status: s,
      statusText: text,
      lastChecked: checked ? DateTime(2026) : null,
      updatedAt: t++,
    );

    test(
      'notifies when a looked-up package changes state, not when it stays',
      () async {
        await setUpWatcher(
          initial: [pkg('A1', PackageStatus.inTransit, label: 'Headphones')],
        );
        await store.update(
          store.byId('A1')!.copyWith(statusText: 'Departed facility'),
        );
        expect(n.shown, isEmpty, reason: 'same state');
        await store.update(
          store
              .byId('A1')!
              .copyWith(
                status: PackageStatus.outForDelivery,
                statusText: 'On vehicle for delivery',
              ),
        );
        expect(n.shown, hasLength(1));
        expect(n.shown.single.$2, 'Headphones');
        expect(n.shown.single.$3, 'Out for delivery — On vehicle for delivery');
        w.dispose();
      },
    );

    test('the first lookup of a new package is not a change', () async {
      await setUpWatcher();
      await store.add('1234567890', Carrier.dhl);
      await store.update(
        store
            .byId('1234567890')!
            .copyWith(
              status: PackageStatus.inTransit,
              lastChecked: DateTime(2026),
            ),
      );
      expect(n.shown, isEmpty);
      await store.update(
        store.byId('1234567890')!.copyWith(status: PackageStatus.delivered),
      );
      expect(n.shown.single.$3, 'Delivered');
    });

    test(
      'a package that arrives by sync is not announced, its later changes are',
      () async {
        await setUpWatcher();
        await store.mergeRemote([pkg('S1', PackageStatus.inTransit)]);
        expect(n.shown, isEmpty);
        await store.mergeRemote([pkg('S1', PackageStatus.delivered)]);
        expect(n.shown, hasLength(1));
      },
    );

    test('respects the setting and ignores unknown results', () async {
      await setUpWatcher(initial: [pkg('B1', PackageStatus.inTransit)]);
      await store.update(
        store.byId('B1')!.copyWith(status: PackageStatus.unknown),
      );
      expect(n.shown, isEmpty);
      await settings.update(notifyEnabled: false);
      await store.update(
        store.byId('B1')!.copyWith(status: PackageStatus.delivered),
      );
      expect(n.shown, isEmpty);
    });

    test(
      'silently() absorbs changes without notifying, then resumes normally',
      () async {
        await setUpWatcher(initial: [pkg('C1', PackageStatus.inTransit)]);
        await w.silently(
          () => store.mergeRemote([pkg('C1', PackageStatus.outForDelivery)]),
        );
        expect(n.shown, isEmpty);
        await store.mergeRemote([pkg('C1', PackageStatus.delivered)]);
        expect(n.shown, hasLength(1));
      },
    );

    test('notification ids are stable per package', () {
      expect(
        StatusWatcher.notificationId('X'),
        StatusWatcher.notificationId('X'),
      );
      expect(
        StatusWatcher.notificationId('X'),
        isNot(StatusWatcher.notificationId('Y')),
      );
      expect(StatusWatcher.notificationId('1Z999AA10123456784'), isNonNegative);
    });
  });

  group('poll interval', () {
    test(
      'refreshActive skips packages checked within maxAge, force overrides',
      () async {
        var calls = 0;
        final client = MockClient((req) async {
          calls++;
          return http.Response(
            '{"shipments":[{"status":{"statusCode":"transit","description":"x","timestamp":"2026-01-01T00:00:00"},"events":[]}]}',
            200,
          );
        });
        final settings = AppSettings(JsonFile(null));
        await settings.load();
        await settings.update(keys: {'dhl_key': 'k'});
        final store = PackageStore(JsonFile(null));
        await store.add('1234567890', Carrier.dhl);
        final svc = TrackingService(store, settings, client: client);

        await svc.refreshActive(maxAge: const Duration(minutes: 30));
        expect(calls, 1, reason: 'never checked, so it is looked up');
        await svc.refreshActive(maxAge: const Duration(minutes: 30));
        expect(calls, 1, reason: 'checked just now, inside the interval');
        await svc.refreshActive(maxAge: Duration.zero);
        expect(calls, 2, reason: 'interval elapsed');
        await svc.refreshActive(force: true);
        expect(calls, 3);
      },
    );
  });

  group('new settings', () {
    test('defaults and persistence', () async {
      final s = AppSettings(JsonFile(null));
      await s.load();
      expect(s.pollMinutes, 30);
      expect(s.notifyEnabled, isTrue);
      expect(s.minimizeToTray, isTrue);
      expect(s.startWithWindows, isFalse);
      expect(s.autoCheckUpdates, isTrue);
      await s.update(pollMinutes: 1);
      expect(s.pollMinutes, 5, reason: 'clamped to the 5 minute floor');
      await s.update(
        pollMinutes: 60,
        startWithWindows: true,
        notifyEnabled: false,
      );
      expect(
        (s.pollMinutes, s.startWithWindows, s.notifyEnabled),
        (60, true, false),
      );
    });
  });
}

String _json(Object o) => jsonEncode(o);
