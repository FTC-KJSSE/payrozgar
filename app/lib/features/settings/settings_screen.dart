import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/errors.dart';
import '../../data/business_repository.dart';
import '../../models/business.dart';
import '../adjustments/adjustments_screen.dart';
import '../auth/auth_controller.dart';

final businessProvider = FutureProvider<Business>(
  (ref) => ref.watch(businessRepositoryProvider).get(),
);

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _categoryController = TextEditingController();
  final _phoneController = TextEditingController();
  final _addressController = TextEditingController();
  final _hoursController = TextEditingController();
  final _recoveryEmailController = TextEditingController();

  bool _loaded = false;
  Business? _original;
  bool _saving = false;

  @override
  void dispose() {
    _nameController.dispose();
    _categoryController.dispose();
    _phoneController.dispose();
    _addressController.dispose();
    _hoursController.dispose();
    _recoveryEmailController.dispose();
    super.dispose();
  }

  void _loadFrom(Business business) {
    _original = business;
    _nameController.text = business.name;
    _categoryController.text = business.category;
    _phoneController.text = business.phone;
    _addressController.text = business.address ?? '';
    _hoursController.text = business.normalHoursPerDay.toString();
    _recoveryEmailController.text = business.recoveryEmail ?? '';
    _loaded = true;
  }

  /// Only fields that changed, from a fixed known-field list — BusinessUpdate
  /// forbids unknown fields, so a model's toJson() is never sent as-is.
  Map<String, dynamic> _buildPayload() {
    final original = _original!;
    final changes = <String, dynamic>{};

    final name = _nameController.text.trim();
    if (name != original.name) changes['name'] = name;

    final category = _categoryController.text.trim();
    if (category != original.category) changes['category'] = category;

    final phone = _phoneController.text.trim();
    if (phone != original.phone) changes['phone'] = phone;

    final address = _addressController.text.trim();
    if (address != (original.address ?? '')) {
      changes['address'] = address.isEmpty ? null : address;
    }

    final hours = int.tryParse(_hoursController.text.trim());
    if (hours != null && hours != original.normalHoursPerDay) {
      changes['normal_hours_per_day'] = hours;
    }

    final recoveryEmail = _recoveryEmailController.text.trim();
    if (recoveryEmail != (original.recoveryEmail ?? '')) {
      changes['recovery_email'] = recoveryEmail.isEmpty ? null : recoveryEmail;
    }

    return changes;
  }

  Future<void> _save() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final messenger = ScaffoldMessenger.of(context);
    final changes = _buildPayload();
    if (changes.isEmpty) {
      messenger.showSnackBar(
        const SnackBar(content: Text('No changes to save')),
      );
      return;
    }

    setState(() => _saving = true);
    try {
      final updated = await ref
          .read(businessRepositoryProvider)
          .update(changes);
      _loadFrom(updated);
      if (!mounted) return;
      messenger.showSnackBar(const SnackBar(content: Text('Settings saved')));
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.userMessage)));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final asyncBusiness = ref.watch(businessProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: asyncBusiness.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => Center(
          child: Text(
            error is ApiException ? error.userMessage : 'Something went wrong.',
          ),
        ),
        data: (business) {
          if (!_loaded) _loadFrom(business);
          return Form(
            key: _formKey,
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                TextFormField(
                  controller: _nameController,
                  decoration: const InputDecoration(labelText: 'Business name'),
                  validator: (v) =>
                      (v == null || v.trim().length < 2) ? 'Too short' : null,
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _categoryController,
                  decoration: const InputDecoration(labelText: 'Category'),
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _phoneController,
                  decoration: const InputDecoration(labelText: 'Phone'),
                  keyboardType: TextInputType.phone,
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _addressController,
                  decoration: const InputDecoration(labelText: 'Address'),
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _hoursController,
                  decoration: const InputDecoration(
                    labelText: 'Normal hours per day',
                  ),
                  keyboardType: TextInputType.number,
                  validator: (v) {
                    final hours = int.tryParse(v ?? '');
                    if (hours == null || hours < 1 || hours > 24) {
                      return 'Enter a value between 1 and 24';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _recoveryEmailController,
                  decoration: const InputDecoration(
                    labelText: 'Recovery email',
                  ),
                  keyboardType: TextInputType.emailAddress,
                ),
                const SizedBox(height: 24),
                FilledButton(
                  onPressed: _saving ? null : _save,
                  child: const Text('Save'),
                ),
                const SizedBox(height: 12),
                OutlinedButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const AdjustmentsScreen(),
                    ),
                  ),
                  child: const Text('Adjustments'),
                ),
                const SizedBox(height: 24),
                FilledButton.tonal(
                  onPressed: () =>
                      ref.read(authControllerProvider.notifier).signOut(),
                  child: const Text('Sign out'),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
