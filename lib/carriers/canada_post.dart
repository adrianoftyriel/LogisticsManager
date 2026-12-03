import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:xml/xml.dart';

import '../models/package.dart';
import 'http_util.dart';
import 'tracker.dart';

/// Canada Post Tracking web service (canadapost.ca/ws). HTTP Basic auth with the
/// API key and secret; replies are XML.
class CanadaPostTracker implements CarrierTracker {
  CanadaPostTracker(this.apiKey, this.apiSecret, {http.Client? client})
    : _http = client ?? http.Client();

  final String apiKey;
  final String apiSecret;
  final http.Client _http;

  @override
  Carrier get carrier => Carrier.canadaPost;

  @override
  Future<TrackingResult> track(String trackingNumber) async {
    final r = await _http.get(
      Uri.parse(
        'https://soa-gw.canadapost.ca/vis/track/pin/$trackingNumber/detail',
      ),
      headers: {
        'Authorization':
            'Basic ${base64Encode(utf8.encode('$apiKey:$apiSecret'))}',
        'Accept': 'application/vnd.cpc.track+xml',
        'Accept-Language': 'en-CA',
      },
    );
    if (r.statusCode == 404) throw NotFound();
    checkAuthStatus(r, 'Canada Post');
    return parseCanadaPost(utf8.decode(r.bodyBytes));
  }
}

TrackingResult parseCanadaPost(String body) {
  final XmlDocument doc;
  try {
    doc = XmlDocument.parse(body);
  } on XmlException {
    throw TrackingException('Unexpected reply from Canada Post.');
  }

  String? text(XmlElement parent, String name) {
    final els = parent.findElements(name);
    if (els.isEmpty) return null;
    final v = els.first.innerText.trim();
    return v.isEmpty ? null : v;
  }

  final messages = doc.findAllElements('message');
  if (doc.rootElement.name.local == 'messages' && messages.isNotEmpty) {
    final desc = text(messages.first, 'description') ?? 'error';
    if (desc.toLowerCase().contains('no record') ||
        desc.toLowerCase().contains('not found')) {
      throw NotFound();
    }
    throw TrackingException('Canada Post: $desc');
  }

  final detail = doc.rootElement;
  final events = <TrackingEvent>[];
  for (final o in doc.findAllElements('occurrence')) {
    final date = text(o, 'event-date') ?? text(o, 'date');
    final time = text(o, 'event-time') ?? text(o, 'time') ?? '00:00:00';
    if (date == null) continue;
    final t = DateTime.tryParse('${date}T$time');
    if (t == null) continue;
    events.add(
      TrackingEvent(
        time: t,
        description: text(o, 'event-description') ?? 'Update',
        location: joinLocation([
          text(o, 'event-site'),
          text(o, 'event-province'),
        ]),
      ),
    );
  }
  events.sort((a, b) => b.time.compareTo(a.time));

  final actual = text(detail, 'actual-delivery-date');
  final expected =
      text(detail, 'changed-expected-date') ??
      text(detail, 'expected-delivery-date');
  final latestText = events.isEmpty ? '' : events.first.description;

  var status = inferStatus(latestText);
  if (actual != null) status = PackageStatus.delivered;
  if (events.isEmpty && actual == null) status = PackageStatus.pending;

  return TrackingResult(
    status: status,
    statusText: latestText,
    eta: DateTime.tryParse(actual ?? expected ?? ''),
    events: events,
  );
}
