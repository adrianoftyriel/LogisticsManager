import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../carriers/canada_post.dart';
import '../carriers/dhl.dart';
import '../carriers/fedex.dart';
import '../carriers/tracker.dart';
import '../carriers/ups.dart';
import '../carriers/usps.dart';
import '../models/package.dart';
import 'package_store.dart';
import 'settings.dart';

/// Looks packages up with the right carrier and writes the answer to the store.
class TrackingService extends ChangeNotifier {
  TrackingService(
    this.store,
    this.settings, {
    this.client,
    this.minInterval = const Duration(minutes: 10),
  });

  final PackageStore store;
  final AppSettings settings;
  final http.Client? client;

  /// A package checked more recently than this (on any device, since the
  /// timestamp syncs) is not looked up again unless forced.
  final Duration minInterval;

  final Set<String> _busy = {};
  final Map<String, String> errors = {};

  bool isRefreshing(String id) => _busy.contains(id);
  bool get anyRefreshing => _busy.isNotEmpty;

  CarrierTracker? trackerFor(Carrier c) {
    final s = settings;
    switch (c) {
      case Carrier.ups:
        if (s.key('ups_id').isEmpty || s.key('ups_secret').isEmpty) return null;
        return UpsTracker(s.key('ups_id'), s.key('ups_secret'), client: client);
      case Carrier.fedex:
        if (s.key('fedex_id').isEmpty || s.key('fedex_secret').isEmpty) {
          return null;
        }
        return FedexTracker(
          s.key('fedex_id'),
          s.key('fedex_secret'),
          client: client,
        );
      case Carrier.usps:
        if (s.key('usps_id').isEmpty || s.key('usps_secret').isEmpty) {
          return null;
        }
        return UspsTracker(
          s.key('usps_id'),
          s.key('usps_secret'),
          client: client,
        );
      case Carrier.dhl:
        if (s.key('dhl_key').isEmpty) return null;
        return DhlTracker(s.key('dhl_key'), client: client);
      case Carrier.canadaPost:
        if (s.key('cp_key').isEmpty || s.key('cp_secret').isEmpty) return null;
        return CanadaPostTracker(
          s.key('cp_key'),
          s.key('cp_secret'),
          client: client,
        );
      case Carrier.unknown:
        return null;
    }
  }

  Future<void> refresh(String id, {bool force = true, Duration? maxAge}) async {
    final p = store.byId(id);
    if (p == null || _busy.contains(id)) return;
    if (!force &&
        p.lastChecked != null &&
        DateTime.now().difference(p.lastChecked!) < (maxAge ?? minInterval)) {
      return;
    }

    final tracker = trackerFor(p.carrier);
    if (tracker == null) {
      errors[id] = p.carrier == Carrier.unknown
          ? 'Pick the carrier for this package.'
          : MissingCredentials(p.carrier).message;
      notifyListeners();
      return;
    }

    _busy.add(id);
    errors.remove(id);
    notifyListeners();
    try {
      final r = await tracker.track(p.trackingNumber);
      final current = store.byId(id) ?? p;
      await store.update(
        current.copyWith(
          status: r.status,
          statusText: r.statusText,
          eta: r.eta,
          clearEta: r.eta == null,
          events: r.events,
          lastChecked: DateTime.now(),
        ),
      );
    } on NotFound catch (e) {
      // Common right after a label is created; not worth alarming anyone.
      errors[id] = e.message;
      final current = store.byId(id) ?? p;
      await store.update(current.copyWith(lastChecked: DateTime.now()));
    } on TrackingException catch (e) {
      errors[id] = e.message;
    } catch (e) {
      errors[id] = 'Could not reach ${p.carrier.label}. Check your connection.';
    } finally {
      _busy.remove(id);
      notifyListeners();
    }
  }

  /// Refreshes every undelivered package, a few at a time. Unless [force],
  /// packages checked within [maxAge] (default [minInterval]) are skipped; this
  /// is what stops two synced devices both polling the carrier for the same
  /// package.
  Future<void> refreshActive({bool force = false, Duration? maxAge}) async {
    final ids = store.visible
        .where((p) => p.status.isActive)
        .map((p) => p.id)
        .toList();
    final age = maxAge ?? minInterval;
    for (var i = 0; i < ids.length; i += 3) {
      await Future.wait(
        ids.skip(i).take(3).map((id) => refresh(id, force: force, maxAge: age)),
      );
    }
  }
}
