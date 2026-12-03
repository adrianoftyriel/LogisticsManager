import 'package:flutter_test/flutter_test.dart';
import 'package:logistics_manager/carriers/detect.dart';
import 'package:logistics_manager/models/package.dart';

void main() {
  test('UPS 1Z numbers', () {
    expect(detectCarriers('1Z999AA10123456784'), [Carrier.ups]);
    expect(detectCarriers('1z 999 aa1 0123 456 784'), [Carrier.ups]);
  });
  test('USPS 22-digit and S10', () {
    expect(detectCarriers('9400111899223197428490').first, Carrier.usps);
    expect(detectCarriers('EA123456789US'), [Carrier.usps]);
  });
  test('Canada Post 16-digit and S10', () {
    expect(detectCarriers('7023210039414604'), [Carrier.canadaPost]);
    expect(detectCarriers('RR123456789CA'), [Carrier.canadaPost]);
  });
  test('FedEx 12, 15 digits and Ground 96', () {
    expect(detectCarriers('123456789012'), [Carrier.fedex]);
    expect(detectCarriers('123456789012345'), [Carrier.fedex]);
    expect(detectCarriers('9612345123456789012345').first, Carrier.fedex);
  });
  test('DHL 10 digits and eCommerce', () {
    expect(detectCarriers('1234567890'), [Carrier.dhl]);
    expect(detectCarriers('JD014600003922345678'), [Carrier.dhl]);
  });
  test('garbage is unknown', () {
    expect(detectCarriers('hello'), isEmpty);
  });
}
