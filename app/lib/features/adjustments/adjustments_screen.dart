import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/errors.dart';
import '../../core/money.dart';
import '../../models/adjustment.dart';
import '../../models/employee.dart';
import 'adjustment_controller.dart';

/// Month-scoped, grouped by employee — advances, deductions and additions
/// for the month currently being paid out.
class AdjustmentsScreen extends ConsumerStatefulWidget {
  const AdjustmentsScreen({super.key});

  @override
  ConsumerState<AdjustmentsScreen> createState() => _AdjustmentsScreenState();
}

String _monthKey(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}';

const _kindLabels = {
  'advance': 'Advance',
  'deduction': 'Deduction',
  'addition': 'Addition',
};

class _AdjustmentsScreenState extends ConsumerState<AdjustmentsScreen> {
  late DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);

  void _shiftMonth(int delta) {
    setState(() => _month = DateTime(_month.year, _month.month + delta));
  }

  void _showApiError(ApiException e) {
    final messenger = ScaffoldMessenger.of(context);
    final router = GoRouter.of(context);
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

  Future<void> _delete(Adjustment adjustment) async {
    try {
      await ref
          .read(adjustmentsControllerProvider(_monthKey(_month)).notifier)
          .remove(adjustment.id);
    } on ApiException catch (e) {
      _showApiError(e);
    }
  }

  Future<void> _openAddForm(List<Employee> employees) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => _AddAdjustmentSheet(
        month: _month,
        employees: employees,
        onSubmit: (payload) async {
          await ref
              .read(adjustmentsControllerProvider(_monthKey(_month)).notifier)
              .add(payload);
        },
        onApiError: _showApiError,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final monthKey = _monthKey(_month);
    final data = ref.watch(adjustmentsControllerProvider(monthKey));

    return Scaffold(
      appBar: AppBar(
        title: const Text('Adjustments'),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(48),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                onPressed: () => _shiftMonth(-1),
                icon: const Icon(Icons.chevron_left),
              ),
              Text(monthKey, style: Theme.of(context).textTheme.titleMedium),
              IconButton(
                onPressed: () => _shiftMonth(1),
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
        ),
      ),
      body: data.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => Center(
          child: Text(
            error is ApiException ? error.userMessage : 'Something went wrong.',
          ),
        ),
        data: (data) {
          final byEmployee = <int, List<Adjustment>>{};
          for (final adjustment in data.adjustments) {
            (byEmployee[adjustment.employeeId] ??= []).add(adjustment);
          }
          final names = {for (final e in data.employees) e.id: e.name};
          final employeeIds = byEmployee.keys.toList()
            ..sort((a, b) => (names[a] ?? '').compareTo(names[b] ?? ''));

          if (employeeIds.isEmpty) {
            return const Center(child: Text('No adjustments this month.'));
          }

          return ListView(
            padding: const EdgeInsets.only(bottom: 96),
            children: [
              for (final employeeId in employeeIds) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                  child: Text(
                    names[employeeId] ?? 'Unknown',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                for (final adjustment in byEmployee[employeeId]!)
                  Dismissible(
                    key: ValueKey(adjustment.id),
                    direction: DismissDirection.endToStart,
                    background: Container(
                      color: Theme.of(context).colorScheme.errorContainer,
                      alignment: Alignment.centerRight,
                      padding: const EdgeInsets.only(right: 16),
                      child: const Icon(Icons.delete_outline),
                    ),
                    confirmDismiss: (_) async {
                      await _delete(adjustment);
                      return false; // list rebuilds from the controller.
                    },
                    child: ListTile(
                      title: Text(
                        '${_kindLabels[adjustment.kind] ?? adjustment.kind} • '
                        '${formatPaise(adjustment.amountPaise)}',
                      ),
                      subtitle: Text(
                        [
                          _dateJson(adjustment.date),
                          if (adjustment.reason != null &&
                              adjustment.reason!.isNotEmpty)
                            adjustment.reason!,
                        ].join(' — '),
                      ),
                    ),
                  ),
              ],
            ],
          );
        },
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: data.hasValue
            ? () => _openAddForm(data.value!.employees)
            : null,
        child: const Icon(Icons.add),
      ),
    );
  }
}

