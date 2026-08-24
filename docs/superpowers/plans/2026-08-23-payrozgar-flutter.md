# PayRozgar Flutter Client Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build the PayRozgar mobile client — an owner app for attendance, payroll and payments, and an employee app for viewing one's own attendance and payslips — against the finished FastAPI backend.

**Architecture:** Flutter with Riverpod `AsyncNotifier` state, Dio for HTTP with a token-refresh interceptor, `go_router` for navigation, and two role-based shells selected once at login so no widget ever performs a role check. One repository per backend resource. Money crosses the wire as integer paise and is converted to rupees in exactly one file.

**Tech Stack:** Flutter (stable channel, Dart 3), `flutter_riverpod`, `dio`, `go_router`, `flutter_secure_storage`, `share_plus`, `intl`, `json_serializable` + `build_runner`. No `freezed`.

**Spec:** `docs/superpowers/specs/2026-08-22-payrozgar-design.md` (§6 Flutter application, §7 non-functional, §9 acceptance criteria)

**Backend:** `backend/` in this repo — 166 tests passing. The API is finished and is the contract this plan builds against.

---

## Global Constraints

- **Flutter is not installed on the development machine.** `flutter` and `dart` are both absent from `PATH`. Task 2 cannot start until the Flutter SDK is installed and `flutter doctor` reports no blocking issues. This is a prerequisite, not a task step.
- **Money is integer paise on the wire, everywhere.** No `double` ever holds an amount. Conversion to rupees happens only in `core/money.dart`. A `_paise` suffix on a Dart field means the same thing it means in the backend.
- **`business_id` is never sent by the client.** The backend resolves tenancy from the JWT. Any client code that transmits a business identifier is wrong.
- **Every error response is `{code, message, detail}`.** The client maps `code` to a user-facing string in `core/errors.dart` and never renders a raw server `message` for a code it recognises. The complete code list is in Task 3.
- **The app is online-only.** No local database, no write queue, no optimistic caching of writes. Failures surface as a clear message plus a retry affordance.
- **No `freezed`.** Models are hand-written with `json_serializable` only. For roughly ten models, `freezed` is a `build_runner` cost with no offsetting benefit.
- **No Flutter widget tests in v1** (spec §8). Pure logic — money formatting, error mapping, model round-trips, the refresh interceptor — is unit-tested. UI is verified by running it.
- **Dart formatting and analysis must pass:** `dart format --set-exit-if-changed .` and `flutter analyze` are clean at the end of every task.
- **Do not commit.** The user runs every git command themselves. Leave work in the working tree.

---

### Task 1: Backend prerequisite — period labels on payslip lines

**Why this is first:** `GET /me/payslips` returns `list[PayrollLineOut]`, and `PayrollLineOut` carries no `period_year` or `period_month`. The list is ordered newest-first, but an employee opening it sees several payslips with no way to tell which month each belongs to, and the Flutter payslip screen cannot label them because the data is not there. This blocks Task 10. It is a five-line backend change plus tests.

**Files:**
- Modify: `backend/app/schemas/payroll.py`
- Modify: `backend/app/api/payroll.py` (`_line_from_item`)
- Test: `backend/tests/test_me.py`, `backend/tests/test_payroll_api.py`

**Interfaces:**
- Consumes: `PayrollItem.run` relationship, `PayrollRun.period_year`, `PayrollRun.period_month`.
- Produces: `PayrollLineOut.period_year: int | None` and `PayrollLineOut.period_month: int | None`, populated on every finalized line. Draft lines built by `build_period` have no run, so they stay `None` and the draft endpoint's own `year`/`month` fields remain the label there.

- [ ] **Step 1: Write the failing test**

In `backend/tests/test_me.py`:

```python
def test_payslips_are_labelled_with_their_period(client):
    """An employee's payslip list is useless without a month label: the list is
    ordered newest-first but every entry would otherwise be indistinguishable."""
    tokens = register(client, "9870000050")
    employee_id = new_employee(client, tokens, "A").json()["id"]
    client.post(
        f"/employees/{employee_id}/account",
        headers=headers(tokens),
        json={"phone": "9870000051", "password": "secret123"},
    )
    year, month = _previous_month(date.today())
    client.post(f"/payroll/{year}/{month}/finalize", headers=headers(tokens))

    staff = staff_login(client, "9870000051", "secret123")
    payslips = client.get("/me/payslips", headers=headers(staff)).json()

    assert len(payslips) == 1
    assert payslips[0]["period_year"] == year
    assert payslips[0]["period_month"] == month
```

Add the `_previous_month` helper if `test_me.py` does not already import one:

```python
def _previous_month(today):
    return (today.year, today.month - 1) if today.month > 1 else (today.year - 1, 12)
```

- [ ] **Step 2: Run it and watch it fail**

Run: `cd backend && .venv/bin/python -m pytest tests/test_me.py::test_payslips_are_labelled_with_their_period -v`
Expected: FAIL with `KeyError: 'period_year'`.

- [ ] **Step 3: Add the fields to the schema**

In `backend/app/schemas/payroll.py`, add to `PayrollLineOut`, after `employee_name`:

```python
    # Populated for finalized lines only. A draft line has no run to belong to;
    # the draft endpoint labels the whole period with its own year/month.
    period_year: int | None = None
    period_month: int | None = None
```

- [ ] **Step 4: Populate them in `_line_from_item`**

In `backend/app/api/payroll.py`, inside `_line_from_item`, add to the `PayrollLineOut(...)` construction:

```python
        period_year=item.run.period_year,
        period_month=item.run.period_month,
```

- [ ] **Step 5: Assert the draft path still labels nothing**

In `backend/tests/test_payroll_api.py`:

```python
def test_draft_lines_carry_no_period_label(client):
    """The draft's own year/month is the label; a draft line belongs to no run."""
    tokens = register(client, "9880000060")
    new_employee(client, tokens, "A")
    today = date.today()
    body = client.get(f"/payroll/{today.year}/{today.month}", headers=headers(tokens)).json()
    assert body["items"][0]["period_year"] is None
    assert body["items"][0]["period_month"] is None
```

- [ ] **Step 6: Run the full suite**

Run: `cd backend && .venv/bin/python -m pytest -q`
Expected: PASS, 168 tests (166 + 2).

- [ ] **Step 7: Confirm the new field is load-bearing**

Remove the two `period_year=`/`period_month=` lines from `_line_from_item`, confirm by checksum that the file changed, run `tests/test_me.py`, confirm `test_payslips_are_labelled_with_their_period` fails, restore, and confirm the checksum matches the original. A mutation string that silently fails to match produces a false all-clear.

---

### Task 2: Flutter scaffold, dependencies, and CI-able checks

**Files:**
- Create: `app/` (via `flutter create`)
- Modify: `app/pubspec.yaml`
- Create: `app/analysis_options.yaml`
- Modify: `.gitignore`

**Interfaces:**
- Produces: a Flutter project at `app/` that builds, analyzes clean, and has every dependency later tasks need.

- [ ] **Step 1: Create the project**

```bash
cd /Users/jaineel/projects/payrozgar
flutter create --org com.payrozgar --project-name payrozgar --platforms=android,ios app
```

- [ ] **Step 2: Add dependencies**

```bash
cd app
flutter pub add flutter_riverpod dio go_router flutter_secure_storage share_plus intl json_annotation
flutter pub add --dev build_runner json_serializable
```

- [ ] **Step 3: Tighten the analyzer**

Replace `app/analysis_options.yaml` with:

```yaml
include: package:flutter_lints/flutter.yaml

analyzer:
  language:
    strict-casts: true
    strict-raw-types: true
  errors:
    invalid_annotation_target: ignore

linter:
  rules:
    - prefer_single_quotes
    - avoid_print
    - unawaited_futures
```

- [ ] **Step 4: Ignore build output**

Append to the repo-root `.gitignore`:

```
app/build/
app/.dart_tool/
app/ios/Pods/
app/**/*.g.dart
```

Note: generated `.g.dart` files are ignored because `build_runner` regenerates them; every task that adds a model runs the generator.

- [ ] **Step 5: Verify the toolchain**

Run: `cd app && flutter analyze && dart format --set-exit-if-changed .`
Expected: no issues, no formatting changes.

- [ ] **Step 6: Delete the counter app**

Replace `app/lib/main.dart` with a minimal app that Task 6 replaces once the router exists:

```dart
import 'package:flutter/material.dart';

void main() => runApp(const PayRozgarApp());

class PayRozgarApp extends StatelessWidget {
  const PayRozgarApp({super.key});

  @override
  Widget build(BuildContext context) =>
      const MaterialApp(home: Scaffold(body: Center(child: Text('PayRozgar'))));
}
```

Delete `app/test/widget_test.dart` — it tests the counter app that no longer exists, and v1 has no widget tests.

---

### Task 3: Core — money, errors, theme

These three files have no dependencies on anything else and are the ones most worth getting exactly right, because every screen uses them.

**Files:**
- Create: `app/lib/core/money.dart`
- Create: `app/lib/core/errors.dart`
- Create: `app/lib/core/theme.dart`
- Test: `app/test/money_test.dart`, `app/test/errors_test.dart`

**Interfaces:**
- Produces: `formatPaise(int paise)`, `rupeesToPaise(String input)`, `ApiException`, `messageForCode(String code, {String? fallback})`, `payRozgarTheme`.

- [ ] **Step 1: Write the failing money tests**

