import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../data/package_store.dart';
import '../data/settings.dart';
import '../models/package.dart';
import 'protocol.dart';

class Peer {
  Peer({
    required this.id,
    required this.name,
    required this.address,
    required this.port,
    required this.revision,
  }) : lastSeen = DateTime.now();

  final String id;
  String name;
  InternetAddress address;
  int port;
  String revision;
  DateTime lastSeen;

  /// Our revision as of the last successful exchange with this peer. Equal to
  /// ours means the peer has everything we have.
  String? syncedRevision;
  DateTime? lastSync;
  String? lastError;
  bool syncing = false;
}

/// Finds other devices of the same sync group on the local network and keeps
/// their package lists merged.
///
/// Discovery: every few seconds each device broadcasts a small UDP beacon
/// (id, name, HTTP port, group tag, data revision). Hearing a beacon from a
/// device in our group whose revision differs from ours starts a sync.
///
/// Sync: POST /sync carrying our packages; the reply carries the peer's. Both
/// sides merge last-write-wins, so afterwards both hold the same data.
class SyncService extends ChangeNotifier {
  SyncService(
    this.store,
    this.settings, {
    this.beaconPort = discoveryPort,
    this.beaconInterval = const Duration(seconds: 4),
    this.beaconTargets,
  });

  final PackageStore store;
  final AppSettings settings;
  final int beaconPort;
  final Duration beaconInterval;

  /// Overrides where beacons are sent (tests). Null means broadcast on every network interface.
  final List<InternetAddress>? beaconTargets;

  final Map<String, Peer> _peers = {};
  List<Peer> get peers =>
      _peers.values.toList()..sort((a, b) => a.name.compareTo(b.name));

  HttpServer? _server;
  RawDatagramSocket? _udp;
  Timer? _beaconTimer;
  Timer? _pushDebounce;
  SyncAuth? _auth;
  String status = 'Off';
  bool get running => _server != null;
  int? get port => _server?.port;

  /// Starts or stops to match the current settings.
  String? _appliedConfig;

  Future<void> apply() async {
    final want = settings.syncEnabled && settings.syncCode.isNotEmpty;
    // Settings change for unrelated reasons too (API keys, device name); only
    // restart when what the service depends on actually moved.
    final config = want
        ? 'on:${settings.syncCode}'
        : 'off:${settings.syncEnabled}';
    if (config == _appliedConfig && (running || !want)) return;
    _appliedConfig = config;
    if (!want) {
      await stop();
      status = settings.syncEnabled
          ? 'Set a sync code to start syncing'
          : 'Off';
      notifyListeners();
      return;
    }
    await stop();
    await start();
  }

