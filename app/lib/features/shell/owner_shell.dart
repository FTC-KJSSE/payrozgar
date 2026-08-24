import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

class OwnerShell extends StatelessWidget {
  const OwnerShell({required this.child, required this.location, super.key});

  final Widget child;
  final String location;

  static const _tabs = [
    ('/dashboard', Icons.home_outlined, 'Home'),
    ('/attendance', Icons.how_to_reg_outlined, 'Attendance'),
    ('/employees', Icons.people_outline, 'Staff'),
    ('/payroll', Icons.payments_outlined, 'Payroll'),
    ('/settings', Icons.settings_outlined, 'Settings'),
  ];

  int get _index {
    final match = _tabs.indexWhere((tab) => location.startsWith(tab.$1));
    return match < 0 ? 0 : match;
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: child,
    bottomNavigationBar: NavigationBar(
      selectedIndex: _index,
      onDestinationSelected: (i) => context.go(_tabs[i].$1),
      destinations: [
        for (final tab in _tabs)
          NavigationDestination(icon: Icon(tab.$2), label: tab.$3),
      ],
    ),
  );
}