`app/test/money_test.dart`:

```dart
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

    test('returns null for input that is not a number', () {
      expect(rupeesToPaise('abc'), isNull);
      expect(rupeesToPaise(''), isNull);
    });

    test('returns null above the int32 ceiling the backend enforces', () {
      expect(rupeesToPaise('99999999999'), isNull);
    });
  });
}
```

- [ ] **Step 2: Run and watch it fail**

Run: `cd app && flutter test test/money_test.dart`
Expected: FAIL, `money.dart` does not exist.

- [ ] **Step 3: Implement `money.dart`**

```dart
import 'package:intl/intl.dart';

/// The backend stores every amount in a Postgres INTEGER, so the client must
/// reject anything larger before it becomes a 422 round trip.
const int int32Max = 2147483647;

final NumberFormat _whole = NumberFormat.decimalPattern('en_IN');

/// Renders integer paise as rupees. Whole amounts drop the decimals, because
/// an owner reading a payslip should see ₹15,000 rather than ₹15,000.00.
String formatPaise(int paise) {
  final sign = paise < 0 ? '-' : '';
  final abs = paise.abs();
  final rupees = abs ~/ 100;
  final remainder = abs % 100;
  if (remainder == 0) {
    return '$sign₹${_whole.format(rupees)}';
  }
  // The paise are appended as a plain two-digit string rather than formatting
  // abs/100 as a double: the value is already an exact integer and there is no
  // reason to round-trip it through binary floating point.
  return '$sign₹${_whole.format(rupees)}.${remainder.toString().padLeft(2, '0')}';
}

/// Parses user-entered rupees into integer paise. Returns null for anything
/// that is not a usable amount, so callers can show a field error rather than
/// guessing. Rounds half away from zero: truncating loses money silently.
///
/// Parses the rupee and paise parts as integers rather than going through
/// `double` arithmetic. Binary floating point cannot represent values like
/// 1.005 exactly, so `(1.005 * 100).round()` lands on 100, not 101 — measured,
/// along with '0.145' giving 14 instead of 15. Working on the decimal string
/// directly avoids it. No double ever touches an amount.
int? rupeesToPaise(String input) {
  final cleaned = input.replaceAll(',', '').replaceAll(RegExp(r'\s'), '');
  if (cleaned.isEmpty) return null;
  if (!RegExp(r'^-?\d+(\.\d+)?$').hasMatch(cleaned)) return null;

  final negative = cleaned.startsWith('-');
  final unsigned = negative ? cleaned.substring(1) : cleaned;
  final parts = unsigned.split('.');
  final rupees = int.tryParse(parts[0].isEmpty ? '0' : parts[0]);
  if (rupees == null) return null;

  // Work in tenths of paise so the last digit can be rounded half away from
  // zero without ever touching a double.
  final fraction = (parts.length > 1 ? parts[1] : '').padRight(3, '0').substring(0, 3);
  final tenthsOfPaise = int.parse(fraction);
  var paise = tenthsOfPaise ~/ 10;
  if (tenthsOfPaise % 10 >= 5) paise += 1;

  var total = rupees * 100 + paise;
  if (total > int32Max) return null;
  if (negative) total = -total;
  return total;
}
```

- [ ] **Step 4: Run the money tests**

Run: `cd app && flutter test test/money_test.dart`
Expected: PASS.

- [ ] **Step 5: Write the failing error tests**

`app/test/errors_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:payrozgar/core/errors.dart';

void main() {
  test('maps a known code to its own copy', () {
    expect(messageForCode('bad_credentials'), 'Wrong phone number or password.');
  });

  test('a known code never leaks the server message', () {
    expect(
      messageForCode('period_finalized', fallback: 'raw server text'),
      isNot(contains('raw server text')),
    );
  });

  test('falls back to the server message for an unknown code', () {
    expect(messageForCode('some_new_code', fallback: 'Server said this.'),
        'Server said this.');
  });

  test('falls back to a generic message when there is nothing else', () {
    expect(messageForCode('some_new_code'), isNotEmpty);
  });

  test('every code the backend can emit has copy', () {
    // Kept in sync by hand with the backend's AppError call sites. A code
    // missing here degrades to the server's own wording, which is English-only
    // and written for developers.
    for (final code in backendErrorCodes) {
      expect(errorMessages.containsKey(code), isTrue, reason: 'no copy for $code');
    }
  });
}
```

- [ ] **Step 6: Implement `errors.dart`**

```dart
/// Thrown by ApiClient for any non-2xx response. `code` is the backend's
/// stable error code; `message` is its own wording, used only as a fallback.
class ApiException implements Exception {
  ApiException({
    required this.code,
    required this.message,
    required this.status,
    this.fields = const {},
  });

  final String code;
  final String message;
  final int status;

  /// Field-level validation errors, from `detail.fields` on a 422.
  final Map<String, String> fields;

  String get userMessage => messageForCode(code, fallback: message);

  @override
  String toString() => 'ApiException($status $code)';
}

/// Every code the backend's AppError call sites and validation handler emit.
/// The test in errors_test.dart asserts each one has copy below.
const backendErrorCodes = <String>[
  'account_disabled',
  'account_exists',
  'already_finalized',
  'already_paid',
  'amount_out_of_range',
  'bad_credentials',
  'bad_month',
  'bad_paid_on',
  'bad_period',
  'forbidden',
  'has_payments',
  'invalid_ot_config',
  'invalid_token',
  'missing_filter',
  'no_account',
  'no_employees',
  'not_an_employee',
  'not_finalized',
  'not_found',
  'period_finalized',
  'period_not_ended',
  'phone_taken',
  'salary_amount_required',
  'too_many_attempts',
  'unauthorized',
  'validation_error',
];

const errorMessages = <String, String>{
  'account_disabled': 'This account has been turned off. Ask the owner to re-enable it.',
  'account_exists': 'This employee already has a login.',
  'already_finalized': 'Payroll for this month is already finalised.',
  'already_paid': 'This payment is already recorded. Reopen the month to change it.',
  'amount_out_of_range': 'The total for this employee is too large. Check their advances and additions for the month.',
  'bad_credentials': 'Wrong phone number or password.',
  'bad_month': 'That month does not look right.',
  'bad_paid_on': 'The payment date must be within the pay period and not in the future.',
  'bad_period': 'That pay period does not look right.',
  'forbidden': 'Only the owner can do this.',
  'has_payments': 'Payments are already recorded for this month, so it cannot be reopened.',
  'invalid_ot_config': 'Set an overtime rate above zero before choosing a flat rate.',
  'invalid_token': 'Your session has expired. Please sign in again.',
  'missing_filter': 'Choose a month or a date first.',
  'no_account': 'This employee does not have a login yet.',
  'no_employees': 'Add an employee before running payroll.',
  'not_an_employee': 'This screen is for staff accounts.',
  'not_finalized': 'This month has not been finalised yet.',
  'not_found': 'We could not find that.',
  'period_finalized': 'Payroll for this month is finalised. Reopen it before making changes.',
  'period_not_ended': 'You can finalise a month only after it has ended.',
  'phone_taken': 'That phone number is already registered.',
  'salary_amount_required': 'Enter the new salary amount when you change the salary type.',
  'too_many_attempts': 'Too many wrong attempts. Try again in a little while.',
  'unauthorized': 'Please sign in to continue.',
  'validation_error': 'Please check the details you entered.',
};

String messageForCode(String code, {String? fallback}) =>
    errorMessages[code] ??
    fallback ??
    'Something went wrong. Please try again.';
```

- [ ] **Step 7: Implement `theme.dart`**

```dart
import 'package:flutter/material.dart';

/// One seed colour, Material 3 defaults, and a larger minimum tap target: the
/// attendance screen is used one-handed, at speed, often on a cheap phone.
final payRozgarTheme = ThemeData(
  useMaterial3: true,
  colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF00695C)),
  visualDensity: VisualDensity.standard,
  inputDecorationTheme: const InputDecorationTheme(border: OutlineInputBorder()),
  filledButtonTheme: FilledButtonThemeData(
    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
  ),
);
```

- [ ] **Step 8: Run all tests and the analyzer**

Run: `cd app && flutter test && flutter analyze && dart format --set-exit-if-changed .`
Expected: all green.

---

### Task 4: Models

**Files:**
- Create: `app/lib/models/token_pair.dart`, `business.dart`, `dashboard.dart`, `employee.dart`, `attendance.dart`, `adjustment.dart`, `payroll.dart`
- Test: `app/test/models_test.dart`

**Interfaces:**
- Produces: `TokenPair`, `Business`, `Dashboard`, `FinalizedPeriod`, `Employee`, `AttendanceRow`, `AttendanceMark`, `Adjustment`, `PayrollLine`, `PayrollPeriod` — each with `fromJson`/`toJson` where the direction is used.

Every field name and type below is taken from the backend schemas; do not rename anything. `Decimal` on the wire arrives as a JSON number or string depending on the field, so `ot_hours` and `ot_multiplier` are parsed as `double` via a converter that accepts both.

- [ ] **Step 1: Write the failing round-trip tests**

