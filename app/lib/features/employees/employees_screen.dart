import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/errors.dart';
import '../../core/money.dart';
import '../../models/employee.dart';
import 'employee_controller.dart';

/// Active staff by default. Deactivated staff only ever appear behind the
/// filter, dimmed, with the one way back in (Reactivate) — deactivation is
/// otherwise irreversible in-app, so a misclick must not be a dead end.
class EmployeesScreen extends ConsumerStatefulWidget {
  const EmployeesScreen({super.key});

  @override
  ConsumerState<EmployeesScreen> createState() => _EmployeesScreenState();
}

class _EmployeesScreenState extends ConsumerState<EmployeesScreen> {
  bool _showInactive = false;

  Future<void> _reactivate(int id) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref
          .read(employeeListControllerProvider(_showInactive).notifier)
          .reactivate(id);
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.userMessage)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final employees = ref.watch(employeeListControllerProvider(_showInactive));

    return Scaffold(
      appBar: AppBar(
        title: const Text('Staff'),
        actions: [
          IconButton(
            tooltip: _showInactive ? 'Hide deactivated' : 'Show deactivated',
            icon: Icon(_showInactive ? Icons.visibility_off : Icons.visibility),
            onPressed: () => setState(() => _showInactive = !_showInactive),
          ),
        ],
      ),
      body: employees.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => Center(
          child: Text(
            error is ApiException ? error.userMessage : 'Something went wrong.',
          ),
        ),
        data: (list) => list.isEmpty
            ? const Center(child: Text('No staff yet.'))
            : ListView.separated(
                itemCount: list.length,
                separatorBuilder: (_, _) => const Divider(height: 1),
                itemBuilder: (context, index) => _EmployeeTile(
                  employee: list[index],
                  onReactivate: _reactivate,
                ),
              ),
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () => context.push('/employees/new'),
        child: const Icon(Icons.add),
      ),
    );
  }
}

class _EmployeeTile extends StatelessWidget {
  const _EmployeeTile({required this.employee, required this.onReactivate});

  final Employee employee;
  final ValueChanged<int> onReactivate;

  @override
  Widget build(BuildContext context) {
    final subtitle = [
      if (employee.designation != null && employee.designation!.isNotEmpty)
        employee.designation!,
      '${formatPaise(employee.salaryAmountPaise)}'
          '${employee.salaryType == 'monthly' ? '/mo' : '/day'}',
    ].join(' • ');

    final tile = ListTile(
      title: Text(employee.name),
      subtitle: Text(subtitle),
      trailing: employee.isActive
          ? null
          : TextButton(
              onPressed: () => onReactivate(employee.id),
              child: const Text('Reactivate'),
            ),
      onTap: employee.isActive
          ? () => context.push('/employees/${employee.id}/edit')
          : null,
    );

    if (employee.isActive) return tile;
    return Opacity(opacity: 0.5, child: tile);
  }
}
