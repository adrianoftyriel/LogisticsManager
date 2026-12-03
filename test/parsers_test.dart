import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:logistics_manager/carriers/canada_post.dart';
import 'package:logistics_manager/carriers/dhl.dart';
import 'package:logistics_manager/carriers/fedex.dart';
import 'package:logistics_manager/carriers/tracker.dart';
import 'package:logistics_manager/carriers/ups.dart';
import 'package:logistics_manager/carriers/usps.dart';
import 'package:logistics_manager/models/package.dart';

Map<String, dynamic> j(String s) => jsonDecode(s) as Map<String, dynamic>;

void main() {
  test('UPS delivered', () {
    final r = parseUps(
      j(
        '''{"trackResponse":{"shipment":[{"package":[{
      "currentStatus":{"description":"Delivered"},
      "deliveryDate":[{"type":"DEL","date":"20260105"}],
      "activity":[
        {"location":{"address":{"city":"Saskatoon","stateProvince":"SK","countryCode":"CA"}},"status":{"type":"D","description":"Delivered"},"date":"20260105","time":"101500"},
        {"status":{"type":"I","description":"Departed Facility"},"date":"20260104","time":"220000"}]}]}]}}''',
      ),
    );
    expect(r.status, PackageStatus.delivered);
    expect(r.events, hasLength(2));
    expect(r.events.first.location, 'Saskatoon, SK, CA');
    expect(r.eta, DateTime(2026, 1, 5));
  });

  test('UPS with no package is NotFound', () {
    expect(
      () => parseUps(
        j('{"trackResponse":{"shipment":[{"warnings":[{"code":"TW0001"}]}]}}'),
      ),
      throwsA(isA<NotFound>()),
    );
  });

  test('FedEx out for delivery', () {
    final r = parseFedex(
      j(
        '''{"output":{"completeTrackResults":[{"trackResults":[{
      "latestStatusDetail":{"derivedCode":"OD","statusByLocale":"On FedEx vehicle for delivery"},
      "dateAndTimes":[{"type":"ESTIMATED_DELIVERY","dateTime":"2026-01-05T20:00:00-06:00"}],
      "scanEvents":[{"date":"2026-01-05T07:10:00-06:00","eventDescription":"On FedEx vehicle for delivery","scanLocation":{"city":"REGINA","stateOrProvinceCode":"SK","countryCode":"CA"}}]}]}]}}''',
      ),
    );
    expect(r.status, PackageStatus.outForDelivery);
    expect(r.events.single.location, 'REGINA, SK, CA');
    expect(r.eta, isNotNull);
  });

  test('FedEx not found error', () {
    expect(
      () => parseFedex(
        j(
          '{"output":{"completeTrackResults":[{"trackResults":[{"error":{"code":"TRACKING.TRACKINGNUMBER.NOTFOUND","message":"x"}}]}]}}',
        ),
      ),
      throwsA(isA<NotFound>()),
    );
  });

  test('USPS in transit', () {
    final r = parseUsps(
      j(
        '''{"trackingNumber":"9400111899223197428490","statusCategory":"In Transit","status":"Arrived at USPS Facility",
      "expectedDeliveryTimeStamp":"2026-01-06T20:00:00Z",
      "trackingEvents":[{"eventType":"Arrived at USPS Facility","eventTimestamp":"2026-01-04T10:00:00Z","eventCity":"CHICAGO","eventState":"IL","eventZIP":"60666"}]}''',
      ),
    );
    expect(r.status, PackageStatus.inTransit);
    expect(r.statusText, 'Arrived at USPS Facility');
    expect(r.events.single.location, 'CHICAGO, IL, 60666');
  });

  test('USPS delivered', () {
    final r = parseUsps(
      j(
        '{"trackingNumber":"1","statusCategory":"Delivered","status":"Delivered, In/At Mailbox","trackingEvents":[]}',
      ),
    );
    expect(r.status, PackageStatus.delivered);
  });

  test('DHL transit / delivered / failure', () {
    PackageStatus s(String code, [String desc = '']) => parseDhl(
      j(
        '{"shipments":[{"status":{"statusCode":"$code","description":"$desc","timestamp":"2026-01-04T10:00:00"},"events":[]}]}',
      ),
    ).status;
    expect(s('pre-transit'), PackageStatus.pending);
    expect(s('transit'), PackageStatus.inTransit);
    expect(s('transit', 'Out for delivery'), PackageStatus.outForDelivery);
    expect(s('delivered'), PackageStatus.delivered);
    expect(s('failure'), PackageStatus.exception);
  });

  test('Canada Post delivered', () {
    final r = parseCanadaPost('''<?xml version="1.0"?>
<tracking-detail xmlns="http://www.canadapost.ca/ws/track">
  <pin>7023210039414604</pin>
  <actual-delivery-date>2026-01-05</actual-delivery-date>
  <significant-events>
    <occurrence><event-identifier>1496</event-identifier><event-date>2026-01-05</event-date><event-time>10:15:00</event-time><event-description>Item successfully delivered</event-description><event-site>SASKATOON</event-site><event-province>SK</event-province></occurrence>
    <occurrence><event-identifier>1409</event-identifier><event-date>2026-01-04</event-date><event-time>20:00:00</event-time><event-description>Item processed</event-description><event-site>REGINA</event-site><event-province>SK</event-province></occurrence>
  </significant-events>
</tracking-detail>''');
    expect(r.status, PackageStatus.delivered);
    expect(r.events, hasLength(2));
    expect(r.events.first.description, 'Item successfully delivered');
  });

  test('Canada Post error message', () {
    expect(
      () => parseCanadaPost(
        '<messages xmlns="http://www.canadapost.ca/ws/messages"><message><code>E</code><description>No Record Found</description></message></messages>',
      ),
      throwsA(isA<NotFound>()),
    );
  });

  test('inferStatus', () {
    expect(
      inferStatus('Label created, not yet in system'),
      PackageStatus.pending,
    );
    expect(
      inferStatus('Delivery attempted - no one home'),
      PackageStatus.exception,
    );
    expect(inferStatus('Departed FedEx location'), PackageStatus.inTransit);
  });
}
