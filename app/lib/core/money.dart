import 'package:intl/intl.dart';

/// The backend stores every amount in a Postgres INTEGER, so the client must
/// reject anything larger before it becomes a 422 round trip.
const int int32Max = 2147483647;

final NumberFormat _whole = NumberFormat.decimalPattern('en_IN');

/// Renders integer paise as rupees. Whole amounts drop the decimals, because
/// an owner reading a payslip should see ₹15,000 rather than ₹15,000.00.
///
/// The rupee part is grouped and the paise appended as a plain two-digit
/// string, rather than formatting the combined amount as a double through
/// `NumberFormat` — that would round-trip through binary floating point for
/// no reason, on a value that is already an exact integer.
String formatPaise(int paise) {
  final sign = paise < 0 ? '-' : '';
  final abs = paise.abs();
  final rupees = abs ~/ 100;
  final remainder = abs % 100;
  if (remainder == 0) {
    return '$sign₹${_whole.format(rupees)}';
  }
  return '$sign₹${_whole.format(rupees)}.${remainder.toString().padLeft(2, '0')}';
}

/// The inverse of [rupeesToPaise]: renders integer paise as the plain rupee
/// string an edit form pre-fills its amount field with. Ungrouped and
/// unsymbolled, so it round-trips straight back through [rupeesToPaise].
///
/// Integer arithmetic, like [formatPaise], rather than `paise / 100`:
/// division here is the same binary-floating-point construct that was taken
/// out of [rupeesToPaise] for being wrong on ordinary input, and there is no
/// reason to reintroduce it in the inverse direction.
String paiseToInput(int paise) {
  final sign = paise < 0 ? '-' : '';
  final abs = paise.abs();
  final remainder = abs % 100;
  if (remainder == 0) return '$sign${abs ~/ 100}';
  return '$sign${abs ~/ 100}.${remainder.toString().padLeft(2, '0')}';
}

/// Parses user-entered rupees into integer paise. Returns null for anything
/// that is not a usable amount, so callers can show a field error rather than
/// guessing. Rounds half away from zero: truncating loses money silently.
///
/// Parses the rupee and paise parts as integers rather than going through
/// `double` arithmetic: binary floating point cannot represent values like
/// 1.005 exactly, so `(1.005 * 100).round()` lands on 100, not 101. Working
/// on the decimal string directly avoids that.
int? rupeesToPaise(String input) {
  final cleaned = input.replaceAll(',', '').replaceAll(RegExp(r'\s'), '');
  if (cleaned.isEmpty) return null;
  if (!RegExp(r'^-?\d+(\.\d+)?$').hasMatch(cleaned)) return null;

  final negative = cleaned.startsWith('-');
  final unsigned = negative ? cleaned.substring(1) : cleaned;
  final parts = unsigned.split('.');
  final rupeesPart = parts[0];
  final fractionPart = parts.length > 1 ? parts[1] : '';

  final rupees = int.tryParse(rupeesPart.isEmpty ? '0' : rupeesPart);
  if (rupees == null) return null;

  // Work in tenths of paise so we can round half away from zero on the last
  // digit without ever touching a double.
  final fractionDigits = fractionPart.padRight(3, '0').substring(0, 3);
  final tenthsOfPaise = int.parse(fractionDigits);
  var paise = tenthsOfPaise ~/ 10;
  final carry = tenthsOfPaise % 10;
  if (carry >= 5) paise += 1;

  var total = rupees * 100 + paise;
  if (total > int32Max) return null;
  if (negative) total = -total;
  return total;
}
