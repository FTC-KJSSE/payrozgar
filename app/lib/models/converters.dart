/// The backend serialises Decimal columns inconsistently across drivers — a
/// JSON number in some responses, a quoted string in others. Accept both.
double decimalFromJson(Object? value) => switch (value) {
  null => 0,
  num n => n.toDouble(),
  String s => double.tryParse(s) ?? 0,
  _ => 0,
};

String decimalToJson(double value) => value.toStringAsFixed(2);

DateTime dateFromJson(String value) => DateTime.parse(value);

String dateToJson(DateTime value) =>
    '${value.year.toString().padLeft(4, '0')}-'
    '${value.month.toString().padLeft(2, '0')}-'
    '${value.day.toString().padLeft(2, '0')}';

DateTime? nullableDateFromJson(String? value) =>
    value == null ? null : DateTime.parse(value);

String? nullableDateToJson(DateTime? value) =>
    value == null ? null : dateToJson(value);
