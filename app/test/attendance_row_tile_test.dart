import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:payrozgar/data/attendance_repository.dart';
import 'package:payrozgar/data/employee_repository.dart';
import 'package:payrozgar/features/attendance/attendance_row_tile.dart';
import 'package:payrozgar/features/attendance/attendance_screen.dart';
import 'package:payrozgar/models/attendance.dart';
import 'package:payrozgar/models/employee.dart';

Employee _employee(int id, String name) => Employee(
  id: id,
  name: name,
  phone: null,
  designation: null,
  joiningDate: DateTime(2026, 1, 1),
  salaryType: 'monthly',
  salaryAmountPaise: 1500000,
  otMode: 'flat',
  otRatePaise: 8000,
  otMultiplier: 1,
  isActive: true,
  hasLogin: false,
);

AttendanceMark _mark(int id, {double otHours = 0}) =>
    AttendanceMark(employeeId: id, status: 'present', otHours: otHours);

void main() {
  testWidgets('clearing the OT field means zero hours, not the last value', (
    tester,
  ) async {
    final reported = <double>[];
    var mark = _mark(1);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => AttendanceRowTile(
              employee: _employee(1, 'Ravi'),
              mark: mark,
              onStatusChanged: (_) {},
              onLeavePaidChanged: (_) {},
              onOtHoursChanged: (hours) {
                reported.add(hours);
                setState(() => mark = _mark(1, otHours: hours));
              },
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('+ OT'));
    await tester.pump();

    await tester.enterText(find.byType(TextField), '3');
    await tester.pump();
    expect(reported.last, 3);

    // Emptying the box must post zero. Swallowing the empty string left 3
    // hours in the draft while the box read empty, and Save paid for them.
    await tester.enterText(find.byType(TextField), '');
    await tester.pump();
    expect(reported.last, 0);
    expect(mark.otHours, 0);
  });

  testWidgets('OT text does not bleed from one date to another', (
    tester,
  ) async {
    // Drives the real screen, because the property lives in the key the
    // screen builds. Returning to an already-loaded date renders straight
    // from the cached provider with no loading frame, so the previous date's
    // rows are reconciled against this date's rows position by position.
    // Keying on the employee alone matches there just as well as no key at
    // all, so the State — and the digits in its controller — is reused and
    // the other date's OT stays on screen while the draft holds this one's.
    final today = DateTime.now();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          employeeRepositoryProvider.overrideWithValue(
            _FakeEmployeeRepository([_employee(1, 'Ravi')]),
          ),
          attendanceRepositoryProvider.overrideWithValue(
            // 3 hours of OT today, 5 tomorrow.
            _FakeAttendanceRepository(
              (date) => [_otRow(date, date.day == today.day ? 3 : 5)],
            ),
          ),
        ],
        child: const MaterialApp(home: AttendanceScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('3'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.chevron_right));
    await tester.pumpAndSettle();
    expect(find.text('5'), findsOneWidget);
    expect(find.text('3'), findsNothing);

    // Back to today, served from cache with no loading frame in between.
    await tester.tap(find.byIcon(Icons.chevron_left));
    await tester.pumpAndSettle();
    expect(find.text('3'), findsOneWidget);
    expect(find.text('5'), findsNothing);
  });
}

AttendanceRow _otRow(DateTime date, double otHours) => AttendanceRow(
  id: 1,
  employeeId: 1,
  date: date,
  status: 'present',
  leaveIsPaid: false,
  otHours: otHours,
  note: null,
);

class _FakeEmployeeRepository implements EmployeeRepository {
  _FakeEmployeeRepository(this.employees);
  final List<Employee> employees;

  @override
  Future<List<Employee>> list({bool includeInactive = false}) async =>
      employees;

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _FakeAttendanceRepository implements AttendanceRepository {
  _FakeAttendanceRepository(this.rowsFor);
  final List<AttendanceRow> Function(DateTime) rowsFor;

  @override
  Future<List<AttendanceRow>> forDate(DateTime date) async => rowsFor(date);

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}
