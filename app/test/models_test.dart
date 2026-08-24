import 'package:flutter_test/flutter_test.dart';
import 'package:payrozgar/models/adjustment.dart';
import 'package:payrozgar/models/attendance.dart';
import 'package:payrozgar/models/business.dart';
import 'package:payrozgar/models/dashboard.dart';
import 'package:payrozgar/models/employee.dart';
import 'package:payrozgar/models/payroll.dart';
import 'package:payrozgar/models/token_pair.dart';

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

  // ---------------------------------------------------------------------
  // Everything below round-trips real JSON captured from a live backend
  // (FastAPI TestClient against a throwaway Postgres), not a hand-built
  // fixture — the intent is to catch a field the model maps or names
  // differently from what the server actually sends. Captured 2026-08-23
  // for EmployeeOut, AttendanceOut, AdjustmentOut, PayrollLineOut (draft
  // and finalized), DashboardOut and BusinessOut. Every Decimal field
  // (ot_multiplier, ot_hours, month_ot_hours) arrived as a quoted JSON
  // string in every case observed, never a bare number.
  // ---------------------------------------------------------------------

  test('Employee parses a real EmployeeOut payload', () {
    final employee = Employee.fromJson({
      'id': 1,
      'name': 'Ravi',
      'phone': null,
      'designation': null,
      'joining_date': '2026-01-01',
      'salary_type': 'monthly',
      'salary_amount_paise': 1500000,
      'ot_mode': 'flat',
      'ot_rate_paise': 8000,
      'ot_multiplier': '1.00',
      'is_active': true,
      'has_login': false,
    });
    expect(employee.id, 1);
    expect(employee.otMultiplier, 1.0);
    expect(employee.hasLogin, false);
  });

  test('AttendanceRow parses a real AttendanceOut payload', () {
    final row = AttendanceRow.fromJson({
      'id': 1,
      'employee_id': 1,
      'date': '2026-03-05',
      'status': 'present',
      'leave_is_paid': false,
      'ot_hours': '3.50',
      'note': null,
    });
    expect(row.date, DateTime(2026, 3, 5));
    expect(row.otHours, 3.5);
    expect(row.leaveIsPaid, false);
  });

  test(
    'Adjustment parses a real AdjustmentOut payload, including created_at',
    () {
      final adjustment = Adjustment.fromJson({
        'id': 1,
        'employee_id': 1,
        'kind': 'advance',
        'amount_paise': 200000,
        'date': '2026-03-05',
        'reason': 'medical',
        'created_at': '2026-08-23T23:06:43.665617+05:30',
      });
      expect(adjustment.kind, 'advance');
      expect(adjustment.amountPaise, 200000);
      expect(adjustment.date, DateTime(2026, 3, 5));
      expect(adjustment.createdAt.year, 2026);
      expect(adjustment.createdAt.month, 8);
      expect(adjustment.createdAt.day, 23);
    },
  );

  test('PayrollLine parses a real draft PayrollLineOut payload', () {
    final line = PayrollLine.fromJson({
      'item_id': null,
      'employee_id': 1,
      'employee_name': 'Ravi',
      'period_year': null,
      'period_month': null,
      'base_paise': 1500000,
      'present_days': 1,
      'absent_days': 0,
      'half_days': 0,
      'paid_leave_days': 0,
      'unpaid_leave_days': 0,
      'day_rate_paise': 48387,
      'ot_hours': '3.50',
      'ot_rate_paise': 8000,
      'ot_amount_paise': 28000,
      'additions_paise': 0,
      'advances_paise': 200000,
      'deductions_paise': 0,
      'net_paise': 1328000,
      'payment_status': 'unpaid',
      'paid_on': null,
      'method': null,
      'reference': null,
    });
    expect(line.isDraft, isTrue);
    expect(line.otHours, 3.5);
    expect(line.otAmountPaise, 28000);
  });

  test('PayrollLine parses a real finalized+paid PayrollLineOut payload', () {
    final line = PayrollLine.fromJson({
      'item_id': 1,
      'employee_id': 1,
      'employee_name': 'Ravi',
      'period_year': 2026,
      'period_month': 3,
      'base_paise': 1500000,
      'present_days': 1,
      'absent_days': 0,
      'half_days': 0,
      'paid_leave_days': 0,
      'unpaid_leave_days': 0,
      'day_rate_paise': 48387,
      'ot_hours': '3.50',
      'ot_rate_paise': 8000,
      'ot_amount_paise': 28000,
      'additions_paise': 0,
      'advances_paise': 200000,
      'deductions_paise': 0,
      'net_paise': 1328000,
      'payment_status': 'paid',
      'paid_on': '2026-03-31',
      'method': 'cash',
      'reference': null,
    });
    expect(line.isDraft, isFalse);
    expect(line.isPaid, isTrue);
    expect(line.periodYear, 2026);
    expect(line.periodMonth, 3);
    expect(line.paidOn, DateTime(2026, 3, 31));
  });

  test('PayrollPeriod parses a real PayrollPeriodOut payload', () {
    final period = PayrollPeriod.fromJson({
      'year': 2026,
      'month': 3,
      'status': 'finalized',
      'fully_paid': true,
      'total_net_paise': 1328000,
      'items': <Map<String, Object?>>[],
    });
    expect(period.isFinalized, isTrue);
    expect(period.fullyPaid, isTrue);
  });

  test(
    'Dashboard parses a real DashboardOut payload with nested FinalizedPeriod',
    () {
      final dashboard = Dashboard.fromJson({
        'period_year': 2026,
        'period_month': 8,
        'payroll_status': 'draft',
        'active_employees': 1,
        'total_payable_paise': 1500000,
        'marked_today': 0,
        'month_ot_hours': '0',
        'last_finalized': {
          'period_year': 2026,
          'period_month': 3,
          'total_payable_paise': 1328000,
          'unpaid_count': 0,
          'unpaid_total_paise': 0,
        },
      });
      expect(dashboard.monthOtHours, 0.0);
      expect(dashboard.lastFinalized, isNotNull);
      expect(dashboard.lastFinalized!.periodYear, 2026);
      expect(dashboard.lastFinalized!.unpaidTotalPaise, 0);
    },
  );

  test(
    'Dashboard parses a null last_finalized before anything is finalized',
    () {
      final dashboard = Dashboard.fromJson({
        'period_year': 2026,
        'period_month': 8,
        'payroll_status': 'draft',
        'active_employees': 0,
        'total_payable_paise': 0,
        'marked_today': 0,
        'month_ot_hours': 0,
        'last_finalized': null,
      });
      expect(dashboard.lastFinalized, isNull);
    },
  );

  test('Business parses a real BusinessOut payload', () {
    final business = Business.fromJson({
      'id': 1,
      'name': 'Shop',
      'category': 'grocery',
      'phone': '9999900001',
      'address': null,
      'normal_hours_per_day': 8,
      'recovery_email': null,
    });
    expect(business.name, 'Shop');
    expect(business.normalHoursPerDay, 8);
  });

  test('TokenPair round-trips fromJson/toJson', () {
    final tokens = TokenPair.fromJson({
      'access_token': 'a.b.c',
      'refresh_token': 'r.s.t',
      'role': 'owner',
    });
    expect(tokens.role, 'owner');
    final json = tokens.toJson();
    expect(json['access_token'], 'a.b.c');
    expect(json['refresh_token'], 'r.s.t');
  });

  test(
    'AttendanceMark serialises ot_hours as a fixed-point string for the wire',
    () {
      final mark = AttendanceMark(
        employeeId: 1,
        status: 'present',
        otHours: 3.5,
      );
      final json = mark.toJson();
      expect(json['ot_hours'], '3.50');
      expect(json['employee_id'], 1);
    },
  );

  test('AttendanceMark.copyWith preserves fields not overridden', () {
    final mark = AttendanceMark(
      employeeId: 5,
      status: 'present',
      otHours: 1,
      note: 'late',
    );
    final updated = mark.copyWith(status: 'absent');
    expect(updated.employeeId, 5);
    expect(updated.status, 'absent');
    expect(updated.otHours, 1);
    expect(updated.note, 'late');
  });
}
