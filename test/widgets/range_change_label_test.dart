import 'package:flutter_test/flutter_test.dart';
import 'package:open_bitcoin_tracker/data/data.dart';
import 'package:open_bitcoin_tracker/screens/home/header/current_price.dart';

void main() {
  test('the range change joins the amount and the percentage', () {
    expect(rangeChangeLabel(-20, -11623, Currency.usd), r'-$11,623 (-20%)');
    expect(rangeChangeLabel(3, null, Currency.usd), '+3%');
    expect(rangeChangeLabel(null, 50, Currency.usd), r'+$50');
    expect(rangeChangeLabel(null, null, Currency.usd), isNull);
  });
}
