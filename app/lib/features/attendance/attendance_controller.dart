import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/attendance_repository.dart';
import '../../models/attendance.dart';
import '../../models/employee.dart';
import '../employees/employee_controller.dart';

class AttendanceDraft {
  const AttendanceDraft({required this.employees, required this.marks});

  final List<Employee> employees;

  /// employee_id -> the mark that will be sent on save. Every active employee
  /// has exactly one entry, so a duplicate can never reach the API.
  final Map<int, AttendanceMark> marks;

  AttendanceDraft withMark(int employeeId, AttendanceMark mark) =>
      AttendanceDraft(
        employees: employees,
        marks: {...marks, employeeId: mark},
      );
}

final attendanceControllerProvider =
    AsyncNotifierProvider.family<
      AttendanceController,
      AttendanceDraft,
      DateTime
    >(AttendanceController.new);

class AttendanceController
    extends FamilyAsyncNotifier<AttendanceDraft, DateTime> {
  @override
  Future<AttendanceDraft> build(DateTime date) async {
    // Read the roster through the same provider the staff screens invalidate
    // after an add/edit/deactivate, rather than calling the repository
    // directly. Going direct meant a newly added employee was missing from
    // this draft until the app restarted — and an unmarked employee is PAID
    // under the monthly model, so they were paid for days they did not work.
    // `false` is include_inactive: these are active staff.
    final active = await ref.watch(
      employeeListControllerProvider(false).future,
    );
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
    state = AsyncData(
      current.withMark(
        employeeId,
        current.marks[employeeId]!.copyWith(status: status),
      ),
    );
  }

  void setLeavePaid(int employeeId, bool isPaid) {
    final current = state.valueOrNull;
    if (current == null) return;
    state = AsyncData(
      current.withMark(
        employeeId,
        current.marks[employeeId]!.copyWith(leaveIsPaid: isPaid),
      ),
    );
  }

  void setOtHours(int employeeId, double hours) {
    final current = state.valueOrNull;
    if (current == null) return;
    state = AsyncData(
      current.withMark(
        employeeId,
        current.marks[employeeId]!.copyWith(otHours: hours),
      ),
    );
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
