import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

class EmployeeShell extends StatelessWidget {
  const EmployeeShell({required this.child, required this.location, super.key});

  final Widget child;
  final String location;

  static const _tabs = [
    ('/me', Icons.how_to_reg_outlined, 'Attendance'),
    ('/me/payslips', Icons.receipt_long_outlined, 'Payslips'),
    ('/me/profile', Icons.person_outline, 'Profile'),
  ];

  int get _index {
    // Longest-prefix match: '/me/payslips' must not match the '/me' tab.
    var best = 0;
    var bestLength = -1;
    for (var i = 0; i < _tabs.length; i++) {
      final path = _tabs[i].$1;
      if (location.startsWith(path) && path.length > bestLength) {
        best = i;
        bestLength = path.length;
      }
    }
    return best;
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
