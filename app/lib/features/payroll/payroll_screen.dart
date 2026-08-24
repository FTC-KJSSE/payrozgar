import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/errors.dart';
import '../../core/money.dart';
import '../../models/payroll.dart';
import 'payroll_controller.dart';

/// A month selector, a status chip, the period total, and one row per
/// employee. Actions depend on status: Finalise (disabled until the month
/// has ended) on a draft, Reopen + per-row Mark paid once finalised.
class PayrollScreen extends ConsumerStatefulWidget {
  const PayrollScreen({super.key, this.year, this.month});

  /// Optional starting period. The dashboard's payments card links to the
  /// month it is reporting on; without these the card would open the current
  /// month's draft instead, which is not the month the owner just tapped.
  final int? year;
  final int? month;

  @override
  ConsumerState<PayrollScreen> createState() => _PayrollScreenState();
}

class _PayrollScreenState extends ConsumerState<PayrollScreen> {
  late DateTime _month = widget.year != null && widget.month != null
      ? DateTime(widget.year!, widget.month!)
      : DateTime(DateTime.now().year, DateTime.now().month);

  void _shiftMonth(int delta) {
    setState(() => _month = DateTime(_month.year, _month.month + delta));
  }

  /// The backend refuses to finalise a month that has not ended yet
  /// ('period_not_ended'). The button is disabled ahead of that, with an
  /// explanatory line, rather than letting the owner tap and get refused.
  bool get _monthHasEnded {
    final now = DateTime.now();
    final nextMonthStart = DateTime(_month.year, _month.month + 1);
    return !now.isBefore(nextMonthStart);
  }

  void _showApiError(ApiException e) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(e.userMessage)));
  }

  Future<void> _finalize() async {
    try {
      await ref
          .read(
            payrollPeriodControllerProvider((_month.year, _month.month))
                .notifier,
          )
          .finalize();
    } on ApiException catch (e) {
      _showApiError(e);
    }
  }

  Future<void> _reopen() async {
    try {
      await ref
          .read(
            payrollPeriodControllerProvider((_month.year, _month.month))
                .notifier,
          )
          .reopen();
    } on ApiException catch (e) {
      _showApiError(e);
    }
  }

  Future<void> _openMarkPaid(PayrollLine line) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => _MarkPaidSheet(
        line: line,
        onSubmit: (paidOn, method, reference) => ref
            .read(
              payrollPeriodControllerProvider((_month.year, _month.month))
                  .notifier,
            )
            .markPaid(
              line.itemId!,
              paidOn: paidOn,
              method: method,
              reference: reference,
            ),
        onApiError: _showApiError,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final period = ref.watch(
      payrollPeriodControllerProvider((_month.year, _month.month)),
    );

    return Scaffold(
      appBar: AppBar(
        title: const Text('Payroll'),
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
                '${_month.year}-${_month.month.toString().padLeft(2, '0')}',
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
      body: period.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => Center(
          child: Text(
            error is ApiException ? error.userMessage : 'Something went wrong.',
          ),
        ),
        data: (period) => Column(
          children: [
            _PeriodHeader(period: period),
            if (period.status == 'draft' && !_monthHasEnded)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(
                  'You can finalise this month only after it has ended.',
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: Theme.of(context).colorScheme.error),
                ),
              ),
            Expanded(
              child: period.items.isEmpty
                  ? const Center(child: Text('No staff to pay yet.'))
                  : ListView.separated(
                      itemCount: period.items.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (context, index) {
                        final line = period.items[index];
                        return ListTile(
                          title: Text(line.employeeName),
                          subtitle: Text(formatPaise(line.netPaise)),
                          trailing: period.isFinalized
                              ? Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Chip(
                                      label: Text(
                                        line.isPaid ? 'Paid' : 'Unpaid',
                                      ),
                                      backgroundColor: line.isPaid
                                          ? Colors.green.shade100
                                          : Colors.orange.shade100,
                                    ),
                                    if (!line.isPaid)
                                      TextButton(
                                        onPressed: () => _openMarkPaid(line),
                                        child: const Text('Mark paid'),
                                      ),
                                  ],
                                )
                              : null,
                          onTap: () => context.push(
                            '/payroll/${_month.year}/${_month.month}/line/${line.employeeId}',
                          ),
                        );
                      },
                    ),
            ),
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: period.status == 'draft'
                    ? FilledButton(
                        onPressed: _monthHasEnded ? _finalize : null,
                        child: const Text('Finalise'),
                      )
                    : OutlinedButton(
                        onPressed: _reopen,
                        child: const Text('Reopen'),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PeriodHeader extends StatelessWidget {
  const _PeriodHeader({required this.period});

  final PayrollPeriod period;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(16),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Chip(label: Text(period.isFinalized ? 'Finalised' : 'Draft')),
        Text(
          formatPaise(period.totalNetPaise),
          style: Theme.of(context).textTheme.headlineSmall,
        ),
      ],
    ),
  );
}

/// Marking paid cannot be undone in-app, so the form warns before submit —
/// there is no way to correct these details afterwards.
class _MarkPaidSheet extends StatefulWidget {
  const _MarkPaidSheet({
    required this.line,
    required this.onSubmit,
    required this.onApiError,
  });

  final PayrollLine line;
  final Future<void> Function(
    DateTime paidOn,
    String? method,
    String? reference,
  )
  onSubmit;
  final void Function(ApiException) onApiError;

  @override
  State<_MarkPaidSheet> createState() => _MarkPaidSheetState();
}

class _MarkPaidSheetState extends State<_MarkPaidSheet> {
  final _methodController = TextEditingController();
  final _referenceController = TextEditingController();
  late DateTime _paidOn = DateTime.now();
  bool _saving = false;

  @override
  void dispose() {
    _methodController.dispose();
    _referenceController.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _paidOn,
      firstDate: DateTime(2000),
      lastDate: DateTime.now(),
    );
    if (picked != null) setState(() => _paidOn = picked);
  }

  Future<void> _submit() async {
    setState(() => _saving = true);
    final navigator = Navigator.of(context);
    try {
      await widget.onSubmit(
        _paidOn,
        _methodController.text.trim().isEmpty
            ? null
            : _methodController.text.trim(),
        _referenceController.text.trim().isEmpty
            ? null
            : _referenceController.text.trim(),
      );
      navigator.pop();
    } on ApiException catch (e) {
      navigator.pop();
      widget.onApiError(e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(
      left: 16,
      right: 16,
      top: 16,
      bottom: MediaQuery.of(context).viewInsets.bottom + 16,
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Mark ${widget.line.employeeName} paid',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 4),
        Text(
          'These details cannot be edited afterwards. Double-check before saving.',
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: Theme.of(context).colorScheme.error),
        ),
        const SizedBox(height: 12),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Paid on'),
          subtitle: Text(
            '${_paidOn.year}-${_paidOn.month.toString().padLeft(2, '0')}-'
            '${_paidOn.day.toString().padLeft(2, '0')}',
          ),
          trailing: const Icon(Icons.calendar_today_outlined),
          onTap: _pickDate,
        ),
        TextFormField(
          controller: _methodController,
          decoration: const InputDecoration(labelText: 'Method (optional)'),
        ),
        TextFormField(
          controller: _referenceController,
          decoration: const InputDecoration(labelText: 'Reference (optional)'),
        ),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: _saving ? null : _submit,
          child: const Text('Mark paid'),
        ),
      ],
    ),
  );
}
