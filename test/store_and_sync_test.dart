import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:logistics_manager/data/json_file.dart';
import 'package:logistics_manager/data/package_store.dart';
import 'package:logistics_manager/data/settings.dart';
import 'package:logistics_manager/models/package.dart';
import 'package:logistics_manager/sync/protocol.dart';
import 'package:logistics_manager/sync/sync_service.dart';

PackageStore memStore([int Function()? clock]) =>
    PackageStore(JsonFile(null), clock: clock);

Future<AppSettings> settingsFor(String id, String name, String code) async {
  final s = AppSettings(JsonFile(null));
  await s.load();
  s.deviceId = id;
  await s.update(deviceName: name, syncCode: code);
  return s;
}

void main() {
  group('store', () {
    test('same tracking number added on two devices merges to one', () async {
      var t = 1000;
      final a = memStore(() => t++), b = memStore(() => t++);
      await a.add('1Z 999AA10123456784', Carrier.ups, label: 'Shoes');
      await b.add('1z999aa10123456784', Carrier.ups);
      await a.mergeRemote(b.all);
      await b.mergeRemote(a.all);
      expect(a.visible, hasLength(1));
      expect(a.revision, b.revision);
    });

    test('last write wins and deletion propagates', () async {
      var t = 1000;
      final a = memStore(() => t++), b = memStore(() => t++);
      final p = await a.add('1234567890', Carrier.dhl);
      await b.mergeRemote(a.all);
      await b.update(b.byId(p.id)!.copyWith(label: 'Newer'));
      await a.mergeRemote(b.all);
      expect(a.byId(p.id)!.label, 'Newer');

      await a.remove(p.id);
      await b.mergeRemote(a.all);
      expect(b.visible, isEmpty);
      // An older copy can't resurrect it.
      final stale = TrackedPackage.create(
        trackingNumber: '1234567890',
        carrier: Carrier.dhl,
        now: 1,
      );
      expect(await b.mergeRemote([stale]), 0);
      expect(b.visible, isEmpty);
    });

    test('persists to disk and survives a corrupt file', () async {
      final dir = await Directory.systemTemp.createTemp('lm_test');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/packages.json');
      final s1 = PackageStore(JsonFile(file));
      await s1.add('1234567890', Carrier.dhl, label: 'Saved');
      final s2 = PackageStore(JsonFile(file));
      await s2.load();
      expect(s2.visible.single.label, 'Saved');

      await file.writeAsString('{ not json');
      final s3 = PackageStore(JsonFile(file));
      await s3.load();
      expect(s3.visible, isEmpty);
    });
  });

  group('auth', () {
    test('signature verifies, tampering and wrong code fail', () {
      final a = SyncAuth('CODE-ONE');
      final sig = a.sign('dev', 1000, 'body');
      expect(a.verify('dev', 1000, 'body', sig, nowMs: 1000), isTrue);
      expect(a.verify('dev', 1000, 'body!', sig, nowMs: 1000), isFalse);
      expect(
        a.verify('dev', 1000, 'body', sig, nowMs: 1000 + 6 * 60 * 1000),
        isFalse,
        reason: 'stale',
      );
      expect(
        SyncAuth('CODE-TWO').verify('dev', 1000, 'body', sig, nowMs: 1000),
        isFalse,
      );
      expect(SyncAuth('CODE-ONE').groupTag, a.groupTag);
      expect(SyncAuth('CODE-TWO').groupTag, isNot(a.groupTag));
    });

    test('generated codes are formatted and normalise back', () {
      final c = AppSettings.generateCode();
      expect(c, matches(RegExp(r'^[A-Z2-9]{4}(-[A-Z2-9]{4}){3}$')));
      expect(AppSettings.normaliseCode(c), hasLength(16));
    });
  });

  group('sync over loopback', () {
    late SyncService a, b, evil;
    late PackageStore sa, sb, se;

    setUp(() async {
      sa = memStore();
      sb = memStore();
      se = memStore();
      // Distinct beacon ports so the test never touches the real one.
      a = SyncService(
        sa,
        await settingsFor('aaaa', 'Phone', 'SHAREDCODE'),
        beaconPort: 47391,
      );
      b = SyncService(
        sb,
        await settingsFor('bbbb', 'PC', 'SHAREDCODE'),
        beaconPort: 47392,
      );
      evil = SyncService(
        se,
        await settingsFor('eeee', 'Stranger', 'OTHERCODE'),
        beaconPort: 47393,
      );
      await a.start();
      await b.start();
      await evil.start();
    });
    tearDown(() async {
      await a.stop();
      await b.stop();
      await evil.stop();
    });

    Peer peerFor(SyncService s, String id, String name) => Peer(
      id: id,
      name: name,
      address: InternetAddress.loopbackIPv4,
      port: s.port!,
      revision: 'x',
    );

    test('devices with the same code converge both ways', () async {
      await sa.add('1234567890', Carrier.dhl, label: 'From phone');
      await sb.add('1Z999AA10123456784', Carrier.ups, label: 'From PC');

      final ok = await a.syncWith(peerFor(b, 'bbbb', 'PC'));
      expect(ok, isTrue);
      expect(sa.visible.map((p) => p.label).toSet(), {'From phone', 'From PC'});
      expect(sb.visible.map((p) => p.label).toSet(), {'From phone', 'From PC'});
      expect(sa.revision, sb.revision);
    });

    test(
      'a device with a different code is rejected and nothing leaks',
      () async {
        await sa.add('1234567890', Carrier.dhl, label: 'Private');
        final ok = await evil.syncWith(peerFor(a, 'aaaa', 'Phone'));
        expect(ok, isFalse);
        expect(se.visible, isEmpty);
        expect(sa.visible, hasLength(1));
      },
    );

    test('a reply from the wrong device id fails authentication', () async {
      final ok = await a.syncWith(peerFor(b, 'not-bbbb', 'Imposter'));
      expect(ok, isFalse);
    });
  });

  test(
    'beacon discovery finds a peer and syncs without any manual step',
    () async {
      final sa = memStore(), sb = memStore();
      const interval = Duration(milliseconds: 300);
      final a = SyncService(
        sa,
        await settingsFor('aaaa', 'Phone', 'DISCOVERCODE'),
        beaconPort: 47394,
        beaconInterval: interval,
        beaconTargets: [InternetAddress('127.255.255.255')],
      );
      final b = SyncService(
        sb,
        await settingsFor('bbbb', 'PC', 'DISCOVERCODE'),
        beaconPort: 47394,
        beaconInterval: interval,
        beaconTargets: [InternetAddress('127.255.255.255')],
      );
      await a.start();
      await b.start();
      addTearDown(() async {
        await a.stop();
        await b.stop();
      });
      await sa.add('1234567890', Carrier.dhl, label: 'Found me');

      for (var i = 0; i < 40 && sb.visible.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
      expect(sb.visible.map((p) => p.label), ['Found me']);
      for (var i = 0; i < 40 && !b.status.contains('Connected to Phone'); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
      expect(b.status, contains('Connected to Phone'));

      // A later edit on the other side flows back on its own.
      await sb.update(sb.visible.single.copyWith(label: 'Renamed on PC'));
      for (
        var i = 0;
        i < 40 && sa.visible.single.label != 'Renamed on PC';
        i++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
      expect(sa.visible.single.label, 'Renamed on PC');
    },
  );
}
