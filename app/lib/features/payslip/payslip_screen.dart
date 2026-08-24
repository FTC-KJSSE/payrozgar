import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/errors.dart';
import '../../core/format.dart';
import '../../core/money.dart';
import '../../models/payroll.dart';
import '../payroll/payroll_controller.dart';
import '../settings/settings_screen.dart' show businessProvider;
import 'payslip_text.dart';

/// The full breakdown for one employee's line in one period, laid out so the
/// components are seen to sum to the net — because they do exactly, by
/// construction. Nothing here is computed client-side; every figure is a
/// field the backend already produced.
class PayslipScreen extends ConsumerWidget {
  const PayslipScreen({
    required this.year,
    required this.month,
    required this.employeeId,
    super.key,
  });

  final int year;
  final int month;
  final int employeeId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final period = ref.watch(payrollPeriodControllerProvider((year, month)));

    return Scaffold(
      appBar: AppBar(title: const Text('Payslip')),
      body: period.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => Center(
          child: Text(
            error is ApiException ? error.userMessage : 'Something went wrong.',
          ),
        ),
        data: (period) {
          final line = period.items
              .where((item) => item.employeeId == employeeId)
              .cast<PayrollLine?>()
              .firstWhere((_) => true, orElse: () => null);
          if (line == null) {
            return const Center(child: Text('No payslip for this employee.'));
          }
          return _PayslipBody(line: line, year: year, month: month);
        },
      ),
    );
  }
}

class _PayslipBody extends ConsumerWidget {
  const _PayslipBody({
    required this.line,
    required this.year,
    required this.month,
  });

  final PayrollLine line;
  final int year;
  final int month;

  Future<void> _share(BuildContext context, WidgetRef ref) async {
    final business = await ref.read(businessProvider.future);
    final text = buildPayslipText(
      line,
      businessName: business.name,
      year: year,
      month: month,
    );
    await SharePlus.instance.share(ShareParams(text: text));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isRecoverable = line.netPaise < 0;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          line.employeeName,
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        Text(
          '${_monthName(month)} $year',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const SizedBox(height: 16),
        _Row('Present days', '${line.presentDays}'),
        _Row('Absent days', '${line.absentDays}'),
        _Row('Half days', '${line.halfDays}'),
        _Row('Paid leave', '${line.paidLeaveDays}'),
        _Row('Unpaid leave', '${line.unpaidLeaveDays}'),
        const Divider(height: 32),
        _Row('Base', formatPaise(line.basePaise)),
        _Row('Day rate', formatPaise(line.dayRatePaise)),
        _Row(
          'Overtime (${formatHours(line.otHours)} hrs @ '
          '${formatPaise(line.otRatePaise)}/hr)',
          formatPaise(line.otAmountPaise),
        ),
        _Row('Additions', formatPaise(line.additionsPaise)),
        // Negated so the column literally adds up to the net, and so a zero
        // advance reads "₹0" rather than "-₹0". The shared text does the
        // same, because that is the copy the employee keeps.
        _Row('Advances', formatPaise(-line.advancesPaise)),
        _Row('Deductions', formatPaise(-line.deductionsPaise)),
        const Divider(height: 32),
        _Row(
          isRecoverable ? 'Recoverable from ${line.employeeName}' : 'Net pay',
          formatPaise(line.netPaise.abs()),
          emphasize: true,
        ),
        if (isRecoverable)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              'Advances exceeded earnings this month. This is owed by the '
              'employee, not by the shop.',
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: Theme.of(context).colorScheme.error),
            ),
          ),
        const SizedBox(height: 16),
        Row(
          children: [
            Chip(label: Text(line.isPaid ? 'Paid' : 'Unpaid')),
            if (line.isPaid && line.paidOn != null)
              Padding(
                padding: const EdgeInsets.only(left: 8),
                child: Text('on ${_dateJson(line.paidOn!)}'),
              ),
          ],
        ),
        const SizedBox(height: 24),
        FilledButton.icon(
          onPressed: () => _share(context, ref),
          icon: const Icon(Icons.share),
          label: const Text('Share payslip'),
        ),
      ],
    );
  }
}

class _Row extends StatelessWidget {
  const _Row(this.label, this.value, {this.emphasize = false});

  final String label;
  final String value;
  final bool emphasize;

  @override
  Widget build(BuildContext context) {
    final style = emphasize
        ? Theme.of(context).textTheme.titleLarge
              ?.copyWith(fontWeight: FontWeight.bold)
        : Theme.of(context).textTheme.bodyLarge;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: style),
          Text(value, style: style),
        ],
      ),
    );
  }
}

const _monthNames = [
  '',
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

String _monthName(int? month) =>
    month == null || month < 1 || month > 12 ? '' : _monthNames[month];

String _dateJson(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';