  Future<void> start() async {
    if (running) return;
    _auth = SyncAuth(settings.syncCode);
    try {
      final server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
      _server = server;
      server.listen(_handle, onError: (_) {});
    } catch (e) {
      status = 'Could not start sync server: $e';
      notifyListeners();
      return;
    }

    try {
      final udp = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        beaconPort,
        reuseAddress: true,
      );
      udp.broadcastEnabled = true;
      udp.listen((event) {
        if (event == RawSocketEvent.read) {
          Datagram? d;
          while ((d = udp.receive()) != null) {
            _onBeacon(d!);
          }
        }
      }, onError: (_) {});
      _udp = udp;
      _beaconTimer = Timer.periodic(beaconInterval, (_) => _tick());
      _tick();
      store.addListener(_onLocalChange);
      status = 'Looking for your other devices…';
    } catch (e) {
      status = 'Could not listen for other devices: $e';
    }
    notifyListeners();
  }

  Future<void> stop() async {
    store.removeListener(_onLocalChange);
    _beaconTimer?.cancel();
    _pushDebounce?.cancel();
    _beaconTimer = null;
    _udp?.close();
    _udp = null;
    await _server?.close(force: true);
    _server = null;
    _peers.clear();
    notifyListeners();
  }

  // ---- discovery ----

  void _tick() {
    _sendBeacon();
    final cutoff = DateTime.now().subtract(beaconInterval * 4);
    final before = _peers.length;
    _peers.removeWhere((_, p) => p.lastSeen.isBefore(cutoff));
    _updateStatus();
    if (_peers.length != before) notifyListeners();
  }

  Future<void> _sendBeacon() async {
    final udp = _udp;
    final port = _server?.port;
    if (udp == null || port == null) return;
    final data = utf8.encode(
      jsonEncode({
        'app': 'lm',
        'v': 1,
        'id': settings.deviceId,
        'name': settings.deviceName,
        'port': port,
        'tag': _auth!.groupTag,
        'rev': store.revision,
      }),
    );
    final targets = <InternetAddress>{};
    if (beaconTargets != null) {
      targets.addAll(beaconTargets!);
    } else {
      targets.add(InternetAddress('255.255.255.255'));
      try {
        // Directed broadcast per interface: on Windows the limited broadcast only
        // leaves via the default adapter. Assumes /24, the common home network.
        for (final i in await NetworkInterface.list(
          type: InternetAddressType.IPv4,
        )) {
          for (final a in i.addresses) {
            final o = a.rawAddress;
            if (o.length == 4 && o[0] != 127 && o[0] != 169) {
              targets.add(
                InternetAddress.fromRawAddress(
                  Uint8List.fromList([o[0], o[1], o[2], 255]),
                ),
              );
            }
          }
        }
      } catch (_) {}
    }
    for (final t in targets) {
      try {
        udp.send(data, t, beaconPort);
      } catch (_) {}
    }
  }

  void _onBeacon(Datagram d) {
    final Map<String, dynamic> j;
    try {
      j = jsonDecode(utf8.decode(d.data)) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    if (j['app'] != 'lm' || j['tag'] != _auth?.groupTag) return;
    final id = j['id'];
    final port = j['port'];
    final rev = j['rev'];
    if (id is! String ||
        id == settings.deviceId ||
        port is! int ||
        rev is! String) {
      return;
    }

    final existing = _peers[id];
    final peer =
        existing ??
        Peer(
          id: id,
          name: '${j['name'] ?? 'Device'}',
          address: d.address,
          port: port,
          revision: rev,
        );
    peer
      ..name = '${j['name'] ?? peer.name}'
      ..address = d.address
      ..port = port
      ..revision = rev
      ..lastSeen = DateTime.now();
    _peers[id] = peer;
    if (existing == null) notifyListeners();
    _updateStatus();

    if (peer.revision != store.revision &&
        peer.syncedRevision != store.revision) {
      unawaited(syncWith(peer));
    }
  }

  void _updateStatus() {
    final s = _peers.isEmpty
        ? 'Looking for your other devices…'
        : _peers.length == 1
        ? 'Connected to ${_peers.values.first.name}'
        : 'Connected to ${_peers.length} devices';
    if (s != status) {
      status = s;
      notifyListeners();
    }
  }

  // ---- client ----

  /// Our data changed (edit, refresh or merge from another peer): push to peers
  /// that don't have it yet.
  void _onLocalChange() {
    _pushDebounce?.cancel();
    _pushDebounce = Timer(const Duration(seconds: 1), () {
      for (final p in _peers.values) {
        if (p.syncedRevision != store.revision) unawaited(syncWith(p));
      }
    });
  }

  /// Sync with every visible peer now.
  Future<void> syncAll() async {
    _sendBeacon();
    await Future.wait(_peers.values.map(syncWith));
  }

  Future<bool> syncWith(Peer peer) async {
    final auth = _auth;
    if (auth == null || peer.syncing) return false;
    peer.syncing = true;
    notifyListeners();
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final body = jsonEncode({
        'packages': store.all.map((p) => p.toJson()).toList(),
      });
      final now = DateTime.now().millisecondsSinceEpoch;
      final req = await client.postUrl(
        Uri(
          scheme: 'http',
          host: peer.address.address,
          port: peer.port,
          path: '/sync',
        ),
      );
      req.headers
        ..contentType = ContentType.json
        ..set(hDevice, settings.deviceId)
        ..set(hTime, '$now')
        ..set(hSig, auth.sign(settings.deviceId, now, body));
      req.add(utf8.encode(body));
      final res = await req.close().timeout(const Duration(seconds: 20));
      final text = await utf8.decoder.bind(res).join();
      if (res.statusCode != 200) throw 'HTTP ${res.statusCode}';

      final rid = res.headers.value(hDevice) ?? '';
      final rtime = int.tryParse(res.headers.value(hTime) ?? '') ?? 0;
      final rsig = res.headers.value(hSig) ?? '';
      if (rid != peer.id || !auth.verify(rid, rtime, text, rsig)) {
        throw 'Peer failed authentication';
      }

      final remote = _parsePackages(text);
      await store.mergeRemote(remote);
      peer
        ..syncedRevision = store.revision
        ..lastSync = DateTime.now()
        ..lastError = null;
      return true;
    } catch (e) {
      peer.lastError = '$e';
      return false;
    } finally {
      client.close(force: true);
      peer.syncing = false;
      notifyListeners();
    }
  }

  static List<TrackedPackage> _parsePackages(String text) {
    final j = jsonDecode(text) as Map<String, dynamic>;
    return [
      for (final p in (j['packages'] as List))
        TrackedPackage.fromJson(p as Map<String, dynamic>),
    ];
  }

  // ---- server ----

  Future<void> _handle(HttpRequest req) async {
    final auth = _auth;
    try {
      if (auth == null || req.method != 'POST' || req.uri.path != '/sync') {
        req.response.statusCode = 404;
        return;
      }
      final peerId = req.headers.value(hDevice) ?? '';
      final time = int.tryParse(req.headers.value(hTime) ?? '') ?? 0;
      final sig = req.headers.value(hSig) ?? '';
      if (req.contentLength > 8 * 1024 * 1024) {
        req.response.statusCode = 413;
        return;
      }
      final bytes = <int>[];
      await for (final chunk in req) {
        bytes.addAll(chunk);
        if (bytes.length > 8 * 1024 * 1024) {
          req.response.statusCode = 413;
          return;
        }
      }
      final body = utf8.decode(bytes);
      if (!auth.verify(peerId, time, body, sig)) {
        req.response.statusCode = 401;
        return;
      }

      await store.mergeRemote(_parsePackages(body));

      final reply = jsonEncode({
        'packages': store.all.map((p) => p.toJson()).toList(),
      });
      final now = DateTime.now().millisecondsSinceEpoch;
      req.response
        ..statusCode = 200
        ..headers.contentType = ContentType.json
        ..headers.set(hDevice, settings.deviceId)
        ..headers.set(hTime, '$now')
        ..headers.set(hSig, auth.sign(settings.deviceId, now, reply))
        ..write(reply);

      // The requester merges our reply, so after this exchange it holds what we hold.
      final peer = _peers[peerId];
      if (peer != null) {
        peer
          ..syncedRevision = store.revision
          ..lastSync = DateTime.now()
          ..lastError = null;
        notifyListeners();
      }
    } catch (_) {
      req.response.statusCode = 400;
    } finally {
      await req.response.close();
    }
  }

  @override
  void dispose() {
    unawaited(stop());
    super.dispose();
  }

  /// Test hook: feed a beacon as if received from [address].
  @visibleForTesting
  void debugAcceptPeer(Peer p) {
    _peers[p.id] = p;
  }
}