`app/test/models_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:payrozgar/models/employee.dart';
import 'package:payrozgar/models/payroll.dart';

void main() {
  test('Employee parses the backend shape', () {
    final employee = Employee.fromJson({
      'id': 1,
      'name': 'Ravi',
      'phone': null,
      'designation': 'Cashier',
      'joining_date': '2026-01-01',
      'salary_type': 'monthly',
      'salary_amount_paise': 1500000,
      'ot_mode': 'flat',
      'ot_rate_paise': 8000,
      'ot_multiplier': '1.00',
      'is_active': true,
      'has_login': false,
    });
    expect(employee.name, 'Ravi');
    expect(employee.salaryAmountPaise, 1500000);
    expect(employee.otMultiplier, 1.0);
    expect(employee.joiningDate, DateTime(2026, 1, 1));
  });

  test('ot_multiplier parses whether it arrives as a string or a number', () {
    Employee parseWith(Object value) => Employee.fromJson({
          'id': 1,
          'name': 'R',
          'phone': null,
          'designation': null,
          'joining_date': '2026-01-01',
          'salary_type': 'monthly',
          'salary_amount_paise': 1,
          'ot_mode': 'multiplier',
          'ot_rate_paise': 0,
          'ot_multiplier': value,
          'is_active': true,
          'has_login': false,
        });
    expect(parseWith('2.50').otMultiplier, 2.5);
    expect(parseWith(2.5).otMultiplier, 2.5);
  });

  test('PayrollLine keeps its period label and null item_id on a draft', () {
    final line = PayrollLine.fromJson({
      'item_id': null,
      'employee_id': 3,
      'employee_name': 'Ravi',
      'period_year': null,
      'period_month': null,
      'base_paise': 1500000,
      'present_days': 26,
      'absent_days': 0,
      'half_days': 0,
      'paid_leave_days': 0,
      'unpaid_leave_days': 0,
      'day_rate_paise': 48387,
      'ot_hours': '10.00',
      'ot_rate_paise': 8000,
      'ot_amount_paise': 80000,
      'additions_paise': 0,
      'advances_paise': 200000,
      'deductions_paise': 0,
      'net_paise': 1380000,
      'payment_status': 'unpaid',
      'paid_on': null,
      'method': null,
      'reference': null,
    });
    expect(line.itemId, isNull);
    expect(line.isDraft, isTrue);
    expect(line.otHours, 10.0);
    expect(line.netPaise, 1380000);
  });
}
```

- [ ] **Step 2: Run and watch it fail**

Run: `cd app && flutter test test/models_test.dart`
Expected: FAIL, models do not exist.

- [ ] **Step 3: Write the shared converter**

`app/lib/models/converters.dart`:

```dart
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
```

- [ ] **Step 4: Write `employee.dart`**

```dart
import 'package:json_annotation/json_annotation.dart';

import 'converters.dart';

part 'employee.g.dart';

@JsonSerializable(fieldRename: FieldRename.snake)
class Employee {
  Employee({
    required this.id,
    required this.name,
    required this.phone,
    required this.designation,
    required this.joiningDate,
    required this.salaryType,
    required this.salaryAmountPaise,
    required this.otMode,
    required this.otRatePaise,
    required this.otMultiplier,
    required this.isActive,
    required this.hasLogin,
  });

  factory Employee.fromJson(Map<String, dynamic> json) => _$EmployeeFromJson(json);

  final int id;
  final String name;
  final String? phone;
  final String? designation;

  @JsonKey(fromJson: dateFromJson, toJson: dateToJson)
  final DateTime joiningDate;

  /// 'monthly' | 'daily'
  final String salaryType;
  final int salaryAmountPaise;

  /// 'flat' | 'multiplier'
  final String otMode;
  final int otRatePaise;

  @JsonKey(fromJson: decimalFromJson, toJson: decimalToJson)
  final double otMultiplier;

  final bool isActive;
  final bool hasLogin;

  Map<String, dynamic> toJson() => _$EmployeeToJson(this);
}
```

- [ ] **Step 5: Write `payroll.dart`**

```dart
import 'package:json_annotation/json_annotation.dart';

import 'converters.dart';

part 'payroll.g.dart';

@JsonSerializable(fieldRename: FieldRename.snake)
class PayrollLine {
  PayrollLine({
    required this.itemId,
    required this.employeeId,
    required this.employeeName,
    required this.periodYear,
    required this.periodMonth,
    required this.basePaise,
    required this.presentDays,
    required this.absentDays,
    required this.halfDays,
    required this.paidLeaveDays,
    required this.unpaidLeaveDays,
    required this.dayRatePaise,
    required this.otHours,
    required this.otRatePaise,
    required this.otAmountPaise,
    required this.additionsPaise,
    required this.advancesPaise,
    required this.deductionsPaise,
    required this.netPaise,
    required this.paymentStatus,
    required this.paidOn,
    required this.method,
    required this.reference,
  });

  factory PayrollLine.fromJson(Map<String, dynamic> json) =>
      _$PayrollLineFromJson(json);

  /// Null on a draft line — a draft is computed, never stored.
  final int? itemId;
  final int employeeId;
  final String employeeName;

  /// Null on a draft line; the period endpoint carries the label instead.
  final int? periodYear;
  final int? periodMonth;

  final int basePaise;
  final int presentDays;
  final int absentDays;
  final int halfDays;
  final int paidLeaveDays;
  final int unpaidLeaveDays;
  final int dayRatePaise;

  @JsonKey(fromJson: decimalFromJson, toJson: decimalToJson)
  final double otHours;

  final int otRatePaise;
  final int otAmountPaise;
  final int additionsPaise;
  final int advancesPaise;
  final int deductionsPaise;
  final int netPaise;

  /// 'unpaid' | 'paid'
  final String paymentStatus;

  @JsonKey(fromJson: nullableDateFromJson, toJson: nullableDateToJson)
  final DateTime? paidOn;

  final String? method;
  final String? reference;

  bool get isDraft => itemId == null;
  bool get isPaid => paymentStatus == 'paid';

  Map<String, dynamic> toJson() => _$PayrollLineToJson(this);
}

@JsonSerializable(fieldRename: FieldRename.snake)
class PayrollPeriod {
  PayrollPeriod({
    required this.year,
    required this.month,
    required this.status,
    required this.fullyPaid,
    required this.totalNetPaise,
    required this.items,
  });

  factory PayrollPeriod.fromJson(Map<String, dynamic> json) =>
      _$PayrollPeriodFromJson(json);

  final int year;
  final int month;

  /// 'draft' | 'finalized'
  final String status;
  final bool fullyPaid;
  final int totalNetPaise;
  final List<PayrollLine> items;

  bool get isFinalized => status == 'finalized';
}
```

- [ ] **Step 6: Write the remaining models**

`app/lib/models/token_pair.dart`:

```dart
import 'package:json_annotation/json_annotation.dart';

part 'token_pair.g.dart';

@JsonSerializable(fieldRename: FieldRename.snake)
class TokenPair {
  TokenPair({
    required this.accessToken,
    required this.refreshToken,
    required this.role,
  });

  factory TokenPair.fromJson(Map<String, dynamic> json) =>
      _$TokenPairFromJson(json);

  final String accessToken;
  final String refreshToken;

  /// 'owner' | 'employee' — selects the shell at login, once.
  final String role;

  Map<String, dynamic> toJson() => _$TokenPairToJson(this);
}
```

`app/lib/models/attendance.dart`:

```dart
import 'package:json_annotation/json_annotation.dart';

import 'converters.dart';

part 'attendance.g.dart';

@JsonSerializable(fieldRename: FieldRename.snake)
class AttendanceRow {
  AttendanceRow({
    required this.id,
    required this.employeeId,
    required this.date,
    required this.status,
    required this.leaveIsPaid,
    required this.otHours,
    required this.note,
  });

  factory AttendanceRow.fromJson(Map<String, dynamic> json) =>
      _$AttendanceRowFromJson(json);

  final int id;
  final int employeeId;

  @JsonKey(fromJson: dateFromJson, toJson: dateToJson)
  final DateTime date;

  /// 'present' | 'absent' | 'half_day' | 'leave'
  final String status;
  final bool leaveIsPaid;

  @JsonKey(fromJson: decimalFromJson, toJson: decimalToJson)
  final double otHours;

  final String? note;
}

/// One row of a bulk upsert. The backend rejects the whole payload if an
/// employee_id repeats, so callers must send at most one mark per employee.
@JsonSerializable(fieldRename: FieldRename.snake)
class AttendanceMark {
  AttendanceMark({
    required this.employeeId,
    required this.status,
    this.leaveIsPaid = false,
    this.otHours = 0,
    this.note,
  });

  final int employeeId;
  final String status;
  final bool leaveIsPaid;

  @JsonKey(toJson: decimalToJson)
  final double otHours;

  final String? note;

  Map<String, dynamic> toJson() => _$AttendanceMarkToJson(this);

  AttendanceMark copyWith({String? status, bool? leaveIsPaid, double? otHours}) =>
      AttendanceMark(
        employeeId: employeeId,
        status: status ?? this.status,
        leaveIsPaid: leaveIsPaid ?? this.leaveIsPaid,
        otHours: otHours ?? this.otHours,
        note: note,
      );
}
```

`app/lib/models/adjustment.dart`:

