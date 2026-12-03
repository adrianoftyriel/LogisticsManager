import '../models/package.dart';

/// Guesses which carrier a tracking number belongs to from its format.
///
/// Formats overlap (a 12-digit number could be FedEx, a 10-digit one DHL), so
/// this returns every plausible carrier, best guess first. The UI uses the
/// first and lets the user pick another when more than one fits.
List<Carrier> detectCarriers(String raw) {
  final n = TrackedPackage.normalise(raw);
  final out = <Carrier>[];
  void add(Carrier c) {
    if (!out.contains(c)) out.add(c);
  }

  // UPS: 1Z + 16 alphanumerics.
  if (RegExp(r'^1Z[0-9A-Z]{16}$').hasMatch(n)) add(Carrier.ups);

  // Canada Post: 16 digits, or S10 international format ending in CA.
  if (RegExp(r'^\d{16}$').hasMatch(n)) add(Carrier.canadaPost);
  if (RegExp(r'^[A-Z]{2}\d{9}CA$').hasMatch(n)) add(Carrier.canadaPost);

  // USPS: 20-22 digit numbers starting 9 (92/93/94/95 are the common ones),
  // or S10 international format ending in US.
  if (RegExp(r'^9[2-5]\d{18,20}$').hasMatch(n)) add(Carrier.usps);
  if (RegExp(r'^[A-Z]{2}\d{9}US$').hasMatch(n)) add(Carrier.usps);

  // FedEx: 12, 15, or 20 digits; Ground 96 + 20 digits.
  if (RegExp(r'^(96\d{20}|\d{12}|\d{15})$').hasMatch(n)) add(Carrier.fedex);
  if (RegExp(r'^\d{20}$').hasMatch(n) && !n.startsWith('9')) add(Carrier.fedex);

  // DHL Express: 10 digits. DHL eCommerce / Global Mail: JD..., GM..., JJD...
  if (RegExp(r'^\d{10}$').hasMatch(n)) add(Carrier.dhl);
  if (RegExp(r'^(JD\d{18}|JJD\d{15,}|GM\d{16,}|LX\d{9}DE)$').hasMatch(n)) {
    add(Carrier.dhl);
  }
  // 11-digit numbers are rarer DHL Express waybills.
  if (RegExp(r'^\d{11}$').hasMatch(n)) add(Carrier.dhl);

  return out;
}
