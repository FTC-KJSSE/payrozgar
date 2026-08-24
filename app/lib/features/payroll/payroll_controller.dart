import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/payroll_repository.dart';
import '../../models/payroll.dart';

/// Keyed by "year-month" so switching months is just a different provider
/// instance rather than extra controller state.
///
/// autoDispose because every one of this period's inputs — attendance marks,
/// advances, salary changes — is edited on a *different* tab, and the owner
/// shell navigates with `context.go`, so leaving Payroll unmounts the screen
/// and disposes this provider. Coming back refetches. A payslip pushed on top
/// keeps Payroll mounted, so the provider survives that push and the two
/// screens still read one period.
final payrollPeriodControllerProvider = AsyncNotifierProvider.autoDispose
    .family<PayrollPeriodController, PayrollPeriod, (int, int)>(
      PayrollPeriodController.new,
    );

class PayrollPeriodController
    extends AutoDisposeFamilyAsyncNotifier<PayrollPeriod, (int, int)> {
  @override
  Future<PayrollPeriod> build((int, int) arg) =>
      ref.watch(payrollRepositoryProvider).period(arg.$1, arg.$2);

  /// Throws ApiException — 'period_not_ended' — if the month has not ended.
  /// The screen disables the button before this can be tapped, but the
  /// backend is still the source of truth.
  Future<void> finalize() async {
    state = AsyncData(
      await ref.read(payrollRepositoryProvider).finalize(arg.$1, arg.$2),
    );
  }

  /// Throws ApiException — 'has_payments' — if any item is already paid.
  Future<void> reopen() async {
    state = AsyncData(
      await ref.read(payrollRepositoryProvider).reopen(arg.$1, arg.$2),
    );
  }

  /// Throws ApiException — 'already_paid' or 'bad_paid_on'.
  Future<void> markPaid(
    int itemId, {
    required DateTime paidOn,
    String? method,
    String? reference,
  }) async {
    await ref
        .read(payrollRepositoryProvider)
        .markPaid(itemId, paidOn: paidOn, method: method, reference: reference);
    ref.invalidateSelf();
    await future;
  }
}
