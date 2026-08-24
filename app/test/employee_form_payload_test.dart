import 'package:flutter_test/flutter_test.dart';
import 'package:payrozgar/features/employees/employee_form_screen.dart';
import 'package:payrozgar/models/employee.dart';

Employee _employee({
  String salaryType = 'monthly',
  int salaryAmountPaise = 1500000,
  String otMode = 'flat',
  int otRatePaise = 5000,
  double otMultiplier = 1.5,
}) => Employee(
  id: 1,
  name: 'Ravi',
  phone: '9999999999',
  designation: 'Cashier',
  joiningDate: DateTime(2026, 1, 1),
  salaryType: salaryType,
  salaryAmountPaise: salaryAmountPaise,
  otMode: otMode,
  otRatePaise: otRatePaise,
  otMultiplier: otMultiplier,
  isActive: true,
  hasLogin: false,
);

/// Builds the payload as if only [salaryType] and [salaryAmountPaise] were
/// edited, everything else left as on the original record.
Map<String, dynamic> _payloadForSalaryEdit(
  Employee original, {
  required String salaryType,
  required int? salaryAmountPaise,
}) => buildEmployeeUpdatePayload(
  original: original,
  name: original.name,
  phone: original.phone ?? '',
  designation: original.designation ?? '',
  joiningDate: original.joiningDate,
  salaryType: salaryType,
  salaryAmountPaise: salaryAmountPaise,
  otMode: original.otMode,
  otRatePaise: original.otRatePaise,
  otMultiplier: original.otMultiplier,
);

void main() {
  group(
    'buildEmployeeUpdatePayload — salary_type/salary_amount_paise pairing',
    () {
      test(
        'changing salary_type always ships salary_amount_paise alongside it — '
        'the backend 422s (salary_amount_required) on salary_type without it, '
        'and silently omitting it would be a 100x-class payroll bug',
        () {
          final original = _employee(
            salaryType: 'monthly',
            salaryAmountPaise: 1500000,
          );

          final payload = _payloadForSalaryEdit(
            original,
            salaryType: 'daily',
            salaryAmountPaise: 60000, // ₹600/day
          );

          expect(payload['salary_type'], 'daily');
          expect(payload.containsKey('salary_amount_paise'), isTrue);
          expect(payload['salary_amount_paise'], 60000);
        },
      );

      test(
        'salary_type unchanged and amount unchanged sends neither field — the '
        'PATCH is a true diff, not the whole form',
        () {
          final original = _employee(
            salaryType: 'monthly',
            salaryAmountPaise: 1500000,
          );

          final payload = _payloadForSalaryEdit(
            original,
            salaryType: 'monthly',
            salaryAmountPaise: 1500000,
          );

          expect(payload.containsKey('salary_type'), isFalse);
          expect(payload.containsKey('salary_amount_paise'), isFalse);
        },
      );

      test(
        'amount-only edit (type unchanged) sends salary_amount_paise without '
        'salary_type — unknown/unnecessary fields are never shipped',
        () {
          final original = _employee(
            salaryType: 'monthly',
            salaryAmountPaise: 1500000,
          );

          final payload = _payloadForSalaryEdit(
            original,
            salaryType: 'monthly',
            salaryAmountPaise: 1600000,
          );

          expect(payload.containsKey('salary_type'), isFalse);
          expect(payload['salary_amount_paise'], 1600000);
        },
      );
    },
  );

  group('buildEmployeeUpdatePayload — ot_mode pairing', () {
    test('changing ot_mode ships both ot_rate_paise and ot_multiplier with it, '
        'so the backend never merges the new mode with a stale rate', () {
      final original = _employee(otMode: 'multiplier', otRatePaise: 0);

      final payload = buildEmployeeUpdatePayload(
        original: original,
        name: original.name,
        phone: original.phone ?? '',
        designation: original.designation ?? '',
        joiningDate: original.joiningDate,
        salaryType: original.salaryType,
        salaryAmountPaise: original.salaryAmountPaise,
        otMode: 'flat',
        otRatePaise: 7500,
        otMultiplier: original.otMultiplier,
      );

      expect(payload['ot_mode'], 'flat');
      expect(payload['ot_rate_paise'], 7500);
      expect(payload.containsKey('ot_multiplier'), isTrue);
    });
  });

  test('an untouched employee produces an empty payload — the caller relies on '
      'this to skip the PATCH entirely rather than sending an empty body', () {
    final original = _employee();
    final payload = buildEmployeeUpdatePayload(
      original: original,
      name: original.name,
      phone: original.phone ?? '',
      designation: original.designation ?? '',
      joiningDate: original.joiningDate,
      salaryType: original.salaryType,
      salaryAmountPaise: original.salaryAmountPaise,
      otMode: original.otMode,
      otRatePaise: original.otRatePaise,
      otMultiplier: original.otMultiplier,
    );

    expect(payload, isEmpty);
  });
}