```dart
import 'package:json_annotation/json_annotation.dart';

import 'converters.dart';

part 'adjustment.g.dart';

@JsonSerializable(fieldRename: FieldRename.snake)
class Adjustment {
  Adjustment({
    required this.id,
    required this.employeeId,
    required this.kind,
    required this.amountPaise,
    required this.date,
    required this.reason,
    required this.createdAt,
  });

  factory Adjustment.fromJson(Map<String, dynamic> json) =>
      _$AdjustmentFromJson(json);

  final int id;
  final int employeeId;

  /// 'advance' | 'deduction' | 'addition' — all stored positive; the engine
  /// subtracts advances and deductions and adds additions.
  final String kind;
  final int amountPaise;

  @JsonKey(fromJson: dateFromJson, toJson: dateToJson)
  final DateTime date;

  final String? reason;

  /// A full timestamp, not a date — AdjustmentOut sends created_at, and
  /// json_serializable handles DateTime natively without a converter.
  final DateTime createdAt;
}
```

`app/lib/models/business.dart`:

```dart
import 'package:json_annotation/json_annotation.dart';

part 'business.g.dart';

@JsonSerializable(fieldRename: FieldRename.snake)
class Business {
  Business({
    required this.id,
    required this.name,
    required this.category,
    required this.phone,
    required this.address,
    required this.normalHoursPerDay,
    required this.recoveryEmail,
  });

  factory Business.fromJson(Map<String, dynamic> json) =>
      _$BusinessFromJson(json);

  final int id;
  final String name;
  final String category;
  final String phone;
  final String? address;
  final int normalHoursPerDay;
  final String? recoveryEmail;
}
```

`app/lib/models/dashboard.dart`:

```dart
import 'package:json_annotation/json_annotation.dart';

import 'converters.dart';

part 'dashboard.g.dart';

@JsonSerializable(fieldRename: FieldRename.snake)
class FinalizedPeriod {
  FinalizedPeriod({
    required this.periodYear,
    required this.periodMonth,
    required this.totalPayablePaise,
    required this.unpaidCount,
    required this.unpaidTotalPaise,
  });

  factory FinalizedPeriod.fromJson(Map<String, dynamic> json) =>
      _$FinalizedPeriodFromJson(json);

  final int periodYear;
  final int periodMonth;
  final int totalPayablePaise;
  final int unpaidCount;
  final int unpaidTotalPaise;
}

@JsonSerializable(fieldRename: FieldRename.snake)
class Dashboard {
  Dashboard({
    required this.periodYear,
    required this.periodMonth,
    required this.payrollStatus,
    required this.activeEmployees,
    required this.totalPayablePaise,
    required this.markedToday,
    required this.monthOtHours,
    required this.lastFinalized,
  });

  factory Dashboard.fromJson(Map<String, dynamic> json) =>
      _$DashboardFromJson(json);

  final int periodYear;
  final int periodMonth;
  final String payrollStatus;
  final int activeEmployees;
  final int totalPayablePaise;
  final int markedToday;

  @JsonKey(fromJson: decimalFromJson, toJson: decimalToJson)
  final double monthOtHours;

  /// Null until the shop has finalised at least one month. Payment tracking
  /// lives here because the current month can never be finalised while running.
  final FinalizedPeriod? lastFinalized;
}
```

- [ ] **Step 7: Generate and test**

```bash
cd app && dart run build_runner build --delete-conflicting-outputs && flutter test
```
Expected: generation succeeds, all tests pass.

---

### Task 5: API client with token refresh

The single most subtle file in the client. Get the refresh behaviour wrong and users are logged out at random, or two concurrent 401s each burn a refresh token.

**Files:**
- Create: `app/lib/core/token_store.dart`
- Create: `app/lib/core/api_client.dart`
- Test: `app/test/api_client_test.dart`

**Interfaces:**
- Consumes: `ApiException` (Task 3), `TokenPair` (Task 4).
- Produces: `TokenStore` (`read`, `save`, `clear`), `ApiClient` with `get/post/patch/put/delete` returning decoded JSON and throwing `ApiException` on failure.

- [ ] **Step 1: Write the failing interceptor tests**

`app/test/api_client_test.dart`:

```dart
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:payrozgar/core/api_client.dart';
import 'package:payrozgar/core/errors.dart';
import 'package:payrozgar/core/token_store.dart';

/// An in-memory TokenStore so tests never touch the keychain.
class FakeTokenStore implements TokenStore {
  FakeTokenStore({this.access = 'access-1', this.refresh = 'refresh-1'});
  String? access;
  String? refresh;
  int clearCount = 0;

  @override
  Future<({String? access, String? refresh})> read() async =>
      (access: access, refresh: refresh);

  @override
  Future<void> save(String accessToken, String refreshToken) async {
    access = accessToken;
    refresh = refreshToken;
  }

  @override
  Future<void> clear() async {
    access = null;
    refresh = null;
    clearCount++;
  }
}

void main() {
  late FakeTokenStore store;
  late ApiClient client;
  late List<RequestOptions> seen;

  setUp(() {
    store = FakeTokenStore();
    seen = [];
    client = ApiClient(baseUrl: 'http://test', store: store);
  });

  test('attaches the access token as a bearer header', () async {
    client.dio.httpClientAdapter = _Adapter((options) {
      seen.add(options);
      return _json(200, {'ok': true});
    });

    await client.get('/dashboard');

    expect(seen.single.headers['Authorization'], 'Bearer access-1');
  });

  test('refreshes once on 401 invalid_token and replays the request', () async {
    var call = 0;
    client.dio.httpClientAdapter = _Adapter((options) {
      seen.add(options);
      if (options.path.endsWith('/auth/refresh')) {
        return _json(200, {
          'access_token': 'access-2',
          'refresh_token': 'refresh-2',
          'role': 'owner',
        });
      }
      call++;
      if (call == 1) {
        return _json(401, {'code': 'invalid_token', 'message': 'expired', 'detail': {}});
      }
      return _json(200, {'ok': true});
    });

    final body = await client.get('/dashboard');

    expect(body, {'ok': true});
    expect(store.access, 'access-2');
    // Original, refresh, replay — and the replay carries the NEW token.
    expect(seen.length, 3);
    expect(seen.last.headers['Authorization'], 'Bearer access-2');
  });

  test('a failed refresh clears the session exactly once and throws', () async {
    client.dio.httpClientAdapter = _Adapter((options) {
      if (options.path.endsWith('/auth/refresh')) {
        return _json(401, {'code': 'invalid_token', 'message': 'nope', 'detail': {}});
      }
      return _json(401, {'code': 'invalid_token', 'message': 'expired', 'detail': {}});
    });

    await expectLater(client.get('/dashboard'), throwsA(isA<ApiException>()));
    expect(store.clearCount, 1);
    expect(store.access, isNull);
  });

  test('two concurrent 401s trigger only ONE refresh call', () async {
    var refreshCalls = 0;
    var firstAttempt = <String, bool>{};
    client.dio.httpClientAdapter = _Adapter((options) async {
      if (options.path.endsWith('/auth/refresh')) {
        refreshCalls++;
        await Future<void>.delayed(const Duration(milliseconds: 20));
        return _json(200, {
          'access_token': 'access-2',
          'refresh_token': 'refresh-2',
          'role': 'owner',
        });
      }
      if (firstAttempt[options.path] != true) {
        firstAttempt[options.path] = true;
        return _json(401, {'code': 'invalid_token', 'message': 'expired', 'detail': {}});
      }
      return _json(200, {'ok': true});
    });

    await Future.wait([client.get('/a'), client.get('/b')]);

    // Burning two refresh tokens for one expiry logs the user out on the next
    // request, because the second refresh invalidates the first one's result.
    expect(refreshCalls, 1);
  });

  test('does not attempt refresh for a non-auth 401', () async {
    var refreshCalls = 0;
    client.dio.httpClientAdapter = _Adapter((options) {
      if (options.path.endsWith('/auth/refresh')) refreshCalls++;
      return _json(401, {
        'code': 'account_disabled',
        'message': 'off',
        'detail': {},
      });
    });

    await expectLater(client.get('/dashboard'), throwsA(isA<ApiException>()));
    expect(refreshCalls, 0);
  });

  test('surfaces the backend error shape as an ApiException', () async {
    client.dio.httpClientAdapter = _Adapter((options) => _json(409, {
          'code': 'period_finalized',
          'message': 'Payroll for 2026-05 is finalized.',
          'detail': {},
        }));

    try {
      await client.post('/adjustments', body: {});
      fail('expected ApiException');
    } on ApiException catch (error) {
      expect(error.code, 'period_finalized');
      expect(error.status, 409);
      expect(error.userMessage, contains('finalised'));
    }
  });

  test('lifts detail.fields out of a 422 for form-level errors', () async {
    client.dio.httpClientAdapter = _Adapter((options) => _json(422, {
          'code': 'validation_error',
          'message': 'Please check the details you entered.',
          'detail': {
            'fields': [
              {'loc': ['body', 'password'], 'msg': 'too short'},
            ],
          },
        }));

    try {
      await client.post('/auth/login', body: {});
      fail('expected ApiException');
    } on ApiException catch (error) {
      expect(error.fields['password'], 'too short');
    }
  });
}
```

Add the adapter helpers at the bottom of the same file:

```dart
typedef _Handler = FutureOr<ResponseBody> Function(RequestOptions options);

class _Adapter implements HttpClientAdapter {
  _Adapter(this.handler);
  final _Handler handler;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? stream,
          Future<void>? cancelFuture) async =>
      handler(options);
}

ResponseBody _json(int status, Map<String, dynamic> body) => ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
```

with imports `dart:async`, `dart:convert`, `dart:typed_data` at the top.

- [ ] **Step 2: Run and watch it fail**

