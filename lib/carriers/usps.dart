import 'package:http/http.dart' as http;

import 'dart:convert';

import '../models/package.dart';
import 'http_util.dart';
import 'tracker.dart';

/// USPS Tracking API v3 (developers.usps.com). OAuth2 client credentials.
class UspsTracker implements CarrierTracker {
  UspsTracker(this.clientId, this.clientSecret, {http.Client? client})
    : _http = client ?? http.Client();

  final String clientId;
  final String clientSecret;
  final http.Client _http;
  final _token = TokenCache();

  @override
  Carrier get carrier => Carrier.usps;

  Future<String> _auth() => _token.get(() async {
    final r = await _http.post(
      Uri.parse('https://apis.usps.com/oauth2/v3/token'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({
        'grant_type': 'client_credentials',
        'client_id': clientId,
        'client_secret': clientSecret,
      }),
    );
    checkAuthStatus(r, 'USPS');
    final j = decodeJsonObject(r);
    final t = j['access_token'];
    if (t is! String) {
      throw TrackingException('USPS sign-in failed (HTTP ${r.statusCode}).');
    }
    return (t, int.tryParse('${j['expires_in']}') ?? 3600);
  });

  @override
  Future<TrackingResult> track(String trackingNumber) async {
    final r = await _http.get(
      Uri.parse(
        'https://apis.usps.com/tracking/v3/tracking/$trackingNumber?expand=DETAIL',
      ),
      headers: {
        'Authorization': 'Bearer ${await _auth()}',
        'Accept': 'application/json',
      },
    );
    if (r.statusCode == 404) throw NotFound();
    if (r.statusCode == 401) _token.clear();
    checkAuthStatus(r, 'USPS');
    return parseUsps(decodeJsonObject(r));
  }
}

TrackingResult parseUsps(Map<String, dynamic> j) {
  final err = j['error'];
  if (err is Map) {
    final msg = '${err['message'] ?? err['code'] ?? ''}';
    if (msg.toLowerCase().contains('not found')) throw NotFound();
    throw TrackingException('USPS: $msg');
  }
  if (j['trackingNumber'] == null && j['trackingEvents'] == null) {
    throw NotFound();
  }

  final events = <TrackingEvent>[];
  for (final e in (j['trackingEvents'] as List? ?? const [])) {
    e as Map;
    final t = tryParseTime(e['eventTimestamp']);
    if (t == null) continue;
    events.add(
      TrackingEvent(
        time: t,
        description: (e['eventType'] as String?) ?? 'Update',
        location: joinLocation([
          e['eventCity'] as String?,
          e['eventState'] as String?,
          e['eventZIP'] as String?,
        ]),
      ),
    );
  }

  final category = (j['statusCategory'] as String?) ?? '';
  final text =
      (j['status'] as String?) ?? (j['statusSummary'] as String?) ?? category;
  var status = inferStatus(category);
  if (status == PackageStatus.unknown) status = inferStatus(text);

  final eta =
      tryParseTime(j['expectedDeliveryTimeStamp']) ??
      tryParseTime(j['expectedDeliveryDate']);
  return TrackingResult(
    status: status,
    statusText: text,
    eta: eta,
    events: events,
  );
}
