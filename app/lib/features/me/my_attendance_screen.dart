import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/errors.dart';
import '../../core/format.dart';
import '../../data/me_repository.dart';
import '../../models/attendance.dart';

String _monthKey(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}';

final myAttendanceProvider = FutureProvider.family<List<AttendanceRow>, String>(
  (ref, month) => ref.watch(meRepositoryProvider).attendance(month),
);

const _statusLabels = {
  'present': 'Present',
  'absent': 'Absent',
  'half_day': 'Half day',
  'leave': 'Leave',
};

/// A month view of the signed-in employee's own attendance — read only.
class MyAttendanceScreen extends ConsumerStatefulWidget {
  const MyAttendanceScreen({super.key});

  @override
  ConsumerState<MyAttendanceScreen> createState() => _MyAttendanceScreenState();
}

class _MyAttendanceScreenState extends ConsumerState<MyAttendanceScreen> {
  late DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);

  void _shiftMonth(int delta) {
    setState(() => _month = DateTime(_month.year, _month.month + delta));
  }

  @override
  Widget build(BuildContext context) {
    final rows = ref.watch(myAttendanceProvider(_monthKey(_month)));

    return Scaffold(
      appBar: AppBar(
        title: const Text('My attendance'),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(48),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                onPressed: () => _shiftMonth(-1),
                icon: const Icon(Icons.chevron_left),
              ),
              Text(
                _monthKey(_month),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              IconButton(
                onPressed: () => _shiftMonth(1),
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
        ),
      ),
      body: rows.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => Center(
          child: Text(
            error is ApiException ? error.userMessage : 'Something went wrong.',
          ),
        ),
        data: (rows) => rows.isEmpty
            ? const Center(child: Text('No attendance marked this month.'))
            : ListView.separated(
                itemCount: rows.length,
                separatorBuilder: (_, _) => const Divider(height: 1),
                itemBuilder: (context, index) {
                  final row = rows[index];
                  final label = _statusLabels[row.status] ?? row.status;
                  return ListTile(
                    title: Text(_dateJson(row.date)),
                    subtitle: Text(
                      row.status == 'leave'
                          ? '$label • ${row.leaveIsPaid ? 'Paid' : 'Unpaid'}'
                          : label,
                    ),
                    trailing: row.otHours > 0
                        ? Text('${formatHours(row.otHours)} hrs OT')
                        : null,
                  );
                },
              ),
      ),
    );
  }
}

String _dateJson(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';