Run: `cd app && flutter test test/api_client_test.dart`
Expected: FAIL, `api_client.dart` does not exist.

- [ ] **Step 3: Implement `token_store.dart`**

```dart
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// An interface so tests can substitute an in-memory store; the keychain is
/// not available in a unit test process.
abstract class TokenStore {
  Future<({String? access, String? refresh})> read();
  Future<void> save(String accessToken, String refreshToken);
  Future<void> clear();
}

class SecureTokenStore implements TokenStore {
  SecureTokenStore([FlutterSecureStorage? storage])
      : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  static const _accessKey = 'access_token';
  static const _refreshKey = 'refresh_token';

  @override
  Future<({String? access, String? refresh})> read() async => (
        access: await _storage.read(key: _accessKey),
        refresh: await _storage.read(key: _refreshKey),
      );

  @override
  Future<void> save(String accessToken, String refreshToken) async {
    await _storage.write(key: _accessKey, value: accessToken);
    await _storage.write(key: _refreshKey, value: refreshToken);
  }

  @override
  Future<void> clear() async {
    await _storage.delete(key: _accessKey);
    await _storage.delete(key: _refreshKey);
  }
}
```

- [ ] **Step 4: Implement `api_client.dart`**

```dart
import 'dart:async';

import 'package:dio/dio.dart';

import 'errors.dart';
import 'token_store.dart';

/// Called when the session cannot be recovered, so the app can route to login.
typedef SessionExpiredCallback = void Function();

class ApiClient {
  ApiClient({
    required String baseUrl,
    required TokenStore store,
    this.onSessionExpired,
  })  : _store = store,
        dio = Dio(BaseOptions(
          baseUrl: baseUrl,
          connectTimeout: const Duration(seconds: 10),
          receiveTimeout: const Duration(seconds: 20),
          // Never throw on status: every response is inspected here so the
          // error shape is decoded in exactly one place.
          validateStatus: (_) => true,
        )) {
    dio.interceptors.add(InterceptorsWrapper(onRequest: _attachToken));
  }

  final Dio dio;
  final TokenStore _store;
  final SessionExpiredCallback? onSessionExpired;

  /// Guards the refresh so N concurrent 401s produce ONE refresh call. Burning
  /// a second refresh token invalidates the first one's result and logs the
  /// user out on their next request.
  Future<bool>? _refreshInFlight;

  Future<void> _attachToken(
      RequestOptions options, RequestInterceptorHandler handler) async {
    if (options.extra['skipAuth'] != true) {
      final tokens = await _store.read();
      if (tokens.access != null) {
        options.headers['Authorization'] = 'Bearer ${tokens.access}';
      }
    }
    handler.next(options);
  }

  Future<dynamic> get(String path, {Map<String, dynamic>? query}) =>
      _send('GET', path, query: query);

  Future<dynamic> post(String path, {Object? body, bool skipAuth = false}) =>
      _send('POST', path, body: body, skipAuth: skipAuth);

  Future<dynamic> patch(String path, {Object? body}) =>
      _send('PATCH', path, body: body);

  Future<dynamic> put(String path, {Object? body}) =>
      _send('PUT', path, body: body);

  Future<dynamic> delete(String path) => _send('DELETE', path);

  Future<dynamic> _send(
    String method,
    String path, {
    Object? body,
    Map<String, dynamic>? query,
    bool skipAuth = false,
    bool isRetry = false,
  }) async {
    final response = await dio.request<dynamic>(
      path,
      data: body,
      queryParameters: query,
      options: Options(method: method, extra: {'skipAuth': skipAuth}),
    );

    if (response.statusCode != null &&
        response.statusCode! >= 200 &&
        response.statusCode! < 300) {
      return response.data;
    }

    final error = _toException(response);

    // Only an expired/!invalid access token is recoverable. account_disabled,
    // unauthorized and forbidden are decisions, not staleness.
    final recoverable =
        error.status == 401 && error.code == 'invalid_token' && !skipAuth;
    if (recoverable && !isRetry) {
      final refreshed = await _refreshOnce();
      if (refreshed) {
        return _send(method, path,
            body: body, query: query, skipAuth: skipAuth, isRetry: true);
      }
    }

    throw error;
  }

  Future<bool> _refreshOnce() {
    return _refreshInFlight ??= _doRefresh().whenComplete(() {
      _refreshInFlight = null;
    });
  }

  Future<bool> _doRefresh() async {
    final tokens = await _store.read();
    if (tokens.refresh == null) {
      await _endSession();
      return false;
    }

    final response = await dio.post<dynamic>(
      '/auth/refresh',
      data: {'refresh_token': tokens.refresh},
      options: Options(extra: {'skipAuth': true}),
    );

    final status = response.statusCode ?? 0;
    if (status < 200 || status >= 300) {
      await _endSession();
      return false;
    }

    final data = response.data as Map<String, dynamic>;
    await _store.save(
      data['access_token'] as String,
      data['refresh_token'] as String,
    );
    return true;
  }

  Future<void> _endSession() async {
    await _store.clear();
    onSessionExpired?.call();
  }

  ApiException _toException(Response<dynamic> response) {
    final status = response.statusCode ?? 0;
    final data = response.data;
    if (data is! Map<String, dynamic>) {
      return ApiException(
        code: 'network_error',
        message: 'Could not reach the server.',
        status: status,
      );
    }
    return ApiException(
      code: data['code'] as String? ?? 'unknown',
      message: data['message'] as String? ?? '',
      status: status,
      fields: _fieldsFrom(data['detail']),
    );
  }

  /// Turns the backend's `detail.fields` list into a field -> message map the
  /// forms can index by name.
  Map<String, String> _fieldsFrom(Object? detail) {
    if (detail is! Map<String, dynamic>) return const {};
    final fields = detail['fields'];
    if (fields is! List) return const {};
    final result = <String, String>{};
    for (final entry in fields) {
      if (entry is! Map) continue;
      final loc = entry['loc'];
      final name = loc is List && loc.isNotEmpty ? loc.last.toString() : null;
      if (name != null) result[name] = entry['msg']?.toString() ?? '';
    }
    return result;
  }
}
```

- [ ] **Step 5: Run the tests**

Run: `cd app && flutter test test/api_client_test.dart`
Expected: PASS, all seven tests.

- [ ] **Step 6: Prove the concurrency guard is load-bearing**

Replace `_refreshInFlight ??= ...` with an unguarded `_doRefresh()`, confirm by checksum that the file changed, run the tests, confirm `two concurrent 401s trigger only ONE refresh call` fails, then restore and confirm the checksum matches the original. A test that passes with the guard removed is not testing the guard.

---

### Task 6: Providers, router, and the two role shells

**Files:**
- Create: `app/lib/core/providers.dart`
- Create: `app/lib/core/router.dart`
- Create: `app/lib/features/auth/auth_controller.dart`
- Create: `app/lib/features/auth/login_screen.dart`
- Create: `app/lib/features/auth/register_screen.dart`
- Create: `app/lib/features/shell/owner_shell.dart`
- Create: `app/lib/features/shell/employee_shell.dart`
- Modify: `app/lib/main.dart`

**Interfaces:**
- Consumes: `ApiClient`, `TokenStore`, `TokenPair`.
- Produces: `apiClientProvider`, `authControllerProvider` exposing `AuthState`, `routerProvider`. Every later feature reads `apiClientProvider` for its repository.

**Role handling:** login resolves `role` once and the router picks a shell. No widget anywhere calls `if (role == 'owner')`. A logged-out user can reach only `/login` and `/register`; an owner cannot reach employee routes and vice versa, enforced in `redirect`.

- [ ] **Step 1: Write `providers.dart`**

```dart
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'api_client.dart';
import 'token_store.dart';

/// Override in main() for a non-default backend (a device on the same LAN
/// cannot reach the host's localhost).
final baseUrlProvider = Provider<String>((ref) => 'http://10.0.2.2:8000');

final tokenStoreProvider = Provider<TokenStore>((ref) => SecureTokenStore());

final apiClientProvider = Provider<ApiClient>((ref) {
  return ApiClient(
    baseUrl: ref.watch(baseUrlProvider),
    store: ref.watch(tokenStoreProvider),
    onSessionExpired: () => ref.read(authControllerProvider.notifier).forceSignOut(),
  );
});
```

(`authControllerProvider` is defined in the next step; the import is circular-free because it lives in the same library once both files are in `core/`/`features/auth/` and `providers.dart` imports it — add `import '../features/auth/auth_controller.dart';`.)

- [ ] **Step 2: Write `auth_controller.dart`**

