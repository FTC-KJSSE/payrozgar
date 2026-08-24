import 'package:flutter_test/flutter_test.dart';
import 'package:payrozgar/core/money.dart';

void main() {
  group('formatPaise', () {
    test('renders whole rupees without decimals', () {
      expect(formatPaise(1500000), '₹15,000');
    });

    test('renders paise when they are not zero', () {
      expect(formatPaise(1364050), '₹13,640.50');
    });

    test('uses Indian digit grouping, not thousands grouping', () {
      // 12,34,567 rupees — lakh grouping, the thing en_US gets wrong.
      expect(formatPaise(123456700), '₹12,34,567');
    });

    test('renders zero', () {
      expect(formatPaise(0), '₹0');
    });

    test('renders a negative net with the sign before the symbol', () {
      expect(formatPaise(-50000), '-₹500');
    });

    test('uses Indian digit grouping with paise too', () {
      // 12,34,567.89 rupees — lakh grouping must survive the decimal path.
      expect(formatPaise(123456789), '₹12,34,567.89');
    });
  });

  group('rupeesToPaise', () {
    test('parses whole rupees', () {
      expect(rupeesToPaise('15000'), 1500000);
    });

    test('parses two decimal places', () {
      expect(rupeesToPaise('13640.50'), 1364050);
    });

    test('parses one decimal place as tens of paise', () {
      expect(rupeesToPaise('10.5'), 1050);
    });

    test('ignores grouping separators and whitespace', () {
      expect(rupeesToPaise(' 12,34,567 '), 123456700);
    });

    test('rounds half away from zero rather than truncating', () {
      // 0.125 rupees is 12.5 paise; truncating would silently lose money.
      expect(rupeesToPaise('0.125'), 13);
    });

    test('rounds adversarial float values correctly', () {
      expect(rupeesToPaise('0.145'), 15);
      expect(rupeesToPaise('8.115'), 812);
      expect(rupeesToPaise('1.005'), 101);
    });

    test('returns null for input that is not a number', () {
      expect(rupeesToPaise('abc'), isNull);
      expect(rupeesToPaise(''), isNull);
    });

    test('returns null above the int32 ceiling the backend enforces', () {
      expect(rupeesToPaise('99999999999'), isNull);
    });
  });

  test('paiseToInput round-trips back through rupeesToPaise', () {
    for (final paise in [0, 1, 99, 100, 1500000, 250050, 2147483647]) {
      expect(rupeesToPaise(paiseToInput(paise)), paise, reason: '$paise');
    }
    // The exact strings an edit form pre-fills, with no grouping to re-parse.
    expect(paiseToInput(1500000), '15000');
    expect(paiseToInput(250050), '2500.50');
    expect(paiseToInput(-1), '-0.01');
  });
}
