import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:payrozgar/data/attendance_repository.dart';
import 'package:payrozgar/data/employee_repository.dart';
import 'package:payrozgar/features/attendance/attendance_controller.dart';
import 'package:payrozgar/features/employees/employee_controller.dart';
import 'package:payrozgar/models/attendance.dart';
import 'package:payrozgar/models/employee.dart';

Employee _employee(int id, String name) => Employee(
  id: id,
  name: name,
  phone: null,
  designation: null,
  joiningDate: DateTime(2026, 1, 1),
  salaryType: 'monthly',
  salaryAmountPaise: 1000000,
  otMode: 'flat',
  otRatePaise: 0,
  otMultiplier: 1,
  isActive: true,
  hasLogin: false,
);

AttendanceRow _row(int employeeId, String status, {bool leaveIsPaid = false}) =>
    AttendanceRow(
      id: employeeId,
      employeeId: employeeId,
      date: DateTime(2026, 8, 22),
      status: status,
      leaveIsPaid: leaveIsPaid,
      otHours: 0,
      note: null,
    );

class _FakeEmployeeRepository implements EmployeeRepository {
  _FakeEmployeeRepository(this.employees);
  List<Employee> employees;

  @override
  Future<List<Employee>> list({bool includeInactive = false}) async =>
      employees;

  @override
  Future<Employee> get(int id) => throw UnimplementedError();
  @override
  Future<Employee> create(Map<String, dynamic> payload) =>
      throw UnimplementedError();
  @override
  Future<Employee> update(int id, Map<String, dynamic> changes) =>
      throw UnimplementedError();
  @override
  Future<Employee> deactivate(int id) => throw UnimplementedError();
  @override
  Future<Employee> reactivate(int id) => throw UnimplementedError();
  @override
  Future<void> createLogin(int id, String phone, String password) =>
      throw UnimplementedError();
  @override
  Future<void> resetPassword(int id, String password) =>
      throw UnimplementedError();
}

class _FakeAttendanceRepository implements AttendanceRepository {
  _FakeAttendanceRepository(this.rows);
  final List<AttendanceRow> rows;
  List<AttendanceMark>? lastSavedMarks;

  @override
  Future<List<AttendanceRow>> forDate(DateTime date) async => rows;

  @override
  Future<List<AttendanceRow>> forMonth(String month) =>
      throw UnimplementedError();

  @override
  Future<List<AttendanceRow>> save(
    DateTime date,
    List<AttendanceMark> marks,
  ) async {
    lastSavedMarks = marks;
    return rows;
  }
}

void main() {
  final date = DateTime(2026, 8, 22);

  test(
    'every active employee defaults to present, including those with no '
    'saved row — this is what makes the thirty-second target reachable',
    () async {
      final employees = [_employee(1, 'Ravi'), _employee(2, 'Sita')];
      final fakeAttendance = _FakeAttendanceRepository([]); // nothing saved
      final container = ProviderContainer(
        overrides: [
          employeeRepositoryProvider.overrideWithValue(
            _FakeEmployeeRepository(employees),
          ),
          attendanceRepositoryProvider.overrideWithValue(fakeAttendance),
        ],
      );
      addTearDown(container.dispose);

      final draft = await container.read(
        attendanceControllerProvider(date).future,
      );

      expect(draft.marks[1]!.status, 'present');
      expect(draft.marks[2]!.status, 'present');
    },
  );

  test(
    'a saved row overrides the present default for that employee only',
    () async {
      final employees = [
        _employee(1, 'Ravi'),
        _employee(2, 'Sita'),
        _employee(3, 'Amit'),
      ];
      final fakeAttendance = _FakeAttendanceRepository([
        _row(2, 'absent'),
        _row(3, 'leave', leaveIsPaid: true),
      ]);
      final container = ProviderContainer(
        overrides: [
          employeeRepositoryProvider.overrideWithValue(
            _FakeEmployeeRepository(employees),
          ),
          attendanceRepositoryProvider.overrideWithValue(fakeAttendance),
        ],
      );
      addTearDown(container.dispose);

      final draft = await container.read(
        attendanceControllerProvider(date).future,
      );

      // Untouched employee still defaults to present.
      expect(draft.marks[1]!.status, 'present');
      // Saved rows win over the default.
      expect(draft.marks[2]!.status, 'absent');
      expect(draft.marks[3]!.status, 'leave');
      expect(draft.marks[3]!.leaveIsPaid, isTrue);
    },
  );

  test(
    'setStatus on one employee cannot disturb another mark, and the marks '
    'map holds exactly one entry per employee (no duplicate marks possible)',
    () async {
      final employees = [_employee(1, 'Ravi'), _employee(2, 'Sita')];
      final fakeAttendance = _FakeAttendanceRepository([]);
      final container = ProviderContainer(
        overrides: [
          employeeRepositoryProvider.overrideWithValue(
            _FakeEmployeeRepository(employees),
          ),
          attendanceRepositoryProvider.overrideWithValue(fakeAttendance),
        ],
      );
      addTearDown(container.dispose);

      await container.read(attendanceControllerProvider(date).future);
      final controller = container.read(
        attendanceControllerProvider(date).notifier,
      );

      controller.setStatus(1, 'absent');
      await Future<void>.delayed(Duration.zero);

      final draft = container.read(attendanceControllerProvider(date)).value!;
      expect(draft.marks.length, 2);
      expect(draft.marks[1]!.status, 'absent');
      expect(draft.marks[2]!.status, 'present');

      await controller.save(date);
      final savedIds = fakeAttendance.lastSavedMarks!.map((m) => m.employeeId);
      expect(savedIds.toSet().length, fakeAttendance.lastSavedMarks!.length);
    },
  );

  test('an employee added on the staff screen appears in the attendance draft '
      'without a restart — an unmarked employee is PAID', () async {
    final repo = _FakeEmployeeRepository([_employee(1, 'Ravi')]);
    final container = ProviderContainer(
      overrides: [
        employeeRepositoryProvider.overrideWithValue(repo),
        attendanceRepositoryProvider.overrideWithValue(
          _FakeAttendanceRepository([]),
        ),
      ],
    );
    addTearDown(container.dispose);

    final before = await container.read(
      attendanceControllerProvider(date).future,
    );
    expect(before.employees.map((e) => e.name), ['Ravi']);

    // Exactly what EmployeeFormScreen does after a successful create.
    repo.employees = [_employee(1, 'Ravi'), _employee(2, 'Amit')];
    container.invalidate(employeeListControllerProvider);

    final after = await container.read(
      attendanceControllerProvider(date).future,
    );
    expect(after.employees.map((e) => e.name), ['Ravi', 'Amit']);
    // Amit can now be marked absent; before this he was silently paid.
    expect(after.marks[2]!.status, 'present');
  });
}
