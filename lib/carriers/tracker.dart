import '../models/package.dart';

/// What a carrier told us about one package.
class TrackingResult {
  const TrackingResult({
    required this.status,
    required this.statusText,
    this.eta,
    this.events = const [],
  });

  final PackageStatus status;
  final String statusText;
  final DateTime? eta;

  /// Newest first.
  final List<TrackingEvent> events;
}

class TrackingException implements Exception {
  TrackingException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// The carrier's credentials are not configured on this device.
class MissingCredentials extends TrackingException {
  MissingCredentials(Carrier c)
    : super('Add your ${c.label} API credentials in Settings.');
}

/// The carrier does not know this number (yet).
class NotFound extends TrackingException {
  NotFound() : super('The carrier has no record of this number yet.');
}

abstract class CarrierTracker {
  Carrier get carrier;
  Future<TrackingResult> track(String trackingNumber);
}

/// Maps free text from a carrier to one of our statuses. Carriers disagree on
/// codes but agree well enough on wording.
PackageStatus inferStatus(String text) {
  final t = text.toLowerCase();
  if (t.contains('out for delivery')) return PackageStatus.outForDelivery;
  if (t.contains('exception') ||
      t.contains('unable to deliver') ||
      t.contains('undeliverable') ||
      t.contains('delivery attempt') ||
      t.contains('attempted') ||
      t.contains('returned to sender') ||
      t.contains('return to sender') ||
      t.contains('held') ||
      t.contains('failure') ||
      t.contains('alert')) {
    return PackageStatus.exception;
  }
  if (t.contains('delivered') && !t.contains('not delivered')) {
    return PackageStatus.delivered;
  }
  if (t.contains('pre-shipment') ||
      t.contains('pre-transit') ||
      t.contains('label created') ||
      t.contains('shipping label') ||
      t.contains('information received') ||
      t.contains('order created') ||
      t.contains('electronic information')) {
    return PackageStatus.pending;
  }
  if (t.contains('transit') ||
      t.contains('departed') ||
      t.contains('arrived') ||
      t.contains('processed') ||
      t.contains('picked up') ||
      t.contains('in possession') ||
      t.contains('accepted') ||
      t.contains('shipped')) {
    return PackageStatus.inTransit;
  }
  return PackageStatus.unknown;
}

String joinLocation(Iterable<String?> parts) => parts
    .where((p) => p != null && p.trim().isNotEmpty)
    .map((p) => p!.trim())
    .join(', ');

DateTime? tryParseTime(Object? v) {
  if (v is! String || v.isEmpty) return null;
  return DateTime.tryParse(v)?.toLocal();
}
