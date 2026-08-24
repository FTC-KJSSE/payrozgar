import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/errors.dart';
import '../../core/money.dart';
import '../../data/business_repository.dart';
import '../../models/dashboard.dart';

/// autoDispose so the figures refetch whenever the owner navigates back here.
/// Without it the provider caches for the life of the app and an owner who
/// finalises payroll, then returns home, is shown stale totals with no clue
/// they are stale.
final dashboardProvider = FutureProvider.autoDispose<Dashboard>(
  (ref) => ref.watch(businessRepositoryProvider).dashboard(),
);

/// The owner's home screen: the running total and staff count for the
/// current (unfinalised) month, a prompt for today's attendance, and — once
/// at least one month has been finalised — a payments card for it.
class DashboardScreen extends ConsumerWidget {
  const DashboardScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dashboard = ref.watch(dashboardProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Dashboard')),
      body: RefreshIndicator(
        onRefresh: () => ref.refresh(dashboardProvider.future),
        child: dashboard.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (error, _) => Center(
            child: Text(
              error is ApiException
                  ? error.userMessage
                  : 'Something went wrong.',
            ),
          ),
          data: (data) => ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'This month (running total)',
                        style: Theme.of(context).textTheme.labelLarge,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        formatPaise(data.totalPayablePaise),
                        style: Theme.of(context).textTheme.headlineMedium,
                      ),
                      const SizedBox(height: 4),
                      Text('${data.activeEmployees} active staff'),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Card(
                child: ListTile(
                  title: Text(
                    data.activeEmployees > 0 &&
                            data.markedToday >= data.activeEmployees
                        ? '${data.markedToday} of ${data.activeEmployees} marked today'
                        : 'Mark attendance',
                  ),
                  subtitle: data.activeEmployees > 0
                      ? Text(
                          '${data.markedToday} of ${data.activeEmployees} marked today',
                        )
                      : null,
                  trailing: const Icon(Icons.chevron_right),
                  // Same reason as the payments card: marking attendance
                  // changes markedToday, and push keeps this screen alive.
                  onTap: () async {
                    await context.push('/attendance');
                    ref.invalidate(dashboardProvider);
                  },
                ),
              ),
              if (data.lastFinalized != null) ...[
                const SizedBox(height: 12),
                _PaymentsCard(period: data.lastFinalized!),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _PaymentsCard extends ConsumerWidget {
  const _PaymentsCard({required this.period});

  final FinalizedPeriod period;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Card(
    child: ListTile(
      title: Text(
        '${_monthName(period.periodMonth)} ${period.periodYear} finalised',
      ),
      subtitle: Text(
        '${period.unpaidCount} unpaid • ${formatPaise(period.unpaidTotalPaise)}',
      ),
      trailing: const Icon(Icons.chevron_right),
      // Open the month this card reports on, not the current draft. `push`
      // leaves the dashboard mounted underneath, so autoDispose never fires
      // and these figures would still read "1 unpaid" after the owner marked
      // that very payment — measured, not theorised. Invalidate on return.
      onTap: () async {
        await context.push(
          '/payroll/${period.periodYear}/${period.periodMonth}',
        );
        ref.invalidate(dashboardProvider);
      },
    ),
  );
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

String _monthName(int month) =>
    month < 1 || month > 12 ? '' : _monthNames[month];
