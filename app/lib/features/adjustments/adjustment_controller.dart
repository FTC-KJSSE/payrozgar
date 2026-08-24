import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/adjustment_repository.dart';
import '../../models/adjustment.dart';
import '../../models/employee.dart';
import '../employees/employee_controller.dart';

class AdjustmentsData {
  const AdjustmentsData({required this.employees, required this.adjustments});

  /// Active employees, so the add form only ever offers someone the
  /// adjustment can legally apply to.
  final List<Employee> employees;
  final List<Adjustment> adjustments;
}

/// Keyed by month ("2026-08"), matching the backend's `?month=` filter.
final adjustmentsControllerProvider =
    AsyncNotifierProvider.family<
      AdjustmentsController,
      AdjustmentsData,
      String
    >(AdjustmentsController.new);

class AdjustmentsController
    extends FamilyAsyncNotifier<AdjustmentsData, String> {
  @override
  Future<AdjustmentsData> build(String month) async {
    // Same roster provider the staff screens invalidate, so a newly added
    // employee can be given an advance without restarting the app.
    final employees = await ref.watch(
      employeeListControllerProvider(false).future,
    );
    final adjustments = await ref
        .watch(adjustmentRepositoryProvider)
        .list(month: month);
    return AdjustmentsData(employees: employees, adjustments: adjustments);
  }

  /// Throws ApiException (period_finalized inside a finalized month) so the
  /// screen can render the code's copy and offer the payroll link.
  Future<void> add(Map<String, dynamic> payload) async {
    await ref.read(adjustmentRepositoryProvider).create(payload);
    ref.invalidateSelf();
    await future;
  }

  Future<void> remove(int id) async {
    await ref.read(adjustmentRepositoryProvider).remove(id);
    ref.invalidateSelf();
    await future;
  }
}
