/// Data model for a tracked package. Everything here is plain JSON-serialisable
/// because the same shape is stored on disk and sent to peers during sync.
enum Carrier {
  ups('UPS'),
  canadaPost('Canada Post'),
  usps('USPS'),
  fedex('FedEx'),
  dhl('DHL'),
  unknown('Unknown');

  const Carrier(this.label);
  final String label;

  static Carrier fromName(String? name) => Carrier.values.firstWhere(
    (c) => c.name == name,
    orElse: () => Carrier.unknown,
  );
}

enum PackageStatus {
  pending('Waiting for carrier'),
  inTransit('In transit'),
  outForDelivery('Out for delivery'),
  delivered('Delivered'),
  exception('Problem with delivery'),
  unknown('Unknown');

  const PackageStatus(this.label);
  final String label;

  bool get isActive => this != delivered;

  static PackageStatus fromName(String? name) => PackageStatus.values
      .firstWhere((s) => s.name == name, orElse: () => PackageStatus.unknown);
}

class TrackingEvent {
  const TrackingEvent({
    required this.time,
    required this.description,
    this.location,
  });

  final DateTime time;
  final String description;
  final String? location;

  Map<String, dynamic> toJson() => {
    't': time.toUtc().millisecondsSinceEpoch,
    'd': description,
    if (location != null) 'l': location,
  };

  factory TrackingEvent.fromJson(Map<String, dynamic> j) => TrackingEvent(
    time: DateTime.fromMillisecondsSinceEpoch(
      j['t'] as int,
      isUtc: true,
    ).toLocal(),
    description: j['d'] as String,
    location: j['l'] as String?,
  );
}

/// A package the user is following.
///
/// [id] is the normalised tracking number, so the same package added on two
/// devices before they ever meet is one package after the first sync rather
/// than two.
///
/// [updatedAt] (epoch ms) drives sync: for the same [id] the copy with the
/// larger value wins. Deletion is a tombstone ([deleted]) so it propagates.
class TrackedPackage {
  TrackedPackage({
    required this.id,
    required this.trackingNumber,
    required this.carrier,
    this.label = '',
    this.status = PackageStatus.pending,
    this.statusText = '',
    this.eta,
    this.events = const [],
    this.lastChecked,
    required this.updatedAt,
    this.deleted = false,
  });

  static String normalise(String raw) =>
      raw.replaceAll(RegExp(r'[\s-]'), '').toUpperCase();

  factory TrackedPackage.create({
    required String trackingNumber,
    required Carrier carrier,
    String label = '',
    required int now,
  }) {
    final n = normalise(trackingNumber);
    return TrackedPackage(
      id: n,
      trackingNumber: n,
      carrier: carrier,
      label: label,
      updatedAt: now,
    );
  }

  final String id;
  final String trackingNumber;
  final Carrier carrier;
  final String label;
  final PackageStatus status;
  final String statusText;
  final DateTime? eta;
  final List<TrackingEvent> events;
  final DateTime? lastChecked;
  final int updatedAt;
  final bool deleted;

  String get title => label.isNotEmpty ? label : trackingNumber;

  TrackedPackage copyWith({
    Carrier? carrier,
    String? label,
    PackageStatus? status,
    String? statusText,
    DateTime? eta,
    bool clearEta = false,
    List<TrackingEvent>? events,
    DateTime? lastChecked,
    int? updatedAt,
    bool? deleted,
  }) => TrackedPackage(
    id: id,
    trackingNumber: trackingNumber,
    carrier: carrier ?? this.carrier,
    label: label ?? this.label,
    status: status ?? this.status,
    statusText: statusText ?? this.statusText,
    eta: clearEta ? null : (eta ?? this.eta),
    events: events ?? this.events,
    lastChecked: lastChecked ?? this.lastChecked,
    updatedAt: updatedAt ?? this.updatedAt,
    deleted: deleted ?? this.deleted,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'n': trackingNumber,
    'c': carrier.name,
    'lb': label,
    's': status.name,
    'st': statusText,
    if (eta != null) 'eta': eta!.toUtc().millisecondsSinceEpoch,
    'ev': events.map((e) => e.toJson()).toList(),
    if (lastChecked != null) 'lc': lastChecked!.toUtc().millisecondsSinceEpoch,
    'u': updatedAt,
    'x': deleted,
  };

  factory TrackedPackage.fromJson(Map<String, dynamic> j) => TrackedPackage(
    id: j['id'] as String,
    trackingNumber: j['n'] as String,
    carrier: Carrier.fromName(j['c'] as String?),
    label: (j['lb'] as String?) ?? '',
    status: PackageStatus.fromName(j['s'] as String?),
    statusText: (j['st'] as String?) ?? '',
    eta: j['eta'] == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(
            j['eta'] as int,
            isUtc: true,
          ).toLocal(),
    events: ((j['ev'] as List?) ?? const [])
        .map((e) => TrackingEvent.fromJson(e as Map<String, dynamic>))
        .toList(),
    lastChecked: j['lc'] == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(
            j['lc'] as int,
            isUtc: true,
          ).toLocal(),
    updatedAt: j['u'] as int,
    deleted: (j['x'] as bool?) ?? false,
  );
}
