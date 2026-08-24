import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/errors.dart';
import '../../core/money.dart';
import '../../data/me_repository.dart';
import '../auth/auth_controller.dart';

final myProfileProvider = FutureProvider(
  (ref) => ref.watch(meRepositoryProvider).profile(),
);

/// The signed-in employee's own record, from GET /me, plus sign-out.
class ProfileScreen extends ConsumerWidget {
  const ProfileScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(myProfileProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Profile')),
      body: profile.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => Center(
          child: Text(
            error is ApiException ? error.userMessage : 'Something went wrong.',
          ),
        ),
        data: (employee) => ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              employee.name,
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            if (employee.designation != null &&
                employee.designation!.isNotEmpty)
              Text(employee.designation!),
            const SizedBox(height: 16),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.phone_outlined),
              title: Text(employee.phone ?? '—'),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.event_outlined),
              title: Text('Joined ${_dateJson(employee.joiningDate)}'),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.payments_outlined),
              title: Text(
                '${formatPaise(employee.salaryAmountPaise)}'
                '${employee.salaryType == 'monthly' ? '/month' : '/day'}',
              ),
            ),
            const SizedBox(height: 24),
            FilledButton(
              onPressed: () =>
                  ref.read(authControllerProvider.notifier).signOut(),
              child: const Text('Sign out'),
            ),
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
