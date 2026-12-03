import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/package.dart';
import 'http_util.dart';
import 'tracker.dart';

/// FedEx Track API (developer.fedex.com). OAuth2 client credentials.
class FedexTracker implements CarrierTracker {
  FedexTracker(this.clientId, this.clientSecret, {http.Client? client})
    : _http = client ?? http.Client();

  final String clientId;
  final String clientSecret;
  final http.Client _http;
  final _token = TokenCache();

  @override
  Carrier get carrier => Carrier.fedex;

  Future<String> _auth() => _token.get(() async {
    final r = await _http.post(
      Uri.parse('https://apis.fedex.com/oauth/token'),
      headers: {'Content-Type': 'application/x-www-form-urlencoded'},
      body: {
        'grant_type': 'client_credentials',
        'client_id': clientId,
        'client_secret': clientSecret,
      },
    );
    checkAuthStatus(r, 'FedEx');
    final j = decodeJsonObject(r);
    final t = j['access_token'];
    if (t is! String) {
      throw TrackingException('FedEx sign-in failed (HTTP ${r.statusCode}).');
    }
    return (t, (j['expires_in'] as num?)?.toInt() ?? 3600);
  });

  @override
  Future<TrackingResult> track(String trackingNumber) async {
    final r = await _http.post(
      Uri.parse('https://apis.fedex.com/track/v1/trackingnumbers'),
      headers: {
        'Authorization': 'Bearer ${await _auth()}',
        'Content-Type': 'application/json',
        'X-locale': 'en_US',
      },
      body: jsonEncode({
        'includeDetailedScans': true,
        'trackingInfo': [
          {
            'trackingNumberInfo': {'trackingNumber': trackingNumber},
          },
        ],
      }),
    );
    if (r.statusCode == 401) _token.clear();
    checkAuthStatus(r, 'FedEx');
    return parseFedex(decodeJsonObject(r));
  }
}

TrackingResult parseFedex(Map<String, dynamic> j) {
  final complete = (j['output'] as Map?)?['completeTrackResults'];
  final results = (complete is List && complete.isNotEmpty)
      ? (complete.first as Map)['trackResults']
      : null;
  final r = (results is List && results.isNotEmpty)
      ? results.first as Map
      : null;
  if (r == null) throw NotFound();
  final err = r['error'] as Map?;
  if (err != null) {
    if ('${err['code']}'.contains('NOTFOUND')) throw NotFound();
    throw TrackingException('FedEx: ${err['message'] ?? err['code']}');
  }

  final events = <TrackingEvent>[];
  for (final e in (r['scanEvents'] as List? ?? const [])) {
    e as Map;
    final t = tryParseTime(e['date']);
    if (t == null) continue;
    final loc = e['scanLocation'] as Map?;
    events.add(
      TrackingEvent(
        time: t,
        description: (e['eventDescription'] as String?) ?? 'Update',
        location: joinLocation([
          loc?['city'] as String?,
          loc?['stateOrProvinceCode'] as String?,
          loc?['countryCode'] as String?,
        ]),
      ),
    );
  }

  final latest = r['latestStatusDetail'] as Map?;
  final text =
      (latest?['statusByLocale'] as String?) ??
      (latest?['description'] as String?) ??
      '';
  // derivedCode: IN initiated, PU picked up, IT in transit, OD out for delivery,
  // DL delivered, DE delivery exception, SE shipment exception, CA cancelled, HL hold.
  final status = switch (latest?['derivedCode']) {
    'IN' || 'OC' => PackageStatus.pending,
    'PU' || 'IT' => PackageStatus.inTransit,
    'OD' => PackageStatus.outForDelivery,
    'DL' => PackageStatus.delivered,
    'DE' || 'SE' || 'CA' || 'HL' => PackageStatus.exception,
    _ => inferStatus(text),
  };

  DateTime? eta;
  for (final d in (r['dateAndTimes'] as List? ?? const [])) {
    d as Map;
    final type = d['type'];
    if (type == 'ESTIMATED_DELIVERY' || type == 'ACTUAL_DELIVERY') {
      eta = tryParseTime(d['dateTime']) ?? eta;
    }
  }

  return TrackingResult(
    status: status,
    statusText: text,
    eta: eta,
    events: events,
  );
}