```dart
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';
import '../../core/token_store.dart';
import '../../models/token_pair.dart';

/// Signed-out is a state, not an error: the app opens here on first run.
sealed class AuthState {
  const AuthState();
}

class AuthLoading extends AuthState {
  const AuthLoading();
}

class SignedOut extends AuthState {
  const SignedOut();
}

class SignedIn extends AuthState {
  const SignedIn(this.role);

  /// 'owner' | 'employee'
  final String role;

  bool get isOwner => role == 'owner';
}

final authControllerProvider =
    AsyncNotifierProvider<AuthController, AuthState>(AuthController.new);

class AuthController extends AsyncNotifier<AuthState> {
  @override
  Future<AuthState> build() async {
    final tokens = await ref.read(tokenStoreProvider).read();
    if (tokens.access == null || tokens.refresh == null) {
      return const SignedOut();
    }
    // The role is not in secure storage; ask the API who this is. If the token
    // is stale the client refreshes it, and if that fails we land signed out.
    try {
      await ref.read(apiClientProvider).get('/business');
      return const SignedIn('owner');
    } catch (_) {
      try {
        await ref.read(apiClientProvider).get('/me');
        return const SignedIn('employee');
      } catch (_) {
        await ref.read(tokenStoreProvider).clear();
        return const SignedOut();
      }
    }
  }

  Future<void> login(String phone, String password) async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(() async {
      final body = await ref.read(apiClientProvider).post(
            '/auth/login',
            body: {'phone': phone, 'password': password},
            skipAuth: true,
          );
      final tokens = TokenPair.fromJson(body as Map<String, dynamic>);
      await ref.read(tokenStoreProvider).save(tokens.accessToken, tokens.refreshToken);
      return SignedIn(tokens.role);
    });
  }

  Future<void> registerBusiness({
    required String businessName,
    required String category,
    required String ownerPhone,
    required String password,
    String? address,
  }) async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(() async {
      final body = await ref.read(apiClientProvider).post(
        '/auth/register-business',
        skipAuth: true,
        body: {
          'business_name': businessName,
          'category': category,
          'owner_phone': ownerPhone,
          'password': password,
          if (address != null && address.isNotEmpty) 'address': address,
        },
      );
      final tokens = TokenPair.fromJson(body as Map<String, dynamic>);
      await ref.read(tokenStoreProvider).save(tokens.accessToken, tokens.refreshToken);
      return SignedIn(tokens.role);
    });
  }

  Future<void> signOut() async {
    await ref.read(tokenStoreProvider).clear();
    state = const AsyncData(SignedOut());
  }

  /// Called by ApiClient when a refresh fails: the session is already gone.
  void forceSignOut() => state = const AsyncData(SignedOut());
}
```

- [ ] **Step 3: Write `router.dart`**

```dart
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../features/attendance/attendance_screen.dart';
import '../features/auth/auth_controller.dart';
import '../features/auth/login_screen.dart';
import '../features/auth/register_screen.dart';
import '../features/dashboard/dashboard_screen.dart';
import '../features/employees/employee_form_screen.dart';
import '../features/employees/employees_screen.dart';
import '../features/me/my_attendance_screen.dart';
import '../features/me/my_payslips_screen.dart';
import '../features/me/profile_screen.dart';
import '../features/payroll/payroll_screen.dart';
import '../features/payslip/payslip_screen.dart';
import '../features/settings/settings_screen.dart';
import '../features/shell/employee_shell.dart';
import '../features/shell/owner_shell.dart';

final routerProvider = Provider<GoRouter>((ref) {
  return GoRouter(
    initialLocation: '/login',
    refreshListenable: _AuthListenable(ref),
    redirect: (context, state) {
      final auth = ref.read(authControllerProvider).valueOrNull;
      if (auth == null) return null; // still resolving

      final atAuthScreen =
          state.matchedLocation == '/login' || state.matchedLocation == '/register';

      if (auth is SignedOut) return atAuthScreen ? null : '/login';

      final signedIn = auth as SignedIn;
      final inEmployeeArea = state.matchedLocation.startsWith('/me');

      // The role picks the shell once, here. No widget re-checks it.
      if (atAuthScreen) return signedIn.isOwner ? '/dashboard' : '/me';
      if (signedIn.isOwner && inEmployeeArea) return '/dashboard';
      if (!signedIn.isOwner && !inEmployeeArea) return '/me';
      return null;
    },
    routes: [
      GoRoute(path: '/login', builder: (_, __) => const LoginScreen()),
      GoRoute(path: '/register', builder: (_, __) => const RegisterScreen()),
      ShellRoute(
        builder: (_, state, child) => OwnerShell(location: state.matchedLocation, child: child),
        routes: [
          GoRoute(path: '/dashboard', builder: (_, __) => const DashboardScreen()),
          GoRoute(path: '/employees', builder: (_, __) => const EmployeesScreen()),
          GoRoute(
            path: '/employees/new',
            builder: (_, __) => const EmployeeFormScreen(employeeId: null),
          ),
          GoRoute(
            path: '/employees/:id/edit',
            builder: (_, state) => EmployeeFormScreen(
              employeeId: int.parse(state.pathParameters['id']!),
            ),
          ),
          GoRoute(path: '/attendance', builder: (_, __) => const AttendanceScreen()),
          GoRoute(path: '/payroll', builder: (_, __) => const PayrollScreen()),
          GoRoute(
            path: '/payroll/:year/:month/line/:employeeId',
            builder: (_, state) => PayslipScreen(
              year: int.parse(state.pathParameters['year']!),
              month: int.parse(state.pathParameters['month']!),
              employeeId: int.parse(state.pathParameters['employeeId']!),
            ),
          ),
          GoRoute(path: '/settings', builder: (_, __) => const SettingsScreen()),
        ],
      ),
      ShellRoute(
        builder: (_, state, child) =>
            EmployeeShell(location: state.matchedLocation, child: child),
        routes: [
          GoRoute(path: '/me', builder: (_, __) => const MyAttendanceScreen()),
          GoRoute(path: '/me/payslips', builder: (_, __) => const MyPayslipsScreen()),
          GoRoute(path: '/me/profile', builder: (_, __) => const ProfileScreen()),
        ],
      ),
    ],
  );
});

/// Bridges Riverpod state changes into go_router's Listenable-based refresh.
class _AuthListenable extends ChangeNotifier {
  _AuthListenable(Ref ref) {
    ref.listen(authControllerProvider, (_, __) => notifyListeners());
  }
}
```

Add `import 'package:flutter/foundation.dart';` for `ChangeNotifier`.

- [ ] **Step 4: Write the two shells**

`app/lib/features/shell/owner_shell.dart`:

```dart
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

class OwnerShell extends StatelessWidget {
  const OwnerShell({required this.child, required this.location, super.key});

  final Widget child;
  final String location;

  static const _tabs = [
    ('/dashboard', Icons.home_outlined, 'Home'),
    ('/attendance', Icons.how_to_reg_outlined, 'Attendance'),
    ('/employees', Icons.people_outline, 'Staff'),
    ('/payroll', Icons.payments_outlined, 'Payroll'),
    ('/settings', Icons.settings_outlined, 'Settings'),
  ];

  int get _index {
    final match = _tabs.indexWhere((tab) => location.startsWith(tab.$1));
    return match < 0 ? 0 : match;
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: child,
        bottomNavigationBar: NavigationBar(
          selectedIndex: _index,
          onDestinationSelected: (i) => context.go(_tabs[i].$1),
          destinations: [
            for (final tab in _tabs)
              NavigationDestination(icon: Icon(tab.$2), label: tab.$3),
          ],
        ),
      );
}
```

`app/lib/features/shell/employee_shell.dart` is the same shape with three tabs: `/me` (Attendance), `/me/payslips` (Payslips), `/me/profile` (Profile). Write it out in full rather than sharing a base class — two small widgets are clearer than one parameterised one.

- [ ] **Step 5: Write the login and register screens**

`login_screen.dart` is a `ConsumerStatefulWidget` with phone and password fields, a submit button that calls `authControllerProvider.notifier.login`, a link to `/register`, and an error line that renders `ApiException.userMessage`. Show a loading state while `authControllerProvider` is `AsyncLoading`. The `too_many_attempts` message is shown as-is from `errors.dart` — the backend deliberately returns it only when the password was correct, so it is safe to display.

`register_screen.dart` collects business name, category, owner phone, password and optional address, and calls `registerBusiness`. Category is a dropdown of `kirana`, `chemist`, `bakery`, `workshop`, `cafe`, `other`. Field errors from `ApiException.fields` are attached to the matching `TextFormField` via `errorText`.

- [ ] **Step 6: Wire `main.dart`**

```dart
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/router.dart';
import 'core/theme.dart';

void main() => runApp(const ProviderScope(child: PayRozgarApp()));

class PayRozgarApp extends ConsumerWidget {
  const PayRozgarApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => MaterialApp.router(
        title: 'PayRozgar',
        theme: payRozgarTheme,
        routerConfig: ref.watch(routerProvider),
      );
}
```

- [ ] **Step 7: Run it against the real backend**

Start the backend (`cd backend && .venv/bin/uvicorn app.main:app --reload`) and the test database, then `cd app && flutter run`. Register a business, confirm you land on the owner shell, kill and relaunch the app, and confirm you are still signed in. Then create an employee login through the API, sign in as that account, and confirm you land on the employee shell and cannot navigate to `/dashboard`.

---

### Task 7: Repositories

One repository per resource, each a thin typed wrapper over `ApiClient`. They exist so no widget builds a URL.

**Files:**
- Create: `app/lib/data/employee_repository.dart`, `attendance_repository.dart`, `adjustment_repository.dart`, `payroll_repository.dart`, `business_repository.dart`, `me_repository.dart`

**Interfaces:**
- Consumes: `apiClientProvider`, all models.
- Produces: a provider per repository, e.g. `employeeRepositoryProvider`.

- [ ] **Step 1: Write `employee_repository.dart`**

