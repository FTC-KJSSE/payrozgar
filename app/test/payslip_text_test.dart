import 'package:flutter_test/flutter_test.dart';
import 'package:payrozgar/features/payslip/payslip_text.dart';
import 'package:payrozgar/models/payroll.dart';

PayrollLine _lineWith({
  int itemId = 1,
  int employeeId = 3,
  String employeeName = 'Ravi',
  int periodYear = 2026,
  int periodMonth = 3,
  int basePaise = 1500000,
  int presentDays = 26,
  int absentDays = 0,
  int halfDays = 0,
  int paidLeaveDays = 0,
  int unpaidLeaveDays = 0,
  int dayRatePaise = 48387,
  double otHours = 10,
  int otRatePaise = 8000,
  int otAmountPaise = 80000,
  int additionsPaise = 0,
  int advancesPaise = 0,
  int deductionsPaise = 0,
  required int netPaise,
  String paymentStatus = 'unpaid',
}) => PayrollLine(
  itemId: itemId,
  employeeId: employeeId,
  employeeName: employeeName,
  periodYear: periodYear,
  periodMonth: periodMonth,
  basePaise: basePaise,
  presentDays: presentDays,
  absentDays: absentDays,
  halfDays: halfDays,
  paidLeaveDays: paidLeaveDays,
  unpaidLeaveDays: unpaidLeaveDays,
  dayRatePaise: dayRatePaise,
  otHours: otHours,
  otRatePaise: otRatePaise,
  otAmountPaise: otAmountPaise,
  additionsPaise: additionsPaise,
  advancesPaise: advancesPaise,
  deductionsPaise: deductionsPaise,
  netPaise: netPaise,
  paymentStatus: paymentStatus,
  paidOn: null,
  method: null,
  reference: null,
);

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
    // Pinned to the whole line, not just the amount: the point of this text
    // is that a reader can add the components up and land on the net, so the
    // sign each component carries is the property under test.
    expect(text, contains('Base: ₹15,000'));
    expect(text, contains('Overtime (10 hrs @ ₹80/hr): ₹800'));
    expect(text, contains('Additions: ₹0'));
    expect(text, contains('Advances: -₹2,000'));
    expect(text, contains('Deductions: ₹0'));
    expect(text, contains('Net pay: ₹13,800'));
    // 15,000 + 800 + 0 - 2,000 - 0 = 13,800, as printed.
  });

  test('a zero advance reads ₹0, never -₹0', () {
    final text = buildPayslipText(
      _lineWith(netPaise: 1580000),
      businessName: 'X',
    );
    expect(text, contains('Advances: ₹0'));
    expect(text, isNot(contains('-₹0')));
  });

  test('a whole number of overtime hours prints without a decimal', () {
    final text = buildPayslipText(
      _lineWith(netPaise: 1500000, otHours: 0, otAmountPaise: 0),
      businessName: 'X',
    );
    expect(text, contains('Overtime (0 hrs @'));
    final half = buildPayslipText(
      _lineWith(netPaise: 1500000, otHours: 1.5),
      businessName: 'X',
    );
    expect(half, contains('Overtime (1.5 hrs @'));
  });

  test('a negative net is labelled as recoverable, not paid', () {
    // Advances can exceed earnings; the payslip must not read as if the shop
    // owes money it does not.
    final line = _lineWith(netPaise: -50000, advancesPaise: 2000000);
    expect(buildPayslipText(line, businessName: 'X'), contains('Recoverable'));
  });
}
