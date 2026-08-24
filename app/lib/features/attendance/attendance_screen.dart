import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/errors.dart';
import 'attendance_controller.dart';
import 'attendance_row_tile.dart';

/// The screen the owner uses every day. Marking twelve people must finish in
/// under thirty seconds: no dialog, no horizontal scroll, one-handed.
class AttendanceScreen extends ConsumerStatefulWidget {
  const AttendanceScreen({super.key});

  @override
  ConsumerState<AttendanceScreen> createState() => _AttendanceScreenState();
}

class _AttendanceScreenState extends ConsumerState<AttendanceScreen> {
  late DateTime _date = _today();

  static DateTime _today() {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day);
  }

  void _shiftDay(int delta) {
    setState(() => _date = _date.add(Duration(days: delta)));
  }

  Future<void> _save() async {
    final messenger = ScaffoldMessenger.of(context);
    final router = GoRouter.of(context);
    try {
      await ref.read(attendanceControllerProvider(_date).notifier).save(_date);
      if (!mounted) return;
      messenger.showSnackBar(const SnackBar(content: Text('Attendance saved')));
    } on ApiException catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text(e.userMessage),
          action: e.code == 'period_finalized'
              ? SnackBarAction(
                  label: 'Go to payroll',
                  onPressed: () => router.push('/payroll'),
                )
              : null,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final draft = ref.watch(attendanceControllerProvider(_date));

    return Scaffold(
      appBar: AppBar(
        title: const Text('Attendance'),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(48),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                onPressed: () => _shiftDay(-1),
                icon: const Icon(Icons.chevron_left),
              ),
              Text(
                '${_date.year.toString().padLeft(4, '0')}-'
                '${_date.month.toString().padLeft(2, '0')}-'
                '${_date.day.toString().padLeft(2, '0')}',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              IconButton(
                onPressed: () => _shiftDay(1),
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
        ),
      ),
      body: draft.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => Center(
          child: Text(
            error is ApiException ? error.userMessage : 'Something went wrong.',
          ),
        ),
        data: (draft) => ListView.separated(
          padding: const EdgeInsets.only(bottom: 96),
          itemCount: draft.employees.length,
          separatorBuilder: (_, _) => const Divider(height: 1),
          itemBuilder: (context, index) {
            final employee = draft.employees[index];
            final mark = draft.marks[employee.id]!;
            final controller = ref.read(
              attendanceControllerProvider(_date).notifier,
            );
            return AttendanceRowTile(
              // The date is part of the key on purpose: keying on the
              // employee alone still matches the previous date's row at the
              // same position, so the State — and the OT text it holds —
              // would be reused and yesterday's digits would stay on screen.
              key: ValueKey((_date, employee.id)),
              employee: employee,
              mark: mark,
              onStatusChanged: (status) =>
                  controller.setStatus(employee.id, status),
              onLeavePaidChanged: (isPaid) =>
                  controller.setLeavePaid(employee.id, isPaid),
              onOtHoursChanged: (hours) =>
                  controller.setOtHours(employee.id, hours),
            );
          },
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: FilledButton(
            onPressed: draft.hasValue ? _save : null,
            child: const Text('Save'),
          ),
        ),
      ),
    );
  }
}