```dart
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/api_client.dart';
import '../core/providers.dart';
import '../models/employee.dart';

final employeeRepositoryProvider = Provider(
  (ref) => EmployeeRepository(ref.watch(apiClientProvider)),
);

class EmployeeRepository {
  EmployeeRepository(this._api);
  final ApiClient _api;

  Future<List<Employee>> list({bool includeInactive = false}) async {
    final body = await _api.get('/employees',
        query: includeInactive ? {'include_inactive': true} : null);
    return (body as List).map((e) => Employee.fromJson(e as Map<String, dynamic>)).toList();
  }

  Future<Employee> get(int id) async =>
      Employee.fromJson(await _api.get('/employees/$id') as Map<String, dynamic>);

  Future<Employee> create(Map<String, dynamic> payload) async =>
      Employee.fromJson(await _api.post('/employees', body: payload) as Map<String, dynamic>);

  /// Send only the fields that changed. The backend rejects unknown fields with
  /// a 422 rather than ignoring them, and requires salary_amount_paise whenever
  /// salary_type changes.
  Future<Employee> update(int id, Map<String, dynamic> changes) async =>
      Employee.fromJson(
          await _api.patch('/employees/$id', body: changes) as Map<String, dynamic>);

  Future<Employee> deactivate(int id) async => Employee.fromJson(
      await _api.post('/employees/$id/deactivate') as Map<String, dynamic>);

  Future<Employee> reactivate(int id) async => Employee.fromJson(
      await _api.post('/employees/$id/reactivate') as Map<String, dynamic>);

  Future<void> createLogin(int id, String phone, String password) =>
      _api.post('/employees/$id/account',
          body: {'phone': phone, 'password': password});

  Future<void> resetPassword(int id, String password) =>
      _api.post('/employees/$id/account/reset-password', body: {'password': password});
}
```

`GET /employees` takes `include_inactive: bool = False` (verified in `backend/app/api/employees.py:46`) and orders by name, so `list()` returns active staff only unless asked otherwise. `GET /adjustments` takes optional `month` and `employee_id`; `GET /attendance` takes optional `month`, `date` and `employee_id` and returns a 400 `missing_filter` if neither `month` nor `date` is given.

- [ ] **Step 2: Write the remaining repositories**

`attendance_repository.dart`:

```dart
Future<List<AttendanceRow>> forDate(DateTime date);       // GET /attendance?date=
Future<List<AttendanceRow>> forMonth(String month);       // GET /attendance?month=YYYY-MM
Future<List<AttendanceRow>> save(DateTime date, List<AttendanceMark> marks);
                                                          // PUT /attendance
```

`adjustment_repository.dart`:

```dart
Future<List<Adjustment>> list({String? month, int? employeeId});  // GET /adjustments
Future<Adjustment> create(Map<String, dynamic> payload);           // POST /adjustments
Future<void> remove(int id);                                        // DELETE /adjustments/{id}
```

`payroll_repository.dart`:

```dart
Future<PayrollPeriod> period(int year, int month);   // GET /payroll/{y}/{m}
Future<PayrollPeriod> finalize(int year, int month); // POST .../finalize
Future<PayrollPeriod> reopen(int year, int month);   // POST .../reopen
Future<PayrollLine> markPaid(int itemId, {required DateTime paidOn, String? method, String? reference});
                                                     // POST /payroll/items/{id}/pay
```

`business_repository.dart`:

```dart
Future<Business> get();                              // GET /business
Future<Business> update(Map<String, dynamic> changes); // PATCH /business
Future<Dashboard> dashboard();                        // GET /dashboard
```

`me_repository.dart`:

```dart
Future<Employee> profile();                          // GET /me
Future<List<AttendanceRow>> attendance(String month); // GET /me/attendance?month=
Future<List<PayrollLine>> payslips();                 // GET /me/payslips
Future<PayrollLine> payslip(int itemId);              // GET /me/payslips/{id}
```

Each follows the same shape as `EmployeeRepository`: a provider, a constructor taking `ApiClient`, and methods that decode into models. Write them out fully; do not abbreviate with a shared generic base.

- [ ] **Step 3: Verify against the running backend**

Run `flutter analyze`, then exercise each repository once from a scratch screen or `flutter run` session against the live API and confirm every response decodes without a type error. A `List<dynamic>` that silently fails to cast will only show up at runtime.

---

### Task 8: The attendance screen

The spec calls this the screen that determines whether the product is used at all: an owner marking twelve people must finish in under thirty seconds, without a dialog and without scrolling horizontally.

**Files:**
- Create: `app/lib/features/attendance/attendance_controller.dart`
- Create: `app/lib/features/attendance/attendance_screen.dart`
- Create: `app/lib/features/attendance/attendance_row_tile.dart`

**Interfaces:**
- Consumes: `attendanceRepositoryProvider`, `employeeRepositoryProvider`.
- Produces: `attendanceControllerProvider` — a `family` keyed by date.

**Behaviour:**
- A date selector at the top, defaulting to today, with one-tap back/forward a day.
- One row per **active** employee: name, then a four-way segmented control P / A / H / L.
- Every employee defaults to **Present**, including those with no saved row. This matches the backend's deduction model for monthly staff and is what makes the thirty-second target reachable — an owner touches only the exceptions.
- A saved row overrides the default. Loading merges `GET /attendance?date=` onto the active-employee list.
- Selecting **L** reveals a paid/unpaid toggle inline on the same row. Nothing else does.
- Overtime hours are an optional inline numeric field, collapsed behind a small "+ OT" affordance per row.
- One **Save** button issues a single `PUT /attendance`. Send **one mark per employee** — the backend rejects a duplicate `employee_id` with a 422, deliberately, because two marks for one person on one day are ambiguous.
- On `period_finalized` (409), show the message and offer a link to the payroll screen so the owner can reopen the month.

- [ ] **Step 1: Write the controller**

```dart
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/attendance_repository.dart';
import '../../data/employee_repository.dart';
import '../../models/attendance.dart';
import '../../models/employee.dart';

class AttendanceDraft {
  const AttendanceDraft({required this.employees, required this.marks});

  final List<Employee> employees;

  /// employee_id -> the mark that will be sent on save. Every active employee
  /// has exactly one entry, so a duplicate can never reach the API.
  final Map<int, AttendanceMark> marks;

  AttendanceDraft withMark(int employeeId, AttendanceMark mark) =>
      AttendanceDraft(employees: employees, marks: {...marks, employeeId: mark});
}

final attendanceControllerProvider = AsyncNotifierProvider.family<
    AttendanceController, AttendanceDraft, DateTime>(AttendanceController.new);

class AttendanceController
    extends FamilyAsyncNotifier<AttendanceDraft, DateTime> {
  @override
  Future<AttendanceDraft> build(DateTime date) async {
    // list() defaults to include_inactive=false, so these are active staff.
    final active = await ref.watch(employeeRepositoryProvider).list();
    final saved = await ref.watch(attendanceRepositoryProvider).forDate(date);
    final byEmployee = {for (final row in saved) row.employeeId: row};

    return AttendanceDraft(
      employees: active,
      marks: {
        for (final employee in active)
          employee.id: _markFor(employee.id, byEmployee[employee.id]),
      },
    );
  }

  /// Unmarked defaults to present: owners do not mark weekly offs, and the
  /// monthly model deducts only what is explicitly marked absent.
  AttendanceMark _markFor(int employeeId, AttendanceRow? row) => AttendanceMark(
        employeeId: employeeId,
        status: row?.status ?? 'present',
        leaveIsPaid: row?.leaveIsPaid ?? false,
        otHours: row?.otHours ?? 0,
      );

  void setStatus(int employeeId, String status) {
    final current = state.valueOrNull;
    if (current == null) return;
    state = AsyncData(current.withMark(
        employeeId, current.marks[employeeId]!.copyWith(status: status)));
  }

  void setLeavePaid(int employeeId, bool isPaid) {
    final current = state.valueOrNull;
    if (current == null) return;
    state = AsyncData(current.withMark(
        employeeId, current.marks[employeeId]!.copyWith(leaveIsPaid: isPaid)));
  }

  void setOtHours(int employeeId, double hours) {
    final current = state.valueOrNull;
    if (current == null) return;
    state = AsyncData(current.withMark(
        employeeId, current.marks[employeeId]!.copyWith(otHours: hours)));
  }

  /// Throws ApiException on failure so the screen can render the code's copy.
  Future<void> save(DateTime date) async {
    final current = state.valueOrNull;
    if (current == null) return;
    await ref
        .read(attendanceRepositoryProvider)
        .save(date, current.marks.values.toList());
  }
}
```

- [ ] **Step 2: Write the row tile**

`attendance_row_tile.dart` renders one employee: the name on the left, a `SegmentedButton<String>` with the four statuses on the right, and — conditionally — the paid-leave switch and the OT field. Keep the segmented control's labels to single letters so twelve rows fit without horizontal scrolling on a 5-inch screen.

- [ ] **Step 3: Write the screen**

A `ConsumerStatefulWidget` holding the selected date in state, watching `attendanceControllerProvider(date)`, rendering a `ListView.builder` of row tiles, and a `FilledButton` labelled "Save" pinned at the bottom. On success show a `SnackBar`; on `ApiException` show `error.userMessage`, and when `error.code == 'period_finalized'` add a "Go to payroll" action to the snackbar.

- [ ] **Step 4: Verify the thirty-second claim by hand**

Seed twelve employees against the running backend, open the screen, mark two absent and one half-day, and save. Time it. If it takes longer than thirty seconds, the row layout is wrong — fix the layout, not the target.

- [ ] **Step 5: Verify the duplicate guard cannot be tripped**

