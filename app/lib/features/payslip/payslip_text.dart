import 'package:intl/intl.dart';

import '../../core/format.dart';
import '../../core/money.dart';
import '../../models/payroll.dart';

final _periodFormat = DateFormat('MMMM yyyy');

/// Plain-text payslip for WhatsApp — no markdown, since it is pasted
/// straight into a chat app. Every money line comes from a field the backend
/// already computed; nothing here is re-added or rounded client-side.
///
/// [year]/[month] override the line's own period fields — needed for a
/// draft line, where `period_year`/`period_month` are null (a draft is
/// computed, never stored) but the caller already knows which month it is.
String buildPayslipText(
  PayrollLine line, {
  required String businessName,
  int? year,
  int? month,
}) {
  final period = _periodFormat.format(
    DateTime(year ?? line.periodYear ?? 0, month ?? line.periodMonth ?? 1),
  );
  final isRecoverable = line.netPaise < 0;
  final netLabel = isRecoverable
      ? 'Recoverable from ${line.employeeName}'
      : 'Net pay';
  final netAmount = formatPaise(line.netPaise.abs());

  final buffer = StringBuffer()
    ..writeln(businessName)
    ..writeln('Payslip — $period')
    ..writeln(line.employeeName)
    ..writeln()
    ..writeln('Present: ${line.presentDays}   Absent: ${line.absentDays}')
    ..writeln(
      'Half day: ${line.halfDays}   Paid leave: ${line.paidLeaveDays}'
      '   Unpaid leave: ${line.unpaidLeaveDays}',
    )
    ..writeln()
    ..writeln('Base: ${formatPaise(line.basePaise)}')
    ..writeln('Day rate: ${formatPaise(line.dayRatePaise)}')
    ..writeln(
      'Overtime (${formatHours(line.otHours)} hrs @ '
      '${formatPaise(line.otRatePaise)}/hr): '
      '${formatPaise(line.otAmountPaise)}',
    )
    ..writeln('Additions: ${formatPaise(line.additionsPaise)}')
    // Signed, so the lines the employee reads in WhatsApp visibly sum to the
    // net — the one thing this payslip exists to make obvious.
    ..writeln('Advances: ${formatPaise(-line.advancesPaise)}')
    ..writeln('Deductions: ${formatPaise(-line.deductionsPaise)}')
    ..writeln()
    ..write('$netLabel: $netAmount');

  return buffer.toString();
}
