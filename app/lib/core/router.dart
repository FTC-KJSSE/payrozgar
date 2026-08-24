import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../features/attendance/attendance_screen.dart';
import '../features/auth/auth_controller.dart';
import '../features/auth/login_screen.dart';
import '../features/auth/register_screen.dart';
import '../features/dashboard/dashboard_screen.dart';
import '../features/employees/employee_form_screen.dart';
import '../features/employees/employees_screen.dart';
import '../features/me/my_attendance_screen.dart';
import '../features/me/my_payslips_screen.dart';
import '../features/me/profile_screen.dart';
import '../features/payroll/payroll_screen.dart';
import '../features/payslip/payslip_screen.dart';
import '../features/settings/settings_screen.dart';
import '../features/shell/employee_shell.dart';
import '../features/shell/owner_shell.dart';

final routerProvider = Provider<GoRouter>((ref) {
  return GoRouter(
    initialLocation: '/login',
    refreshListenable: _AuthListenable(ref),
    redirect: (context, state) {
      final auth = ref.read(authControllerProvider).valueOrNull;
      if (auth == null) return null; // still resolving

      final atAuthScreen =
          state.matchedLocation == '/login' ||
          state.matchedLocation == '/register';

      if (auth is SignedOut) return atAuthScreen ? null : '/login';

      final signedIn = auth as SignedIn;
      final inEmployeeArea = state.matchedLocation.startsWith('/me');

      // The role picks the shell once, here. No widget re-checks it.
      if (atAuthScreen) return signedIn.isOwner ? '/dashboard' : '/me';
      if (signedIn.isOwner && inEmployeeArea) return '/dashboard';
      if (!signedIn.isOwner && !inEmployeeArea) return '/me';
      return null;
    },
    routes: [
      GoRoute(path: '/login', builder: (_, _) => const LoginScreen()),
      GoRoute(path: '/register', builder: (_, _) => const RegisterScreen()),
      ShellRoute(
        builder: (_, state, child) =>
            OwnerShell(location: state.matchedLocation, child: child),
        routes: [
          GoRoute(
            path: '/dashboard',
            builder: (_, _) => const DashboardScreen(),
          ),
          GoRoute(
            path: '/employees',
            builder: (_, _) => const EmployeesScreen(),
          ),
          GoRoute(
            path: '/employees/new',
            builder: (_, _) => const EmployeeFormScreen(employeeId: null),
          ),
          GoRoute(
            path: '/employees/:id/edit',
            builder: (_, state) => EmployeeFormScreen(
              employeeId: int.parse(state.pathParameters['id']!),
            ),
          ),
          GoRoute(
            path: '/attendance',
            builder: (_, _) => const AttendanceScreen(),
          ),
          GoRoute(path: '/payroll', builder: (_, _) => const PayrollScreen()),
          GoRoute(
            path: '/payroll/:year/:month',
            builder: (_, state) => PayrollScreen(
              year: int.parse(state.pathParameters['year']!),
              month: int.parse(state.pathParameters['month']!),
            ),
          ),
          GoRoute(
            path: '/payroll/:year/:month/line/:employeeId',
            builder: (_, state) => PayslipScreen(
              year: int.parse(state.pathParameters['year']!),
              month: int.parse(state.pathParameters['month']!),
              employeeId: int.parse(state.pathParameters['employeeId']!),
            ),
          ),
          GoRoute(path: '/settings', builder: (_, _) => const SettingsScreen()),
        ],
      ),
      ShellRoute(
        builder: (_, state, child) =>
            EmployeeShell(location: state.matchedLocation, child: child),
        routes: [
          GoRoute(path: '/me', builder: (_, _) => const MyAttendanceScreen()),
          GoRoute(
            path: '/me/payslips',
            builder: (_, _) => const MyPayslipsScreen(),
          ),
          GoRoute(
            path: '/me/profile',
            builder: (_, _) => const ProfileScreen(),
          ),
        ],
      ),
    ],
  );
});

/// Bridges Riverpod state changes into go_router's Listenable-based refresh.
class _AuthListenable extends ChangeNotifier {
  _AuthListenable(Ref ref) {
    ref.listen(authControllerProvider, (_, _) => notifyListeners());
  }
}