String _dateJson(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

class _AddAdjustmentSheet extends StatefulWidget {
  const _AddAdjustmentSheet({
    required this.month,
    required this.employees,
    required this.onSubmit,
    required this.onApiError,
  });

  final DateTime month;
  final List<Employee> employees;
  final Future<void> Function(Map<String, dynamic> payload) onSubmit;
  final void Function(ApiException) onApiError;

  @override
  State<_AddAdjustmentSheet> createState() => _AddAdjustmentSheetState();
}

class _AddAdjustmentSheetState extends State<_AddAdjustmentSheet> {
  final _formKey = GlobalKey<FormState>();
  final _amountController = TextEditingController();
  final _reasonController = TextEditingController();

  int? _employeeId;
  String _kind = 'advance';
  late DateTime _date = _defaultDate();
  bool _saving = false;

  DateTime _defaultDate() {
    final now = DateTime.now();
    if (now.year == widget.month.year && now.month == widget.month.month) {
      return DateTime(now.year, now.month, now.day);
    }
    return DateTime(widget.month.year, widget.month.month, 1);
  }

  @override
  void initState() {
    super.initState();
    if (widget.employees.isNotEmpty) _employeeId = widget.employees.first.id;
  }

  @override
  void dispose() {
    _amountController.dispose();
    _reasonController.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final firstOfMonth = DateTime(widget.month.year, widget.month.month, 1);
    final lastOfMonth = DateTime(widget.month.year, widget.month.month + 1, 0);
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: firstOfMonth,
      lastDate: lastOfMonth,
    );
    if (picked != null) setState(() => _date = picked);
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    if (_employeeId == null) return;

    setState(() => _saving = true);
    final navigator = Navigator.of(context);
    try {
      await widget.onSubmit({
        'employee_id': _employeeId,
        'kind': _kind,
        'amount_paise': rupeesToPaise(_amountController.text),
        'date': _dateJson(_date),
        if (_reasonController.text.trim().isNotEmpty)
          'reason': _reasonController.text.trim(),
      });
      navigator.pop();
    } on ApiException catch (e) {
      navigator.pop();
      widget.onApiError(e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        left: 16,
        right: 16,
        top: 16,
        bottom: MediaQuery.of(context).viewInsets.bottom + 16,
      ),
      child: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'New adjustment',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<int>(
              initialValue: _employeeId,
              decoration: const InputDecoration(labelText: 'Employee'),
              items: [
                for (final e in widget.employees)
                  DropdownMenuItem(value: e.id, child: Text(e.name)),
              ],
              onChanged: (v) => setState(() => _employeeId = v),
              validator: (v) => v == null ? 'Choose an employee' : null,
            ),
            DropdownButtonFormField<String>(
              initialValue: _kind,
              decoration: const InputDecoration(labelText: 'Kind'),
              items: [
                for (final entry in _kindLabels.entries)
                  DropdownMenuItem(value: entry.key, child: Text(entry.value)),
              ],
              onChanged: (v) => setState(() => _kind = v!),
            ),
            TextFormField(
              controller: _amountController,
              decoration: const InputDecoration(labelText: 'Amount (₹)'),
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              validator: (v) {
                final paise = rupeesToPaise(v ?? '');
                if (paise == null || paise <= 0) {
                  return 'Enter an amount greater than zero';
                }
                return null;
              },
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Date'),
              subtitle: Text(_dateJson(_date)),
              trailing: const Icon(Icons.calendar_today_outlined),
              onTap: _pickDate,
            ),
            TextFormField(
              controller: _reasonController,
              decoration: const InputDecoration(labelText: 'Reason'),
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: (_saving || widget.employees.isEmpty) ? null : _submit,
              child: const Text('Add'),
            ),
          ],
        ),
      ),
    );
  }
}
