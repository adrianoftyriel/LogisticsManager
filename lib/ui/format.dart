import 'package:material_ui/material_ui.dart';

import '../models/package.dart';

const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

String fmtDate(DateTime d) => '${_months[d.month - 1]} ${d.day}';

String fmtDateTime(DateTime d) {
  final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
  return '${fmtDate(d)}, $h:${d.minute.toString().padLeft(2, '0')} ${d.hour >= 12 ? 'PM' : 'AM'}';
}

String fmtAgo(DateTime d) {
  final s = DateTime.now().difference(d);
  if (s.inMinutes < 1) return 'just now';
  if (s.inHours < 1) return '${s.inMinutes} min ago';
  if (s.inDays < 1) return '${s.inHours} h ago';
  return '${s.inDays} d ago';
}

IconData statusIcon(PackageStatus s) => switch (s) {
  PackageStatus.pending => Icons.hourglass_empty,
  PackageStatus.inTransit => Icons.local_shipping_outlined,
  PackageStatus.outForDelivery => Icons.delivery_dining,
  PackageStatus.delivered => Icons.check_circle_outline,
  PackageStatus.exception => Icons.error_outline,
  PackageStatus.unknown => Icons.help_outline,
};

Color statusColor(BuildContext c, PackageStatus s) {
  final cs = Theme.of(c).colorScheme;
  return switch (s) {
    PackageStatus.delivered => Colors.green,
    PackageStatus.exception => cs.error,
    PackageStatus.outForDelivery => Colors.orange,
    _ => cs.primary,
  };
}
