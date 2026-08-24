import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/errors.dart';
import '../../core/money.dart';
import '../../data/me_repository.dart';
import '../../models/payroll.dart';

final myPayslipsProvider = FutureProvider<List<PayrollLine>>(
  (ref) => ref.watch(meRepositoryProvider).payslips(),
);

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

/// Newest-first, one row per finalised month — labelled by
/// period_year/period_month, since without that label every row looks the
/// same.
class MyPayslipsScreen extends ConsumerWidget {
  const MyPayslipsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final payslips = ref.watch(myPayslipsProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Payslips')),
      body: payslips.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => Center(
          child: Text(
            error is ApiException ? error.userMessage : 'Something went wrong.',
          ),
        ),
        data: (list) => list.isEmpty
            ? const Center(child: Text('No payslips yet.'))
            : ListView.separated(
                itemCount: list.length,
                separatorBuilder: (_, _) => const Divider(height: 1),
                itemBuilder: (context, index) {
                  final line = list[index];
                  final month = line.periodMonth;
                  final label = month == null || month < 1 || month > 12
                      ? 'Unknown period'
                      : '${_monthNames[month]} ${line.periodYear}';
                  return ListTile(
                    title: Text(label),
                    subtitle: Text(formatPaise(line.netPaise)),
                    trailing: Chip(
                      label: Text(line.isPaid ? 'Paid' : 'Unpaid'),
                    ),
                  );
                },
              ),
      ),
    );
  }
}
