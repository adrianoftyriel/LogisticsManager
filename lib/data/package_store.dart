import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../models/package.dart';
import 'json_file.dart';

/// The user's packages, persisted to disk, and the merge rule that keeps
/// devices converging when they sync.
class PackageStore extends ChangeNotifier {
  PackageStore(this._file, {int Function()? clock})
    : _now = clock ?? (() => DateTime.now().millisecondsSinceEpoch);

  final JsonFile _file;
  final int Function() _now;
  final Map<String, TrackedPackage> _byId = {};

  /// Every record including deletion tombstones; this is what gets synced.
  List<TrackedPackage> get all => _byId.values.toList();

  /// What the UI shows.
  List<TrackedPackage> get visible {
    final l = _byId.values.where((p) => !p.deleted).toList();
    l.sort((a, b) {
      if (a.status.isActive != b.status.isActive) {
        return a.status.isActive ? -1 : 1;
      }
      return b.updatedAt.compareTo(a.updatedAt);
    });
    return l;
  }

  TrackedPackage? byId(String id) {
    final p = _byId[id];
    return (p == null || p.deleted) ? null : p;
  }

  Future<void> load() async {
    final j = await _file.read();
    _byId.clear();
    for (final p in (j['packages'] as List? ?? const [])) {
      final pkg = TrackedPackage.fromJson(p as Map<String, dynamic>);
      _byId[pkg.id] = pkg;
    }
    notifyListeners();
  }

  /// Picks up changes another process wrote to disk (the Android background
  /// worker) without losing anything newer held in memory.
  Future<void> mergeFromDisk() async {
    final j = await _file.read();
    final fromDisk = [
      for (final p in (j['packages'] as List? ?? const []))
        TrackedPackage.fromJson(p as Map<String, dynamic>),
    ];
    await mergeRemote(fromDisk);
  }

  Future<void> _save() =>
      _file.write({'packages': _byId.values.map((p) => p.toJson()).toList()});

  /// Fingerprint of the whole data set. Two devices with equal revisions hold
  /// identical data, so beacons can announce it and skip pointless syncs.
  String get revision {
    final ids = _byId.keys.toList()..sort();
    final b = StringBuffer();
    for (final id in ids) {
      final p = _byId[id]!;
      b.write('$id:${p.updatedAt}:${p.deleted ? 1 : 0};');
    }
    return sha256.convert(b.toString().codeUnits).toString().substring(0, 16);
  }

  /// Adds (or revives) a package. Returns it.
  Future<TrackedPackage> add(
    String trackingNumber,
    Carrier carrier, {
    String label = '',
  }) async {
    final fresh = TrackedPackage.create(
      trackingNumber: trackingNumber,
      carrier: carrier,
      label: label,
      now: _now(),
    );
    final existing = _byId[fresh.id];
    final pkg = (existing == null || existing.deleted)
        ? fresh
        : existing.copyWith(
            carrier: carrier,
            label: label.isEmpty ? existing.label : label,
            updatedAt: _now(),
          );
    _byId[pkg.id] = pkg;
    notifyListeners();
    await _save();
    return pkg;
  }

  /// Replaces a package with an edited copy, stamping it as the newest version.
  Future<void> update(TrackedPackage p) async {
    // Stay strictly newer than whatever we hold even if the clock hasn't moved.
    final prev = _byId[p.id]?.updatedAt ?? 0;
    final stamp = _now() > prev ? _now() : prev + 1;
    _byId[p.id] = p.copyWith(updatedAt: stamp);
    notifyListeners();
    await _save();
  }

  Future<void> remove(String id) async {
    final p = _byId[id];
    if (p == null) return;
    await update(p.copyWith(deleted: true, events: const [], label: ''));
  }

  /// Last-write-wins merge of records from a peer. Returns how many changed here.
  Future<int> mergeRemote(Iterable<TrackedPackage> remote) async {
    var changed = 0;
    for (final r in remote) {
      final local = _byId[r.id];
      if (local == null || r.updatedAt > local.updatedAt) {
        _byId[r.id] = r;
        changed++;
      }
    }
    if (changed > 0) {
      notifyListeners();
      await _save();
    }
    return changed;
  }
}
