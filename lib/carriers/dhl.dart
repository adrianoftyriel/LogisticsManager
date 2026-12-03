import 'package:http/http.dart' as http;

import '../models/package.dart';
import 'http_util.dart';
import 'tracker.dart';

/// DHL Shipment Tracking - Unified API (developer.dhl.com). Plain API key.
class DhlTracker implements CarrierTracker {
  DhlTracker(this.apiKey, {http.Client? client})
    : _http = client ?? http.Client();

  final String apiKey;
  final http.Client _http;

  @override
  Carrier get carrier => Carrier.dhl;

  @override
  Future<TrackingResult> track(String trackingNumber) async {
    final r = await _http.get(
      Uri.https('api-eu.dhl.com', '/track/shipments', {
        'trackingNumber': trackingNumber,
      }),
      headers: {'DHL-API-Key': apiKey, 'Accept': 'application/json'},
    );
    if (r.statusCode == 404) throw NotFound();
    checkAuthStatus(r, 'DHL');
    return parseDhl(decodeJsonObject(r));
  }
}

TrackingResult parseDhl(Map<String, dynamic> j) {
  final shipments = j['shipments'];
  final s = (shipments is List && shipments.isNotEmpty)
      ? shipments.first as Map
      : null;
  if (s == null) throw NotFound();

  final events = <TrackingEvent>[];
  for (final e in (s['events'] as List? ?? const [])) {
    e as Map;
    final t = tryParseTime(e['timestamp']);
    if (t == null) continue;
    final addr = (e['location'] as Map?)?['address'] as Map?;
    events.add(
      TrackingEvent(
        time: t,
        description:
            (e['description'] as String?) ??
            (e['status'] as String?) ??
            'Update',
        location: joinLocation([
          addr?['addressLocality'] as String?,
          addr?['countryCode'] as String?,
        ]),
      ),
    );
  }

  final st = s['status'] as Map?;
  final text =
      (st?['description'] as String?) ?? (st?['status'] as String?) ?? '';
  final status = switch (st?['statusCode']) {
    'pre-transit' => PackageStatus.pending,
    'transit' =>
      text.toLowerCase().contains('out for delivery')
          ? PackageStatus.outForDelivery
          : PackageStatus.inTransit,
    'delivered' => PackageStatus.delivered,
    'failure' => PackageStatus.exception,
    _ => inferStatus(text),
  };

  return TrackingResult(
    status: status,
    statusText: text,
    eta: tryParseTime(s['estimatedTimeOfDelivery']),
    events: events,
  );
}
