import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/employee_repository.dart';
import '../../models/employee.dart';

/// Keyed by whether deactivated staff are included, so the list screen's
/// filter toggle is just a different provider instance rather than extra
/// controller state.
final employeeListControllerProvider =
    AsyncNotifierProvider.family<EmployeeListController, List<Employee>, bool>(
      EmployeeListController.new,
    );

class EmployeeListController extends FamilyAsyncNotifier<List<Employee>, bool> {
  @override
  Future<List<Employee>> build(bool includeInactive) => ref
      .watch(employeeRepositoryProvider)
      .list(includeInactive: includeInactive);

  /// Reactivation is the only recovery from a deactivate misclick, so it must
  /// refresh the WHOLE family, not just this instance. Reactivate is reachable
  /// only from the "show deactivated" view — the (true) instance — while
  /// Attendance and Adjustments read (false). invalidateSelf() leaves those
  /// stale, so a reactivated employee stays off the attendance roster; and
  /// unmarked means PAID under the monthly deduction model, so he is paid for
  /// days he did not work. Same harm the stale-provider round was about.
  Future<void> reactivate(int id) async {
    await ref.read(employeeRepositoryProvider).reactivate(id);
    ref.invalidate(employeeListControllerProvider);
    await future;
  }
}

/// A single employee, for the edit form. Separate from the list provider
/// since the form needs one record regardless of which list filter is active.
final employeeDetailProvider = FutureProvider.family<Employee, int>(
  (ref, id) => ref.watch(employeeRepositoryProvider).get(id),
);
