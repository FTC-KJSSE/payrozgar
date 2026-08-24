import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/errors.dart';
import '../../core/money.dart';
import '../../data/employee_repository.dart';
import '../../models/employee.dart';
import 'employee_controller.dart';

/// Create when [employeeId] is null, edit otherwise. Also hosts login
/// creation, password reset and deactivation for an existing employee.
class EmployeeFormScreen extends ConsumerStatefulWidget {
  const EmployeeFormScreen({required this.employeeId, super.key});

  final int? employeeId;

  @override
  ConsumerState<EmployeeFormScreen> createState() => _EmployeeFormScreenState();
}

class _EmployeeFormScreenState extends ConsumerState<EmployeeFormScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _phoneController = TextEditingController();
  final _designationController = TextEditingController();
  final _salaryAmountController = TextEditingController();
  final _otRateController = TextEditingController();
  final _otMultiplierController = TextEditingController(text: '1.00');

  DateTime _joiningDate = DateTime.now();
  String _salaryType = 'monthly';
  String _otMode = 'flat';
  bool _saving = false;

  bool _loaded = false;
  Employee? _original;

  @override
  void dispose() {
    _nameController.dispose();
    _phoneController.dispose();
    _designationController.dispose();
    _salaryAmountController.dispose();
    _otRateController.dispose();
    _otMultiplierController.dispose();
    super.dispose();
  }

  void _loadFrom(Employee employee) {
    _original = employee;
    _nameController.text = employee.name;
    _phoneController.text = employee.phone ?? '';
    _designationController.text = employee.designation ?? '';
    _joiningDate = employee.joiningDate;
    _salaryType = employee.salaryType;
    _salaryAmountController.text = paiseToInput(employee.salaryAmountPaise);
    _otMode = employee.otMode;
    _otRateController.text = employee.otRatePaise == 0
        ? ''
        : paiseToInput(employee.otRatePaise);
    _otMultiplierController.text = employee.otMultiplier.toStringAsFixed(2);
    _loaded = true;
  }

  /// Changing salary type mid-edit clears the amount so the pairing the
  /// backend enforces (salary_type present => salary_amount_paise present)
  /// is structural here too: the old rupee figure can never silently carry
  /// over to a differently-shaped salary.
  void _onSalaryTypeChanged(String value) {
    setState(() {
      _salaryType = value;
      if (_original != null && value != _original!.salaryType) {
        _salaryAmountController.clear();
      }
    });
  }

  Future<void> _pickJoiningDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _joiningDate,
      firstDate: DateTime(2000),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    if (picked != null) setState(() => _joiningDate = picked);
  }

  Map<String, dynamic> _buildCreatePayload() => {
    'name': _nameController.text.trim(),
    if (_phoneController.text.trim().isNotEmpty)
      'phone': _phoneController.text.trim(),
    if (_designationController.text.trim().isNotEmpty)
      'designation': _designationController.text.trim(),
    'joining_date': _dateJson(_joiningDate),
    'salary_type': _salaryType,
    'salary_amount_paise': rupeesToPaise(_salaryAmountController.text),
    'ot_mode': _otMode,
    'ot_rate_paise': _otMode == 'flat'
        ? rupeesToPaise(_otRateController.text) ?? 0
        : 0,
    'ot_multiplier': double.tryParse(_otMultiplierController.text) ?? 1.0,
  };

  Map<String, dynamic> _buildUpdatePayload() => buildEmployeeUpdatePayload(
    original: _original!,
    name: _nameController.text.trim(),
    phone: _phoneController.text.trim(),
    designation: _designationController.text.trim(),
    joiningDate: _joiningDate,
    salaryType: _salaryType,
    salaryAmountPaise: rupeesToPaise(_salaryAmountController.text),
    otMode: _otMode,
    otRatePaise: _otMode == 'flat'
        ? (rupeesToPaise(_otRateController.text) ?? 0)
        : 0,
    otMultiplier: double.tryParse(_otMultiplierController.text) ?? 1.0,
  );

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;

    final messenger = ScaffoldMessenger.of(context);
    final router = GoRouter.of(context);
    setState(() => _saving = true);
    try {
      final repo = ref.read(employeeRepositoryProvider);
      if (widget.employeeId == null) {
        await repo.create(_buildCreatePayload());
      } else {
        final changes = _buildUpdatePayload();
        if (changes.isNotEmpty) {
          await repo.update(widget.employeeId!, changes);
        }
      }
      ref.invalidate(employeeListControllerProvider);
      if (widget.employeeId != null) {
        ref.invalidate(employeeDetailProvider(widget.employeeId!));
      }
      if (!mounted) return;
      router.pop();
    } on ApiException catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(SnackBar(content: Text(e.userMessage)));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _deactivate() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Deactivate this employee?'),
        content: const Text(
          'They will no longer appear in attendance or payroll. You can '
          'reactivate them later from the staff filter.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Deactivate'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    if (!mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    final router = GoRouter.of(context);
    try {
      await ref.read(employeeRepositoryProvider).deactivate(widget.employeeId!);
      ref.invalidate(employeeListControllerProvider);
      if (!mounted) return;
      router.pop();
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.userMessage)));
    }
  }

  Future<void> _createLogin() async {
    final phoneController = TextEditingController(text: _phoneController.text);
    final passwordController = TextEditingController();
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Create login'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: phoneController,
              decoration: const InputDecoration(labelText: 'Phone'),
              keyboardType: TextInputType.phone,
            ),
            TextField(
              controller: passwordController,
              decoration: const InputDecoration(labelText: 'Password'),
              obscureText: true,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Create'),
          ),
        ],
      ),
    );
    if (result != true) return;
    if (!mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref
          .read(employeeRepositoryProvider)
          .createLogin(
            widget.employeeId!,
            phoneController.text.trim(),
            passwordController.text,
          );
      ref.invalidate(employeeDetailProvider(widget.employeeId!));
      messenger.showSnackBar(const SnackBar(content: Text('Login created')));
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.userMessage)));
    }
  }

  Future<void> _resetPassword() async {
    final passwordController = TextEditingController();
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Reset password'),
        content: TextField(
          controller: passwordController,
          decoration: const InputDecoration(labelText: 'New password'),
          obscureText: true,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Reset'),
          ),
        ],
      ),
    );
    if (result != true) return;
    if (!mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref
          .read(employeeRepositoryProvider)
          .resetPassword(widget.employeeId!, passwordController.text);
      messenger.showSnackBar(const SnackBar(content: Text('Password reset')));
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.userMessage)));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.employeeId == null) {
      return _buildScaffold(context, isEditing: false);
    }

    final asyncEmployee = ref.watch(employeeDetailProvider(widget.employeeId!));
    return asyncEmployee.when(
      loading: () => Scaffold(
        appBar: AppBar(title: const Text('Edit employee')),
        body: const Center(child: CircularProgressIndicator()),
      ),
      error: (error, _) => Scaffold(
        appBar: AppBar(title: const Text('Edit employee')),
        body: Center(
          child: Text(
            error is ApiException ? error.userMessage : 'Something went wrong.',
          ),
        ),
      ),
      data: (employee) {
        if (!_loaded) _loadFrom(employee);
        return _buildScaffold(context, isEditing: true, employee: employee);
      },
    );
  }

  Widget _buildScaffold(
    BuildContext context, {
    required bool isEditing,
    Employee? employee,
  }) {
    return Scaffold(
      appBar: AppBar(
        title: Text(isEditing ? 'Edit employee' : 'New employee'),
        actions: [
          if (isEditing && employee!.isActive)
            IconButton(
              tooltip: 'Deactivate',
              icon: const Icon(Icons.person_off_outlined),
              onPressed: _deactivate,
            ),
        ],
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            TextFormField(
              controller: _nameController,
              decoration: const InputDecoration(labelText: 'Name'),
              validator: (v) =>
                  (v == null || v.trim().isEmpty) ? 'Name is required' : null,
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _phoneController,
              decoration: const InputDecoration(labelText: 'Phone'),
              keyboardType: TextInputType.phone,
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _designationController,
              decoration: const InputDecoration(labelText: 'Designation'),
            ),
            const SizedBox(height: 8),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Joining date'),
              subtitle: Text(_dateJson(_joiningDate)),
              trailing: const Icon(Icons.calendar_today_outlined),
              onTap: _pickJoiningDate,
            ),
            const SizedBox(height: 8),
            const Text('Salary type'),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'monthly', label: Text('Monthly')),
                ButtonSegment(value: 'daily', label: Text('Daily')),
              ],
              selected: {_salaryType},
              onSelectionChanged: (s) => _onSalaryTypeChanged(s.first),
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _salaryAmountController,
              decoration: InputDecoration(
                labelText: _salaryType == 'monthly'
                    ? 'Monthly salary (₹)'
                    : 'Daily wage (₹)',
                helperText:
                    _original != null && _salaryType != _original!.salaryType
                    ? 'Salary type changed — enter the new amount'
                    : null,
              ),
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              validator: (v) => rupeesToPaise(v ?? '') == null
                  ? 'Enter a valid amount'
                  : null,
            ),
            const SizedBox(height: 8),
            const Text('Overtime'),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'flat', label: Text('Flat rate')),
                ButtonSegment(value: 'multiplier', label: Text('Multiplier')),
              ],
              selected: {_otMode},
              onSelectionChanged: (s) => setState(() => _otMode = s.first),
            ),
            const SizedBox(height: 16),
            if (_otMode == 'flat')
              TextFormField(
                controller: _otRateController,
                decoration: const InputDecoration(
                  labelText: 'OT rate per hour (₹)',
                ),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                validator: (v) {
                  final paise = rupeesToPaise(v ?? '');
                  if (paise == null) return 'Enter a valid amount';
                  if (paise <= 0) {
                    return 'A flat overtime rate must be greater than zero';
                  }
                  return null;
                },
              )
            else
              TextFormField(
                controller: _otMultiplierController,
                decoration: const InputDecoration(labelText: 'OT multiplier'),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                validator: (v) {
                  final value = double.tryParse(v ?? '');
                  if (value == null || value < 1.0 || value > 9.99) {
                    return 'Enter a value between 1.00 and 9.99';
                  }
                  return null;
                },
              ),
            const SizedBox(height: 24),
            FilledButton(
              onPressed: _saving ? null : _submit,
              child: Text(isEditing ? 'Save' : 'Create employee'),
            ),
            if (isEditing) ...[
              const SizedBox(height: 24),
              const Divider(),
              const SizedBox(height: 8),
              Text('Login', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              if (employee!.hasLogin)
                OutlinedButton(
                  onPressed: _resetPassword,
                  child: const Text('Reset password'),
                )
              else
                OutlinedButton(
                  onPressed: _createLogin,
                  child: const Text('Create login'),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

String _dateJson(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

/// Diffs the edited fields against [original] into a PATCH body, applying
/// the two pairings the backend requires so they hold structurally rather
/// than by the caller remembering a rule:
///
/// - salary_type never travels without salary_amount_paise (the backend
///   returns salary_amount_required otherwise, and a silent monthly->daily
///   flip that keeps the old rupee figure is a 100x-class payroll error).
/// - ot_mode never travels without its own rate/multiplier, so the
///   backend's merged validation (existing row + this patch) never sees a
///   stale rate left over from a different mode.
///
/// A plain top-level function — pulled out of the form's State — so this
/// property can be unit tested without a widget/router harness.
Map<String, dynamic> buildEmployeeUpdatePayload({
  required Employee original,
  required String name,
  required String phone,
  required String designation,
  required DateTime joiningDate,
  required String salaryType,
  required int? salaryAmountPaise,
  required String otMode,
  required int otRatePaise,
  required double otMultiplier,
}) {
  final changes = <String, dynamic>{};

  if (name != original.name) changes['name'] = name;

  if (phone != (original.phone ?? '')) {
    changes['phone'] = phone.isEmpty ? null : phone;
  }

  if (designation != (original.designation ?? '')) {
    changes['designation'] = designation.isEmpty ? null : designation;
  }

  if (joiningDate != original.joiningDate) {
    changes['joining_date'] = _dateJson(joiningDate);
  }

  if (salaryType != original.salaryType) {
    // The pairing the backend requires: salary_type never travels alone.
    changes['salary_type'] = salaryType;
    changes['salary_amount_paise'] = salaryAmountPaise;
  } else if (salaryAmountPaise != original.salaryAmountPaise) {
    changes['salary_amount_paise'] = salaryAmountPaise;
  }

  if (otMode != original.otMode) {
    // Same shape as salary_type: send the mode's own field alongside it so
    // the backend's merged validation never sees a stale rate.
    changes['ot_mode'] = otMode;
    changes['ot_rate_paise'] = otRatePaise;
    changes['ot_multiplier'] = otMultiplier;
  } else {
    if (otRatePaise != original.otRatePaise) {
      changes['ot_rate_paise'] = otRatePaise;
    }
    if (otMultiplier != original.otMultiplier) {
      changes['ot_multiplier'] = otMultiplier;
    }
  }

  return changes;
}