Confirm by reading `AttendanceDraft.marks` that it is keyed by `employeeId`, so the map cannot hold two marks for one person. This is why the backend's 422 should be unreachable from this screen; the error copy exists for other callers.

---

### Task 9: Employees, adjustments, settings

Three straightforward CRUD features, grouped because each is a list plus a form and none carries new architectural weight.

**Files:**
- Create: `app/lib/features/employees/employees_screen.dart`, `employee_form_screen.dart`, `employee_controller.dart`
- Create: `app/lib/features/adjustments/adjustments_screen.dart`, `adjustment_controller.dart`
- Create: `app/lib/features/settings/settings_screen.dart`

**Employees list:** active employees, each showing name, designation and formatted salary. A filter toggle reveals deactivated staff, rendered dimmed with a "Reactivate" action. A "+" opens the form.

**Employee form:** name, phone, designation, joining date, salary type (monthly/daily), salary amount (entered in rupees, converted by `rupeesToPaise`), OT mode (flat/multiplier), and either OT rate or multiplier depending on mode. Three backend rules the form must respect:
- A flat OT rate must be greater than zero (`invalid_ot_config`).
- On edit, send only changed fields — but if `salary_type` is among them, `salary_amount_paise` **must** be sent too or the backend returns `salary_amount_required`. Make the form force a re-entry of the amount whenever the type changes, so the pairing is structural rather than a validation message.
- Unknown fields are rejected with a 422, so build the patch map from a known field list.

The form also hosts "Create login" and "Reset password" for the employee, calling `createLogin` and `resetPassword`.

**Adjustments:** a month-scoped list grouped by employee showing kind, amount and reason, with an add form (employee, kind, amount in rupees, date, reason) and swipe-to-delete. Both create and delete return `period_finalized` (409) if the month is finalized — surface that copy and offer the payroll link, same as attendance.

**Settings:** business name, category, phone, address, normal hours per day, recovery email — a form over `PATCH /business`. Plus a sign-out button calling `authControllerProvider.notifier.signOut()`.

- [ ] **Step 1: Employees list and controller**
- [ ] **Step 2: Employee form, including the salary-type/amount pairing**
- [ ] **Step 3: Login creation and password reset on the form**
- [ ] **Step 4: Adjustments list, add form and delete**
- [ ] **Step 5: Settings form and sign-out**
- [ ] **Step 6: Run `flutter analyze` and exercise each screen against the live backend**

For each step, confirm the error copy renders for the relevant failure: create an employee with a flat OT mode and a zero rate, patch a salary type without an amount, and add an adjustment into a finalized month.

---

### Task 10: Payroll, payslip, dashboard, and the employee views

**Files:**
- Create: `app/lib/features/payroll/payroll_screen.dart`, `payroll_controller.dart`
- Create: `app/lib/features/payslip/payslip_screen.dart`, `payslip_text.dart`
- Create: `app/lib/features/dashboard/dashboard_screen.dart`
- Create: `app/lib/features/me/my_attendance_screen.dart`, `my_payslips_screen.dart`, `profile_screen.dart`
- Test: `app/test/payslip_text_test.dart`

**Payroll screen:** a month selector, a status chip (Draft / Finalised), the period total, and one row per employee showing name, net pay and — when finalized — a paid/unpaid chip. Actions depend on status:
- **Draft:** a "Finalise" button. Disabled with an explanatory line when the month has not ended, because the backend returns `period_not_ended` and the owner should learn that before tapping.
- **Finalised:** a "Reopen" button, and a "Mark paid" action per unpaid row opening a small form (date, method, reference). Reopen shows `has_payments` copy when any row is already paid.
- Tapping a row opens the payslip.

**Payslip screen:** the full breakdown — base, day rate, day counts, overtime, additions, advances, deductions, net — rendered so the line items visibly reconcile to the net, because they do exactly, by construction. A share button sends `buildPayslipText(...)` through `share_plus`.

- [ ] **Step 1: Write the failing payslip-text test**

`app/test/payslip_text_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:payrozgar/features/payslip/payslip_text.dart';
import 'package:payrozgar/models/payroll.dart';

void main() {
  test('payslip text shows components that sum to the net', () {
    final line = PayrollLine.fromJson({
      'item_id': 7,
      'employee_id': 3,
      'employee_name': 'Ravi',
      'period_year': 2026,
      'period_month': 3,
      'base_paise': 1500000,
      'present_days': 26,
      'absent_days': 0,
      'half_days': 0,
      'paid_leave_days': 0,
      'unpaid_leave_days': 0,
      'day_rate_paise': 48387,
      'ot_hours': '10.00',
      'ot_rate_paise': 8000,
      'ot_amount_paise': 80000,
      'additions_paise': 0,
      'advances_paise': 200000,
      'deductions_paise': 0,
      'net_paise': 1380000,
      'payment_status': 'unpaid',
      'paid_on': null,
      'method': null,
      'reference': null,
    });

    final text = buildPayslipText(line, businessName: 'Sharma Stores');

    expect(text, contains('Sharma Stores'));
    expect(text, contains('Ravi'));
    expect(text, contains('March 2026'));
    expect(text, contains('₹15,000'));   // base
    expect(text, contains('₹800'));      // overtime
    expect(text, contains('₹2,000'));    // advance
    expect(text, contains('₹13,800'));   // net
  });

  test('a negative net is labelled as recoverable, not paid', () {
    // Advances can exceed earnings; the payslip must not read as if the shop
    // owes money it does not.
    final line = _lineWith(netPaise: -50000, advancesPaise: 2000000);
    expect(buildPayslipText(line, businessName: 'X'), contains('Recoverable'));
  });
}
```

with a `_lineWith` helper that builds a `PayrollLine` from defaults.

- [ ] **Step 2: Implement `payslip_text.dart`**

A pure function returning a plain-text payslip suitable for WhatsApp: business name, employee name, period as "March 2026", then the day counts, then each money line via `formatPaise`, then the net. Keep it plain text with no markdown, since it is pasted into a chat app.

- [ ] **Step 3: Run the test**

Run: `cd app && flutter test test/payslip_text_test.dart`
Expected: PASS.

- [ ] **Step 4: Build the payroll screen and controller**

- [ ] **Step 5: Build the payslip screen with the share action**

- [ ] **Step 6: Build the dashboard**

Render the current month's running total and staff count, `marked_today` as a prompt ("12 of 12 marked today" / "Mark attendance"), and — when `last_finalized` is non-null — a payments card showing the finalized month, its unpaid count and unpaid total, tapping through to that month's payroll. When `last_finalized` is null, omit the card entirely rather than showing zeros.

- [ ] **Step 7: Build the three employee screens**

`my_attendance_screen.dart` is a month view of the employee's own rows. `my_payslips_screen.dart` lists payslips newest-first, labelled by `period_year`/`period_month` — which is exactly what Task 1 added, and without it every entry reads identically. `profile_screen.dart` shows the employee's own record from `GET /me` plus a sign-out button.

- [ ] **Step 8: Full pass against the live backend**

Sign in as an owner, mark attendance for a past month, add an advance, finalise, mark one employee paid, reopen (expect the `has_payments` refusal), then sign in as an employee and confirm the payslip list is labelled and shows only that employee's own rows.

---

### Task 11: Release readiness

**Files:**
- Modify: `app/lib/core/providers.dart` (base URL from `--dart-define`)
- Modify: `app/android/app/build.gradle`, `app/ios/Runner/Info.plist`
- Create: `app/README.md`

- [ ] **Step 1: Make the base URL configurable**

```dart
final baseUrlProvider = Provider<String>(
  (ref) => const String.fromEnvironment(
    'PAYROZGAR_API',
    defaultValue: 'http://10.0.2.2:8000',
  ),
);
```

Document the emulator/device/production values in `app/README.md`: `10.0.2.2` reaches the host from the Android emulator, a LAN IP is needed from a physical device, and production is an HTTPS origin.

- [ ] **Step 2: Set the app name and identifiers**

Application label "PayRozgar" on both platforms; confirm the bundle identifier matches the `--org` used at creation.

- [ ] **Step 3: Confirm cleartext HTTP is dev-only**

Android blocks cleartext by default from API 28. Add a debug-only network security config permitting cleartext to the dev host, and leave the release build strict — a production build must not be able to talk to an unencrypted API.

- [ ] **Step 4: Final checks**

```bash
cd app && flutter analyze && dart format --set-exit-if-changed . && flutter test && flutter build apk --debug
```
Expected: all clean, APK builds.

- [ ] **Step 5: Write `app/README.md`**

How to run against a local backend, how to point at another host with `--dart-define`, why there are no widget tests in v1, and the known gaps carried over from the backend: no owner password reset without SMTP, and no in-app way to correct a recorded payment (a `DELETE /payroll/items/{id}/pay` reversal endpoint is the intended fix).

---

## Known gaps carried into this plan

These are backend limitations the client cannot paper over. Each should be visible in the UI as a clear message rather than a dead end:

- **No owner password reset.** A locked-out owner has no automated recovery. The login screen should say so plainly rather than offering a "Forgot password?" link that goes nowhere.
- **No payment correction.** `mark_paid` refuses a second submission and `reopen` refuses once anything is paid, so a mistyped reference cannot be fixed in-app. Warn on the mark-paid form that the details cannot be edited afterwards.
- **A finalized month rejects all writes.** Attendance, adjustments and adjustment deletion all return `period_finalized`. Every one of those screens routes the owner to reopen the month.
