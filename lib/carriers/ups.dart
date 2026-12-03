import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/package.dart';
import 'http_util.dart';
import 'tracker.dart';

/// UPS Tracking API (developer.ups.com). OAuth2 client credentials.
class UpsTracker implements CarrierTracker {
  UpsTracker(this.clientId, this.clientSecret, {http.Client? client})
    : _http = client ?? http.Client();

  final String clientId;
  final String clientSecret;
  final http.Client _http;
  final _token = TokenCache();

  @override
  Carrier get carrier => Carrier.ups;

  Future<String> _auth() => _token.get(() async {
    final r = await _http.post(
      Uri.parse('https://onlinetools.ups.com/security/v1/oauth/token'),
      headers: {
        'Authorization':
            'Basic ${base64Encode(utf8.encode('$clientId:$clientSecret'))}',
        'Content-Type': 'application/x-www-form-urlencoded',
        'x-merchant-id': clientId,
      },
      body: {'grant_type': 'client_credentials'},
    );
    checkAuthStatus(r, 'UPS');
    final j = decodeJsonObject(r);
    final t = j['access_token'];
    if (t is! String) {
      throw TrackingException('UPS sign-in failed (HTTP ${r.statusCode}).');
    }
    return (t, int.tryParse('${j['expires_in']}') ?? 3600);
  });

  @override
  Future<TrackingResult> track(String trackingNumber) async {
    final r = await _http.get(
      Uri.parse(
        'https://onlinetools.ups.com/api/track/v1/details/$trackingNumber?locale=en_US',
      ),
      headers: {
        'Authorization': 'Bearer ${await _auth()}',
        'transId': DateTime.now().microsecondsSinceEpoch.toString(),
        'transactionSrc': 'LogisticsManager',
      },
    );
    if (r.statusCode == 401) _token.clear();
    checkAuthStatus(r, 'UPS');
    return parseUps(decodeJsonObject(r));
  }
}

TrackingResult parseUps(Map<String, dynamic> j) {
  final resp = j['trackResponse'];
  final shipments = resp is Map ? resp['shipment'] : null;
  final shipment = (shipments is List && shipments.isNotEmpty)
      ? shipments.first as Map
      : null;
  final packages = shipment?['package'];
  final pkg = (packages is List && packages.isNotEmpty)
      ? packages.first as Map
      : null;
  if (pkg == null) throw NotFound();

  DateTime? parseDateTime(String? d, String? t) {
    if (d == null || d.length != 8) return null;
    final time = (t != null && t.length >= 4) ? t.padRight(6, '0') : '000000';
    return DateTime.tryParse('${d}T$time');
  }

  final events = <TrackingEvent>[];
  for (final a in (pkg['activity'] as List? ?? const [])) {
    a as Map;
    final time = parseDateTime(a['date'] as String?, a['time'] as String?);
    if (time == null) continue;
    final addr = (a['location'] as Map?)?['address'] as Map?;
    events.add(
      TrackingEvent(
        time: time,
        description:
            ((a['status'] as Map?)?['description'] as String?) ?? 'Update',
        location: joinLocation([
          addr?['city'] as String?,
          addr?['stateProvince'] as String?,
          addr?['countryCode'] as String?,
        ]),
      ),
    );
  }

  final latest = (pkg['activity'] as List?)?.firstOrNull as Map?;
  final type = (latest?['status'] as Map?)?['type'] as String?;
  final text =
      (pkg['currentStatus'] as Map?)?['description'] as String? ??
      (latest?['status'] as Map?)?['description'] as String? ??
      '';

  // UPS status types: M manifest, P pickup, I in transit, O out for delivery,
  // D delivered, X exception, RS returned to shipper.
  final status = switch (type) {
    'M' => PackageStatus.pending,
    'P' || 'I' => PackageStatus.inTransit,
    'O' => PackageStatus.outForDelivery,
    'D' => PackageStatus.delivered,
    'X' || 'RS' => PackageStatus.exception,
    _ => inferStatus(text),
  };

  DateTime? eta;
  for (final d in (pkg['deliveryDate'] as List? ?? const [])) {
    d as Map;
    final t = parseDateTime(d['date'] as String?, null);
    if (t != null) eta = t;
  }

  return TrackingResult(
    status: status,
    statusText: text,
    eta: eta,
    events: events,
  );
}
